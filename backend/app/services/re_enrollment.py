from collections.abc import Sequence
from datetime import date, datetime
from typing import Final

from fastapi import HTTPException, status
from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.school_year import school_year_start
from app.models.member import Member
from app.models.membership import Membership, MembershipRevocationEnum
from app.models.membership_fee import MembershipFee
from app.models.school_enrollment import SchoolEnrollment
from app.models.student import Student
from app.models.student_payment import StudentPayment, StudentPaymentKindEnum
from app.models.student_tariff import TariffKindEnum
from app.schemas.person import SchoolEnrollmentUpdateItem
from app.schemas.re_enrollment import ReEnrollmentPayload
from app.schemas.student_payments import PaymentData, RenewalData
from app.services.annual_renewal import refuse_enrolment_in_january
from app.services.bilingual import Bilingual
from app.services.membership_fees import FEES_NOW_ERROR, first_fees
from app.services.payment_balances import pay_enrolment
from app.services.student_payments import (
    MONTH_NOT_PAID_ERROR,
    MONTH_PART_PAID_ERROR,
    buy,
    first_tariffs,
    month_not_paid,
    month_part_paid,
    renew,
    renew_unpaid,
    student_payment_status,
)

_NOT_A_MEMBER_ERROR: Final[Bilingual] = Bilingual(
    "L'utente non possiede un profilo da associato.",
    "The user has no member profile.",
)
_REVOKED_ERROR: Final[Bilingual] = Bilingual(
    "Con l'iscrizione revocata non si può rinnovare.",
    "A revoked enrolment cannot be renewed.",
)
_WRONG_YEAR_ERROR: Final[Bilingual] = Bilingual(
    "La data di inizio deve essere nel {year}.",
    "The start date must be in {year}.",
)
_ALREADY_ENROLLED_ERROR: Final[Bilingual] = Bilingual(
    "L'iscrizione del {year} c'è già.",
    "The {year} enrolment already exists.",
)
_FEES_RECORDED_ERROR: Final[Bilingual] = Bilingual(
    "Le quote del {year} sono già registrate.",
    "The {year} fees are already recorded.",
)
_NO_TARIFF_ERROR: Final[Bilingual] = Bilingual(
    "Manca la tariffa.",
    "The rate is missing.",
)
_NO_SCHOOL_YEAR_ERROR: Final[Bilingual] = Bilingual(
    "Manca l'anno scolastico in corso.",
    "The current school year is missing.",
)
_EMPTY_SCHOOL_HISTORY_ERROR: Final[Bilingual] = Bilingual(
    "Indica almeno un anno scolastico.",
    "Enter at least one school year.",
)
_DUPLICATE_SCHOOL_YEAR_ERROR: Final[Bilingual] = Bilingual(
    "Un anno scolastico è ripetuto.",
    "A school year is repeated.",
)
_START_TOO_LATE_ERROR: Final[Bilingual] = Bilingual(
    "La data di inizio deve essere prima del 31 dicembre.",
    "The start date must be before 31 December.",
)
_MONTH_PAID_ERROR: Final[Bilingual] = Bilingual(
    "La quota di questo mese è già pagata.",
    "This month's fee is already paid.",
)

# Memberships end on 31 December and stay renewable 31 days more.
_RENEWAL_PERIOD_DAYS: Final[int] = 31


def _refused(code: int, detail: str) -> HTTPException:
    return HTTPException(status_code=code, detail=detail)


async def _member(db: AsyncSession, tax_code: str) -> Member:
    member = await db.scalar(
        select(Member)
        .options(selectinload(Member.memberships))
        .where(Member.tax_code == tax_code),
    )

    if member is None:
        raise _refused(status.HTTP_404_NOT_FOUND, _NOT_A_MEMBER_ERROR.for_request())

    return member


def _check_year(memberships: Sequence[Membership], start: date, year: int) -> None:
    latest = max(memberships, key=lambda row: row.year, default=None)

    if latest is not None and latest.revocation != MembershipRevocationEnum.NO:
        raise _refused(status.HTTP_409_CONFLICT, _REVOKED_ERROR.for_request())

    if start.year != year:
        raise _refused(
            status.HTTP_400_BAD_REQUEST,
            _WRONG_YEAR_ERROR.for_request().format(year=year),
        )

    if latest is not None and latest.year >= year:
        raise _refused(
            status.HTTP_409_CONFLICT,
            _ALREADY_ENROLLED_ERROR.for_request().format(year=year),
        )

    # The year ends on 31 December: a start on it would leave no day enrolled.
    if start >= date(year, 12, 31):
        raise _refused(status.HTTP_400_BAD_REQUEST, _START_TOO_LATE_ERROR.for_request())


async def _rewrite_school_years(
    db: AsyncSession,
    tax_code: str,
    rows: Sequence[SchoolEnrollmentUpdateItem],
) -> None:
    if not rows:
        raise _refused(
            status.HTTP_400_BAD_REQUEST,
            _EMPTY_SCHOOL_HISTORY_ERROR.for_request(),
        )

    years = [row.start_year for row in rows]

    if len(years) != len(set(years)):
        raise _refused(
            status.HTTP_400_BAD_REQUEST,
            _DUPLICATE_SCHOOL_YEAR_ERROR.for_request(),
        )

    await db.execute(
        delete(SchoolEnrollment).where(SchoolEnrollment.student_tax_code == tax_code),
    )
    await db.flush()
    db.add_all(
        SchoolEnrollment(
            student_tax_code=tax_code,
            start_year=row.start_year,
            grade=row.grade,
            study_program_id=row.study_program_id,
            school_id=row.school_id,
            homeschooling=row.homeschooling,
        )
        for row in rows
    )
    await db.flush()


