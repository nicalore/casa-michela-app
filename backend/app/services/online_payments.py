"""Payments made by families on Stripe's hosted Checkout page."""

import logging
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from functools import lru_cache
from typing import Any, Final

import stripe
from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.core.fake_today import real
from app.core.i18n import ENGLISH, request_language
from app.core.labels import ENGLISH_MONTH_NAMES, MONTH_NAMES
from app.models.member import Member, PaymentMethodEnum
from app.models.membership_fee import MembershipFee, MembershipFeeKindEnum
from app.models.online_payment import OnlinePayment, OnlinePaymentStateEnum
from app.models.payment_balance import PaymentBalance
from app.models.student_payment import (
    HoursKindEnum,
    StudentPayment,
    StudentPaymentKindEnum,
)
from app.models.student_tariff import TariffKindEnum
from app.schemas.student_payments import (
    AheadData,
    CheckoutData,
    PaymentData,
    RenewalData,
    SettlementData,
)
from app.services import (
    annual_renewal,
    annual_renewal_notices,
    bookings_block,
    in_app_payment_notices,
    payment_notices,
    push,
    renewal_reminders,
)
from app.services import student_payments as payments_service
from app.services.accounting_lock import lock_account
from app.services.bilingual import Bilingual
from app.services.membership_fees import refuse_apart, settle_fee
from app.services.payment_balances import balance_origin, balance_title, settle_balance
from app.services.role_service import RoleService
from app.services.student_payments import PaymentStatus, student_payment_status

logger = logging.getLogger(__name__)

# Stripe takes no less than 30 minutes; the extra one absorbs clock drift.
_SESSION_LIFETIME: Final[timedelta] = timedelta(minutes=31)

_CURRENCY: Final[str] = "eur"

# The page the phone app opens Stripe from, which it closes once paid.
_APP_RETURN_PAGE: Final[str] = "/pagamento.html"

_HOURS_TITLES: Final[dict[HoursKindEnum, Bilingual]] = {
    HoursKindEnum.HOURLY: Bilingual("Ore svolte", "Hours done"),
    HoursKindEnum.WEEKEND_ONLINE: Bilingual(
        "Ore online nel weekend",
        "Online hours at the weekend",
    ),
}

_FEE_NAMES: Final[dict[MembershipFeeKindEnum, Bilingual]] = {
    MembershipFeeKindEnum.MEMBERSHIP: Bilingual("Iscrizione", "Enrolment"),
    MembershipFeeKindEnum.INSURANCE: Bilingual("Assicurazione", "Insurance"),
}

_UNAVAILABLE_ERROR: Final[Bilingual] = Bilingual(
    "I pagamenti in App non sono disponibili.",
    "In-app payments are not available.",
)

_STRIPE_ERROR: Final[Bilingual] = Bilingual(
    "Non è stato possibile aprire il pagamento. Riprova più tardi.",
    "Couldn't open the payment. Please try again later.",
)

_REFUND_ERROR: Final[Bilingual] = Bilingual(
    "Non è stato possibile rimborsare il pagamento. Riprova più tardi.",
    "Couldn't refund the payment. Please try again later.",
)

_LIVE: Final[frozenset[OnlinePaymentStateEnum]] = frozenset(
    {OnlinePaymentStateEnum.OPEN, OnlinePaymentStateEnum.PROCESSING}
)


@dataclass(frozen=True, slots=True)
class Item:
    name: str
    cents: int


class _NotAsPaid(Exception):
    """What was paid can no longer be recorded as it was chosen."""


@lru_cache(maxsize=1)
def _client_for(key: str) -> stripe.StripeClient:
    return stripe.StripeClient(key, http_client=stripe.HTTPXClient())


def _client() -> stripe.StripeClient | None:
    key = settings.stripe_secret_key

    return _client_for(key) if key else None


def available() -> bool:
    return bool(settings.stripe_secret_key)


