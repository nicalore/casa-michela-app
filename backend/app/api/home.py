from collections import defaultdict
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta
from typing import Final

from fastapi import APIRouter, Depends
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.dependencies import DbSession
from app.api.rbac import CurrentIdentity, require_role
from app.core.availability_thresholds import (
    LOW_AVAILABILITY_MONTHLY_THRESHOLD,
    LOW_AVAILABILITY_WEEKLY_THRESHOLD,
)
from app.core.booking_window import now_in_rome
from app.models.availability import Availability
from app.models.parental_responsibility import ParentalResponsibility
from app.models.payment_balance import PaymentBalance
from app.models.student import Student
from app.models.student_payment import HoursKindEnum
from app.models.student_tariff import TariffKindEnum
from app.repositories.person_repository import PersonRepository
from app.schemas.home import (
    ParentMonthSummaryResponse,
    PupilMonthFigures,
    PupilPaymentFigures,
    StudentMonthSummaryResponse,
    TeacherMonthFigures,
    TeacherMonthSummaryResponse,
    WeekFigures,
)
from app.schemas.person import PersonOption
from app.services.attendance import (
    pupil_days_stmt,
    pupil_lesson_time,
    teacher_lesson_time,
)
from app.services.availability_weeks import (
    AvailabilityWeek,
    teacher_weeks,
    weekly_average,
)
from app.services.compensation import (
    TermsTimeline,
    load_terms,
    month_compensation,
)
from app.services.enrollment_spans import (
    EnrolledSpan,
    enrolled_days,
    enrolled_spans,
    enrolled_throughout,
)
from app.services.opening_state import agree_from
from app.services.payment_balances import PartPaid, part_paid
from app.services.student_payments import (
    PaymentStatus,
    PupilLesson,
    current_tariff_kinds,
    pupil_books,
    unit_band,
)
from app.services.worked_hours import span_minutes

router = APIRouter(prefix="/home", tags=["home"])


# Month to date, today included, counted as statistics.py does so flags agree.
@dataclass(frozen=True)
class _Month:
    start: date
    now: datetime

    @classmethod
    def current(cls) -> "_Month":
        now = now_in_rome()

        return cls(start=now.date().replace(day=1), now=now)

    # Previous month up to the same day and hour; a day it never had becomes its last.
    @property
    def previous(self) -> "_Month":
        start = (self.start - timedelta(days=1)).replace(day=1)
        last = (self.start - timedelta(days=1)).day

        return _Month(
            start=start,
            now=self.now.replace(
                year=start.year,
                month=start.month,
                day=min(self.today.day, last),
            ),
        )

    @property
    def today(self) -> date:
        return self.now.date()

    # Tomorrow: the window is half-open.
    @property
    def until(self) -> date:
        return self.today + timedelta(days=1)

    # First day of the next month: the whole month is half-open too.
    @property
    def end(self) -> date:
        return (self.start + timedelta(days=32)).replace(day=1)

    # A stretch counts once it is over, not once it is scheduled.
    def is_over(self, day: date, end_time: time) -> bool:
        return day < self.today or (day == self.today and end_time <= self.now.time())


_OWED_LINES: Final[dict[TariffKindEnum, HoursKindEnum]] = {
    TariffKindEnum.HOURLY: HoursKindEnum.HOURLY,
    TariffKindEnum.PACKAGE: HoursKindEnum.OVER_PACKAGE,
    TariffKindEnum.MONTHLY: HoursKindEnum.OVER_FEE,
}


