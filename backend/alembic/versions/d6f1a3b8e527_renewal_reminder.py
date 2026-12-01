"""families reminded to renew a package about to end or the next month's fee

Revision ID: d6f1a3b8e527
Revises: c4e8a2f6b913
Create Date: 2026-11-30
"""

import sqlalchemy as sa

from alembic import op

revision = "d6f1a3b8e527"
down_revision = "c4e8a2f6b913"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # A new enum value is usable only once the transaction adding it commits.
    with op.get_context().autocommit_block():
        op.execute(
            "ALTER TYPE notification_kind_enum ADD VALUE IF NOT EXISTS "
            "'RENEWAL_REMINDER'"
        )

    op.add_column(
        "notifications",
        sa.Column("student_payment_id", sa.Integer(), nullable=True),
    )
    op.create_foreign_key(
        op.f("fk_notifications_student_payment_id_student_payments"),
        "notifications",
        "student_payments",
        ["student_payment_id"],
        ["id"],
        ondelete="CASCADE",
    )
    op.create_index(
        op.f("ix_notifications_student_payment_id"),
        "notifications",
        ["student_payment_id"],
    )
    op.create_index(
        "uq_notifications_package_renewal",
        "notifications",
        ["account_tax_code", "student_payment_id"],
        unique=True,
        postgresql_where=sa.text(
            "kind = 'RENEWAL_REMINDER' AND student_payment_id IS NOT NULL"
        ),
    )
    op.create_index(
        "uq_notifications_month_renewal",
        "notifications",
        ["account_tax_code", "calendar_date"],
        unique=True,
        postgresql_where=sa.text(
            "kind = 'RENEWAL_REMINDER' AND calendar_date IS NOT NULL"
        ),
    )


# Postgres cannot drop an enum value: the rows of the new kind go instead.
def downgrade() -> None:
    op.drop_index("uq_notifications_month_renewal", table_name="notifications")
    op.drop_index("uq_notifications_package_renewal", table_name="notifications")
    op.drop_index(
        op.f("ix_notifications_student_payment_id"),
        table_name="notifications",
    )
    op.drop_constraint(
        op.f("fk_notifications_student_payment_id_student_payments"),
        "notifications",
        type_="foreignkey",
    )
    op.drop_column("notifications", "student_payment_id")
    op.execute("DELETE FROM notifications WHERE kind::text = 'RENEWAL_REMINDER'")
    op.execute(
        "DELETE FROM muted_notification_kinds WHERE kind::text = 'RENEWAL_REMINDER'"
    )
