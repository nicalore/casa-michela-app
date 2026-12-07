from typing import Annotated

from fastapi import APIRouter, Depends

from app.api.dependencies import DbSession
from app.api.rbac import IdentityContext, require_role
from app.core.booking_window import today_in_rome
from app.schemas.annual_renewals import RenewalRowResponse, RenewalsResponse
from app.services.annual_renewal import last_day, renewals, window_year

router = APIRouter(prefix="/accounting/renewals", tags=["accounting"])

Admin = Annotated[IdentityContext, Depends(require_role("ADMIN"))]


# January: whoever was enrolled last year, renewed or not.
@router.get("/", response_model=RenewalsResponse)
async def annual_renewals(db: DbSession, _: Admin) -> RenewalsResponse:
    today = today_in_rome()
    year, rows = await renewals(db, today)

    return RenewalsResponse(
        year=year,
        open=window_year(today) is not None,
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
            )
            for row in rows
        ],
    )