def _payment_figures(
    status: PaymentStatus,
    lessons: Sequence[PupilLesson],
    month: _Month,
    part: PartPaid,
) -> PupilPaymentFigures:
    kind = status.tariff.kind
    package = status.package
    states = dict(status.months or [])
    # Before any package was bought, the tariff's hours.
    hours = package.hours if package is not None else status.package_hours
    # Hours to settle: by the hour, past the package, or in a month without its fee.
    owed = status.line(_OWED_LINES[kind])

    # This month's, under the tariff in force.
    def counted(day: date, opening: bool) -> bool:
        return not opening and status.started_on <= day and month.start <= day

    due = 0
    done = 0
    hours_part_paid = False

    if owed is not None:
        due = sum(
            part.minutes for part in owed.parts if counted(part.day, part.opening)
        )

    if kind == TariffKindEnum.HOURLY:
        shown = [
            lesson
            for lesson in lessons
            if counted(lesson.day, lesson.opening) and not lesson.online_apart
        ]
        done = sum(lesson.minutes for lesson in shown)
        hours_part_paid = any(unit_band(lesson.id) in part.bands for lesson in shown)

    return PupilPaymentFigures(
        kind=kind,
        package_minutes=(
            hours * 60 if kind == TariffKindEnum.PACKAGE and hours is not None else None
        ),
        used_minutes=None if package is None else package.used_minutes,
        month_paid=status.month_paid,
        month_part_paid=status.month_paid and month.start in part.months,
        month_not_paid=states.get(month.start) == "UNPAID",
        package_part_paid=(
            package is not None
            and package.running
            and package.payment_id in part.payments
        ),
        package_not_paid=(
            package is not None
            and package.running
            and any(item.id == package.payment_id for item in status.unpaid)
        ),
        month_due=states.get(month.start) == "DUE",
        paid_minutes=max(done - due, 0),
        due_minutes=due,
        hours_part_paid=hours_part_paid,
    )


async def _payments(
    db: AsyncSession,
    tax_codes: Sequence[str],
    month: _Month,
) -> dict[str, PupilPaymentFigures]:
    figures: dict[str, PupilPaymentFigures] = {}
    balances: dict[str, list[PaymentBalance]] = defaultdict(list)

    for balance in await db.scalars(
        select(PaymentBalance).where(PaymentBalance.member_tax_code.in_(tax_codes)),
    ):
        balances[balance.member_tax_code].append(balance)

    for tax_code, books in (await pupil_books(db, tax_codes, month.now)).items():
        status = None if books.pending else books.status(month.today)

        if status is not None:
            part = await part_paid(db, books.payments, balances[tax_code])
            figures[tax_code] = _payment_figures(status, books.lessons, month, part)

    return figures


async def _pupil_figures(
    db: AsyncSession,
    tax_codes: Sequence[str],
    month: _Month,
) -> dict[str, PupilMonthFigures]:
    if not tax_codes:
        return {}

    pupils = list(
        await db.scalars(
            select(Student.tax_code).where(Student.tax_code.in_(tax_codes)),
        )
    )
    tariffs = await current_tariff_kinds(db, pupils, month.today)
    payments = await _payments(db, pupils, month)
    agreeing = await agree_from(db, pupils)

    people = await PersonRepository(db).get_options(pupils)

    async def presence_days(since: date, before: date) -> dict[str, int]:
        days = pupil_days_stmt(since, before, tax_codes=pupils).subquery()

        return {
            row.student_tax_code: row.days
            for row in await db.execute(
                select(
                    days.c.student_tax_code,
                    func.count().label("days"),
                ).group_by(days.c.student_tax_code),
            )
        }

    presences = await presence_days(month.start, month.until)
    spans = await enrolled_spans(db, pupils)

    def weekly(tax_code: str) -> float:
        days = enrolled_days(spans.get(tax_code, []), month.start, month.until)

        return round(presences.get(tax_code, 0) / (days / 7), 1) if days else 0.0

    booked = await presence_days(month.until, month.end)

    by_pupil = await pupil_lesson_time(
        db,
        month.start,
        month.until,
        month.is_over,
        tax_codes=pupils,
    )
    minutes = {
        tax_code: sum(span_minutes(spans) for spans in days.values())
        for tax_code, days in by_pupil.items()
    }

    return {
        tax_code: PupilMonthFigures(
            student=PersonOption.model_validate(people[tax_code]),
            total_presences=presences.get(tax_code, 0),
            weekly_presences=weekly(tax_code),
            booked_presences=booked.get(tax_code, 0),
            lesson_minutes=minutes.get(tax_code, 0),
            tariff_kind=None if tax_code in agreeing else tariffs.get(tax_code),
            tariff_to_agree=tax_code in agreeing,
            payment=None if tax_code in agreeing else payments.get(tax_code),
        )
        for tax_code in pupils
    }


async def _teacher_weeks(
    db: AsyncSession,
    tax_code: str,
    spans: Sequence[EnrolledSpan],
    month: _Month,
) -> list[AvailabilityWeek]:
    return await teacher_weeks(
        db,
        tax_code,
        spans,
        month.start,
        month.end,
        month.today,
    )


