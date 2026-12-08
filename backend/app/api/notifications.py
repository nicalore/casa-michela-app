from collections.abc import Sequence
from datetime import date
from typing import Annotated, Final

from fastapi import (
    APIRouter,
    BackgroundTasks,
    HTTPException,
    Query,
    Response,
    status,
)
from sqlalchemy import func, or_, select

from app.api.current_account import CurrentAccount, CurrentSessionId
from app.api.dependencies import DbSession
from app.api.rbac import CurrentIdentity
from app.core.i18n import tr
from app.core.time_band import TimeBandEnum
from app.models.notice import Notice, NoticeRoleEnum
from app.models.notification import Notification, NotificationKindEnum
from app.schemas.notification import (
    AppRole,
    NotificationKindChoice,
    NotificationResponse,
)
from app.services import push
from app.services.administrator_note_notifications import administrator_notes_seen
from app.services.availability_notifications import availabilities_seen
from app.services.booking_notifications import bookings_seen
from app.services.in_app_payment_notices import in_app_payments_seen
from app.services.new_devices import about_session
from app.services.notice_recipients import notices_excluding, reached_roles
from app.services.notification_kinds import choices_of, choose
from app.services.notifications import dismissals, withdraw
from app.services.payment_notices import about_fees
from app.services.push import joined
from app.services.receipt_notifications import receipt_gone
from app.services.teacher_note_notifications import teacher_notes_seen
from app.services.volunteering_notifications import compensation_seen

_NOTIFICATION_NOT_FOUND_ERROR: Final[tuple[str, str]] = (
    "Notifica non trovata.",
    "Notification not found.",
)

# Withdrawn on read: these open what they tell of, or a new device needs nothing.
_GONE_ONCE_READ: Final[frozenset[NotificationKindEnum]] = frozenset(
    {
        NotificationKindEnum.NEW_DEVICE,
        NotificationKindEnum.RATING_REMINDER,
        NotificationKindEnum.TEACHER_NOTE_ADDED,
        NotificationKindEnum.ADMINISTRATOR_NOTE_ADDED,
        NotificationKindEnum.VOLUNTEERING_CHANGED,
        NotificationKindEnum.PAYMENT_RECEIPT_AVAILABLE,
        NotificationKindEnum.IN_APP_PAYMENT,
    },
)

router = APIRouter(prefix="/notifications", tags=["notifications"])


async def _notice_recipients(
    db: DbSession,
    rows: Sequence[Notification],
) -> dict[int, list[NoticeRoleEnum]]:
    ids = {row.notice_id for row in rows if row.notice_id is not None}

    if not ids:
        return {}

    pairs = await db.execute(
        select(Notice.id, Notice.recipients).where(Notice.id.in_(ids))
    )

    return dict(pairs.tuples().all())


@router.get("")
async def my_notifications(
    current_account: CurrentAccount,
    identity: CurrentIdentity,
    current_session_id: CurrentSessionId,
    db: DbSession,
) -> list[NotificationResponse]:
    notifications = await db.scalars(
        select(Notification)
        .where(
            Notification.account_tax_code == current_account.tax_code,
            Notification.withdrawn_at.is_(None),
            or_(
                Notification.expires_at.is_(None),
                Notification.expires_at > func.now(),
            ),
        )
        .order_by(Notification.created_at.desc(), Notification.id.desc())
    )
    rows = [
        row for row in notifications if not about_session(row, current_session_id)
    ]
    recipients = await _notice_recipients(db, rows)
    excluding = await notices_excluding(db, identity.tax_code, recipients)

    return [
        NotificationResponse.model_validate(row).model_copy(
            update={
                "notice_roles": reached_roles(
                    identity.roles,
                    recipients.get(row.notice_id or 0, ()),
                    excluded=row.notice_id in excluding,
                ),
                "about_fees": about_fees(row),
            },
        )
        for row in rows
    ]


