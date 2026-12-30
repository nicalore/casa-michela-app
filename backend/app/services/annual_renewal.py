"""January's renewal: the new year's two fees paid together enrol from 1 January."""

from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from typing import Final, Protocol

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.membership_renewal import RENEWAL_PERIOD_DAYS
from app.models.member import Member, PaymentMethodEnum
from app.models.membership import Membership, MembershipRevocationEnum
from app.models.membership_fee import MembershipFee, MembershipFeeKindEnum
from app.models.person import Person
from app.schemas.student_payments import PaymentData
from app.services.bilingual import Bilingual
from app.services.member_roles import roles_of
from app.services.standard_tariffs import renewal_fees

_NOT_A_MEMBER_ERROR: Final[Bilingual] = Bilingual(
    "L'utente non possiede un profilo da associato.",
    "The user has no member profile.",
)
_CLOSED_ERROR: Final[Bilingual] = Bilingual(
    "Il rinnovo di gennaio è chiuso: per iscriversi di nuovo si usa "
    "RINNOVA ISCRIZIONE.",
    "January's renewal is closed: to enrol again use RENEW ENROLMENT.",
)
_NOTHING_TO_RENEW_ERROR: Final[Bilingual] = Bilingual(
    "Non c'è un'iscrizione da rinnovare.",
    "There is no enrolment to renew.",
)
_FEES_RECORDED_ERROR: Final[Bilingual] = Bilingual(
    "Le quote del {year} sono già registrate.",
    "The {year} fees are already recorded.",
)
_NOT_REVOCABLE_ERROR: Final[Bilingual] = Bilingual(
    "Iscrizione e assicurazione si possono revocare solo fino al 30 gennaio, "
    "e solo se sono un rinnovo.",
    "Enrolment and insurance can be revoked only until 30 January, and only when "
    "they are a renewal.",
)
_PAID_IN_FUTURE_ERROR: Final[Bilingual] = Bilingual(
    "La data del pagamento è nel futuro.",
    "The payment date is in the future.",
)
IN_JANUARY_ERROR: Final[Bilingual] = Bilingual(
    "A gennaio l'iscrizione si rinnova pagando iscrizione e assicurazione.",
    "In January the enrolment is renewed by paying the enrolment and the insurance.",
)


class _Year(Protocol):
    @property
    def year(self) -> int: ...

    @property
    def revocation(self) -> MembershipRevocationEnum: ...


@dataclass(frozen=True, slots=True)
class DueRenewal:
    year: int
    membership_cents: int
    insurance_cents: int
    # The last day it can be paid: from the next one, a new enrolment.
    until: date

    @property
    def cents(self) -> int:
        return self.membership_cents + self.insurance_cents


@dataclass(frozen=True, slots=True)
class RenewalRow:
    tax_code: str
    first_name: str
    last_name: str
    roles: tuple[str, ...]
    renewed: bool
    membership_cents: int
    insurance_cents: int
    paid_on: date | None
    payment_method: PaymentMethodEnum | None
    payment_method_other: str | None
    # Enrolled anew the same year, after the renewal closed.
    enrolled_again_on: date | None


def last_day(year: int) -> date:
    return date(year - 1, 12, 31) + timedelta(days=RENEWAL_PERIOD_DAYS)


def window_year(today: date) -> int | None:
    """The year renewed in January, until its last day; none the rest of the year."""
    return today.year if today <= last_day(today.year) else None


def renews(memberships: Sequence[_Year], today: date) -> int | None:
    """The year to renew: enrolled the year before, unrevoked, not yet in this one."""
    year = window_year(today)

    if year is None or any(row.year >= year for row in memberships):
        return None

    last = next((row for row in memberships if row.year == year - 1), None)

    if last is None or last.revocation != MembershipRevocationEnum.NO:
        return None

    return year


async def due_renewal(
    db: AsyncSession,
    memberships: Sequence[_Year],
    today: date,
) -> DueRenewal | None:
    year = renews(memberships, today)

    if year is None:
        return None

    fees = await renewal_fees(db, year)

    return DueRenewal(
        year=year,
        membership_cents=fees.membership_cents,
        insurance_cents=fees.insurance_cents,
        until=last_day(year),
    )