def _unavailable() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
        detail=_UNAVAILABLE_ERROR.for_request(),
    )


def _stripe_failed() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_502_BAD_GATEWAY,
        detail=_STRIPE_ERROR.for_request(),
    )


def _hours_text(minutes: int) -> str:
    hours, rest = divmod(minutes, 60)

    if rest == 0:
        return f"{hours}h"

    return f"{hours}h {rest}m" if hours else f"{rest}m"


# "10 ore" when whole, "7h 30m" otherwise.
def _ahead_hours(minutes: int) -> Bilingual:
    if minutes % 60 != 0:
        return Bilingual(_hours_text(minutes), _hours_text(minutes))

    if minutes == 60:
        return Bilingual("1 ora", "1 hour")

    return Bilingual(f"{minutes // 60} ore", f"{minutes // 60} hours")


def _package_title(hours: int) -> Bilingual:
    if hours == 1:
        return Bilingual("Pacchetto di 1 ora", "Package of 1 hour")

    return Bilingual(f"Pacchetto di {hours} ore", f"Package of {hours} hours")


def _fee_title(month: date) -> Bilingual:
    return Bilingual(
        f"Quota di {MONTH_NAMES[month.month - 1]}",
        f"{ENGLISH_MONTH_NAMES[month.month - 1]} fee",
    )


def _ahead_title(minutes: int, *, weekend: bool) -> Bilingual:
    said = _ahead_hours(minutes)

    if weekend:
        return Bilingual(
            f"Anticipo di {said.it} online nel weekend",
            f"Advance of {said.en} online at the weekend",
        )

    return Bilingual(f"Anticipo di {said.it}", f"Advance of {said.en}")


def _bought_title(payment: StudentPayment) -> Bilingual:
    if payment.kind == StudentPaymentKindEnum.PACKAGE:
        return _package_title(payment.package_hours or 0)

    # A first fee waiting for a package to end has no month yet.
    if payment.month is None:
        return Bilingual("Quota mensile", "Monthly fee")

    return _fee_title(payment.month)


def _in_app(today: date) -> PaymentData:
    return PaymentData.model_construct(
        paid_on=today,
        payment_method=PaymentMethodEnum.IN_APP,
        payment_method_other=None,
    )


async def _current(
    db: AsyncSession,
    tax_code: str,
    now: datetime,
) -> PaymentStatus | None:
    return (await student_payment_status(db, tax_code, now)).status


# Paid after its page opened: whoever is no longer enrolled, or collaborating, buys
# nothing new, as the checkout already refuses; the payment goes back.
async def _refuse_lapsed(db: AsyncSession, tax_code: str) -> None:
    member = await db.scalar(
        select(Member)
        .options(selectinload(Member.memberships))
        .where(Member.tax_code == tax_code)
        .execution_options(populate_existing=True),
    )

    if not RoleService.is_enrolled(member) or (
        member is not None and not member.collaborating_active
    ):
        raise _NotAsPaid


# The line's own rate keeps each lesson's price, as the family saw it.
async def _line_rate(
    db: AsyncSession,
    tax_code: str,
    kind: HoursKindEnum,
    now: datetime,
) -> int:
    current = await _current(db, tax_code, now)
    line = current.line(kind) if current is not None else None

    # Settling refuses a missing line itself.
    return line.cents_per_hour if line is not None else 1