async def _own_notification(
    db: DbSession,
    current_account: CurrentAccount,
    notification_id: int,
) -> Notification:
    notification = await db.scalar(
        select(Notification).where(
            Notification.id == notification_id,
            Notification.account_tax_code == current_account.tax_code,
        )
    )

    if notification is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=tr(*_NOTIFICATION_NOT_FOUND_ERROR),
        )

    return notification


# Read means seen: it leaves the tray of every device it reached.
# Marked by hand rather than opened, every kind stays on the card.
@router.put("/{notification_id}/read", status_code=status.HTTP_204_NO_CONTENT)
async def mark_read(
    notification_id: int,
    current_account: CurrentAccount,
    db: DbSession,
    background: BackgroundTasks,
    opened: Annotated[bool, Query()] = True,
) -> Response:
    notification = await _own_notification(db, current_account, notification_id)
    unread = notification.read_at is None
    gone = (
        opened
        and notification.kind in _GONE_ONCE_READ
        and notification.withdrawn_at is None
    )

    if unread or gone:
        batch = await dismissals(db, [notification] if unread else [])

        if unread:
            notification.read_at = func.now()

        if gone:
            notification.withdrawn_at = func.now()

        await db.commit()
        background.add_task(push.deliver, batch)

    return Response(status_code=status.HTTP_204_NO_CONTENT)


# Among the new ones again on the card; the trays it left stay as they are.
@router.put("/{notification_id}/unread", status_code=status.HTTP_204_NO_CONTENT)
async def mark_unread(
    notification_id: int,
    current_account: CurrentAccount,
    db: DbSession,
) -> Response:
    notification = await _own_notification(db, current_account, notification_id)

    if notification.read_at is not None:
        notification.read_at = None
        await db.commit()

    return Response(status_code=status.HTTP_204_NO_CONTENT)


# Off the card of every device, and off every tray while unread.
@router.delete("/{notification_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_notification(
    notification_id: int,
    current_account: CurrentAccount,
    db: DbSession,
    background: BackgroundTasks,
) -> Response:
    notification = await _own_notification(db, current_account, notification_id)

    if notification.withdrawn_at is None:
        batch = await dismissals(
            db,
            [notification] if notification.read_at is None else [],
        )
        notification.withdrawn_at = func.now()
        await db.commit()
        background.add_task(push.deliver, batch)

    return Response(status_code=status.HTTP_204_NO_CONTENT)


# The kinds of the account's roles; the choice holds on every device.
# The roles the asking app does not open: their own kinds are left out.
HiddenRoles = Annotated[list[AppRole] | None, Query()]


@router.get("/kinds")
async def my_notification_kinds(
    current_account: CurrentAccount,
    db: DbSession,
    hidden_roles: HiddenRoles = None,
) -> list[NotificationKindChoice]:
    return [
        NotificationKindChoice(kind=kind, enabled=enabled)
        for kind, enabled in await choices_of(db, current_account, hidden_roles)
    ]


@router.put("/kinds")
async def choose_notification_kinds(
    choices: list[NotificationKindChoice],
    current_account: CurrentAccount,
    db: DbSession,
    hidden_roles: HiddenRoles = None,
) -> list[NotificationKindChoice]:
    await choose(
        db,
        current_account,
        {choice.kind: choice.enabled for choice in choices},
    )
    await db.commit()

    return await my_notification_kinds(current_account, db, hidden_roles)


# The calendar of that band on screen: what announced it has done its work.
@router.put(
    "/calendar/{calendar_date}/{band}/seen",
    status_code=status.HTTP_204_NO_CONTENT,
)
async def calendar_seen(
    calendar_date: date,
    band: TimeBandEnum,
    current_account: CurrentAccount,
    db: DbSession,
    background: BackgroundTasks,
) -> Response:
    batch = await withdraw(
        db,
        kinds=[
            NotificationKindEnum.CALENDAR_PUBLISHED,
            NotificationKindEnum.CONVOCATION,
        ],
        calendar=(calendar_date, band),
        owners=[current_account.tax_code],
    )
    await db.commit()
    background.add_task(push.deliver, batch)

    return Response(status_code=status.HTTP_204_NO_CONTENT)