# Lesson time as the statistics count it, both modes together.
async def _worked_minutes(db: AsyncSession, tax_code: str, month: _Month) -> int:
    found = await teacher_lesson_time(
        db,
        month.start,
        month.end,
        month.is_over,
        tax_codes=[tax_code],
    )
    days = found.get(tax_code, {})

    return sum(span_minutes(spans) for spans in days.values())


async def _teacher_figures(
    db: AsyncSession,
    tax_code: str,
    month: _Month,
    timeline: TermsTimeline,
    weeks: Sequence[AvailabilityWeek],
) -> TeacherMonthFigures:
    total = (
        await db.scalar(
            select(func.count(func.distinct(Availability.date))).where(
                Availability.teacher_tax_code == tax_code,
                Availability.mode == "presence",
                Availability.date >= month.start,
                Availability.date < month.until,
            ),
        )
        or 0
    )

    pay = await month_compensation(
        db,
        tax_code,
        month.start,
        month.is_over,
        timeline,
    )

    return TeacherMonthFigures(
        total_availabilities=total,
        weekly_availabilities=round(weekly_average(weeks), 1),
        worked_minutes=await _worked_minutes(db, tax_code, month),
        gross_compensation=pay.gross,
    )


@router.get(
    "/teacher-month",
    response_model=TeacherMonthSummaryResponse,
    dependencies=[Depends(require_role("TEACHER"))],
)
async def get_teacher_month(
    identity: CurrentIdentity,
    db: DbSession,
) -> TeacherMonthSummaryResponse:
    month = _Month.current()

    timeline = await load_terms(db, identity.tax_code)
    spans = (await enrolled_spans(db, [identity.tax_code])).get(identity.tax_code, [])
    weeks = await _teacher_weeks(db, identity.tax_code, spans, month)
    figures = await _teacher_figures(db, identity.tax_code, month, timeline, weeks)
    short = sum(1 for week in weeks if week.is_short)
    current = next((week for week in weeks if week.is_open), None)

    return TeacherMonthSummaryResponse(
        **figures.model_dump(),
        is_below_monthly_threshold=(
            figures.total_availabilities < LOW_AVAILABILITY_MONTHLY_THRESHOLD
            and enrolled_throughout(spans, month.start, month.until)
        ),
        is_below_weekly_threshold=(
            bool(weeks) and weekly_average(weeks) < LOW_AVAILABILITY_WEEKLY_THRESHOLD
        ),
        short_week_count=short,
        current_week=(
            None
            if current is None
            else WeekFigures(given=current.given, required=current.required)
        ),
        last_month=await _teacher_figures(
            db,
            identity.tax_code,
            month.previous,
            timeline,
            await _teacher_weeks(db, identity.tax_code, spans, month.previous),
        ),
    )


@router.get(
    "/student-month",
    response_model=StudentMonthSummaryResponse,
    dependencies=[Depends(require_role("STUDENT"))],
)
async def get_student_month(
    identity: CurrentIdentity,
    db: DbSession,
) -> StudentMonthSummaryResponse:
    month = _Month.current()

    figures = await _pupil_figures(
        db,
        [identity.tax_code],
        month,
    )

    guardian = await db.scalar(
        select(ParentalResponsibility.parent_tax_code)
        .where(ParentalResponsibility.child_tax_code == identity.tax_code)
        .limit(1),
    )

    own = figures[identity.tax_code]

    # Paid for by whoever answers for the pupil, who never reads the tariff.
    if guardian is not None:
        own = own.model_copy(
            update={"tariff_kind": None, "tariff_to_agree": False, "payment": None},
        )

    return StudentMonthSummaryResponse(
        figures=own,
        has_parental_responsibility=guardian is not None,
    )


@router.get(
    "/parent-month",
    response_model=ParentMonthSummaryResponse,
    dependencies=[Depends(require_role("PARENT"))],
)
async def get_parent_month(
    identity: CurrentIdentity,
    db: DbSession,
) -> ParentMonthSummaryResponse:
    month = _Month.current()

    # Children who are not pupils have no month to sum up and are left out.
    figures = await _pupil_figures(
        db,
        sorted(identity.child_tax_codes),
        month,
    )

    return ParentMonthSummaryResponse(
        children=sorted(
            figures.values(),
            key=lambda child: (child.student.first_name, child.student.last_name),
        ),
    )
