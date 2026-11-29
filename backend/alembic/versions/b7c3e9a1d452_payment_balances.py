"""part payments: what is left becomes a balance to pay

Revision ID: b7c3e9a1d452
Revises: a8d4f2c6e913
Create Date: 2026-11-29
"""

import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

from alembic import op

revision = "b7c3e9a1d452"
down_revision = "a8d4f2c6e913"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "student_payments",
        sa.Column("whole_cents", sa.Integer(), nullable=True),
    )
    op.create_check_constraint(
        "student_payment_part_paid",
        "student_payments",
        "whole_cents IS NULL OR whole_cents > amount_cents",
    )
    op.add_column(
        "membership_fees",
        sa.Column("paid_cents", sa.Integer(), nullable=True),
    )
    op.create_check_constraint(
        "membership_fee_part_paid",
        "membership_fees",
        "paid_cents IS NULL OR "
        "(paid_on IS NOT NULL AND paid_cents > 0 AND paid_cents < amount_cents)",
    )

    op.create_table(
        "payment_balances",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column(
            "member_tax_code",
            sa.String(16),
            sa.ForeignKey(
                "members.tax_code",
                ondelete="CASCADE",
                onupdate="CASCADE",
            ),
            nullable=False,
        ),
        sa.Column("amount_cents", sa.Integer(), nullable=False),
        sa.Column("recorded_on", sa.Date(), nullable=False),
        sa.Column(
            "payment_id",
            sa.Integer(),
            sa.ForeignKey("student_payments.id", ondelete="CASCADE"),
            nullable=True,
        ),
        sa.Column(
            "fee_id",
            sa.Integer(),
            sa.ForeignKey("membership_fees.id", ondelete="CASCADE"),
            nullable=True,
        ),
        sa.Column(
            "parent_id",
            sa.Integer(),
            sa.ForeignKey("payment_balances.id", ondelete="CASCADE"),
            nullable=True,
        ),
        sa.Column("paid_on", sa.Date(), nullable=True),
        sa.Column(
            "payment_method",
            postgresql.ENUM(name="payment_method_enum", create_type=False),
            nullable=True,
        ),
        sa.Column("payment_method_other", sa.String(255), nullable=True),
        sa.Column("paid_cents", sa.Integer(), nullable=True),
        sa.Column(
            "online_payment_id",
            sa.Integer(),
            sa.ForeignKey("online_payments.id", ondelete="SET NULL"),
            nullable=True,
        ),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.func.now(),
            nullable=False,
        ),
        sa.CheckConstraint(
            "amount_cents > 0",
            name="payment_balance_amount_positive",
        ),
        sa.CheckConstraint(
            "(payment_id IS NULL) <> (fee_id IS NULL)",
            name="payment_balance_of_one_item",
        ),
        sa.CheckConstraint(
            "(paid_on IS NULL) = (payment_method IS NULL)",
            name="payment_balance_paid_with_method",
        ),
        sa.CheckConstraint(
            "payment_method_other IS NULL OR payment_method = 'OTHER'",
            name="payment_balance_other_requires_other_method",
        ),
        sa.CheckConstraint(
            "paid_cents IS NULL OR "
            "(paid_on IS NOT NULL AND paid_cents > 0 AND paid_cents < amount_cents)",
            name="payment_balance_part_paid",
        ),
    )

    for column in ("member_tax_code", "payment_id", "fee_id", "parent_id"):
        op.create_index(
            f"ix_payment_balances_{column}",
            "payment_balances",
            [column],
        )


def downgrade() -> None:
    for column in ("member_tax_code", "payment_id", "fee_id", "parent_id"):
        op.drop_index(f"ix_payment_balances_{column}", table_name="payment_balances")

    op.drop_table("payment_balances")
    op.drop_constraint(
        "ck_membership_fees_membership_fee_part_paid",
        "membership_fees",
        type_="check",
    )
    op.drop_column("membership_fees", "paid_cents")
    op.drop_constraint(
        "ck_student_payments_student_payment_part_paid",
        "student_payments",
        type_="check",
    )
    op.drop_column("student_payments", "whole_cents")
