from __future__ import annotations

from datetime import date, datetime
from enum import StrEnum
from typing import Final, Self

from pydantic import BaseModel, ConfigDict, Field, computed_field, model_validator

from app.core import field_lengths
from app.core.holidays import holiday_label
from app.core.i18n import tr
from app.schemas.validators import (
    OptionalCleanStr,
    OptionalTimeRangeMixin,
    TimeRangeMixin,
)

_INVALID_RANGE_ERROR: Final[tuple[str, str]] = (
    "La data finale deve essere uguale o successiva a quella iniziale.",
    "The end date must be the same as or after the start date.",
)

_INCOMPLETE_RANGE_ERROR: Final[tuple[str, str]] = (
    "Indica sia la data iniziale sia quella finale.",
    "Give both the start and the end date.",
)

_OVERLAPPING_BANDS_ERROR: Final[tuple[str, str]] = (
    "Le fasce orarie di una giornata non possono sovrapporsi.",
    "A day's time slots can't overlap.",
)


class OpeningModeEnum(StrEnum):
    PRESENCE = "presence"
    ONLINE = "online"


class OpeningDayBase(OptionalTimeRangeMixin):
    date: date
    mode: OpeningModeEnum
    note: OptionalCleanStr = None


class OpeningDayCreate(OpeningDayBase):
    note: OptionalCleanStr = Field(default=None, max_length=field_lengths.NOTES)


class OpeningDayBand(TimeRangeMixin):
    pass


# Whole day at once: row by row it would close briefly, losing lessons and calendar.
class OpeningDayReplace(BaseModel):
    date: date
    mode: OpeningModeEnum
    note: OptionalCleanStr = Field(default=None, max_length=field_lengths.NOTES)

    # Without confirm, a write that would unpublish a calendar is refused.
    confirm: bool = False

    # Empty means the day is closed.
    bands: list[OpeningDayBand] = Field(default_factory=list)

    # The variation being edited: only its own days may be rewritten.
    edited_from: date | None = None
    edited_to: date | None = None

    @model_validator(mode="after")
    def _edited_range_whole(self) -> Self:
        if (self.edited_from is None) != (self.edited_to is None):
            raise ValueError(tr(*_INCOMPLETE_RANGE_ERROR))

        if (
            self.edited_from is not None
            and self.edited_to is not None
            and self.edited_to < self.edited_from
        ):
            raise ValueError(tr(*_INVALID_RANGE_ERROR))

        return self

    @property
    def edits_its_own_day(self) -> bool:
        return (
            self.edited_from is not None
            and self.edited_to is not None
            and self.edited_from <= self.date <= self.edited_to
        )

    @model_validator(mode="after")
    def _bands_do_not_overlap(self) -> Self:
        ordered = sorted(self.bands, key=lambda band: band.start_time)

        for earlier, later in zip(ordered, ordered[1:], strict=False):
            if later.start_time < earlier.end_time:
                raise ValueError(tr(*_OVERLAPPING_BANDS_ERROR))

        return self


class OpeningDayUpdate(OptionalTimeRangeMixin):
    note: OptionalCleanStr = Field(default=None, max_length=field_lengths.NOTES)
    expected_updated_at: datetime | None = None
    confirm: bool = False


class OpeningDayResponse(OpeningDayBase):
    model_config = ConfigDict(from_attributes=True)

    id: int
    is_override: bool
    created_at: datetime
    updated_at: datetime

    @computed_field
    @property
    def is_holiday(self) -> bool:
        if self.start_time is not None:
            return False

        label = holiday_label(self.date)

        return label is not None and label == self.note


class OpeningDayRestoreRequest(BaseModel):
    date_from: date
    date_to: date
    mode: OpeningModeEnum
    confirm: bool = False

    @model_validator(mode="after")
    def _range_ordered(self) -> Self:
        if self.date_to < self.date_from:
            raise ValueError(tr(*_INVALID_RANGE_ERROR))

        return self


# The days a variation was saved on, removed days included; one notice tells them all.
class OpeningHoursChanged(BaseModel):
    date_from: date
    date_to: date

    @model_validator(mode="after")
    def _range_ordered(self) -> Self:
        if self.date_to < self.date_from:
            raise ValueError(tr(*_INVALID_RANGE_ERROR))

        return self


class OpeningDayRestoreResponse(BaseModel):
    dates_restored: int
    rows_created: int
