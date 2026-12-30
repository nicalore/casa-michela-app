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
from app.services.bilingual import Bilingual
from app.services.membership_window import lapse_day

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
_PAID_IN_FUTURE_ERROR: Final[Bilingual] = Bilingual(
    "La data del pagamento è nel futuro.",
    "The payment date is in the future.",
)
_TOGETHER_ERROR: Final[Bilingual] = Bilingual(
    "Iscrizione e assicurazione si pagano insieme.",
    "Enrolment and insurance are paid together.",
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


async def owed_with(
    db: AsyncSession,
    tax_code: str,
    fee_ids: Sequence[int],
) -> list[int]:
    """These fees and the others owed of their years."""
    years = {(await _fee_of(db, tax_code, fee_id)).year for fee_id in fee_ids}

    return [
        *fee_ids,
        *(
            fee.id
            for fee in await member_fees(db, tax_code)
            if fee.paid_on is None and fee.year in years and fee.id not in fee_ids
        ),
    ]


# The enrolment and the insurance of a year are owed, and paid, together.
async def refuse_apart(
    db: AsyncSession,
    tax_code: str,
    fee_ids: Sequence[int],
) -> None:
    if len(await owed_with(db, tax_code, fee_ids)) > len(fee_ids):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=_TOGETHER_ERROR.for_request(),
        )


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
