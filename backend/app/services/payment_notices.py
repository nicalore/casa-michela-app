import logging
from collections.abc import Awaitable, Callable, Sequence
from dataclasses import dataclass, replace
from datetime import date, datetime
from typing import Final

from sqlalchemy import exists, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.labels import month_name
from app.models.membership_fee import MembershipFee
from app.models.notification import Notification, NotificationKindEnum
from app.models.payment_balance import PaymentBalance
from app.models.person import Person
from app.models.student_payment import StudentPayment
from app.models.student_tariff import StudentTariff, TariffKindEnum
from app.services import push
from app.services.bilingual import Bilingual
from app.services.booking_notifications import family_readers
from app.services.notifications import dismissals, notify
from app.services.push import PushBatch, joined
from app.services.role_service import RoleService
from app.services.student_payments import student_payment_status

logger = logging.getLogger("payment-notices")

_RECORDED: Final[NotificationKindEnum] = NotificationKindEnum.PAYMENT_RECORDED
_REVOKED: Final[NotificationKindEnum] = NotificationKindEnum.PAYMENT_REVOKED
_TARIFF: Final[NotificationKindEnum] = NotificationKindEnum.TARIFF_CHANGED

# Parents read the child's name, the pupil alone none.
_RECORDED_TITLES: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "Registrato un pagamento di {amount} per {name}",
        "A payment of {amount} for {name} has been recorded",
    ),
    Bilingual(
        "Registrato un pagamento di {amount}",
        "A payment of {amount} has been recorded",
    ),
)
_REVOKED_TITLES: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "Revocato un pagamento di {amount} per {name}",
        "A payment of {amount} for {name} has been revoked",
    ),
    Bilingual(
        "Revocato un pagamento di {amount}",
        "A payment of {amount} has been revoked",
    ),
)
_TARIFF_TITLES: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual("La tariffa di {name} è cambiata", "{name}'s rate has changed"),
    Bilingual("La tariffa è cambiata", "The rate has changed"),
)

# The phone's «Tocca» and the computer's «Clicca».
_TO_DETAILS: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual("Tocca per visualizzare i dettagli", "Tap to view the details"),
    Bilingual("Clicca per visualizzare i dettagli", "Click to view the details"),
)
_SETTLE_AGAIN: Final[Bilingual] = Bilingual(
    "Dovrà essere nuovamente saldato.",
    "It will have to be settled again.",
)
_REFUNDED: Final[Bilingual] = Bilingual(
    "È stato rimborsato e dovrà essere nuovamente saldato.",
    "It has been refunded and will have to be settled again.",
)
# Hours ahead not used: nothing to settle again.
_REFUNDED_ONLY: Final[Bilingual] = Bilingual(
    "È stato rimborsato.",
    "It has been refunded.",
)

_AT_PACKAGE_END: Final[Bilingual] = Bilingual(
    "Alla fine del pacchetto in corso",
    "At the end of the current package",
)
_AT_AHEAD_END: Final[Bilingual] = Bilingual(
    "Alla fine delle ore pagate in anticipo",
    "When the hours paid in advance run out",
)

# A paid item of a member: a pupil's payment, an annual fee or a balance.
Item = tuple[str, int]

_PAYMENT: Final[str] = "payment"
_FEE: Final[str] = "fee"
_BALANCE: Final[str] = "balance"


def euro(cents: int, english: bool) -> str:
    units, fraction = divmod(cents, 100)

    if english:
        return f"€{units:,}.{fraction:02d}"

    # The no-break space keeps «€» with its amount.
    return f"€ {units:,}".replace(",", ".") + f",{fraction:02d}"


def _with(text: Bilingual, **values: object) -> Bilingual:
    def filled(english: bool) -> str:
        found = {
            key: euro(value, english) if key == "amount" else value
            for key, value in values.items()
        }

        return text.to("en" if english else "it").format(**found)

    return Bilingual(filled(False), filled(True))


def _joined(first: Bilingual, then: Bilingual) -> Bilingual:
    return Bilingual(
        f"{first.to('it')} {then.to('it')}",
        f"{first.to('en')} {then.to('en')}",
    )


