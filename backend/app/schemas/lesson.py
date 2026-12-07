from datetime import date, datetime, time
from typing import ClassVar, Final

from pydantic import BaseModel, ConfigDict, Field, field_validator

from app.core.i18n import tr
from app.core.time_band import TimeBandEnum
from app.core.time_step import QUARTER_LESSON_MINUTES
from app.schemas.association_subject import AssociationSubjectOption
from app.schemas.booking import BookingResponse
from app.schemas.opening_day import OpeningModeEnum
from app.schemas.person import PersonOption
from app.schemas.room import RoomOption
from app.schemas.validators import TimeBandMixin

_NO_BOOKING_ERROR: Final[tuple[str, str]] = (
    "Una lezione deve avere almeno una prenotazione.",
    "A lesson must have at least one booking.",
)

_LESSON_TOO_SHORT_ERROR: Final[tuple[str, str]] = (
    "Una lezione dura almeno un quarto d'ora.",
    "A lesson lasts at least a quarter of an hour.",
)


def _drop_duplicates[T](values: list[T]) -> list[T]:
    return list(dict.fromkeys(values))


class LessonBase(TimeBandMixin):
    _minimum_minutes: ClassVar[int] = QUARTER_LESSON_MINUTES
    _too_short_error: ClassVar[tuple[str, str]] = _LESSON_TOO_SHORT_ERROR

    availability_id: int

    booking_ids: list[int] = Field(..., min_length=1)

    association_subject_ids: list[int] = Field(default_factory=list)

    # Records a CompetenceWaiver instead of refusing; competences stay untouched.
    waive_competence: bool = False

    @field_validator("booking_ids", "association_subject_ids")
    @classmethod
    def _unique(cls, values: list[int]) -> list[int]:
        return _drop_duplicates(values)

    @field_validator("booking_ids")
    @classmethod
    def _not_empty(cls, values: list[int]) -> list[int]:
        if not values:
            raise ValueError(tr(*_NO_BOOKING_ERROR))

        return values


class LessonCreate(LessonBase):
    pass


class LessonUpdate(LessonBase):
    expected_updated_at: datetime | None = None


# A stretch of the lesson during which the teacher has another pupil too.
class LessonOverlap(BaseModel):
    start_time: time
    end_time: time


# Another lesson of the same booking, which was split between them.
class LessonPart(BaseModel):
    start_time: time
    end_time: time
    teacher: PersonOption
    mode: OpeningModeEnum
    room: RoomOption | None = None


class LessonResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    availability_id: int
    teacher_tax_code: str
    teacher: PersonOption
    date: date

    teacher_mode: OpeningModeEnum
    mode: OpeningModeEnum

    band: TimeBandEnum
    start_time: time
    end_time: time

    room: RoomOption | None = None

    disciplines: list[AssociationSubjectOption] = Field(default_factory=list)
    bookings: list[BookingResponse] = Field(default_factory=list)

    is_locked: bool = False

    overlaps: list[LessonOverlap] = Field(default_factory=list)

    # For its teacher and the administrators only; empty for a whole booking.
    parts: list[LessonPart] = Field(default_factory=list)

    warnings: list[str] = Field(default_factory=list)

    created_at: datetime
    updated_at: datetime
