import logging
import os
from datetime import date, datetime, timedelta
from typing import Final
from zoneinfo import ZoneInfo

from app.core.config import settings

_ROME: Final[ZoneInfo] = ZoneInfo("Europe/Rome")
_LIVE_KEYS: Final[tuple[str, ...]] = ("sk_live_", "rk_live_")

_logger = logging.getLogger("fake_today")

# FAKE_TODAY=2027-01-12 in the process environment (the settings' .env does not
# set it) moves the server's day there, the clock running on from it: to try
# January in December. Meanwhile no push or email leaves. Development only.
_RAW: Final[str] = os.environ.get("FAKE_TODAY", "").strip()

ACTIVE: Final[bool] = bool(_RAW)


def _shift() -> timedelta:
    if not ACTIVE:
        return timedelta(0)

    live = (settings.stripe_secret_key or "").startswith(_LIVE_KEYS)

    if settings.environment != "development" or live:
        raise RuntimeError("FAKE_TODAY is for development only")

    _logger.warning("FAKE_TODAY: the server reckons %s as today", _RAW)

    return date.fromisoformat(_RAW) - datetime.now(_ROME).date()


_SHIFT: Final[timedelta] = _shift()


# A real moment as the server reckons it.
def moved(now: datetime) -> datetime:
    return now + _SHIFT


# Back to the real clock: for what Stripe checks against its own.
def real(moment: datetime) -> datetime:
    return moment - _SHIFT


# Rome's day, whatever the machine's zone: at 00:30 on 1 January in Rome it is
# already the new year, still 31 December in UTC.
def server_today() -> date:
    return (datetime.now(_ROME) + _SHIFT).date()
