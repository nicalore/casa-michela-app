"""Administrators told of a payment made in the app

Revision ID: d4b9e2f7a613
Revises: c8e2f5a1d937
Create Date: 2026-12-07
"""

from alembic import op

revision = "d4b9e2f7a613"
down_revision = "c8e2f5a1d937"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # A new enum value is usable only once the transaction adding it commits.
    with op.get_context().autocommit_block():
        op.execute(
            "ALTER TYPE notification_kind_enum ADD VALUE IF NOT EXISTS 'IN_APP_PAYMENT'"
        )


# Postgres cannot drop an enum value: the rows of the new kind go instead.
def downgrade() -> None:
    op.execute("DELETE FROM notifications WHERE kind::text = 'IN_APP_PAYMENT'")
    op.execute(
        "DELETE FROM muted_notification_kinds WHERE kind::text = 'IN_APP_PAYMENT'"
    )
