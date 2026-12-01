"""families told of payments recorded or revoked and of tariff changes

Revision ID: f3a9c1e5b742
Revises: e8b2c4d6f193
Create Date: 2026-12-01
"""

from alembic import op

revision = "f3a9c1e5b742"
down_revision = "e8b2c4d6f193"
branch_labels = None
depends_on = None

_KINDS = ("PAYMENT_RECORDED", "PAYMENT_REVOKED", "TARIFF_CHANGED")


def upgrade() -> None:
    # A new enum value is usable only once the transaction adding it commits.
    with op.get_context().autocommit_block():
        for kind in _KINDS:
            op.execute(
                f"ALTER TYPE notification_kind_enum ADD VALUE IF NOT EXISTS '{kind}'"
            )


# Postgres cannot drop an enum value: the rows of the new kinds go instead.
def downgrade() -> None:
    for kind in _KINDS:
        op.execute(f"DELETE FROM notifications WHERE kind::text = '{kind}'")
        op.execute(
            f"DELETE FROM muted_notification_kinds WHERE kind::text = '{kind}'"
        )
