"""Administrators told of a payment made in the app: who paid, what for, how much."""

import logging
from collections.abc import Sequence
from typing import Final

from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.labels import ENGLISH_MONTH_NAMES, MONTH_NAMES
from app.models.membership_fee import MembershipFee, MembershipFeeKindEnum
from app.models.notification import Notification, NotificationKindEnum
from app.models.online_payment import OnlinePayment
from app.models.payment_balance import PaymentBalance
from app.models.person import Person
from app.models.student_payment import (
    HoursKindEnum,
    StudentPayment,
    StudentPaymentKindEnum,
)
from app.schemas.student_payments import CheckoutData
from app.services import push
from app.services.bilingual import Bilingual
from app.services.notifications import dismissals, notify, reachable_administrators
from app.services.payment_balances import balance_origin, balance_title
from app.services.payment_notices import euro
from app.services.push import PushBatch, joined

logger = logging.getLogger("in-app-payment-notices")

_KIND: Final[NotificationKindEnum] = NotificationKindEnum.IN_APP_PAYMENT

# One's own payment says for whom no more.
_TITLE: Final[Bilingual] = Bilingual(
    "{payer} ha {done} per {member} tramite l'app",
    "{payer} {done} for {member} in the app",
)
_OWN_TITLE: Final[Bilingual] = Bilingual(
    "{payer} ha {done} tramite l'app",
    "{payer} {done} in the app",
)

# The phone's «Tocca» and the computer's «Clicca».
_BODIES: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "{amount}. Tocca per vedere i dettagli del pagamento",
        "{amount}. Tap to see the payment details",
    ),
    Bilingual(
        "{amount}. Clicca per vedere i dettagli del pagamento",
        "{amount}. Click to see the payment details",
    ),
)

# What was done, in the sentence's order: each verb with what it was done to.
_RENEWED: Final[Bilingual] = Bilingual("rinnovato {what}", "renewed {what}")
_PAID: Final[Bilingual] = Bilingual("pagato {what}", "paid {what}")
_PAID_AHEAD: Final[Bilingual] = Bilingual(
    "pagato in anticipo {what}",
    "paid {what} in advance",
)
_SETTLED: Final[Bilingual] = Bilingual("saldato {what}", "settled {what}")

_PACKAGE: Final[Bilingual] = Bilingual("il pacchetto", "the hours package")

# January's renewal.
_RENEWED_FEES: Final[dict[MembershipFeeKindEnum, Bilingual]] = {
    MembershipFeeKindEnum.MEMBERSHIP: Bilingual("l'iscrizione", "the enrolment"),
    MembershipFeeKindEnum.INSURANCE: Bilingual("l'assicurazione", "the insurance"),
}

_HOURS: Final[dict[HoursKindEnum, Bilingual]] = {
    HoursKindEnum.HOURLY: Bilingual("le ore svolte", "the hours done"),
    HoursKindEnum.OVER_PACKAGE: Bilingual(
        "le ore oltre il pacchetto",
        "the hours over the package",
    ),
    HoursKindEnum.OVER_FEE: Bilingual(
        "le ore oltre la quota",
        "the hours over the fee",
    ),
    HoursKindEnum.WEEKEND_ONLINE: Bilingual(
        "le ore online nel weekend",
        "the online hours at the weekend",
    ),
}

_AND: Final[Bilingual] = Bilingual("e", "and")


def _listed(parts: Sequence[str], last: str) -> str:
    if len(parts) == 1:
        return parts[0]

    return f"{', '.join(parts[:-1])} {last} {parts[-1]}"


def _all(parts: Sequence[Bilingual]) -> Bilingual:
    return Bilingual(
        _listed([part.it for part in parts], _AND.it),
        _listed([part.en for part in parts], _AND.en),
    )


def _filled(text: Bilingual, **values: Bilingual) -> Bilingual:
    return Bilingual(
        text.it.format(**{key: value.it for key, value in values.items()}),
        text.en.format(**{key: value.en for key, value in values.items()}),
    )


def _month_fee(payment: StudentPayment) -> Bilingual:
    if payment.month is None:
        return Bilingual("la quota mensile", "the monthly fee")

    index = payment.month.month - 1

    return Bilingual(
        f"la quota di {MONTH_NAMES[index]}",
        f"the {ENGLISH_MONTH_NAMES[index]} fee",
    )


# «la quota di iscrizione», «le quote di iscrizione e assicurazione».
def _fees(fees: Sequence[MembershipFee]) -> Bilingual | None:
    kinds = [fee.kind for fee in fees]
    enrolments = kinds.count(MembershipFeeKindEnum.MEMBERSHIP)
    insurances = kinds.count(MembershipFeeKindEnum.INSURANCE)

    if enrolments and insurances:
        return Bilingual(
            "le quote di iscrizione e assicurazione",
            "the enrolment and insurance fees",
        )

    if enrolments:
        return (
            Bilingual("la quota di iscrizione", "the enrolment fee")
            if enrolments == 1
            else Bilingual("le quote di iscrizione", "the enrolment fees")
        )

    if insurances:
        return (
            Bilingual("la quota di assicurazione", "the insurance fee")
            if insurances == 1
            else Bilingual("le quote di assicurazione", "the insurance fees")
        )

    return None


# As the advance's own title says them: «10 ore», «7h 30m».
def _ahead(minutes: int, *, weekend: bool) -> Bilingual:
    hours, rest = divmod(minutes, 60)

    if rest:
        said = f"{hours}h {rest}m" if hours else f"{rest}m"
        words = Bilingual(said, said)
    elif hours == 1:
        words = Bilingual("1 ora", "1 hour")
    else:
        words = Bilingual(f"{hours} ore", f"{hours} hours")

    if not weekend:
        return words

    return Bilingual(
        f"{words.it} online nel weekend",
        f"{words.en} online at the weekend",
    )


