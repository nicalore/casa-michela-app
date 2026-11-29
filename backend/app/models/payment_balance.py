from __future__ import annotations

from datetime import date

from sqlalchemy import CheckConstraint, Date, ForeignKey, Integer, String
from sqlalchemy import Enum as SqlEnum
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base
from app.models.member import PaymentMethodEnum
from app.models.mixins import CreatedAtMixin


# What a part payment left to pay: an item of its own, paid whole or in part again.
class PaymentBalance(CreatedAtMixin, Base):
    __tablename__ = "payment_balances"

    __table_args__ = (
        CheckConstraint(
            "amount_cents > 0",
            name="payment_balance_amount_positive",
        ),
        CheckConstraint(
            "(payment_id IS NULL) <> (fee_id IS NULL)",
            name="payment_balance_of_one_item",
        ),
        CheckConstraint(
            "(paid_on IS NULL) = (payment_method IS NULL)",
            name="payment_balance_paid_with_method",
        ),
        CheckConstraint(
            "payment_method_other IS NULL OR payment_method = 'OTHER'",
            name="payment_balance_other_requires_other_method",
        ),
        CheckConstraint(
            "paid_cents IS NULL OR "
            "(paid_on IS NOT NULL AND paid_cents > 0 AND paid_cents < amount_cents)",
            name="payment_balance_part_paid",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)

    member_tax_code: Mapped[str] = mapped_column(
        String(16),
        ForeignKey("members.tax_code", ondelete="CASCADE", onupdate="CASCADE"),
        nullable=False,
        index=True,
    )

    amount_cents: Mapped[int] = mapped_column(Integer, nullable=False)

    # The day of the part payment that left it.
    recorded_on: Mapped[date] = mapped_column(Date, nullable=False)

    # The hours or the annual fee first paid in part; kept along a chain.
    payment_id: Mapped[int | None] = mapped_column(
        Integer,
        ForeignKey("student_payments.id", ondelete="CASCADE"),
        nullable=True,
        index=True,
    )

    fee_id: Mapped[int | None] = mapped_column(
        Integer,
        ForeignKey("membership_fees.id", ondelete="CASCADE"),
        nullable=True,
        index=True,
    )

    # The balance it was left from, when that was paid in part too.
    parent_id: Mapped[int | None] = mapped_column(
        Integer,
        ForeignKey("payment_balances.id", ondelete="CASCADE"),
        nullable=True,
        index=True,
    )

    paid_on: Mapped[date | None] = mapped_column(Date, nullable=True)

    payment_method: Mapped[PaymentMethodEnum | None] = mapped_column(
        SqlEnum(PaymentMethodEnum, name="payment_method_enum", create_type=False),
        nullable=True,
    )

    payment_method_other: Mapped[str | None] = mapped_column(
        String(255),
        nullable=True,
    )

    # Paid in part: what was paid; the rest is a balance of its own.
    paid_cents: Mapped[int | None] = mapped_column(Integer, nullable=True)

    # The payment made in the app it came from: revoking it refunds that much.
    online_payment_id: Mapped[int | None] = mapped_column(
        Integer,
        ForeignKey("online_payments.id", ondelete="SET NULL"),
        nullable=True,
    )

    @property
    def cash_cents(self) -> int:
        return self.paid_cents or self.amount_cents