async def _record(
    db: AsyncSession,
    tax_code: str,
    choice: CheckoutData,
    now: datetime,
    *,
    fresh: bool,
    link: int | None = None,
) -> list[Item]:
    """The choice recorded as paid in the app; fresh: the window's figures checked.

    link: the online payment each item recorded comes from.
    """
    today = now.date()
    paid = _in_app(today)
    items: list[Item] = []
    recorded: list[StudentPayment | MembershipFee | PaymentBalance] = []

    # January's renewal: the new year's two fees, as two lines.
    if choice.annual_renewal:
        for fee in await annual_renewal.renew_in_app(db, tax_code, paid, now):
            name = f"{_FEE_NAMES[fee.kind].for_request()} {fee.year}"
            items.append(Item(name, fee.amount_cents))
            recorded.append(fee)

    # Hours first: a renewal or hours ahead bought after them take only what is left.
    for hours in choice.hours:
        payment = await payments_service.settle(
            db,
            tax_code,
            SettlementData.model_construct(
                hours_kind=hours.hours_kind,
                cents_per_hour=await _line_rate(db, tax_code, hours.hours_kind, now),
                days=hours.days,
                expected_minutes=hours.expected_minutes if fresh else None,
                payment=paid,
            ),
            now,
        )
        name = _HOURS_TITLES[hours.hours_kind].for_request()
        items.append(Item(name, payment.amount_cents))
        recorded.append(payment)

    # Balances whole: families never pay in part.
    for balance_id in choice.balance_ids:
        balance = await settle_balance(db, tax_code, balance_id, paid, today)
        name = balance_title(await balance_origin(db, balance)).for_request()
        items.append(Item(name, balance.amount_cents))
        recorded.append(balance)

    # Packages and months bought and not paid, whole.
    for payment_id in choice.purchase_ids:
        bought = await payments_service.unpaid_purchase(db, tax_code, payment_id)
        await payments_service.pay_purchase(db, bought, paid, today)
        items.append(Item(_bought_title(bought).for_request(), bought.amount_cents))
        recorded.append(bought)

    await refuse_apart(db, tax_code, choice.fee_ids)

    for fee_id in choice.fee_ids:
        fee = await settle_fee(db, tax_code, fee_id, paid, today)
        name = f"{_FEE_NAMES[fee.kind].for_request()} {fee.year}"
        items.append(Item(name, fee.amount_cents))
        recorded.append(fee)

    if choice.buys and link is not None:
        await _refuse_lapsed(db, tax_code)

    # Refused without a tariff, as an administrator's purchase is.
    current = (
        await payments_service.running(db, tax_code, now) if choice.buys else None
    )

    if choice.renewal_months and current is not None:
        for fee_bought in await payments_service.buy_months(
            db,
            tax_code,
            choice.renewal_months,
            current.amount_cents,
            paid,
            now,
        ):
            name = _bought_title(fee_bought).for_request()
            items.append(Item(name, fee_bought.amount_cents))
            recorded.append(fee_bought)

    elif choice.renewal and current is not None:
        package = current.tariff.kind == TariffKindEnum.PACKAGE
        payment = await payments_service.renew(
            db,
            tax_code,
            RenewalData.model_construct(
                amount_cents=current.amount_cents,
                package_hours=current.package_hours if package else None,
                payment=paid,
            ),
            now,
        )
        items.append(Item(_bought_title(payment).for_request(), payment.amount_cents))
        recorded.append(payment)

    if choice.ahead_minutes and current is not None:
        payment = await payments_service.pay_ahead(
            db,
            tax_code,
            AheadData.model_construct(
                minutes=choice.ahead_minutes,
                cents_per_hour=current.amount_cents,
                weekend_online=False,
                payment=paid,
            ),
            now,
        )
        name = _ahead_title(choice.ahead_minutes, weekend=False).for_request()
        items.append(Item(name, payment.amount_cents))
        recorded.append(payment)

    if choice.weekend_ahead_minutes and current is not None:
        payment = await payments_service.pay_ahead(
            db,
            tax_code,
            AheadData.model_construct(
                minutes=choice.weekend_ahead_minutes,
                cents_per_hour=1,
                weekend_online=True,
                payment=paid,
            ),
            now,
        )
        name = _ahead_title(choice.weekend_ahead_minutes, weekend=True).for_request()
        items.append(Item(name, payment.amount_cents))
        recorded.append(payment)

    if link is not None:
        for item in recorded:
            item.online_payment_id = link

        await db.flush()

    return items


