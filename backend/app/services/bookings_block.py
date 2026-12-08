from collections.abc import Sequence
from datetime import datetime
from typing import Final, Literal

from fastapi import HTTPException, status
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.account import Account
from app.models.bookings_block import BookingsBlock
from app.models.notification import Notification, NotificationKindEnum
from app.models.payment_balance import PaymentBalance
from app.models.person import Person
from app.repositories.identity_repository import IdentityRepository
from app.services.bilingual import Bilingual
from app.services.booking_notifications import family_readers
from app.services.collaboration import count_bookings_ahead, drop_hours_ahead
from app.services.notifications import dismissals, notify, reachable_administrators
from app.services.payment_balances import member_balances, owed_cents
from app.services.push import PushBatch, joined
from app.services.role_service import RoleService
from app.services.student_payments import PaymentStatus, student_payment_status

Booker = Literal["PARENTS", "AUTONOMOUS", "ALONE"]

_IN_ORDER_ERROR: Final[Bilingual] = Bilingual(
    "I pagamenti sono già in regola.",
    "The payments are already up to date.",
)

_BLOCKED: Final[NotificationKindEnum] = NotificationKindEnum.BOOKINGS_BLOCKED
_UNBLOCKED: Final[NotificationKindEnum] = NotificationKindEnum.BOOKINGS_UNBLOCKED
_REOPENED: Final[NotificationKindEnum] = NotificationKindEnum.BOOKINGS_REOPENED

_BLOCKED_TITLE: Final[Bilingual] = Bilingual(
    "Le prenotazioni di {name} sono state bloccate",
    "{name}'s bookings have been blocked",
)
_OWN_BLOCKED_TITLE: Final[Bilingual] = Bilingual(
    "Le tue prenotazioni sono state bloccate",
    "Your bookings have been blocked",
)
_UNBLOCKED_TITLE: Final[Bilingual] = Bilingual(
    "Le prenotazioni di {name} sono state sbloccate",
    "{name}'s bookings have been unblocked",
)
_OWN_UNBLOCKED_TITLE: Final[Bilingual] = Bilingual(
    "Le tue prenotazioni sono state sbloccate",
    "Your bookings have been unblocked",
)

# A pupil nobody answers for: his wording, without «tue».
_ALONE_BLOCKED_TITLE: Final[Bilingual] = Bilingual(
    "Le prenotazioni sono state bloccate",
    "Bookings have been blocked",
)
_ALONE_UNBLOCKED_TITLE: Final[Bilingual] = Bilingual(
    "Le prenotazioni sono state sbloccate",
    "Bookings have been unblocked",
)

# The phone's «Tocca» and the computer's «Clicca».
_BLOCKED_BODY: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "I pagamenti non sono in regola. Tocca per visualizzare",
        "The payments are not up to date. Tap to view",
    ),
    Bilingual(
        "I pagamenti non sono in regola. Clicca per visualizzare",
        "The payments are not up to date. Click to view",
    ),
)
_TO_BOOKINGS: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "Tocca per visualizzare le prenotazioni",
        "Tap to view your bookings",
    ),
    Bilingual(
        "Clicca per visualizzare le prenotazioni",
        "Click to view your bookings",
    ),
)
_TO_BOOK: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual("Tocca per prenotare", "Tap to book"),
    Bilingual("Clicca per prenotare", "Click to book"),
)

_REOPENED_BODY: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "I pagamenti sono di nuovo in regola. Tocca per visualizzarli",
        "The payments are up to date again. Tap to view them",
    ),
    Bilingual(
        "I pagamenti sono di nuovo in regola. Clicca per visualizzarli",
        "The payments are up to date again. Click to view them",
    ),
)


def _named(text: Bilingual, name: str) -> Bilingual:
    return Bilingual(text.to("it").format(name=name), text.to("en").format(name=name))


async def blocked_at(db: AsyncSession, tax_code: str) -> datetime | None:
    return await db.scalar(
        select(BookingsBlock.blocked_at).where(
            BookingsBlock.student_tax_code == tax_code,
        ),
    )


async def blocked_among(db: AsyncSession, tax_codes: Sequence[str]) -> set[str]:
    if not tax_codes:
        return set()

    return set(
        await db.scalars(
            select(BookingsBlock.student_tax_code).where(
                BookingsBlock.student_tax_code.in_(list(tax_codes)),
            ),
        ),
    )


async def _pupil(db: AsyncSession, tax_code: str) -> Person:
    person = await IdentityRepository(db).get_person_identity(tax_code)

    if person is None:
        raise LookupError(tax_code)

    return person


# Whoever books for the pupil: the parents, the pupil with them, or the pupil alone.
async def booker_of(db: AsyncSession, tax_code: str) -> Booker:
    if not RoleService.is_answered_for(await _pupil(db, tax_code)):
        return "ALONE"

    autonomous = await db.scalar(
        select(Account.autonomous_bookings).where(Account.tax_code == tax_code),
    )

    return "AUTONOMOUS" if autonomous else "PARENTS"


async def lessons_to_cancel(db: AsyncSession, tax_code: str) -> int:
    return await count_bookings_ahead(db, tax_code)


# «In regola» for the bookings: the lessons alone, a rate still to agree is not.
# The annual fees never block: paid on enrolling and on renewing, they lapse with
# the membership itself.
def lessons_in_order(
    status: PaymentStatus | None,
    balances: Sequence[PaymentBalance],
    *,
    to_agree: bool,
) -> bool:
    lessons = [balance for balance in balances if balance.fee_id is None]

    return (
        not to_agree
        and (status is None or status.state == "OK")
        and owed_cents([], lessons) == 0
    )