# Every item of the member paid so far, with the money it brought; only those of
# one payment in the app when given.
async def paid_items(
    db: AsyncSession,
    tax_code: str,
    online_payment_id: int | None = None,
) -> dict[Item, int]:
    payments = select(StudentPayment).where(
        StudentPayment.student_tax_code == tax_code,
        StudentPayment.paid_on.is_not(None),
    )
    fees = select(MembershipFee).where(
        MembershipFee.member_tax_code == tax_code,
        MembershipFee.paid_on.is_not(None),
    )
    balances = select(PaymentBalance).where(
        PaymentBalance.member_tax_code == tax_code,
        PaymentBalance.paid_on.is_not(None),
    )

    if online_payment_id is not None:
        payments = payments.where(
            StudentPayment.online_payment_id == online_payment_id,
        )
        fees = fees.where(MembershipFee.online_payment_id == online_payment_id)
        balances = balances.where(
            PaymentBalance.online_payment_id == online_payment_id,
        )

    found: dict[Item, int] = {}

    for row in await db.scalars(payments):
        found[(_PAYMENT, row.id)] = row.amount_cents

    for fee in await db.scalars(fees):
        found[(_FEE, fee.id)] = fee.cash_cents

    for balance in await db.scalars(balances):
        found[(_BALANCE, balance.id)] = balance.cash_cents

    return found


async def has_tariff(db: AsyncSession, tax_code: str) -> bool:
    return bool(
        await db.scalar(
            select(
                exists().where(StudentTariff.student_tax_code == tax_code),
            ),
        )
    )


# Who pays for the pupil: the parents by the child's name, the pupil alone without.
async def _payers(
    db: AsyncSession,
    pupil: str,
    but: str | None,
) -> list[tuple[str, str | None]]:
    person = await db.get(Person, pupil)

    if person is None:
        return []

    found: list[tuple[str, str | None]] = []

    for account in await family_readers(db, pupil, but=but):
        if account.tax_code != pupil:
            found.append((account.tax_code, person.first_name))
        elif not RoleService.is_answered_for(account.person):
            found.append((account.tax_code, None))

    return found


async def _tell(
    db: AsyncSession,
    pupil: str,
    payers: Sequence[tuple[str, str | None]],
    *,
    kind: NotificationKindEnum,
    titles: tuple[Bilingual, Bilingual],
    bodies: tuple[Bilingual, Bilingual],
    known: dict[str, object] | None = None,
    **values: object,
) -> PushBatch:
    batches: list[PushBatch] = []
    names = {name for _, name in payers if name is not None}

    for audience, title in (
        (
            [code for code, name in payers if name is not None],
            _with(titles[0], name=next(iter(names), ""), **values),
        ),
        ([code for code, name in payers if name is None], _with(titles[1], **values)),
    ):
        if audience:
            batches.append(
                await notify(
                    db,
                    audience,
                    kind=kind,
                    title=title,
                    body=bodies[0],
                    web_body=bodies[1],
                    pupil_tax_code=pupil,
                    known=known,
                ),
            )

    return joined(batches)


def _known(items: Sequence[Item]) -> dict[str, object]:
    return {"items": [list(item) for item in sorted(items)]}


def _known_items(row: Notification) -> set[Item]:
    stored = (row.known or {}).get("items", [])

    return {(str(kind), int(item_id)) for kind, item_id in stored}


# Of the annual fees alone: «Iscrizioni» shows them, the family's «Pagamenti» not.
def about_fees(row: Notification) -> bool:
    items = _known_items(row)

    return (
        row.kind in (_RECORDED, _REVOKED)
        and bool(items)
        and all(kind == _FEE for kind, _ in items)
    )


async def _recorded(
    db: AsyncSession,
    pupil: str,
    items: dict[Item, int],
    but: str | None,
) -> PushBatch:
    cents = sum(items.values())

    if not cents:
        return joined([])

    return await _tell(
        db,
        pupil,
        await _payers(db, pupil, but),
        kind=_RECORDED,
        titles=_RECORDED_TITLES,
        bodies=_TO_DETAILS,
        known=_known(list(items)),
        amount=cents,
    )


