from datetime import date
from typing import Annotated

from fastapi import APIRouter, Depends
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.dependencies import DbSession
from app.api.rbac import IdentityContext, require_role
from app.core.booking_window import today_in_rome
from app.models.study_program import EducationLevelEnum
from app.schemas.standard_tariffs import (
    AnnualFeesData,
    RenewalFeesResponse,
    StandardTariffData,
    StandardTariffResponse,
    StandardTariffsResponse,
)
from app.services import standard_tariffs as service
from app.services.annual_renewal import last_day, window_year

router = APIRouter(prefix="/standard-tariffs", tags=["standard-tariffs"])

Admin = Annotated[IdentityContext, Depends(require_role("ADMIN"))]


async def _renewal_fees(db: AsyncSession, today: date) -> RenewalFeesResponse | None:
    year = window_year(today)

    if year is None:
        return None

    fees = await service.renewal_fees(db, year)

    return RenewalFeesResponse(
        membership_cents=fees.membership_cents,
        insurance_cents=fees.insurance_cents,
        until=last_day(year),
    )


async def _response(db: AsyncSession) -> StandardTariffsResponse:
    today = today_in_rome()
    fees = await service.annual_fees(db, today)

    return StandardTariffsResponse(
        levels=[
            StandardTariffResponse(
                level=row.level,
                hourly_enabled=row.hourly_enabled,
                hourly_cents=row.hourly_cents,
                package_enabled=row.package_enabled,
                package_cents=row.package_cents,
                package_hours=row.package_hours,
                monthly_enabled=row.monthly_enabled,
                monthly_cents=row.monthly_cents,
                weekend_online_cents=row.weekend_online_cents,
            )
            for row in await service.standard_tariffs(db)
        ],
        fees=AnnualFeesData(
            membership_cents=fees.membership_cents,
            insurance_cents=fees.insurance_cents,
        ),
        renewal_fees=await _renewal_fees(db, today),
    )


@router.get("/", response_model=StandardTariffsResponse)
async def standard_tariffs(db: DbSession, _: Admin) -> StandardTariffsResponse:
    return await _response(db)


@router.put("/levels/{level}", response_model=StandardTariffsResponse)
async def update_level(
    level: EducationLevelEnum,
    payload: StandardTariffData,
    db: DbSession,
    _: Admin,
) -> StandardTariffsResponse:
    await service.update_standard_tariff(db, level, payload)
    await db.commit()

    return await _response(db)


@router.put("/fees", response_model=StandardTariffsResponse)
async def update_fees(
    payload: AnnualFeesData,
    db: DbSession,
    _: Admin,
) -> StandardTariffsResponse:
    await service.update_annual_fees(db, payload, today_in_rome())
    await db.commit()

    return await _response(db)