# What the choice costs, as recording it would price it; nothing is kept.
async def priced(
    db: AsyncSession,
    tax_code: str,
    choice: CheckoutData,
    now: datetime,
) -> list[Item]:
    nested = await db.begin_nested()

    try:
        return await _record(db, tax_code, choice, now, fresh=True)

    finally:
        await nested.rollback()


def _return_urls(row: OnlinePayment, choice: CheckoutData, home: str) -> dict[str, str]:
    base = settings.frontend_url.rstrip("/")

    if choice.return_to == "APP":
        page = f"{base}{_APP_RETURN_PAGE}?online={row.id}"

        return {
            "success_url": f"{page}&paid=1",
            "cancel_url": page,
        }

    page = f"{base}{home}?online={row.id}"

    return {"success_url": page, "cancel_url": page}


async def start_checkout(
    db: AsyncSession,
    *,
    tax_code: str,
    payer_tax_code: str,
    payer_email: str | None,
    pupil_name: str,
    home: str,
    choice: CheckoutData,
    now: datetime,
) -> tuple[OnlinePayment, str]:
    """A Stripe page for the choice; the caller holds the account's lock."""
    client = _client()

    if client is None:
        raise _unavailable()

    # A page left open earlier, maybe paid meanwhile, goes first.
    await close_open(db, tax_code, now)

    items = await priced(db, tax_code, choice, now)
    expires_at = now + _SESSION_LIFETIME
    row = OnlinePayment(
        member_tax_code=tax_code,
        payer_tax_code=payer_tax_code,
        state=OnlinePaymentStateEnum.OPEN,
        amount_cents=sum(item.cents for item in items),
        choice=choice.model_dump(mode="json"),
        expires_at=expires_at,
    )
    db.add(row)
    await db.flush()

    reference = str(row.id)
    params: dict[str, Any] = {
        "mode": "payment",
        "ui_mode": "hosted_page",
        "line_items": [
            {
                "quantity": 1,
                "price_data": {
                    "currency": _CURRENCY,
                    "unit_amount": item.cents,
                    "product_data": {"name": item.name, "description": pupil_name},
                },
            }
            for item in items
        ],
        "locale": "en" if request_language() == ENGLISH else "it",
        "client_reference_id": reference,
        "metadata": {"online_payment_id": reference},
        "payment_intent_data": {"metadata": {"online_payment_id": reference}},
        "expires_at": int(real(expires_at).timestamp()),
        **_return_urls(row, choice, home),
    }

    if payer_email:
        params["customer_email"] = payer_email

    try:
        sessions = client.v1.checkout.sessions
        session = await sessions.create_async(params=params)  # type: ignore[arg-type]

    except stripe.StripeError as error:
        logger.warning("Stripe refused a checkout session: %s", error)

        raise _stripe_failed() from error

    if session.url is None:
        raise _stripe_failed()

    row.session_id = session.id
    await db.flush()

    return row, session.url


def _intent_id(session: dict[str, Any]) -> str | None:
    intent = session.get("payment_intent")

    if intent is None or isinstance(intent, str):
        return intent

    return intent.get("id")


async def _refund(payment_intent_id: str | None) -> None:
    client = _client()

    if client is None or payment_intent_id is None:
        raise _unavailable()

    await client.v1.refunds.create_async(
        params={"payment_intent": payment_intent_id},
        options={"idempotency_key": f"refund-{payment_intent_id}"},
    )


# Back in order, the bookings unblock; the payer reads it on coming back. Apart in
# a savepoint: a failure here leaves the payment recorded and the block for an
# administrator to lift.
async def _reopen_bookings(
    db: AsyncSession,
    row: OnlinePayment,
    now: datetime,
) -> None:
    row_id = row.id
    tax_code = row.member_tax_code
    payer = row.payer_tax_code

    try:
        async with db.begin_nested():
            told = await bookings_block.reopen_if_in_order(
                db,
                tax_code,
                now,
                payer=payer,
            )

    except Exception:
        logger.exception("Payment %s recorded, bookings not unblocked", row_id)

        return

    if told is not None:
        row.unblocked_bookings = True
        push.queue(db, told)