def _refused(code: int, text: Bilingual) -> HTTPException:
    return HTTPException(status_code=code, detail=text.for_request())


def renewals_paid(
    memberships: Sequence[Membership],
    fees: Sequence[MembershipFee],
) -> list[tuple[MembershipFee, MembershipFee]]:
    """Each January's renewal: the year's two fees, paid together."""
    starts = {row.year: row.start_date for row in memberships}
    by_kind = {(fee.year, fee.kind): fee for fee in fees if fee.paid_on is not None}
    found: list[tuple[MembershipFee, MembershipFee]] = []

    for year in sorted(starts):
        membership = by_kind.get((year, MembershipFeeKindEnum.MEMBERSHIP))
        insurance = by_kind.get((year, MembershipFeeKindEnum.INSURANCE))

        if (
            membership is not None
            and insurance is not None
            and membership.paid_on is not None
            and membership.paid_on == insurance.paid_on
            and membership.paid_on <= last_day(year)
            and year - 1 in starts
            and starts[year] == date(year, 1, 1)
        ):
            found.append((membership, insurance))

    return found


def revocable(
    memberships: Sequence[Membership],
    fees: Sequence[MembershipFee],
    today: date,
) -> tuple[MembershipFee, MembershipFee] | None:
    """This January's renewal, revoked whole while January can renew it again."""
    year = window_year(today)
    kept = [
        row for row in memberships if row.revocation == MembershipRevocationEnum.NO
    ]

    return next(
        (pair for pair in renewals_paid(kept, fees) if pair[0].year == year),
        None,
    )


def renewal_to_revoke(
    member: Member,
    fees: Sequence[MembershipFee],
    fee_id: int,
    today: date,
) -> tuple[MembershipFee, MembershipFee]:
    pair = revocable(member.memberships, fees, today)

    if pair is None or fee_id not in {fee.id for fee in pair}:
        raise _refused(status.HTTP_409_CONFLICT, _NOT_REVOCABLE_ERROR)

    return pair


async def revoke_renewal(
    db: AsyncSession,
    member: Member,
    pair: tuple[MembershipFee, MembershipFee],
    now: datetime,
) -> None:
    """The year undone with its two fees: it is to renew again."""
    for fee in pair:
        await db.delete(fee)

    for membership in member.memberships:
        if membership.year == pair[0].year:
            await db.delete(membership)

    member.updated_at = now
    await db.flush()
    await db.refresh(member, ["memberships"])


async def renew_year(
    db: AsyncSession,
    tax_code: str,
    *,
    membership_cents: int,
    insurance_cents: int,
    payment: PaymentData,
    now: datetime,
) -> list[MembershipFee]:
    """The new year from 1 January and both its fees, paid whole."""
    today = now.date()
    member = await db.scalar(
        select(Member)
        .options(selectinload(Member.memberships))
        .where(Member.tax_code == tax_code),
    )

    if member is None:
        raise _refused(status.HTTP_404_NOT_FOUND, _NOT_A_MEMBER_ERROR)

    year = renews(member.memberships, today)

    if window_year(today) is None:
        raise _refused(status.HTTP_409_CONFLICT, _CLOSED_ERROR)

    if year is None:
        raise _refused(status.HTTP_409_CONFLICT, _NOTHING_TO_RENEW_ERROR)

    if payment.paid_on > today:
        raise _refused(status.HTTP_400_BAD_REQUEST, _PAID_IN_FUTURE_ERROR)

    recorded = await db.scalar(
        select(MembershipFee.id)
        .where(MembershipFee.member_tax_code == tax_code, MembershipFee.year == year)
        .limit(1),
    )

    if recorded is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=_FEES_RECORDED_ERROR.for_request().format(year=year),
        )

    # Into the loaded rows too: the reminders read the member from them.
    member.memberships.append(
        Membership(
            member_tax_code=tax_code,
            year=year,
            start_date=date(year, 1, 1),
            end_date=date(year, 12, 31),
            renewal_period_days=RENEWAL_PERIOD_DAYS,
        )
    )
    other = (
        payment.payment_method_other
        if payment.payment_method == PaymentMethodEnum.OTHER
        else None
    )
    fees = [
        MembershipFee(
            member_tax_code=tax_code,
            year=year,
            kind=kind,
            amount_cents=cents,
            paid_on=payment.paid_on,
            payment_method=payment.payment_method,
            payment_method_other=other,
        )
        for kind, cents in (
            (MembershipFeeKindEnum.MEMBERSHIP, membership_cents),
            (MembershipFeeKindEnum.INSURANCE, insurance_cents),
        )
    ]
    db.add_all(fees)
    member.updated_at = now
    await db.flush()

    return fees


