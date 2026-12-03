"""a package used up again is told again

Revision ID: b4e7a2c9d158
Revises: a2d7e4b9c615
Create Date: 2026-12-03
"""

import sqlalchemy as sa

from alembic import op

revision = "b4e7a2c9d158"
down_revision = "a2d7e4b9c615"
branch_labels = None
depends_on = None

_OLD = "kind = 'PAYMENT_REMINDER' AND student_payment_id IS NOT NULL"


def upgrade() -> None:
    op.drop_index("uq_notifications_package_ended", table_name="notifications")
    op.create_index(
        "uq_notifications_package_ended",
        "notifications",
        ["account_tax_code", "student_payment_id"],
        unique=True,
        postgresql_where=sa.text(f"{_OLD} AND expires_at IS NULL"),
    )


# Back to one per account and package: the latest of each stays.
def downgrade() -> None:
    op.drop_index("uq_notifications_package_ended", table_name="notifications")
    op.execute(
        """
        DELETE FROM notifications AS old
        WHERE old.kind = 'PAYMENT_REMINDER'
        AND old.student_payment_id IS NOT NULL
        AND EXISTS (
            SELECT 1 FROM notifications AS new
            WHERE new.kind = old.kind
            AND new.account_tax_code = old.account_tax_code
            AND new.student_payment_id = old.student_payment_id
            AND new.id > old.id
        )
        """
    )
    op.create_index(
        "uq_notifications_package_ended",
        "notifications",
        ["account_tax_code", "student_payment_id"],
        unique=True,
        postgresql_where=sa.text(_OLD),
    )