async def in_order(db: AsyncSession, tax_code: str, now: datetime) -> bool:
    found = await student_payment_status(db, tax_code, now)

    return lessons_in_order(
        found.status,
        await member_balances(db, tax_code),
        to_agree=found.agree_from is not None,
    )


async def _withdraw(
    db: AsyncSession,
    tax_code: str,
    kinds: Sequence[NotificationKindEnum],
) -> PushBatch:
    rows = list(
        await db.scalars(
            update(Notification)
            .where(
                Notification.kind.in_(list(kinds)),
                Notification.pupil_tax_code == tax_code,
                Notification.withdrawn_at.is_(None),
            )
            .values(withdrawn_at=func.now())
            .returning(Notification),
        )
    )

    return await dismissals(db, [row for row in rows if row.read_at is None])


# The parents read the child's first name, the pupil «Le tue».
async def _tell_family(
    db: AsyncSession,
    pupil: Person,
    *,
    kind: NotificationKindEnum,
    titles: tuple[Bilingual, Bilingual],
    bodies: tuple[tuple[Bilingual, Bilingual], tuple[Bilingual, Bilingual]],
    author: str | None,
    but: str | None = None,
) -> PushBatch:
    readers = [
        account.tax_code
        for account in await family_readers(db, pupil.tax_code, but=but)
    ]
    parents = [tax_code for tax_code in readers if tax_code != pupil.tax_code]
    batches: list[PushBatch] = []

    for audience, title, (body, web_body) in (
        (parents, _named(titles[0], pupil.first_name), bodies[0]),
        ([code for code in readers if code == pupil.tax_code], titles[1], bodies[1]),
    ):
        if audience:
            batches.append(
                await notify(
                    db,
                    audience,
                    kind=kind,
                    title=title,
                    body=body,
                    web_body=web_body,
                    pupil_tax_code=pupil.tax_code,
                    author_tax_code=author,
                ),
            )

    return joined(batches)


# The lessons not begun yet go; the families hear of the block, not of each lesson.
# The caller commits, then delivers the pushes.
async def block(
    db: AsyncSession,
    tax_code: str,
    *,
    by: str,
    now: datetime,
) -> PushBatch:
    if await blocked_at(db, tax_code) is not None:
        return joined([])

    if await in_order(db, tax_code, now):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=_IN_ORDER_ERROR.for_request(),
        )

    await drop_hours_ahead(db, tax_code, teaching=False)
    db.add(
        BookingsBlock(student_tax_code=tax_code, blocked_at=now, blocked_by_tax_code=by)
    )
    await db.flush()

    pupil = await _pupil(db, tax_code)
    alone = not RoleService.is_answered_for(pupil)
    gone = await _withdraw(db, tax_code, [_UNBLOCKED, _REOPENED])
    told = await _tell_family(
        db,
        pupil,
        kind=_BLOCKED,
        titles=(
            _BLOCKED_TITLE,
            _ALONE_BLOCKED_TITLE if alone else _OWN_BLOCKED_TITLE,
        ),
        bodies=(_BLOCKED_BODY, _BLOCKED_BODY),
        author=by,
    )

    return joined([gone, told])


async def _unblocked(
    db: AsyncSession,
    tax_code: str,
    *,
    author: str | None,
    but: str | None,
) -> PushBatch:
    found = await db.get(BookingsBlock, tax_code)

    if found is not None:
        await db.delete(found)
        await db.flush()

    pupil = await _pupil(db, tax_code)
    booker = await booker_of(db, tax_code)
    autonomous = booker != "PARENTS"
    gone = await _withdraw(db, tax_code, [_BLOCKED])
    told = await _tell_family(
        db,
        pupil,
        kind=_UNBLOCKED,
        titles=(
            _UNBLOCKED_TITLE,
            _ALONE_UNBLOCKED_TITLE if booker == "ALONE" else _OWN_UNBLOCKED_TITLE,
        ),
        bodies=(_TO_BOOK, _TO_BOOK if autonomous else _TO_BOOKINGS),
        author=author,
        but=but,
    )

    return joined([gone, told])


# By hand, whatever the payments; the families hear of it. The caller commits.
async def unblock(db: AsyncSession, tax_code: str, *, by: str) -> PushBatch:
    if await blocked_at(db, tax_code) is None:
        return joined([])

    return await _unblocked(db, tax_code, author=by, but=None)


# After an edit that may put the pupil back in order (a fee dropped, a membership
# rewritten, the initial set-up): as after a payment, an empty batch when nothing
# changed. The caller commits, then delivers.
async def reopen_after_edit(
    db: AsyncSession,
    tax_code: str,
    now: datetime,
    *,
    by: str,
) -> PushBatch:
    told = await reopen_if_in_order(db, tax_code, now, by=by)

    return told if told is not None else joined([])


# After a payment: back in order, the bookings unblock. by: the administrator who
# recorded it, payer: the family's who paid in the app; neither hears of it.
# None when nothing was unblocked. The caller commits, then delivers.
async def reopen_if_in_order(
    db: AsyncSession,
    tax_code: str,
    now: datetime,
    *,
    by: str | None = None,
    payer: str | None = None,
) -> PushBatch | None:
    if await blocked_at(db, tax_code) is None:
        return None

    await db.flush()

    if not await in_order(db, tax_code, now):
        return None

    families = await _unblocked(db, tax_code, author=by, but=payer)
    pupil = await _pupil(db, tax_code)
    name = f"{pupil.first_name} {pupil.last_name}"
    admins = await notify(
        db,
        [code for code in await reachable_administrators(db) if code != by],
        kind=_REOPENED,
        title=_named(_UNBLOCKED_TITLE, name),
        body=_REOPENED_BODY[0],
        web_body=_REOPENED_BODY[1],
        pupil_tax_code=tax_code,
        author_tax_code=by,
    )

    return joined([families, admins])
