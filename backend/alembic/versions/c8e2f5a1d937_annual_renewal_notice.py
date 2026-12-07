"""January's renewal told to whoever has an enrolment to renew

Revision ID: c8e2f5a1d937
Revises: e6c1a9d4b582
Create Date: 2026-12-07
"""

from alembic import op

revision = "c8e2f5a1d937"
down_revision = "e6c1a9d4b582"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # A new enum value is usable only once the transaction adding it commits.
    with op.get_context().autocommit_block():
        op.execute(
            "ALTER TYPE notification_kind_enum ADD VALUE IF NOT EXISTS 'ANNUAL_RENEWAL'"
        )


# Postgres cannot drop an enum value: the rows of the new kind go instead.
def downgrade() -> None:
    op.execute("DELETE FROM notifications WHERE kind::text = 'ANNUAL_RENEWAL'")
    op.execute(
        "DELETE FROM muted_notification_kinds WHERE kind::text = 'ANNUAL_RENEWAL'"
    )
