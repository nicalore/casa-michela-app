from collections.abc import Collection
from datetime import datetime

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.models.member import Member
from app.services import annual_renewal
from app.services.membership_fees import member_fees
from app.services.opening_state import agree_from, collaborating, pupil_starts
from app.services.payment_balances import member_balances, owed_cents
from app.services.student_hours import hours_to_confirm
from app.services.student_payments import (
    current_tariff_kinds,
    student_payment_status,
)


async def with_something_to_pay(
    db: AsyncSession,
    tax_codes: Collection[str],
    now: datetime,
) -> set[str]:
    """Whom the payment window has something for: who can buy always finds it, the
    others only while they owe."""
    codes = list(tax_codes)
    kinds = await current_tariff_kinds(db, codes, now.date())
    starts = await pupil_starts(db, codes)
    waiting = await agree_from(db, codes)
    found = {
        code
        for code in await collaborating(db, codes)
        if code in kinds and code not in waiting and not starts[code].pending
    }

    for code in codes:
        if code not in found and await _owes(db, code, now):
            found.add(code)

    return found


async def _owes(db: AsyncSession, tax_code: str, now: datetime) -> bool:
    fees = await member_fees(db, tax_code)

    if owed_cents(fees, await member_balances(db, tax_code)):
        return True

    member = await db.scalar(
        select(Member)
        .options(selectinload(Member.memberships))
        .where(Member.tax_code == tax_code),
    )

    if member is not None and await annual_renewal.due_renewal(
        db,
        member.memberships,
        now.date(),
    ):
        return True

    account = await student_payment_status(
        db,
        tax_code,
        now,
        to_confirm=await hours_to_confirm(db, tax_code, now),
    )

    # Hours wait for the initial set-up.
    return (
        account.status is not None
        and account.opening != "PENDING"
        and account.status.due_cents > 0
    )
