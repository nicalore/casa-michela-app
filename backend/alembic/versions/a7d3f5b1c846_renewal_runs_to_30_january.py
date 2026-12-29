"""Renewal runs to 30 January, not 31

Revision ID: a7d3f5b1c846
Revises: c4f2a8e6d913
Create Date: 2026-12-22
"""

from alembic import op

revision = "a7d3f5b1c846"
down_revision = "c4f2a8e6d913"
branch_labels = None
depends_on = None

# 30 days, not 31. Revoked rows hold 0 and stay so.
_OLD = 31
_NEW = 30


def upgrade() -> None:
    op.execute(
        f"UPDATE memberships SET renewal_period_days = {_NEW} "
        f"WHERE renewal_period_days = {_OLD}"
    )


def downgrade() -> None:
    op.execute(
        f"UPDATE memberships SET renewal_period_days = {_OLD} "
        f"WHERE renewal_period_days = {_NEW}"
    )
