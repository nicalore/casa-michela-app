"""payments made by families on Stripe

Revision ID: e5a3c8d1f704
Revises: d41b8e6f2a97
Create Date: 2026-11-28
"""

import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

from alembic import op

revision = "e5a3c8d1f704"
down_revision = "d41b8e6f2a97"
branch_labels = None
depends_on = None

_STATES = ("OPEN", "PROCESSING", "PAID", "EXPIRED", "FAILED", "REFUNDED")


def upgrade() -> None:
    # A new enum value is usable only once the transaction adding it commits.
    with op.get_context().autocommit_block():
        op.execute("ALTER TYPE payment_method_enum ADD VALUE IF NOT EXISTS 'IN_APP'")

    state = postgresql.ENUM(*_STATES, name="online_payment_state_enum")
    state.create(op.get_bind(), checkfirst=True)

    op.create_table(
        "online_payments",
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
        sa.Column(
            "payer_tax_code",
            sa.String(16),
            sa.ForeignKey(
                "people.tax_code",
                ondelete="SET NULL",
                onupdate="CASCADE",
            ),
            nullable=True,
        ),
        sa.Column("session_id", sa.String(255), nullable=True, unique=True),
        sa.Column("payment_intent_id", sa.String(255), nullable=True),
        sa.Column(
            "state",
            postgresql.ENUM(
                *_STATES,
                name="online_payment_state_enum",
                create_type=False,
            ),
            nullable=False,
        ),
        sa.Column("amount_cents", sa.Integer(), nullable=False),
        sa.Column("choice", postgresql.JSONB(), nullable=False),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("closed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.func.now(),
            nullable=False,
        ),
        sa.CheckConstraint(
            "amount_cents > 0",
            name="online_payment_amount_positive",
        ),
    )
    op.create_index(
        "ix_online_payments_member_tax_code",
        "online_payments",
        ["member_tax_code"],
    )


# IN_APP stays in payment_method_enum: Postgres cannot drop an enum value.
def downgrade() -> None:
    op.drop_index("ix_online_payments_member_tax_code", table_name="online_payments")
    op.drop_table("online_payments")
    postgresql.ENUM(name="online_payment_state_enum").drop(
        op.get_bind(),
        checkfirst=True,
    )
