from __future__ import annotations

from sqlalchemy import CheckConstraint, ForeignKey, Integer, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base
from app.models.mixins import CreatedAtMixin


# A teacher opened a note on a pupil: it is no longer marked as unread for them.
class StudentNoteRead(CreatedAtMixin, Base):
    __tablename__ = "student_note_reads"

    __table_args__ = (
        UniqueConstraint("technical_note_id", "reader_tax_code"),
        UniqueConstraint("teacher_note_id", "reader_tax_code"),
        UniqueConstraint("methodological_note_id", "reader_tax_code"),
        CheckConstraint(
            "num_nonnulls(technical_note_id, teacher_note_id, "
            "methodological_note_id) = 1",
            name="one_note",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)

    reader_tax_code: Mapped[str] = mapped_column(
        # tax_code is a mutable natural key, so onupdate is required here.
        ForeignKey("people.tax_code", ondelete="CASCADE", onupdate="CASCADE"),
        nullable=False,
        index=True,
    )

    technical_note_id: Mapped[int | None] = mapped_column(
        ForeignKey("technical_notes.id", ondelete="CASCADE"),
        nullable=True,
    )

    teacher_note_id: Mapped[int | None] = mapped_column(
        ForeignKey("teacher_notes.id", ondelete="CASCADE"),
        nullable=True,
    )

    methodological_note_id: Mapped[int | None] = mapped_column(
        ForeignKey("methodological_notes.id", ondelete="CASCADE"),
        nullable=True,
    )
