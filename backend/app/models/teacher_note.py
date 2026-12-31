from __future__ import annotations

from datetime import date
from typing import TYPE_CHECKING

from sqlalchemy import CheckConstraint, Date, ForeignKey, Integer, String
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.core import field_lengths
from app.db.base import Base
from app.models.constraints import (
    no_surrounding_whitespace_constraints,
    not_blank_constraints,
    not_blank_when_present_constraints,
)
from app.models.mixins import CreatedAtMixin

if TYPE_CHECKING:
    from app.models.association_subject import AssociationSubject
    from app.models.ministry_subject import MinistrySubject
    from app.models.person import Person
    from app.models.student import Student


# A teacher's note on a lesson, in the diary of its subjects; never changed.
class TeacherNote(CreatedAtMixin, Base):
    __tablename__ = "teacher_notes"

    __table_args__ = (
        *not_blank_constraints("text", "subject"),
        *not_blank_when_present_constraints("worked_on", "left_to_do", "difficulties"),
        *no_surrounding_whitespace_constraints(
            "text",
            "subject",
            "worked_on",
            "left_to_do",
            "difficulties",
        ),
        CheckConstraint(
            "(text IS NULL) = "
            "(num_nonnulls(worked_on, left_to_do, difficulties) > 0)",
            name="text_or_parts",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)

    student_tax_code: Mapped[str] = mapped_column(
        # tax_code is a mutable natural key, so onupdate is required here.
        ForeignKey("students.tax_code", ondelete="CASCADE", onupdate="CASCADE"),
        nullable=False,
        index=True,
    )

    # The person, not the teacher row: a note outlives its author's role.
    author_tax_code: Mapped[str] = mapped_column(
        ForeignKey("people.tax_code", onupdate="CASCADE"),
        nullable=False,
        index=True,
    )

    # Kept when the lesson goes: day and subject are copied below for that.
    lesson_id: Mapped[int | None] = mapped_column(
        ForeignKey("lessons.id", ondelete="SET NULL"),
        nullable=True,
        index=True,
    )

    lesson_date: Mapped[date] = mapped_column(Date, nullable=False)

    # The name the teacher read on the lesson: discipline, ministry subject or service.
    subject: Mapped[str] = mapped_column(String(field_lengths.NAME), nullable=False)

    # A note not told in parts.
    text: Mapped[str | None] = mapped_column(
        String(field_lengths.STUDENT_NOTE),
        nullable=True,
    )

    worked_on: Mapped[str | None] = mapped_column(
        String(field_lengths.DIARY_PART),
        nullable=True,
    )

    left_to_do: Mapped[str | None] = mapped_column(
        String(field_lengths.DIARY_PART),
        nullable=True,
    )

    difficulties: Mapped[str | None] = mapped_column(
        String(field_lengths.DIARY_PART),
        nullable=True,
    )

    student: Mapped[Student] = relationship(back_populates="teacher_notes")

    author: Mapped[Person] = relationship(viewonly=True)

    subjects: Mapped[list[TeacherNoteSubject]] = relationship(
        cascade="all, delete-orphan",
        passive_deletes=True,
        order_by="TeacherNoteSubject.id",
    )

    # As named today; the copied name once the subject itself is gone.
    @property
    def subject_names(self) -> list[str]:
        return [row.name for row in self.subjects] or [self.subject]


# What a note's lesson was about: exactly one of the three.
class TeacherNoteSubject(Base):
    __tablename__ = "teacher_note_subjects"

    __table_args__ = (
        CheckConstraint(
            "num_nonnulls(ministry_subject_id, association_subject_id, "
            "service_name) = 1",
            name="one_subject",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)

    teacher_note_id: Mapped[int] = mapped_column(
        ForeignKey("teacher_notes.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )

    ministry_subject_id: Mapped[int | None] = mapped_column(
        ForeignKey("ministry_subjects.id", ondelete="CASCADE", onupdate="CASCADE"),
        nullable=True,
        index=True,
    )

    association_subject_id: Mapped[int | None] = mapped_column(
        ForeignKey("association_subjects.id", ondelete="CASCADE", onupdate="CASCADE"),
        nullable=True,
        index=True,
    )

    service_name: Mapped[str | None] = mapped_column(
        ForeignKey("services.name", ondelete="CASCADE", onupdate="CASCADE"),
        nullable=True,
        index=True,
    )

    ministry_subject: Mapped[MinistrySubject | None] = relationship()

    association_subject: Mapped[AssociationSubject | None] = relationship()

    @property
    def name(self) -> str:
        named = self.ministry_subject or self.association_subject

        return self.service_name or "" if named is None else named.name
