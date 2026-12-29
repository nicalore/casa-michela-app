from typing import Annotated, Final

from fastapi import APIRouter, Depends, HTTPException, Query, status

from app.api.dependencies import DbSession
from app.api.rbac import IdentityContext, require_role
from app.core.booking_window import today_in_rome
from app.core.i18n import tr
from app.schemas.annual_renewals import RenewalRowResponse, RenewalsResponse
from app.services.annual_renewal import last_day, renewals, window_year

router = APIRouter(prefix="/accounting/renewals", tags=["accounting"])

Admin = Annotated[IdentityContext, Depends(require_role("ADMIN"))]


_FUTURE_YEAR_ERROR: Final[tuple[str, str]] = (
    "L'anno non è ancora iniziato",
    "The year hasn't started yet",
)


# Whoever was enrolled the year before, renewed or not; this year by default.
@router.get("/", response_model=RenewalsResponse)
async def annual_renewals(
    db: DbSession,
    _: Admin,
    year: Annotated[int | None, Query(ge=2000, le=2100)] = None,
) -> RenewalsResponse:
    today = today_in_rome()
    year = year if year is not None else today.year

    if year > today.year:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_FUTURE_YEAR_ERROR),
        )

    rows = await renewals(db, year)

    return RenewalsResponse(
        year=year,
        open=window_year(today) == year,
        until=last_day(year),
        rows=[
            RenewalRowResponse(
                tax_code=row.tax_code,
                first_name=row.first_name,
                last_name=row.last_name,
                roles=list(row.roles),  # type: ignore[arg-type]
                renewed=row.renewed,
                membership_cents=row.membership_cents,
                insurance_cents=row.insurance_cents,
                paid_on=row.paid_on,
                payment_method=row.payment_method,
                payment_method_other=row.payment_method_other,
                enrolled_again_on=row.enrolled_again_on,
            )
            for row in rows
        ],
    )