# Paid in the app: at the renewal's amounts, as the payer saw them.
async def renew_in_app(
    db: AsyncSession,
    tax_code: str,
    payment: PaymentData,
    now: datetime,
) -> list[MembershipFee]:
    fees = await renewal_fees(db, now.year)

    return await renew_year(
        db,
        tax_code,
        membership_cents=fees.membership_cents,
        insurance_cents=fees.insurance_cents,
        payment=payment,
        now=now,
    )


# In January, whoever has a year to renew renews it here, from 1 January: never
# by a new enrolment from another day.
def refuse_enrolment_in_january(
    memberships: Sequence[_Year],
    today: date,
) -> None:
    if renews(memberships, today) is not None:
        raise _refused(status.HTTP_409_CONFLICT, IN_JANUARY_ERROR)


async def renewals(db: AsyncSession, year: int) -> list[RenewalRow]:
    """Everyone enrolled the year before, renewed or not."""
    members = list(
        await db.scalars(
            select(Member)
            .options(selectinload(Member.memberships))
            .join(Membership, Membership.member_tax_code == Member.tax_code)
            .where(
                Membership.year == year - 1,
                Membership.revocation == MembershipRevocationEnum.NO,
            )
        )
    )
    codes = [member.tax_code for member in members]

    if not codes:
        return []

    people = {
        person.tax_code: person
        for person in await db.scalars(select(Person).where(Person.tax_code.in_(codes)))
    }
    fees: dict[tuple[str, MembershipFeeKindEnum], MembershipFee] = {
        (fee.member_tax_code, fee.kind): fee
        for fee in await db.scalars(
            select(MembershipFee).where(
                MembershipFee.member_tax_code.in_(codes),
                MembershipFee.year == year,
            )
        )
    }
    standard = await renewal_fees(db, year)
    roles = await roles_of(db, codes)
    rows: list[RenewalRow] = []

    for member in members:
        person = people.get(member.tax_code)

        if person is None:
            continue

        enrolled = next((row for row in member.memberships if row.year == year), None)
        renewed = enrolled is not None and enrolled.start_date <= last_day(year)
        membership = fees.get((member.tax_code, MembershipFeeKindEnum.MEMBERSHIP))
        insurance = fees.get((member.tax_code, MembershipFeeKindEnum.INSURANCE))
        paid = membership if membership is not None else insurance
        rows.append(
            RenewalRow(
                tax_code=member.tax_code,
                first_name=person.first_name,
                last_name=person.last_name,
                roles=roles.get(member.tax_code, ()),
                renewed=renewed,
                membership_cents=(
                    membership.amount_cents
                    if renewed and membership is not None
                    else standard.membership_cents
                ),
                insurance_cents=(
                    insurance.amount_cents
                    if renewed and insurance is not None
                    else standard.insurance_cents
                ),
                paid_on=paid.paid_on if renewed and paid is not None else None,
                payment_method=(
                    paid.payment_method if renewed and paid is not None else None
                ),
                payment_method_other=(
                    paid.payment_method_other if renewed and paid is not None else None
                ),
                enrolled_again_on=(
                    enrolled.start_date
                    if enrolled is not None and not renewed
                    else None
                ),
            )
        )

    rows.sort(key=lambda row: (row.last_name.lower(), row.first_name.lower()))

    return rows
