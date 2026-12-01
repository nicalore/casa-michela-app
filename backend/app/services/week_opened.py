from datetime import datetime, time, timedelta
from typing import Final

from sqlalchemy import exists, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.booking_window import week_unlocks_at
from app.models.account import Account
from app.models.bookings_block import BookingsBlock
from app.models.notification import Notification, NotificationKindEnum
from app.models.opening_day import OpeningDay
from app.services.daily_reminders import pupils_of
from app.services.notice_words import both, range_words
from app.services.notification_kinds import holds_kind
from app.services.notifications import Bilingual, notify, reachable_identities
from app.services.push import PushBatch, joined

# {week}: «dal 7 al 13 dicembre», Monday to Sunday.
_TITLES: Final[dict[NotificationKindEnum, Bilingual]] = {
    NotificationKindEnum.AVAILABILITY_OPENED: Bilingual(
        "Da adesso è possibile inserire le disponibilità per la settimana {week}",
        "You can now enter your availability for the week {week}",
    ),
    NotificationKindEnum.BOOKINGS_OPENED: Bilingual(
        "Da adesso è possibile prenotare le lezioni per la settimana {week}",
        "You can now book lessons for the week {week}",
    ),
}
_BODY: Final[Bilingual] = Bilingual("Tocca per inserirle", "Tap to add them")
_WEB_BODY: Final[Bilingual] = Bilingual("Clicca per inserirle", "Click to add them")

_BOOKINGS: Final[NotificationKindEnum] = NotificationKindEnum.BOOKINGS_OPENED

_WEEK: Final[timedelta] = timedelta(days=7)

# "Da adesso" holds near 20:00 only: a server down longer lets that Friday go.
_LATE: Final[timedelta] = timedelta(hours=1)


async def _has_open_day(db: AsyncSession, monday: datetime) -> bool:
    return bool(
        await db.scalar(
            select(
                exists().where(
                    OpeningDay.date >= monday.date(),
                    OpeningDay.date < (monday + _WEEK).date(),
                    OpeningDay.start_time.is_not(None),
                )
            )
        )
    )


async def _told(db: AsyncSession, kind: NotificationKindEnum, ends: datetime) -> bool:
    return bool(
        await db.scalar(
            select(
                exists().where(
                    Notification.kind == kind,
                    Notification.expires_at == ends,
                )
            )
        )
    )


# Friday at 20:00: next week opens; gone on its Monday, when it is this week.
async def announce_opened_week(db: AsyncSession, now: datetime) -> PushBatch:
    monday = now.date() - timedelta(days=now.weekday()) + _WEEK
    opens = week_unlocks_at(monday)
    ends = datetime.combine(monday, time(0), tzinfo=opens.tzinfo)

    if not opens <= now < opens + _LATE or not await _has_open_day(db, ends):
        return joined([])

    kinds = [kind for kind in _TITLES if not await _told(db, kind, ends)]

    if not kinds:
        return joined([])

    sunday = monday + timedelta(days=6)
    accounts = await reachable_identities(db)
    blocked = set(await db.scalars(select(BookingsBlock.student_tax_code)))

    # Bookings open for nobody whose pupils are all blocked.
    def told(account: Account, kind: NotificationKindEnum) -> bool:
        if not holds_kind(account, kind):
            return False

        pupils = set(pupils_of(account))

        return kind != _BOOKINGS or not pupils or not pupils <= blocked

    return joined(
        [
            await notify(
                db,
                [account.tax_code for account in accounts if told(account, kind)],
                kind=kind,
                title=both(
                    lambda language, kind=kind: _TITLES[kind]
                    .to(language)
                    .format(week=range_words(monday, sunday, language)),
                ),
                body=_BODY,
                web_body=_WEB_BODY,
                expires_at=ends,
            )
            for kind in kinds
        ]
    )
