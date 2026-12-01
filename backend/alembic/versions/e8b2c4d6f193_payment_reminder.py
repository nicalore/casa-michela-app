"""families told of a package used up, a month begun unpaid and hours due

Revision ID: e8b2c4d6f193
Revises: d6f1a3b8e527
Create Date: 2026-12-01
"""

import sqlalchemy as sa

from alembic import op

revision = "e8b2c4d6f193"
down_revision = "d6f1a3b8e527"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # A new enum value is usable only once the transaction adding it commits.
    with op.get_context().autocommit_block():
        op.execute(
            "ALTER TYPE notification_kind_enum ADD VALUE IF NOT EXISTS "
            "'PAYMENT_REMINDER'"
        )

    op.create_index(
        "uq_notifications_package_ended",
        "notifications",
        ["account_tax_code", "student_payment_id"],
        unique=True,
        postgresql_where=sa.text(
            "kind = 'PAYMENT_REMINDER' AND student_payment_id IS NOT NULL"
        ),
    )
    op.create_index(
        "uq_notifications_month_started",
        "notifications",
        ["account_tax_code", "calendar_date"],
        unique=True,
        postgresql_where=sa.text(
            "kind = 'PAYMENT_REMINDER' AND calendar_date IS NOT NULL"
        ),
    )
    op.create_index(
        "uq_notifications_hours_due",
        "notifications",
        ["account_tax_code", "pupil_tax_code"],
        unique=True,
        postgresql_where=sa.text(
            "kind = 'PAYMENT_REMINDER' AND student_payment_id IS NULL "
            "AND calendar_date IS NULL AND expires_at IS NULL"
        ),
    )


# Postgres cannot drop an enum value: the rows of the new kind go instead.
def downgrade() -> None:
    op.drop_index("uq_notifications_hours_due", table_name="notifications")
    op.drop_index("uq_notifications_month_started", table_name="notifications")
    op.drop_index("uq_notifications_package_ended", table_name="notifications")
    op.execute("DELETE FROM notifications WHERE kind::text = 'PAYMENT_REMINDER'")
    op.execute(
        "DELETE FROM muted_notification_kinds WHERE kind::text = 'PAYMENT_REMINDER'"
    )