# The school year in course says the level the tariff is for.
async def _program_now(db: AsyncSession, tax_code: str, today: date) -> int:
    latest = await db.scalar(
        select(SchoolEnrollment)
        .where(SchoolEnrollment.student_tax_code == tax_code)
        .order_by(SchoolEnrollment.start_year.desc())
        .limit(1),
    )

    if latest is None or latest.start_year != school_year_start(today):
        raise _refused(status.HTTP_400_BAD_REQUEST, _NO_SCHOOL_YEAR_ERROR.for_request())

    return latest.study_program_id


# From today, like at creation; package hours or hours paid ahead still left
# keep the new row waiting until they end (the payment walk's rule).
async def _new_tariff(
    db: AsyncSession,
    tax_code: str,
    payload: ReEnrollmentPayload,
    now: datetime,
) -> StudentPayment | None:
    """The new row from today; the first package or fee when paid."""
    today = now.date()

    if payload.school_enrollments is not None:
        await _rewrite_school_years(db, tax_code, payload.school_enrollments)

    program = await _program_now(db, tax_code, today)
    before = (await student_payment_status(db, tax_code, now)).status

    # A change already chosen and waiting to start stays the pupil's tariff: one
    # more row would jump over it, and over what was paid for it.
    if before is not None and before.queued == "CHANGE":
        return None

    tariff = payload.tariff

    if tariff is None:
        raise _refused(status.HTTP_400_BAD_REQUEST, _NO_TARIFF_ERROR.for_request())

    (row,) = await first_tariffs(db, tariff, program, today)
    row.student_tax_code = tax_code
    db.add(row)
    await db.flush()

    if tariff.kind == TariffKindEnum.HOURLY:
        return None

    # Not paid: the package or fee is bought all the same, its price owed.
    paid = (
        PaymentData(
            paid_on=today,
            payment_method=payload.payment_method,
            payment_method_other=payload.payment_method_other,
        )
        if tariff.paid
        else None
    )
    running = (await student_payment_status(db, tax_code, now)).status

    if running is not None and running.tariff.id == row.id:
        # Renewing a month already paid would buy the one after it.
        if tariff.kind == TariffKindEnum.MONTHLY and running.month_paid:
            refusal = (
                MONTH_PART_PAID_ERROR
                if await month_part_paid(db, tax_code, today.replace(day=1))
                else _MONTH_PAID_ERROR
            )

            if month_not_paid(running, today.replace(day=1)):
                refusal = MONTH_NOT_PAID_ERROR

            raise _refused(status.HTTP_409_CONFLICT, refusal.for_request())

        if paid is None:
            await renew_unpaid(
                db,
                tax_code,
                tariff.amount_cents,
                tariff.package_hours,
                now,
            )

            return None

        return await renew(
            db,
            tax_code,
            RenewalData(
                amount_cents=tariff.amount_cents,
                package_hours=tariff.package_hours,
                payment=paid,
            ),
            now,
        )

    # Bought now, used from the row's first day: a fee then pays its first month.
    package = tariff.kind == TariffKindEnum.PACKAGE
    kind = StudentPaymentKindEnum.PACKAGE if package else StudentPaymentKindEnum.MONTH
    payment = await buy(
        db,
        tax_code,
        paid,
        today,
        None,
        kind=kind,
        tariff_id=row.id,
        package_hours=tariff.package_hours if package else None,
        amount_cents=tariff.amount_cents,
    )

    # Only what is paid now may be paid in part, with the fees.
    return payment if paid is not None else None


async def re_enroll(
    db: AsyncSession,
    tax_code: str,
    payload: ReEnrollmentPayload,
    now: datetime,
) -> None:
    """The year in course, its fees and, for a pupil, the tariff."""
    member = await _member(db, tax_code)
    memberships = list(member.memberships)
    today = now.date()
    year = today.year

    _check_year(memberships, payload.start_date, year)
    # In January the year runs from its 1st, renewed by its fees alone.
    refuse_enrolment_in_january(memberships, today)

    recorded = await db.scalar(
        select(MembershipFee.id)
        .where(MembershipFee.member_tax_code == tax_code, MembershipFee.year == year)
        .limit(1),
    )

    if recorded is not None:
        raise _refused(
            status.HTTP_409_CONFLICT,
            _FEES_RECORDED_ERROR.for_request().format(year=year),
        )

    # Paid there and then, whole.
    if not (payload.fees.membership.paid and payload.fees.insurance.paid):
        raise _refused(status.HTTP_409_CONFLICT, FEES_NOW_ERROR.for_request())

    db.add(
        Membership(
            member_tax_code=tax_code,
            year=year,
            start_date=payload.start_date,
            end_date=date(year, 12, 31),
            renewal_period_days=_RENEWAL_PERIOD_DAYS,
        )
    )
    member.payment_method = payload.payment_method
    member.payment_method_other = payload.payment_method_other
    member.updated_at = now
    fees = first_fees(
        tax_code,
        year,
        payload.fees,
        payload.payment_method,
        payload.payment_method_other,
        today,
    )
    db.add_all(fees)
    await db.flush()
    first = (
        await _new_tariff(db, tax_code, payload, now)
        if await db.get(Student, tax_code) is not None
        else None
    )

    # The fees paid now whole, the first package or fee perhaps in part.
    await pay_enrolment(db, fees, first, payload.paid_cents)
