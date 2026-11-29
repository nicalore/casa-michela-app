"""payments made in the app linked to their items, refunds counted

Revision ID: a8d4f2c6e913
Revises: e5a3c8d1f704
Create Date: 2026-11-28
"""

import sqlalchemy as sa

from alembic import op

revision = "a8d4f2c6e913"
down_revision = "e5a3c8d1f704"
branch_labels = None
depends_on = None

_LINKED = ("student_payments", "membership_fees")


def upgrade() -> None:
    op.add_column(
        "online_payments",
        sa.Column(
            "refunded_cents",
            sa.Integer(),
            nullable=False,
            server_default="0",
        ),
    )

    for table in _LINKED:
        op.add_column(
            table,
            sa.Column("online_payment_id", sa.Integer(), nullable=True),
        )
        op.create_foreign_key(
            op.f(f"fk_{table}_online_payment_id_online_payments"),
            table,
            "online_payments",
            ["online_payment_id"],
            ["id"],
            ondelete="SET NULL",
        )


def downgrade() -> None:
    for table in _LINKED:
        op.drop_constraint(
            op.f(f"fk_{table}_online_payment_id_online_payments"),
            table,
            type_="foreignkey",
        )
        op.drop_column(table, "online_payment_id")

    op.drop_column("online_payments", "refunded_cents")