# What was revoked: its items, the money they had brought, whether it was paid in
# the app (so refunded) and whether it is owed again.
@dataclass(frozen=True)
class Revoked:
    items: tuple[Item, ...]
    cents: int
    in_app: bool
    owed_again: bool = True


def revoked_payment(
    payment: StudentPayment,
    balances: Sequence[PaymentBalance],
    *,
    owed_again: bool = True,
) -> Revoked:
    revoked = _revoked(
        (_PAYMENT, payment.id),
        payment.amount_cents,
        payment.online_payment_id,
        balances,
    )

    return replace(revoked, owed_again=owed_again)


# January's two fees, always whole and revoked together.
def revoked_fees(fees: Sequence[MembershipFee]) -> Revoked:
    return Revoked(
        items=tuple((_FEE, fee.id) for fee in fees),
        cents=sum(fee.cash_cents for fee in fees),
        in_app=any(fee.online_payment_id is not None for fee in fees),
    )


def revoked_balance(
    balance: PaymentBalance,
    balances: Sequence[PaymentBalance],
) -> Revoked:
    return _revoked(
        (_BALANCE, balance.id),
        balance.cash_cents,
        balance.online_payment_id,
        balances,
    )


# The item and the balances paid after it, which go with it.
def _revoked(
    item: Item,
    cents: int,
    online_payment_id: int | None,
    balances: Sequence[PaymentBalance],
) -> Revoked:
    paid = [balance for balance in balances if balance.paid_on is not None]

    return Revoked(
        items=(item, *((_BALANCE, balance.id) for balance in paid)),
        cents=cents + sum(balance.cash_cents for balance in paid),
        in_app=online_payment_id is not None
        or any(balance.online_payment_id is not None for balance in paid),
    )


# Undone news goes: a payment told and not read yet, now wholly revoked, leaves
# with no word of the revocation. The others hear of it.
async def _revoked_told(
    db: AsyncSession,
    pupil: str,
    revoked: Revoked,
    but: str | None,
) -> PushBatch:
    gone_items = set(revoked.items)
    rows = list(
        await db.scalars(
            select(Notification).where(
                Notification.kind == _RECORDED,
                Notification.pupil_tax_code == pupil,
                Notification.withdrawn_at.is_(None),
                Notification.read_at.is_(None),
            ),
        )
    )
    undone: set[str] = set()
    gone: list[Notification] = []

    for row in rows:
        told = _known_items(row)

        if not told & gone_items:
            continue

        left = told - gone_items

        if left:
            row.known = _known(list(left))
            continue

        row.withdrawn_at = func.now()
        gone.append(row)
        undone.add(row.account_tax_code)

    await db.flush()
    hidden = await dismissals(db, gone)

    if not revoked.cents:
        return hidden

    payers = [
        (code, name)
        for code, name in await _payers(db, pupil, but)
        if code not in undone
    ]
    bodies = _TO_DETAILS

    if revoked.owed_again or revoked.in_app:
        reason = _REFUNDED if revoked.in_app else _SETTLE_AGAIN

        if not revoked.owed_again:
            reason = _REFUNDED_ONLY

        bodies = (_joined(reason, _TO_DETAILS[0]), _joined(reason, _TO_DETAILS[1]))

    told = await _tell(
        db,
        pupil,
        payers,
        kind=_REVOKED,
        titles=_REVOKED_TITLES,
        bodies=bodies,
        known=_known(list(revoked.items)),
        amount=revoked.cents,
    )

    return joined([hidden, told])


def _hours_phrase(hours: int, english: bool) -> str:
    if english:
        return f"{hours}-hour package"

    return f"pacchetto da {hours} {'ora' if hours == 1 else 'ore'}"


