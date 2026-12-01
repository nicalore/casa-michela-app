from fastapi import APIRouter, BackgroundTasks, Depends, status

from app.api.dependencies import DbSession
from app.api.rbac import CurrentIdentity, require_role
from app.core.booking_window import now_in_rome
from app.schemas.re_enrollment import ReEnrollmentPayload
from app.services import bookings_block, payment_notices, push
from app.services.accounting_lock import lock_account
from app.services.re_enrollment import re_enroll

router = APIRouter(
    prefix="/people/{tax_code}/re-enrollment",
    tags=["people"],
    dependencies=[Depends(require_role("ADMIN"))],
)


# The year in course, its fees and, for a pupil, the tariff: all or nothing.
@router.post("", status_code=status.HTTP_204_NO_CONTENT)
async def re_enroll_person(
    tax_code: str,
    payload: ReEnrollmentPayload,
    db: DbSession,
    identity: CurrentIdentity,
    background: BackgroundTasks,
) -> None:
    await lock_account(db, tax_code.upper())
    before = await payment_notices.paid_items(db, tax_code.upper())

    # A refusal halfway leaves nothing behind.
    async with db.begin_nested():
        await re_enroll(db, tax_code.upper(), payload, now_in_rome())

    await payment_notices.payment_recorded(
        db,
        tax_code.upper(),
        before,
        by=identity.tax_code,
    )

    # Paid back into order, a blocked pupil's bookings unblock.
    told = await bookings_block.reopen_if_in_order(
        db,
        tax_code.upper(),
        now_in_rome(),
        by=identity.tax_code,
    )
    await db.commit()
    background.add_task(
        push.deliver,
        push.joined([push.queued(db), *([told] if told is not None else [])]),
    )

