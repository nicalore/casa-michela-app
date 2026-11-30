"""an administrator blocks a pupil's bookings while the payments are not in order

Revision ID: c4e8a2f6b913
Revises: b7c3e9a1d452
Create Date: 2026-11-30
"""

import sqlalchemy as sa

from alembic import op

revision = "c4e8a2f6b913"
down_revision = "b7c3e9a1d452"
branch_labels = None
depends_on = None

_KINDS = ("BOOKINGS_BLOCKED", "BOOKINGS_UNBLOCKED", "BOOKINGS_REOPENED")


def upgrade() -> None:
    # A new enum value is usable only once the transaction adding it commits.
    with op.get_context().autocommit_block():
        for kind in _KINDS:
            op.execute(
                f"ALTER TYPE notification_kind_enum ADD VALUE IF NOT EXISTS '{kind}'"
            )

    op.create_table(
        "bookings_blocks",
        sa.Column("student_tax_code", sa.String(length=16), nullable=False),
        sa.Column(
            "blocked_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.Column("blocked_by_tax_code", sa.String(length=16), nullable=True),
        sa.ForeignKeyConstraint(
            ["student_tax_code"],
            ["students.tax_code"],
            name=op.f("fk_bookings_blocks_student_tax_code_students"),
            ondelete="CASCADE",
            onupdate="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["blocked_by_tax_code"],
            ["people.tax_code"],
            name=op.f("fk_bookings_blocks_blocked_by_tax_code_people"),
            ondelete="SET NULL",
            onupdate="CASCADE",
        ),
        sa.PrimaryKeyConstraint("student_tax_code", name=op.f("pk_bookings_blocks")),
    )
    op.add_column(
        "online_payments",
        sa.Column(
            "unblocked_bookings",
            sa.Boolean(),
            server_default="false",
            nullable=False,
        ),
    )


# Postgres cannot drop an enum value: the rows of the new kinds go instead.
def downgrade() -> None:
    op.drop_column("online_payments", "unblocked_bookings")
    op.drop_table("bookings_blocks")

    for kind in _KINDS:
        op.execute(f"DELETE FROM notifications WHERE kind::text = '{kind}'")
        op.execute(
            f"DELETE FROM muted_notification_kinds WHERE kind::text = '{kind}'"
        )