def _tariff_phrase(tariff: StudentTariff, english: bool) -> str:
    amount = euro(tariff.amount_cents, english)

    if tariff.kind == TariffKindEnum.MONTHLY:
        return f"monthly fee of {amount}" if english else f"quota mensile di {amount}"

    if tariff.kind == TariffKindEnum.HOURLY:
        return f"{amount} an hour" if english else f"{amount} all'ora"

    package = _hours_phrase(tariff.package_hours or 0, english)

    return f"{package} at {amount}" if english else f"{package} a {amount}"


def _from_day(day: date, today: date, english: bool) -> str:
    if english:
        return f"From {day.day:02d}/{day.month:02d}/{day.year}"

    year = "" if day.year == today.year else f" {day.year}"

    return f"Dal {day.day} {month_name(day.month)}{year}"


async def _tariff_told(
    db: AsyncSession,
    pupil: str,
    tariff: StudentTariff,
    now: datetime,
    but: str | None,
) -> PushBatch:
    status = (await student_payment_status(db, pupil, now)).status
    today = now.date()
    waits = (
        status is not None
        and status.queued == "CHANGE"
        and status.queued_tariff is not None
        and status.queued_tariff.id == tariff.id
        and status.queued_starts_on is None
    )

    if waits and status is not None:
        when = (
            _AT_PACKAGE_END
            if status.tariff.kind == TariffKindEnum.PACKAGE
            else _AT_AHEAD_END
        )
    else:
        when = Bilingual(
            _from_day(tariff.starts_on, today, False),
            _from_day(tariff.starts_on, today, True),
        )

    # «Dal 1 gennaio: quota mensile di € 200,00.»
    line = Bilingual(
        f"{when.to('it')}: {_tariff_phrase(tariff, False)}.",
        f"{when.to('en')}: {_tariff_phrase(tariff, True)}.",
    )
    bodies = (_joined(line, _TO_DETAILS[0]), _joined(line, _TO_DETAILS[1]))

    return await _tell(
        db,
        pupil,
        await _payers(db, pupil, but),
        kind=_TARIFF,
        titles=_TARIFF_TITLES,
        bodies=bodies,
    )


# Apart in a savepoint: a failure here never undoes the write it tells of. The
# pushes go with the caller's queued ones, once committed.
async def _queued(
    db: AsyncSession,
    what: str,
    tell: Callable[[], Awaitable[PushBatch]],
) -> None:
    try:
        async with db.begin_nested():
            batch = await tell()

    except Exception:
        logger.exception("%s written, the family not told", what)

        return

    push.queue(db, batch)


# After an administrator's write: what it paid, against what was paid before.
async def payment_recorded(
    db: AsyncSession,
    pupil: str,
    before: dict[Item, int],
    *,
    by: str | None,
) -> None:
    async def tell() -> PushBatch:
        after = await paid_items(db, pupil)
        new = {item: cents for item, cents in after.items() if item not in before}

        return await _recorded(db, pupil, new, by)

    await _queued(db, f"Payment of {pupil}", tell)


# Paid in the app: everyone but the payer, who saw it happen.
async def paid_in_app(
    db: AsyncSession,
    pupil: str,
    online_payment_id: int,
    *,
    payer: str | None,
) -> None:
    async def tell() -> PushBatch:
        items = await paid_items(db, pupil, online_payment_id)

        return await _recorded(db, pupil, items, payer)

    await _queued(db, f"Online payment {online_payment_id}", tell)


async def payment_revoked(
    db: AsyncSession,
    pupil: str,
    revoked: Revoked,
    *,
    by: str | None,
) -> None:
    await _queued(
        db,
        f"Revocation for {pupil}",
        lambda: _revoked_told(db, pupil, revoked, by),
    )


# Another tariff, or another hourly rate; the first one given is no news.
async def tariff_changed(
    db: AsyncSession,
    pupil: str,
    tariff: StudentTariff,
    now: datetime,
    *,
    first: bool,
    by: str | None,
) -> None:
    if first:
        return

    await _queued(
        db,
        f"Tariff of {pupil}",
        lambda: _tariff_told(db, pupil, tariff, now, by),
    )
