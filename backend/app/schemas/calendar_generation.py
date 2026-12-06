from datetime import date
from typing import Literal

from pydantic import BaseModel

from app.core.time_band import TimeBandEnum
from app.services.calendar_generation.runner import GenerationState


class CalendarGenerationStart(BaseModel):
    date: date
    band: TimeBandEnum


# One thing to do for a calendar to exist; the app words it.
class RemedyStepResponse(BaseModel):
    kind: Literal["grant", "hours", "call", "window"]

    # The teacher or the pupil, by name.
    person: str

    # The discipline a teacher would take.
    subject: str | None = None

    # The hours, whole, as "15:00–16:30"; for a pupil, the ones before too.
    hours: list[str] = []
    before: list[str] = []

    # Said only where it tells one stretch from another.
    mode: Literal["presence", "online"] | None = None


class CalendarGenerationResponse(BaseModel):
    id: str

    state: GenerationState

    # Why it failed or stopped to ask, in the words to show.
    reason: str | None = None

    # Ways to a calendar where none exists, each a few steps.
    remedies: list[list[RemedyStepResponse]] = []

    # While paused: what going on allows, in the words to show.
    prospect: str | None = None

    # While running: what the solver is at, by name.
    step: str | None = None

    # The time the solver is given, each time it goes on.
    seconds: int
