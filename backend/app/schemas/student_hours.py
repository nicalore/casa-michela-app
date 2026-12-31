from datetime import date, time
from typing import Literal

from pydantic import BaseModel, Field

from app.schemas.teacher_hours import HoursSpan


class StudentSituationResponse(BaseModel):
    kind: Literal[
        "NONE",
        "PACKAGE_LEFT",
        "PACKAGE_ENDED",
        "MONTH_PAID",
        "MONTH_PART_PAID",
        "MONTH_NOT_PAID",
        "MONTH_UNPAID",
        "SETTLE",
        "PAID",
        "PART_PAID",
        "AHEAD_LEFT",
        "AHEAD_ENDED",
        "PENDING",
        "TO_AGREE",
    ]
    tariff_kind: Literal["HOURLY", "PACKAGE", "MONTHLY"] | None
    # By the hour, the package or the month, as the tariff is paid.
    tariff_cents: int | None
    package_hours: int | None
    # Left of the package or hours paid ahead; once run out, those not covered.
    minutes: int
    # The package running from this band is a renewal already paid.
    renewed: bool
    # The package or the hours ahead it draws on were paid in part, the rest owed.
    part_paid: bool = False
    # The package it draws on was bought and is not paid.
    unpaid: bool = False
    # What this band's hours add to what is left to settle.
    cost_cents: int
    # Hours paid for this band and not done in it, still to use.
    left_minutes: int = 0


class StudentHoursRowResponse(BaseModel):
    tax_code: str
    first_name: str
    last_name: str
    mode: str
    absent: bool
    # Not in the calendar: an admin added it.
    added: bool
    # The calendar's hours; null for a row added by hand.
    planned: list[HoursSpan] | None
    work: list[HoursSpan]
    minutes: int
    # False for online hours paid apart at their own rate: by default at the weekend.
    in_tariff: bool = True
    # The payment window has something to pay for them.
    payable: bool = True
    situation: StudentSituationResponse


class StudentHoursBandResponse(BaseModel):
    date: date
    band: str
    status: Literal["EMPTY", "WAITING", "LIVE", "READY", "CONFIRMED"]
    rows: list[StudentHoursRowResponse]
    last_end: time | None
    lessons_over: bool
    next_change: time | None
    reopened: bool


# Only the fields sent change.
class StudentHoursRowUpdate(BaseModel):
    work: list[HoursSpan] | None = Field(None, min_length=1)
    absent: bool | None = None
    in_tariff: bool | None = None


class StudentHoursRowCreate(BaseModel):
    tax_code: str = Field(..., min_length=16, max_length=16)
    mode: Literal["presence", "online"]
    work: list[HoursSpan] = Field(..., min_length=1)
