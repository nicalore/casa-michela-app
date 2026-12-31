"""Hours paid for a band and not done in it stay as hours ahead, naming it

Revision ID: a9e4c7d2f361
Revises: f6a1c3e8b574
Create Date: 2026-12-30
"""

import sqlalchemy as sa

from alembic import op

revision = "a9e4c7d2f361"
down_revision = "f6a1c3e8b574"
branch_labels = None
depends_on = None

_LEFT = "ck_student_payments_student_payment_left_of_a_band"


def upgrade() -> None:
    op.add_column("student_payments", sa.Column("left_day", sa.Date(), nullable=True))
    op.add_column(
        "student_payments",
        sa.Column("left_band", sa.String(length=20), nullable=True),
    )
    op.create_check_constraint(
        op.f(_LEFT),
        "student_payments",
        "(left_day IS NULL) = (left_band IS NULL) "
        "AND (left_day IS NULL OR kind IN ('AHEAD', 'WEEKEND_AHEAD'))",
    )


def downgrade() -> None:
    op.drop_constraint(op.f(_LEFT), "student_payments", type_="check")
    op.drop_column("student_payments", "left_band")
    op.drop_column("student_payments", "left_day")
