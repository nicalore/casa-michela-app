"""pupils back by a booking have a rate to agree; a tariff may replace one running

Revision ID: c3f8a1d6e274
Revises: b4e7a2c9d158
Create Date: 2026-12-06
"""

import sqlalchemy as sa

from alembic import op

revision = "c3f8a1d6e274"
down_revision = "b4e7a2c9d158"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "tariffs_to_agree",
        sa.Column(
            "student_tax_code",
            sa.String(length=16),
            sa.ForeignKey(
                "students.tax_code",
                ondelete="CASCADE",
                onupdate="CASCADE",
            ),
            primary_key=True,
        ),
        sa.Column("since", sa.Date(), nullable=False),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            nullable=False,
            server_default=sa.func.now(),
        ),
    )
    op.add_column(
        "student_tariffs",
        sa.Column(
            "replaces_running",
            sa.Boolean(),
            nullable=False,
            server_default=sa.false(),
        ),
    )


def downgrade() -> None:
    op.drop_column("student_tariffs", "replaces_running")
    op.drop_table("tariffs_to_agree")
