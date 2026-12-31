"""Teaching diary: notes by subject, in three parts, with who has read them

Revision ID: c5b8e2f4a716
Revises: a9e4c7d2f361
Create Date: 2026-12-31
"""

import sqlalchemy as sa

from alembic import op

revision = "c5b8e2f4a716"
down_revision = "a9e4c7d2f361"
branch_labels = None
depends_on = None

_PARTS = ("worked_on", "left_to_do", "difficulties")

# Old notes keep only the names of their subjects, joined by commas.
_NAMED = "({name} = note.subject OR {name} = ANY (string_to_array(note.subject, ', ')))"

# One name at two school levels: the one the lesson was booked for comes first.
_MINISTRY_SUBJECTS = f"""
    INSERT INTO teacher_note_subjects (teacher_note_id, ministry_subject_id)
    SELECT DISTINCT ON (note.id, subject.name) note.id, subject.id
    FROM teacher_notes note
    JOIN ministry_subjects subject ON {_NAMED.format(name="subject.name")}
    ORDER BY note.id, subject.name, EXISTS (
        SELECT 1
        FROM lesson_bookings link
        JOIN subjects_requested requested USING (booking_id)
        WHERE link.lesson_id = note.lesson_id
          AND requested.ministry_subject_id = subject.id
    ) DESC, subject.id
"""

_UNLINKED = """
    NOT EXISTS (
        SELECT 1
        FROM teacher_note_subjects linked
        LEFT JOIN ministry_subjects ministry
            ON ministry.id = linked.ministry_subject_id
        LEFT JOIN association_subjects discipline
            ON discipline.id = linked.association_subject_id
        WHERE linked.teacher_note_id = note.id
          AND {name} IN (ministry.name, discipline.name)
    )
"""

_DISCIPLINES = f"""
    INSERT INTO teacher_note_subjects (teacher_note_id, association_subject_id)
    SELECT note.id, subject.id
    FROM teacher_notes note
    JOIN association_subjects subject ON {_NAMED.format(name="subject.name")}
    WHERE {_UNLINKED.format(name="subject.name")}
"""

_SERVICES = f"""
    INSERT INTO teacher_note_subjects (teacher_note_id, service_name)
    SELECT note.id, service.name
    FROM teacher_notes note
    JOIN services service ON {_NAMED.format(name="service.name")}
    WHERE {_UNLINKED.format(name="service.name")}
"""


def _add_format() -> None:
    # Every note so far is Markdown, every new one plain text.
    op.add_column(
        "technical_notes",
        sa.Column(
            "markdown",
            sa.Boolean(),
            server_default=sa.true(),
            nullable=False,
        ),
    )
    op.alter_column("technical_notes", "markdown", server_default=sa.false())


def _add_parts() -> None:
    op.alter_column("teacher_notes", "text", nullable=True)

    for part in _PARTS:
        op.add_column("teacher_notes", sa.Column(part, sa.String(500), nullable=True))
        op.create_check_constraint(
            op.f(f"ck_teacher_notes_{part}_not_blank"),
            "teacher_notes",
            f"{part} IS NULL OR length(trim({part})) > 0",
        )
        op.create_check_constraint(
            op.f(f"ck_teacher_notes_{part}_no_surrounding_whitespace"),
            "teacher_notes",
            f"{part} IS NULL OR {part} = btrim({part})",
        )

    op.create_check_constraint(
        op.f("ck_teacher_notes_text_or_parts"),
        "teacher_notes",
        "(text IS NULL) = (num_nonnulls(worked_on, left_to_do, difficulties) > 0)",
    )


