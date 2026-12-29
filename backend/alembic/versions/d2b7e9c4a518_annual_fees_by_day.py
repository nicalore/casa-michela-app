"""Annual fees keep the day they come into force

Revision ID: d2b7e9c4a518
Revises: a7d3f5b1c846
Create Date: 2026-12-29
"""

import sqlalchemy as sa

from alembic import op

revision = "d2b7e9c4a518"
down_revision = "a7d3f5b1c846"
branch_labels = None
depends_on = None

_SINGLE_ROW = "ck_annual_fees_annual_fees_single_row"
_KEY = "pk_annual_fees"

# The amounts on record have no day of their own: in force since ever.
_FIRST_DAY = "1900-01-01"


def upgrade() -> None:
    op.add_column(
        "annual_fees",
        sa.Column(
            "valid_from",
            sa.Date(),
            server_default=sa.text(f"DATE '{_FIRST_DAY}'"),
            nullable=False,
        ),
    )
    op.drop_constraint(op.f(_SINGLE_ROW), "annual_fees", type_="check")
    op.drop_constraint(op.f(_KEY), "annual_fees", type_="primary")
    op.drop_column("annual_fees", "id")
    op.create_primary_key(op.f(_KEY), "annual_fees", ["valid_from"])
    op.alter_column("annual_fees", "valid_from", server_default=None)


# Only the latest amounts fit the single row.
def downgrade() -> None:
    op.execute(
        "DELETE FROM annual_fees "
        "WHERE valid_from < (SELECT max(valid_from) FROM annual_fees)"
    )
    op.add_column(
        "annual_fees",
        sa.Column("id", sa.Integer(), server_default="1", nullable=False),
    )
    op.drop_constraint(op.f(_KEY), "annual_fees", type_="primary")
    op.drop_column("annual_fees", "valid_from")
    op.create_primary_key(op.f(_KEY), "annual_fees", ["id"])
    op.create_check_constraint(op.f(_SINGLE_ROW), "annual_fees", "id = 1")
    op.alter_column("annual_fees", "id", server_default=None)
