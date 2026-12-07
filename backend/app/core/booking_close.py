from collections.abc import Iterable
from datetime import date, datetime, time, timedelta
from typing import Final
from zoneinfo import ZoneInfo

from app.core.fake_today import moved
from app.core.i18n import tr
from app.core.labels import time_band_label
from app.core.time_band import TimeBandEnum, band_bounds

_ROME_TIMEZONE: Final[ZoneInfo] = ZoneInfo("Europe/Rome")

# Enforced here; _closingTimes in frontend/lib/core/utils/time_bucket.dart mirrors it.
_CLOSING_TIMES: Final[dict[TimeBandEnum, tuple[int, time]]] = {
    TimeBandEnum.MORNING: (1, time(20)),
    TimeBandEnum.AFTERNOON: (0, time(11)),
    TimeBandEnum.EVENING: (0, time(18)),
}

_TOO_EARLY_ERROR: Final[tuple[str, str]] = (
    "Il calendario di {band} del {day} si può pubblicare dal {opens}, quando chiudono "
    "le prenotazioni.",
    "The {band} calendar of {day} can be published from {opens}, when bookings close.",
)

_CLOSED_ERROR: Final[tuple[str, str]] = (
    "Le prenotazioni si sono chiuse il {closed}.",
    "Bookings closed on {closed}.",
)


def _format(moment: datetime) -> str:
    return moment.strftime(tr("%d/%m/%Y alle %H:%M", "%d/%m/%Y at %H:%M"))


def _day_label(day: date) -> str:
    return day.strftime("%d/%m/%Y")


def closes_at(day: date, band: TimeBandEnum) -> datetime:
    days_before, hour = _CLOSING_TIMES[band]

    return datetime.combine(
        day - timedelta(days=days_before),
        hour,
        tzinfo=_ROME_TIMEZONE,
    )


def band_ends_at(day: date, band: TimeBandEnum) -> datetime:
    return datetime.combine(day, band_bounds(band)[1], tzinfo=_ROME_TIMEZONE)


def now_in_rome() -> datetime:
    return moved(datetime.now(_ROME_TIMEZONE))


def has_closed(day: date, band: TimeBandEnum, now: datetime) -> bool:
    return now >= closes_at(day, band)


def bands_of(start_time: time, end_time: time) -> set[TimeBandEnum]:
    return {
        band
        for band in TimeBandEnum
        if start_time < band_bounds(band)[1] and end_time > band_bounds(band)[0]
    }


# From then on nobody but an administrator may take the hours back.
def first_close(day: date, start_time: time, end_time: time) -> datetime:
    return min(closes_at(day, band) for band in bands_of(start_time, end_time))


# Three days ahead always reach the next close of some band.
def next_close(now: datetime) -> datetime:
    return min(
        moment
        for offset in range(3)
        for band in TimeBandEnum
        if (moment := closes_at(now.date() + timedelta(days=offset), band)) > now
    )


def assert_ready_to_publish(day: date, band: TimeBandEnum, now: datetime) -> None:
    if has_closed(day, band, now):
        return

    raise ValueError(
        tr(*_TOO_EARLY_ERROR).format(
            band=time_band_label(str(band)).lower(),
            day=_day_label(day),
            opens=_format(closes_at(day, band)),
        ),
    )


def assert_still_open(
    day: date,
    bands: Iterable[TimeBandEnum],
    *,
    is_admin: bool,
    now: datetime | None = None,
) -> None:
    if is_admin:
        return

    moment = now or now_in_rome()

    for band in sorted(bands, key=lambda row: closes_at(day, row)):
        if has_closed(day, band, moment):
            raise ValueError(
                tr(*_CLOSED_ERROR).format(closed=_format(closes_at(day, band))),
            )
