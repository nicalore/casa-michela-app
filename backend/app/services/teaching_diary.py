from typing import Final

from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.methodological_note import MethodologicalNote
from app.models.student_note_read import StudentNoteRead
from app.models.teacher_note import TeacherNote
from app.models.technical_note import TechnicalNote
from app.schemas.person import PersonResponse
from app.schemas.student_note import NotesRead

type _Note = type[TechnicalNote] | type[TeacherNote] | type[MethodologicalNote]

# The read's column and the note's model, by the kind the app names.
_KINDS: Final[dict[str, tuple[str, _Note]]] = {
    "technical": ("technical_note_id", TechnicalNote),
    "teacher": ("teacher_note_id", TeacherNote),
    "methodological": ("methodological_note_id", MethodologicalNote),
}


# The teachers' notes of these subjects only; an administrator's is for every one.
def diary_of_subjects(
    record: PersonResponse,
    subjects: frozenset[str],
) -> PersonResponse:
    return record.model_copy(
        update={
            "teacher_notes": [
                note
                for note in record.teacher_notes or []
                if not subjects.isdisjoint(note.subjects)
            ],
        }
    )


# A teacher's own notes are never unread for them.
async def mark_unread(db: AsyncSession, record: PersonResponse, reader: str) -> None:
    notes = {
        "technical": record.technical_notes or [],
        "teacher": record.teacher_notes or [],
        "methodological": record.methodological_notes or [],
    }

    for kind, (column_name, model) in _KINDS.items():
        if not notes[kind]:
            continue

        column = getattr(StudentNoteRead, column_name)
        read = set(
            await db.scalars(
                select(column)
                .join(model, model.id == column)
                .where(
                    StudentNoteRead.reader_tax_code == reader,
                    model.student_tax_code == record.fiscal_code,
                )
            )
        )

        for note in notes[kind]:
            note.unread = note.author_tax_code != reader and note.id not in read


# Another pupil's notes, or notes gone meanwhile, are left out.
async def record_reads(
    db: AsyncSession,
    *,
    reader: str,
    student_tax_code: str,
    opened: NotesRead,
) -> None:
    for kind, (column_name, model) in _KINDS.items():
        note_ids = await db.scalars(
            select(model.id).where(
                model.id.in_(getattr(opened, kind)),
                model.student_tax_code == student_tax_code,
            )
        )
        rows = [
            {"reader_tax_code": reader, column_name: note_id} for note_id in note_ids
        ]

        if rows:
            await db.execute(
                insert(StudentNoteRead).values(rows).on_conflict_do_nothing(),
            )