async def _fulfil(
    db: AsyncSession,
    row: OnlinePayment,
    session: dict[str, Any],
    now: datetime,
) -> None:
    """Recorded as chosen, or given back when that is no longer possible."""
    intent = _intent_id(session)
    row_id = row.id
    row.payment_intent_id = intent
    choice = CheckoutData.model_validate(row.choice)
    nested = await db.begin_nested()

    try:
        items = await _record(
            db,
            row.member_tax_code,
            choice,
            now,
            fresh=False,
            link=row_id,
        )

        if sum(item.cents for item in items) != session.get("amount_total"):
            raise _NotAsPaid

        await nested.commit()
        row.state = OnlinePaymentStateEnum.PAID

        await _reopen_bookings(db, row, now)
        await renewal_reminders.after_payment(db, row.member_tax_code, now)
        await annual_renewal_notices.after_renewal(db, row.member_tax_code, now)
        await payment_notices.paid_in_app(
            db,
            row.member_tax_code,
            row_id,
            payer=row.payer_tax_code,
        )
        await in_app_payment_notices.paid_in_app(db, row)

    # A rolled-back savepoint expires what it changed: nothing is read after it.
    except (HTTPException, _NotAsPaid):
        await nested.rollback()
        logger.warning("Online payment %s no longer recordable: refunded", row_id)
        await _refund(intent)
        row.state = OnlinePaymentStateEnum.REFUNDED

    row.closed_at = now


async def follow(
    db: AsyncSession,
    row: OnlinePayment,
    session: dict[str, Any],
    now: datetime,
    *,
    failed: bool = False,
) -> None:
    """The row brought to the session's state; the caller holds the account's lock."""
    if row.state not in _LIVE:
        return

    if session.get("status") == "expired":
        row.state = OnlinePaymentStateEnum.EXPIRED
        row.closed_at = now

        return

    if session.get("status") != "complete":
        return

    if failed:
        row.state = OnlinePaymentStateEnum.FAILED
        row.closed_at = now

        return

    if session.get("payment_status") in ("paid", "no_payment_required"):
        await _fulfil(db, row, session, now)

        return

    row.state = OnlinePaymentStateEnum.PROCESSING


async def _session(
    client: stripe.StripeClient,
    session_id: str,
    *,
    expire: bool,
) -> dict[str, Any]:
    sessions = client.v1.checkout.sessions

    if expire:
        try:
            return (await sessions.expire_async(session_id)).to_dict()

        # No longer open: paid, or expired already.
        except stripe.InvalidRequestError:
            pass

    return (await sessions.retrieve_async(session_id)).to_dict()


async def _synced(
    db: AsyncSession,
    row: OnlinePayment,
    now: datetime,
    *,
    expire: bool,
) -> None:
    client = _client()

    if row.state not in _LIVE:
        return

    if client is None or row.session_id is None:
        row.state = OnlinePaymentStateEnum.EXPIRED
        row.closed_at = now

        return

    # A page still open stays so unless asked: it cannot be expired once paid.
    session = await _session(
        client,
        row.session_id,
        expire=expire and row.state == OnlinePaymentStateEnum.OPEN,
    )
    await follow(db, row, session, now)


async def _live_rows(db: AsyncSession, tax_code: str) -> list[OnlinePayment]:
    return list(
        (
            await db.scalars(
                select(OnlinePayment)
                .where(
                    OnlinePayment.member_tax_code == tax_code,
                    OnlinePayment.state.in_(_LIVE),
                )
                .order_by(OnlinePayment.id)
                .with_for_update()
            )
        ).all()
    )


