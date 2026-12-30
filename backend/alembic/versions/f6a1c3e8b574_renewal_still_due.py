"""A renewal still due has a reminder of its own beside the hours due

Revision ID: f6a1c3e8b574
Revises: d2b7e9c4a518
Create Date: 2026-12-30
"""

from alembic import op

revision = "f6a1c3e8b574"
down_revision = "d2b7e9c4a518"
branch_labels = None
depends_on = None

_INDEX = "uq_notifications_hours_due"
_OPEN = (
    "kind = 'PAYMENT_REMINDER' AND student_payment_id IS NULL "
    "AND calendar_date IS NULL AND expires_at IS NULL"
)


def upgrade() -> None:
    op.drop_index(_INDEX, table_name="notifications")
    op.execute(
        f"CREATE UNIQUE INDEX {_INDEX} ON notifications "
        "(account_tax_code, pupil_tax_code, (coalesce(known ? 'renewal', false))) "
        f"WHERE {_OPEN}"
    )


def downgrade() -> None:
    op.drop_index(_INDEX, table_name="notifications")
    # One open row per account and pupil again: the renewals' go.
    op.execute(
        f"DELETE FROM notifications WHERE known ? 'renewal' AND {_OPEN}"
    )
    op.execute(
        f"CREATE UNIQUE INDEX {_INDEX} ON notifications "
        f"(account_tax_code, pupil_tax_code) WHERE {_OPEN}"
    )
