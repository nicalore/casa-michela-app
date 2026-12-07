from typing import Annotated, Final

from fastapi import (
    APIRouter,
    BackgroundTasks,
    Depends,
    HTTPException,
    Path,
    Request,
    status,
)
from sqlalchemy import func, select

from app.api.dependencies import DbSession
from app.api.rbac import IdentityContext, require_role
from app.core.booking_window import now_in_rome
from app.models.membership_fee import MembershipFee
from app.models.online_payment import OnlinePayment, OnlinePaymentStateEnum
from app.schemas.student_payments import OnlinePaymentResponse
from app.services import online_payments, push
from app.services.bilingual import Bilingual

router = APIRouter(prefix="/online-payments", tags=["online-payments"])

# Must match PersonRefsMiddleware's untouched path: Stripe signs the raw body.
WEBHOOK_PATH: Final[str] = "/online-payments/stripe-webhook"

# Any member paying their own renewal; _followed lets in only the payer or an admin.
Follower = Annotated[
    IdentityContext,
    Depends(require_role("ADMIN", "PARENT", "STUDENT", "TEACHER", "PSYCHOLOGIST")),
]

RowId = Annotated[int, Path(ge=1, le=2**31 - 1)]

_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Pagamento non trovato.",
    "Payment not found.",
)

_BAD_SIGNATURE: Final[str] = "Invalid signature"


# Whoever started it, or an administrator.
async def _followed(
    db: DbSession,
    payment_id: int,
    identity: IdentityContext,
) -> OnlinePayment:
    row = await db.get(OnlinePayment, payment_id)
    own = row is not None and row.payer_tax_code == identity.tax_code

    if row is None or not (identity.is_admin or own):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=_NOT_FOUND_ERROR.for_request(),
        )

    return row


async def _out(db: DbSession, row: OnlinePayment) -> OnlinePaymentResponse:
    renewed = None

    # The year's two fees it recorded, if it carried them.
    if row.state == OnlinePaymentStateEnum.PAID and row.choice.get("annual_renewal"):
        renewed = await db.scalar(
            select(func.max(MembershipFee.year)).where(
                MembershipFee.online_payment_id == row.id,
            ),
        )

    return OnlinePaymentResponse(
        id=row.id,
        state=row.state.value,
        tax_code=row.member_tax_code,
        unblocked_bookings=row.unblocked_bookings,
        renewed_year=renewed,
    )


# Asked by the app while the page is open: recorded as soon as it is paid.
@router.get("/{payment_id}", response_model=OnlinePaymentResponse)
async def online_payment(
    payment_id: RowId,
    db: DbSession,
    identity: Follower,
    background: BackgroundTasks,
) -> OnlinePaymentResponse:
    row = await _followed(db, payment_id, identity)
    await online_payments.sync(db, row, now_in_rome(), close=False)
    await db.commit()
    background.add_task(push.deliver, push.queued(db))

    return await _out(db, row)


# Back from Stripe: paid, or the page is closed for good.
@router.post("/{payment_id}/close", response_model=OnlinePaymentResponse)
async def close_online_payment(
    payment_id: RowId,
    db: DbSession,
    identity: Follower,
    background: BackgroundTasks,
) -> OnlinePaymentResponse:
    row = await _followed(db, payment_id, identity)
    await online_payments.sync(db, row, now_in_rome(), close=True)
    await db.commit()
    background.add_task(push.deliver, push.queued(db))

    return await _out(db, row)


@router.post("/stripe-webhook", include_in_schema=False)
async def stripe_webhook(
    request: Request,
    db: DbSession,
    background: BackgroundTasks,
) -> dict[str, bool]:
    event = online_payments.event_of(
        await request.body(),
        request.headers.get("stripe-signature"),
    )

    if event is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=_BAD_SIGNATURE,
        )

    await online_payments.handle_event(db, event, now_in_rome())
    await db.commit()
    background.add_task(push.deliver, push.queued(db))

    return {"received": True}
