from __future__ import annotations

from datetime import datetime
from enum import StrEnum
from typing import Any

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    DateTime,
    ForeignKey,
    Integer,
    String,
)
from sqlalchemy import Enum as SqlEnum
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base
from app.models.mixins import CreatedAtMixin


class OnlinePaymentStateEnum(StrEnum):
    # The payer is on Stripe's page.
    OPEN = "OPEN"
    # Paid with a method that confirms later.
    PROCESSING = "PROCESSING"
    PAID = "PAID"
    EXPIRED = "EXPIRED"
    FAILED = "FAILED"
    # Paid, but no longer recordable as chosen: given back.
    REFUNDED = "REFUNDED"


# A Stripe Checkout Session started by a family, and what it pays for.
class OnlinePayment(CreatedAtMixin, Base):
    __tablename__ = "online_payments"

    __table_args__ = (
        CheckConstraint(
            "amount_cents > 0",
            name="online_payment_amount_positive",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)

    member_tax_code: Mapped[str] = mapped_column(
        String(16),
        ForeignKey("members.tax_code", ondelete="CASCADE", onupdate="CASCADE"),
        nullable=False,
        index=True,
    )

    payer_tax_code: Mapped[str | None] = mapped_column(
        String(16),
        ForeignKey("people.tax_code", ondelete="SET NULL", onupdate="CASCADE"),
        nullable=True,
    )

    # Null only until Stripe answers the creation.
    session_id: Mapped[str | None] = mapped_column(
        String(255),
        nullable=True,
        unique=True,
    )

    payment_intent_id: Mapped[str | None] = mapped_column(String(255), nullable=True)

    state: Mapped[OnlinePaymentStateEnum] = mapped_column(
        SqlEnum(OnlinePaymentStateEnum, name="online_payment_state_enum"),
        nullable=False,
        default=OnlinePaymentStateEnum.OPEN,
    )

    amount_cents: Mapped[int] = mapped_column(Integer, nullable=False)

    # Given back as its items were revoked.
    refunded_cents: Mapped[int] = mapped_column(
        Integer,
        nullable=False,
        default=0,
        server_default="0",
    )

    # The family's choice as sent (schemas.student_payments.CheckoutData).
    choice: Mapped[dict[str, Any]] = mapped_column(JSONB, nullable=False)

    expires_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
    )

    closed_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True),
        nullable=True,
    )

    # Recording it put the pupil back in order and unblocked their bookings.
    unblocked_bookings: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="false",
    )