async def close_open(db: AsyncSession, tax_code: str, now: datetime) -> None:
    """Stripe's pages still open for the member are closed before a payment is written.

    One found paid is recorded and committed at once, so that a write refused
    afterwards cannot undo it; the account's lock is then taken again.
    """
    if not available():
        return

    recorded = False

    for row in await _live_rows(db, tax_code):
        try:
            await _synced(db, row, now, expire=True)

        except stripe.StripeError as error:
            logger.warning("Stripe unreachable closing payment %s: %s", row.id, error)

            raise _stripe_failed() from error

        recorded = recorded or row.state in (
            OnlinePaymentStateEnum.PAID,
            OnlinePaymentStateEnum.REFUNDED,
        )

    if recorded:
        await db.commit()
        # Its pushes leave now: a write refused afterwards would never send them.
        await push.deliver(push.queued(db))
        await lock_account(db, tax_code)


async def paying(db: AsyncSession, tax_code: str, now: datetime) -> bool:
    """A family is on Stripe's page for the member now."""
    found = await db.scalar(
        select(OnlinePayment.id)
        .where(
            OnlinePayment.member_tax_code == tax_code,
            OnlinePayment.state == OnlinePaymentStateEnum.OPEN,
            OnlinePayment.expires_at > now,
        )
        .limit(1)
    )

    return found is not None


async def sync(
    db: AsyncSession,
    row: OnlinePayment,
    now: datetime,
    *,
    close: bool,
) -> OnlinePayment:
    """Brought up to date with Stripe; close: a page still open is expired."""
    await lock_account(db, row.member_tax_code)
    await db.refresh(row, with_for_update=True)

    try:
        await _synced(db, row, now, expire=close)

    except stripe.StripeError as error:
        logger.warning("Stripe unreachable syncing payment %s: %s", row.id, error)

        raise _stripe_failed() from error

    return row


async def refund_part(
    db: AsyncSession,
    online_payment_id: int,
    cents: int,
    key: str,
) -> None:
    """What a revoked item cost, given back on Stripe; refused, nothing is revoked.

    key: one per item revoked, so that a retried revocation refunds once.
    """
    row = await db.get(OnlinePayment, online_payment_id, with_for_update=True)
    client = _client()

    if client is None:
        raise _unavailable()

    if row is None or row.payment_intent_id is None:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=_REFUND_ERROR.for_request(),
        )

    try:
        await client.v1.refunds.create_async(
            params={"payment_intent": row.payment_intent_id, "amount": cents},
            options={"idempotency_key": key},
        )

    except stripe.StripeError as error:
        logger.warning("Stripe refused a refund of payment %s: %s", row.id, error)

        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=_REFUND_ERROR.for_request(),
        ) from error

    row.refunded_cents += cents
    await db.flush()


def event_of(payload: bytes, signature: str | None) -> Any:
    """The webhook's event, its signature checked; None when it does not verify."""
    client = _client()
    secret = settings.stripe_webhook_secret

    if client is None or not secret or signature is None:
        raise _unavailable()

    try:
        return client.construct_event(payload, signature, secret)

    except (ValueError, stripe.SignatureVerificationError):
        return None


_SESSION_EVENTS: Final[frozenset[str]] = frozenset(
    {
        "checkout.session.completed",
        "checkout.session.async_payment_succeeded",
        "checkout.session.async_payment_failed",
        "checkout.session.expired",
    }
)


async def handle_event(db: AsyncSession, event: Any, now: datetime) -> None:
    payload: dict[str, Any] = event.to_dict()
    kind = payload.get("type")

    if kind not in _SESSION_EVENTS:
        return

    session: dict[str, Any] = payload["data"]["object"]
    session_id = session.get("id")
    found = await db.scalar(
        select(OnlinePayment).where(OnlinePayment.session_id == session_id)
    )

    # Another server on the same Stripe account started it.
    if found is None:
        return

    await lock_account(db, found.member_tax_code)
    await db.refresh(found, with_for_update=True)
    await follow(
        db,
        found,
        session,
        now,
        failed=kind == "checkout.session.async_payment_failed",
    )
