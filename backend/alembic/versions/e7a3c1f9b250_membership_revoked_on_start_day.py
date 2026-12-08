"""A membership revoked on the day it starts ends that same day

Revision ID: e7a3c1f9b250
Revises: d4b9e2f7a613
Create Date: 2026-12-08
"""

from alembic import op

revision = "e7a3c1f9b250"
down_revision = "d4b9e2f7a613"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute(
        "ALTER TABLE memberships "
        "DROP CONSTRAINT ck_memberships_membership_end_after_start"
    )
    op.execute(
        "ALTER TABLE memberships "
        "ADD CONSTRAINT ck_memberships_membership_end_not_before_start "
        "CHECK (end_date >= start_date)"
    )


# Revoked on their first day: they end the day after, as the old rule wanted.
def downgrade() -> None:
    op.execute(
        "ALTER TABLE memberships "
        "DROP CONSTRAINT ck_memberships_membership_end_not_before_start"
    )
    op.execute(
        "UPDATE memberships SET end_date = start_date + 1 "
        "WHERE end_date = start_date"
    )
    op.execute(
        "ALTER TABLE memberships "
        "ADD CONSTRAINT ck_memberships_membership_end_after_start "
        "CHECK (end_date > start_date)"
    )
