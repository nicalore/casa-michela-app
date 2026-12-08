"""A package or a month's fee bought and not paid: running, its price owed

Revision ID: c4f2a8e6d913
Revises: b6e1d4a9c327
Create Date: 2026-12-08
"""

import sqlalchemy as sa

from alembic import op

revision = "c4f2a8e6d913"
down_revision = "b6e1d4a9c327"
branch_labels = None
depends_on = None

_TABLE = "student_payments"


def upgrade() -> None:
    op.alter_column(_TABLE, "paid_on", existing_type=sa.Date(), nullable=True)
    op.alter_column(
        _TABLE,
        "payment_method",
        existing_type=sa.Enum(name="payment_method_enum"),
        nullable=True,
    )
    op.drop_constraint(
        op.f("ck_student_payments_student_payment_amount_positive"),
        _TABLE,
        type_="check",
    )
    op.create_check_constraint(
        "student_payment_amount_positive",
        _TABLE,
        "amount_cents > 0 OR paid_on IS NULL",
    )
    op.create_check_constraint(
        "student_payment_paid_with_method",
        _TABLE,
        "(paid_on IS NULL) = (payment_method IS NULL)",
    )
    op.create_check_constraint(
        "student_payment_unpaid_purchase",
        _TABLE,
        "paid_on IS NOT NULL OR (kind IN ('PACKAGE', 'MONTH') "
        "AND amount_cents = 0 AND whole_cents IS NOT NULL "
        "AND online_payment_id IS NULL)",
    )


def downgrade() -> None:
    op.execute(f"DELETE FROM {_TABLE} WHERE paid_on IS NULL")

    for name in ("unpaid_purchase", "paid_with_method", "amount_positive"):
        op.drop_constraint(
            op.f(f"ck_student_payments_student_payment_{name}"),
            _TABLE,
            type_="check",
        )

    op.create_check_constraint(
        "student_payment_amount_positive",
        _TABLE,
        "amount_cents > 0",
    )
    op.alter_column(
        _TABLE,
        "payment_method",
        existing_type=sa.Enum(name="payment_method_enum"),
        nullable=False,
    )
    op.alter_column(_TABLE, "paid_on", existing_type=sa.Date(), nullable=False)
