from collections.abc import Sequence
from datetime import date
from typing import Final, Protocol

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.member import PaymentMethodEnum
from app.models.membership_fee import MembershipFee, MembershipFeeKindEnum
from app.schemas.membership_fees import WizardFeesData
from app.schemas.student_payments import PaymentData
from app.services.annual_renewal import window_year
from app.services.bilingual import Bilingual
from app.services.membership_window import lapse_day
from app.services.payment_balances import balances_after, drop_balances

FEES_NOW_ERROR: Final[Bilingual] = Bilingual(
    "Iscrizione e assicurazione si pagano subito e per intero.",
    "The enrolment and the insurance are paid at once and in full.",
)
_FEE_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Quota non trovata.",
    "Fee not found.",
)
_FEE_PAID_ERROR: Final[Bilingual] = Bilingual(
    "Questa voce è già pagata.",
    "This fee is already paid.",
)
_FEE_NOT_PAID_ERROR: Final[Bilingual] = Bilingual(
    "Questa voce non è pagata.",
    "This fee is not paid.",
)
_PAID_IN_FUTURE_ERROR: Final[Bilingual] = Bilingual(
    "La data del pagamento è nel futuro.",
    "The payment date is in the future.",
)
_THIS_YEARS_FEE_ERROR: Final[Bilingual] = Bilingual(
    "Le quote dell'anno in corso fanno parte dell'iscrizione: "
    "il pagamento non si può revocare.",
    "This year's fees are part of the enrolment: their payment cannot be revoked.",
)

# The order the history and the wizard list them in.
FEE_KINDS: Final[tuple[MembershipFeeKindEnum, ...]] = (
    MembershipFeeKindEnum.MEMBERSHIP,
    MembershipFeeKindEnum.INSURANCE,
)


class _Membership(Protocol):
    @property
    def year(self) -> int: ...

    @property
    def end_date(self) -> date: ...

    @property
    def renewal_period_days(self) -> int: ...


# The register's rule on rows not saved yet: the newest one, still in its window.
def enrolled_year(memberships: Sequence[_Membership], today: date) -> int | None:
    if not memberships:
        return None

    latest = max(memberships, key=lambda row: row.year)
    lapses_on = lapse_day(latest.end_date, latest.renewal_period_days)

    return latest.year if lapses_on > today else None


def first_fees(
    tax_code: str,
    year: int,
    data: WizardFeesData,
    method: PaymentMethodEnum,
    method_other: str | None,
    today: date,
) -> list[MembershipFee]:
    """A member's fees of the year, paid now; callers refuse them unpaid."""
    fees: list[MembershipFee] = []
    other = method_other if method == PaymentMethodEnum.OTHER else None

    for kind, fee in (
        (MembershipFeeKindEnum.MEMBERSHIP, data.membership),
        (MembershipFeeKindEnum.INSURANCE, data.insurance),
    ):
        fees.append(
            MembershipFee(
                member_tax_code=tax_code,
                year=year,
                kind=kind,
                amount_cents=fee.amount_cents,
                paid_on=today if fee.paid else None,
                payment_method=method if fee.paid else None,
                payment_method_other=other if fee.paid else None,
            )
        )

    return fees


async def member_fees(db: AsyncSession, tax_code: str) -> list[MembershipFee]:
    rows = await db.scalars(
        select(MembershipFee).where(MembershipFee.member_tax_code == tax_code),
    )

    return sorted(rows, key=lambda row: (row.year, FEE_KINDS.index(row.kind)))


async def _fee_of(db: AsyncSession, tax_code: str, fee_id: int) -> MembershipFee:
    fee = await db.get(MembershipFee, fee_id)

    if fee is None or fee.member_tax_code != tax_code:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=_FEE_NOT_FOUND_ERROR.for_request(),
        )

    return fee


async def settle_fee(
    db: AsyncSession,
    tax_code: str,
    fee_id: int,
    data: PaymentData,
    today: date,
) -> MembershipFee:
    """An owed fee paid, always whole."""
    fee = await _fee_of(db, tax_code, fee_id)

    if fee.paid_on is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=_FEE_PAID_ERROR.for_request(),
        )

    if data.paid_on > today:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=_PAID_IN_FUTURE_ERROR.for_request(),
        )

    fee.paid_on = data.paid_on
    fee.payment_method = data.payment_method
    fee.payment_method_other = (
        data.payment_method_other
        if data.payment_method == PaymentMethodEnum.OTHER
        else None
    )
    await db.flush()

    return fee


# No one is enrolled without the year's fees paid: those stay paid, and so do the
# last year's while January can still renew it.
def refuse_revoking_this_year(fee: MembershipFee, today: date) -> None:
    if fee.year == today.year or window_year(today) == fee.year + 1:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=_THIS_YEARS_FEE_ERROR.for_request(),
        )


# A fee of a past year paid by mistake: owed again.
async def cancel_fee_payment(
    db: AsyncSession,
    tax_code: str,
    fee_id: int,
    today: date,
) -> MembershipFee:
    fee = await _fee_of(db, tax_code, fee_id)

    if fee.paid_on is None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=_FEE_NOT_PAID_ERROR.for_request(),
        )

    refuse_revoking_this_year(fee, today)
    await drop_balances(db, await balances_after(db, fee_id=fee.id))

    fee.paid_on = None
    fee.payment_method = None
    fee.payment_method_other = None
    fee.paid_cents = None
    fee.online_payment_id = None
    await db.flush()

    return fee
