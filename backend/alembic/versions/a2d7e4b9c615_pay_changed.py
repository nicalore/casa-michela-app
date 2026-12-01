"""teachers told when their hourly pay changes

Revision ID: a2d7e4b9c615
Revises: f3a9c1e5b742
Create Date: 2026-12-01
"""

from alembic import op

revision = "a2d7e4b9c615"
down_revision = "f3a9c1e5b742"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # A new enum value is usable only once the transaction adding it commits.
    with op.get_context().autocommit_block():
        op.execute(
            "ALTER TYPE notification_kind_enum ADD VALUE IF NOT EXISTS 'PAY_CHANGED'"
        )


# Postgres cannot drop an enum value: the rows of the new kind go instead.
def downgrade() -> None:
    op.execute("DELETE FROM notifications WHERE kind::text = 'PAY_CHANGED'")
    op.execute(
        "DELETE FROM muted_notification_kinds WHERE kind::text = 'PAY_CHANGED'"
    )
