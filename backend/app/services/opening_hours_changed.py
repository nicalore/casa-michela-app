from datetime import date, datetime, time, timedelta
from typing import Final
from zoneinfo import ZoneInfo

from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.notification import Notification, NotificationKindEnum
from app.models.opening_day import OpeningDay
from app.services.notice_words import both, capitalised, listed, span_words
from app.services.notification_kinds import holds_kind
from app.services.notifications import (
    Bilingual,
    dismissals,
    notify,
    reachable_identities,
)
from app.services.push import PushBatch, joined

_ROME: Final[ZoneInfo] = ZoneInfo("Europe/Rome")

_KIND: Final[NotificationKindEnum] = NotificationKindEnum.OPENING_HOURS_CHANGED

# The phone taps, the desktop clicks.
_DAY_TITLE: Final[Bilingual] = Bilingual(
    "C'è stata una modifica agli orari di apertura per il giorno {day}",
    "The opening hours for {day} have changed",
)
_SPAN_TITLE: Final[Bilingual] = Bilingual(
    "C'è stata una modifica agli orari di apertura per le giornate "
    "dal {first} al {last}",
    "The opening hours from {first} to {last} have changed",
)
_STANDARD_TITLE: Final[Bilingual] = Bilingual(
    "C'è stata una modifica agli orari di apertura a partire dal {day}",
    "The opening hours from {day} onwards have changed",
)

# Standard hours have no last day: told for the first week they apply.
_STANDARD_DAYS: Final[int] = 7

_BODY: Final[Bilingual] = Bilingual("Tocca per leggerla", "Tap to read it")
_WEB_BODY: Final[Bilingual] = Bilingual("Clicca per leggerla", "Click to read it")


_CLOSED: Final[Bilingual] = Bilingual("Chiuso", "Closed")


# The day's hours as the notice says them: «Dalle 14:30 alle 19:00»; with both
# modes «In presenza dalle 13:00 alle 18:30, online dalle 14:00 alle 19:00».
async def _hours(db: AsyncSession, day: date) -> Bilingual:
    rows = (
        await db.execute(
            select(OpeningDay.mode, OpeningDay.start_time, OpeningDay.end_time)
            .where(
                OpeningDay.date == day,
                OpeningDay.start_time.is_not(None),
                OpeningDay.end_time.is_not(None),
            )
            .order_by(OpeningDay.start_time),
        )
    ).all()

    if not rows:
        return _CLOSED

    presence = [(start, end) for mode, start, end in rows if mode == "presence"]
    online = [(start, end) for mode, start, end in rows if mode != "presence"]

    def said(language: str) -> str:
        def spans(of: list[tuple[time, time]]) -> str:
            return listed([span_words(a, b, language) for a, b in of], language)

        if not online:
            return capitalised(spans(presence))

        remote = f"online {spans(online)}"

        if not presence:
            return capitalised(remote)

        place = "in person" if language == "en" else "in presenza"

        return capitalised(f"{place} {spans(presence)}, {remote}")

    return both(said)


def _label(day: date) -> str:
    return day.strftime("%d/%m/%Y")


def _title(first: date, last: date) -> Bilingual:
    if first == last:
        return Bilingual(
            _DAY_TITLE.it.format(day=_label(first)),
            _DAY_TITLE.en.format(day=_label(first)),
        )

    return Bilingual(
        _SPAN_TITLE.it.format(first=_label(first), last=_label(last)),
        _SPAN_TITLE.en.format(first=_label(first), last=_label(last)),
    )


# What told of the same days before goes: the news is the latest change.
async def _replace(db: AsyncSession, first: date, ends: datetime) -> PushBatch:
    notifications = list(
        await db.scalars(
            update(Notification)
            .where(
                Notification.kind == _KIND,
                Notification.calendar_date == first,
                Notification.expires_at == ends,
                Notification.withdrawn_at.is_(None),
            )
            .values(withdrawn_at=func.now())
            .returning(Notification)
        )
    )

    return await dismissals(db, [row for row in notifications if row.read_at is None])


def _midnight_after(day: date) -> datetime:
    return datetime.combine(day + timedelta(days=1), time(0), tzinfo=_ROME)


# Everyone but who made the change.
async def _tell(
    db: AsyncSession,
    first: date,
    ends: datetime,
    *,
    author: str,
    title: Bilingual,
    body: Bilingual = _BODY,
    web_body: Bilingual = _WEB_BODY,
) -> PushBatch:
    replaced = await _replace(db, first, ends)
    recipients = [
        account.tax_code
        for account in await reachable_identities(db)
        if account.tax_code != author and holds_kind(account, _KIND)
    ]

    return joined(
        [
            replaced,
            await notify(
                db,
                recipients,
                kind=_KIND,
                title=title,
                body=body,
                web_body=web_body,
                calendar=first,
                expires_at=ends,
            ),
        ]
    )


# Gone once its last day is over.
async def announce_hours_change(
    db: AsyncSession,
    first: date,
    last: date,
    *,
    author: str,
    today: date,
) -> PushBatch:
    if last < today:
        return joined([])

    body, web_body = _BODY, _WEB_BODY

    # One day: its new hours before the tap.
    if first == last:
        hours = await _hours(db, first)
        body = Bilingual(f"{hours.it}. {_BODY.it}", f"{hours.en}. {_BODY.en}")
        web_body = Bilingual(
            f"{hours.it}. {_WEB_BODY.it}",
            f"{hours.en}. {_WEB_BODY.en}",
        )

    return await _tell(
        db,
        first,
        _midnight_after(last),
        author=author,
        title=_title(first, last),
        body=body,
        web_body=web_body,
    )


async def announce_standard_change(
    db: AsyncSession,
    first: date,
    *,
    author: str,
    today: date,
) -> PushBatch:
    if first < today:
        return joined([])

    label = _label(first)
    last = first + timedelta(days=_STANDARD_DAYS - 1)

    return await _tell(
        db,
        first,
        _midnight_after(last),
        author=author,
        title=Bilingual(
            _STANDARD_TITLE.it.format(day=label),
            _STANDARD_TITLE.en.format(day=label),
        ),
    )