def _add_subjects() -> None:
    op.create_table(
        "teacher_note_subjects",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("teacher_note_id", sa.Integer(), nullable=False),
        sa.Column("ministry_subject_id", sa.Integer(), nullable=True),
        sa.Column("association_subject_id", sa.Integer(), nullable=True),
        sa.Column("service_name", sa.String(255), nullable=True),
        sa.CheckConstraint(
            "num_nonnulls(ministry_subject_id, association_subject_id, "
            "service_name) = 1",
            name=op.f("ck_teacher_note_subjects_one_subject"),
        ),
        sa.ForeignKeyConstraint(
            ["teacher_note_id"],
            ["teacher_notes.id"],
            name=op.f("fk_teacher_note_subjects_teacher_note_id_teacher_notes"),
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["ministry_subject_id"],
            ["ministry_subjects.id"],
            name=op.f("fk_teacher_note_subjects_ministry_subject_id_ministry_subjects"),
            ondelete="CASCADE",
            onupdate="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["association_subject_id"],
            ["association_subjects.id"],
            name=op.f("fk_teacher_note_subjects_association_subject_id_associa_c299"),
            ondelete="CASCADE",
            onupdate="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["service_name"],
            ["services.name"],
            name=op.f("fk_teacher_note_subjects_service_name_services"),
            ondelete="CASCADE",
            onupdate="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_teacher_note_subjects")),
    )

    for column in (
        "teacher_note_id",
        "ministry_subject_id",
        "association_subject_id",
        "service_name",
    ):
        op.create_index(
            op.f(f"ix_teacher_note_subjects_{column}"),
            "teacher_note_subjects",
            [column],
        )

    for statement in (_MINISTRY_SUBJECTS, _DISCIPLINES, _SERVICES):
        op.execute(statement)


def _add_reads() -> None:
    notes = ("technical", "teacher", "methodological")
    # The conventional name, cut and hashed where it is too long.
    foreign_keys = {
        "technical": "fk_student_note_reads_technical_note_id_technical_notes",
        "teacher": "fk_student_note_reads_teacher_note_id_teacher_notes",
        "methodological": (
            "fk_student_note_reads_methodological_note_id_methodolog_e61e"
        ),
    }

    op.create_table(
        "student_note_reads",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("reader_tax_code", sa.String(16), nullable=False),
        *(sa.Column(f"{note}_note_id", sa.Integer(), nullable=True) for note in notes),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.func.now(),
            nullable=False,
        ),
        sa.CheckConstraint(
            "num_nonnulls(technical_note_id, teacher_note_id, "
            "methodological_note_id) = 1",
            name=op.f("ck_student_note_reads_one_note"),
        ),
        sa.ForeignKeyConstraint(
            ["reader_tax_code"],
            ["people.tax_code"],
            name=op.f("fk_student_note_reads_reader_tax_code_people"),
            ondelete="CASCADE",
            onupdate="CASCADE",
        ),
        *(
            sa.ForeignKeyConstraint(
                [f"{note}_note_id"],
                [f"{note}_notes.id"],
                name=op.f(foreign_keys[note]),
                ondelete="CASCADE",
            )
            for note in notes
        ),
        *(
            sa.UniqueConstraint(
                f"{note}_note_id",
                "reader_tax_code",
                name=op.f(f"uq_student_note_reads_{note}_note_id"),
            )
            for note in notes
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_student_note_reads")),
    )
    op.create_index(
        op.f("ix_student_note_reads_reader_tax_code"),
        "student_note_reads",
        ["reader_tax_code"],
    )


def upgrade() -> None:
    _add_format()
    _add_parts()
    _add_subjects()
    _add_reads()


# The parts are joined back into one text.
def downgrade() -> None:
    op.drop_table("student_note_reads")
    op.drop_table("teacher_note_subjects")

    op.drop_constraint(
        op.f("ck_teacher_notes_text_or_parts"),
        "teacher_notes",
        type_="check",
    )
    op.execute(
        "UPDATE teacher_notes "
        "SET text = concat_ws(E'\\n', worked_on, left_to_do, difficulties) "
        "WHERE text IS NULL"
    )

    for part in _PARTS:
        op.drop_column("teacher_notes", part)

    op.alter_column("teacher_notes", "text", nullable=False)

    op.drop_column("technical_notes", "markdown")
