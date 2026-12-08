"""The roles an app does not open, so it is not pushed what only they receive

Revision ID: b6e1d4a9c327
Revises: e7a3c1f9b250
Create Date: 2026-12-08
"""

import sqlalchemy as sa
from sqlalchemy.dialects.postgresql import ARRAY

from alembic import op

revision = "b6e1d4a9c327"
down_revision = "e7a3c1f9b250"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "push_devices",
        sa.Column("hidden_roles", ARRAY(sa.String(20)), nullable=True),
    )


def downgrade() -> None:
    op.drop_column("push_devices", "hidden_roles")
