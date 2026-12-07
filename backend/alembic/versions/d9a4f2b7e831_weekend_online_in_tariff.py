"""online hours at the weekend may count in the pupil's tariff

Revision ID: d9a4f2b7e831
Revises: c3f8a1d6e274
Create Date: 2026-12-07
"""

import sqlalchemy as sa

from alembic import op

revision = "d9a4f2b7e831"
down_revision = "c3f8a1d6e274"
branch_labels = None
depends_on = None

_TABLES = ("student_hours_corrections", "student_confirmed_hours")


def upgrade() -> None:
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


def downgrade() -> None:
    for table in _TABLES:
        op.drop_column(table, "in_tariff")
