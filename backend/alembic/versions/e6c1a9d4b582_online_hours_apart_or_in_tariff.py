"""online hours may be paid apart or count in the pupil's tariff, on any day

Revision ID: e6c1a9d4b582
Revises: d9a4f2b7e831
Create Date: 2026-12-07
"""

import sqlalchemy as sa

from alembic import op

revision = "e6c1a9d4b582"
down_revision = "d9a4f2b7e831"
branch_labels = None
depends_on = None

_TABLES = ("student_hours_corrections", "student_confirmed_hours")


# Null follows the day: apart at the weekend, in the tariff on weekdays.
def upgrade() -> None:
    for table in _TABLES:
        op.add_column(table, sa.Column("online_apart", sa.Boolean(), nullable=True))
        op.execute(f"UPDATE {table} SET online_apart = false WHERE in_tariff")
        op.drop_column(table, "in_tariff")


# Weekday hours counted apart go back into the tariff.
def downgrade() -> None:
    for table in _TABLES:
        op.add_column(
            table,
            sa.Column(
                "in_tariff",
                sa.Boolean(),
                nullable=False,
                server_default=sa.false(),
            ),
        )
        op.execute(f"UPDATE {table} SET in_tariff = true WHERE online_apart IS false")
        op.drop_column(table, "online_apart")