# «il saldo del pacchetto di 18 ore», from the balance's own title.
def _balance(title: Bilingual) -> Bilingual:
    return Bilingual(
        f"il {title.it[:1].lower()}{title.it[1:]}",
        f"the {title.en[:1].lower()}{title.en[1:]}",
    )


async def _done(
    db: AsyncSession,
    choice: CheckoutData,
    payments: Sequence[StudentPayment],
    fees: Sequence[MembershipFee],
    balances: Sequence[PaymentBalance],
) -> Bilingual | None:
    owed = set(choice.fee_ids)
    renewed: list[Bilingual] = []
    paid: list[Bilingual] = []
    ahead: list[Bilingual] = []
    settled: list[Bilingual] = []

    by_kind = {payment.kind: payment for payment in payments}

    if StudentPaymentKindEnum.PACKAGE in by_kind:
        renewed.append(_PACKAGE)

    # January's: «l'iscrizione e l'assicurazione», in that order.
    renewed.extend(
        _RENEWED_FEES[kind]
        for kind in _RENEWED_FEES
        if any(fee.kind == kind and fee.id not in owed for fee in fees)
    )

    month = by_kind.get(StudentPaymentKindEnum.MONTH)

    if month is not None:
        paid.append(_month_fee(month))

    owed_fees = _fees([fee for fee in fees if fee.id in owed])

    if owed_fees is not None:
        paid.append(owed_fees)

    for balance in balances:
        paid.append(_balance(balance_title(await balance_origin(db, balance))))

    for kind, weekend in (
        (StudentPaymentKindEnum.AHEAD, False),
        (StudentPaymentKindEnum.WEEKEND_AHEAD, True),
    ):
        payment = by_kind.get(kind)

        if payment is not None:
            ahead.append(_ahead(payment.ahead_minutes or 0, weekend=weekend))

    hours_kinds = {
        payment.hours_kind
        for payment in payments
        if payment.kind == StudentPaymentKindEnum.HOURS
    }
    settled.extend(words for kind, words in _HOURS.items() if kind in hours_kinds)

    actions = [
        _filled(verb, what=_all(objects))
        for verb, objects in (
            (_RENEWED, renewed),
            (_PAID, paid),
            (_PAID_AHEAD, ahead),
            (_SETTLED, settled),
        )
        if objects
    ]

    return _all(actions) if actions else None


def _name(person: Person) -> Bilingual:
    name = f"{person.first_name} {person.last_name}"

    return Bilingual(name, name)


async def _told(db: AsyncSession, row: OnlinePayment) -> PushBatch:
    row_id = row.id
    payments = list(
        await db.scalars(
            select(StudentPayment)
            .where(StudentPayment.online_payment_id == row_id)
            .order_by(StudentPayment.id)
        )
    )
    fees = list(
        await db.scalars(
            select(MembershipFee)
            .where(MembershipFee.online_payment_id == row_id)
            .order_by(MembershipFee.id)
        )
    )
    balances = list(
        await db.scalars(
            select(PaymentBalance)
            .where(PaymentBalance.online_payment_id == row_id)
            .order_by(PaymentBalance.id)
        )
    )
    member = await db.get(Person, row.member_tax_code)
    payer = (
        await db.get(Person, row.payer_tax_code)
        if row.payer_tax_code is not None
        else None
    )
    done = await _done(
        db,
        CheckoutData.model_validate(row.choice),
        payments,
        fees,
        balances,
    )

    if member is None or payer is None or done is None:
        return joined([])

    cents = (
        sum(payment.amount_cents for payment in payments)
        + sum(fee.cash_cents for fee in fees)
        + sum(balance.cash_cents for balance in balances)
    )
    own = payer.tax_code == member.tax_code
    title = _filled(
        _OWN_TITLE if own else _TITLE,
        payer=_name(payer),
        member=_name(member),
        done=done,
    )
    amount = Bilingual(euro(cents, False), euro(cents, True))

    return await notify(
        db,
        [
            tax_code
            for tax_code in await reachable_administrators(db)
            if tax_code != payer.tax_code
        ],
        kind=_KIND,
        title=title,
        body=_filled(_BODIES[0], amount=amount),
        web_body=_filled(_BODIES[1], amount=amount),
        pupil_tax_code=member.tax_code,
        author_tax_code=payer.tax_code,
    )


# Every administrator but the payer. Apart in a savepoint: a failure here never
# undoes the payment; the pushes go with the caller's queued ones, once committed.
async def paid_in_app(db: AsyncSession, row: OnlinePayment) -> None:
    row_id = row.id

    try:
        async with db.begin_nested():
            batch = await _told(db, row)

    except Exception:
        logger.exception("Online payment %s recorded, administrators not told", row_id)

        return

    push.queue(db, batch)


# The member's payments on the reader's screen: the news of theirs has done its work.
async def in_app_payments_seen(
    db: AsyncSession,
    tax_code: str,
    member_tax_code: str,
) -> PushBatch:
    rows = list(
        await db.scalars(
            update(Notification)
            .where(
                Notification.kind == _KIND,
                Notification.account_tax_code == tax_code,
                Notification.pupil_tax_code == member_tax_code,
                Notification.withdrawn_at.is_(None),
            )
            .values(withdrawn_at=func.now())
            .returning(Notification)
        )
    )

    return await dismissals(db, [row for row in rows if row.read_at is None])
