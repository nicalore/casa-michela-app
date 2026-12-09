from decimal import Decimal

from pydantic import BaseModel

from app.models.student_tariff import TariffKindEnum
from app.schemas.person import PersonOption


# A month so far, up to a day and hour: days already lived, hours already held.
class TeacherMonthFigures(BaseModel):
    total_availabilities: int

    # Averaged over the month's weeks, each read whole from Monday to Sunday.
    weekly_availabilities: float

    worked_minutes: int

    # None without an hourly rate: unpaid collaboration, or a rate nobody entered yet.
    gross_compensation: Decimal | None


class WeekFigures(BaseModel):
    given: int
    required: int


class TeacherMonthSummaryResponse(TeacherMonthFigures):
    is_below_monthly_threshold: bool

    # The average under two, as apps before short_week_count word it.
    is_below_weekly_threshold: bool

    # Weeks already over with fewer days than asked.
    short_week_count: int

    # The week still being filled; None once no opening is left in it.
    current_week: WeekFigures | None

    # The month before, up to the same day and hour, so the two compare like for like.
    last_month: TeacherMonthFigures


# Where a pupil's payments stand, as the Pagamenti page reads them.
class PupilPaymentFigures(BaseModel):
    kind: TariffKindEnum

    # The package running, else the last one, else the tariff's; nothing used
    # (None) before any was bought.
    package_minutes: int | None
    used_minutes: int | None
    # The package running was paid in part, the rest still owed.
    package_part_paid: bool = False
    # The package running was bought and is not paid.
    package_not_paid: bool = False

    # This month's fee; paid in part while its balance is owed; due only when it
    # is owed.
    month_paid: bool
    month_part_paid: bool = False
    # This month's fee bought and not paid.
    month_not_paid: bool = False
    month_due: bool

    # This month's confirmed hours, online ones paid apart aside: paid by the hour, and
    # to settle (by the hour, past the package, or in a month without its fee).
    paid_minutes: int
    due_minutes: int
    # Some of them in a day a part payment of hours stopped in.
    hours_part_paid: bool = False


class PupilMonthFigures(BaseModel):
    student: PersonOption

    total_presences: int
    weekly_presences: float

    # Days booked from tomorrow to the end of the month.
    booked_presences: int

    lesson_minutes: int

    # How the hours are paid for.
    tariff_kind: TariffKindEnum | None

    # Back to collaborating, the rate still to agree: the one before it is not sent.
    tariff_to_agree: bool = False

    # None without a tariff, while the initial set-up waits or the rate is to be
    # agreed, or for a parent's child reading their own month.
    payment: PupilPaymentFigures | None = None


class StudentMonthSummaryResponse(BaseModel):
    figures: PupilMonthFigures

    # A pupil somebody answers for reads a narrower card than one who books themselves.
    has_parental_responsibility: bool


class ParentMonthSummaryResponse(BaseModel):
    children: list[PupilMonthFigures]