# That pupil's bookings of those days on screen: what announced them has done its work.
@router.put("/bookings/{pupil_tax_code}/seen", status_code=status.HTTP_204_NO_CONTENT)
async def pupil_bookings_seen(
    pupil_tax_code: str,
    date_from: Annotated[date, Query()],
    date_to: Annotated[date, Query()],
    current_account: CurrentAccount,
    db: DbSession,
    background: BackgroundTasks,
) -> Response:
    batch = await bookings_seen(
        db,
        current_account.tax_code,
        pupil_tax_code,
        date_from,
        date_to,
    )
    await db.commit()
    background.add_task(push.deliver, batch)

    return Response(status_code=status.HTTP_204_NO_CONTENT)


# One's own availabilities of those days on screen: what announced them is seen.
@router.put("/availabilities/seen", status_code=status.HTTP_204_NO_CONTENT)
async def own_availabilities_seen(
    date_from: Annotated[date, Query()],
    date_to: Annotated[date, Query()],
    current_account: CurrentAccount,
    db: DbSession,
    background: BackgroundTasks,
) -> Response:
    batch = await availabilities_seen(db, current_account.tax_code, date_from, date_to)
    await db.commit()
    background.add_task(push.deliver, batch)

    return Response(status_code=status.HTTP_204_NO_CONTENT)


# One's own notes on screen: what announced the administrators' new ones is done.
@router.put(
    "/administrator-notes/seen",
    status_code=status.HTTP_204_NO_CONTENT,
)
async def own_administrator_notes_seen(
    current_account: CurrentAccount,
    db: DbSession,
    background: BackgroundTasks,
) -> Response:
    batch = await administrator_notes_seen(db, current_account.tax_code)
    await db.commit()
    background.add_task(push.deliver, batch)

    return Response(status_code=status.HTTP_204_NO_CONTENT)


# A pupil's notes on screen: what announced teachers' new ones has done its work.
@router.put(
    "/teacher-notes/{pupil_tax_code}/seen",
    status_code=status.HTTP_204_NO_CONTENT,
)
async def pupil_teacher_notes_seen(
    pupil_tax_code: str,
    current_account: CurrentAccount,
    db: DbSession,
    background: BackgroundTasks,
) -> Response:
    batch = await teacher_notes_seen(
        db,
        current_account.tax_code,
        pupil_tax_code.upper(),
    )
    await db.commit()
    background.add_task(push.deliver, batch)

    return Response(status_code=status.HTTP_204_NO_CONTENT)


# A member's payments on screen: what announced theirs made in the app is seen.
@router.put(
    "/in-app-payments/{member_tax_code}/seen",
    status_code=status.HTTP_204_NO_CONTENT,
)
async def member_in_app_payments_seen(
    member_tax_code: str,
    current_account: CurrentAccount,
    db: DbSession,
    background: BackgroundTasks,
) -> Response:
    batch = await in_app_payments_seen(
        db,
        current_account.tax_code,
        member_tax_code.upper(),
    )
    await db.commit()
    background.add_task(push.deliver, batch)

    return Response(status_code=status.HTTP_204_NO_CONTENT)


# One's own pay on screen: what told of a changed unpaid hour is done, and with
# [month] the news of that month's receipt too.
@router.put(
    "/compensation/seen",
    status_code=status.HTTP_204_NO_CONTENT,
)
async def own_compensation_seen(
    current_account: CurrentAccount,
    db: DbSession,
    background: BackgroundTasks,
    month: Annotated[date | None, Query()] = None,
) -> Response:
    told = [await compensation_seen(db, current_account.tax_code)]

    if month is not None:
        first = month.replace(day=1)
        told.append(await receipt_gone(db, current_account.tax_code, first))

    await db.commit()
    background.add_task(push.deliver, joined(told))

    return Response(status_code=status.HTTP_204_NO_CONTENT)
