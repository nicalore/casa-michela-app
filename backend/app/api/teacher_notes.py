from typing import Annotated

from fastapi import APIRouter, BackgroundTasks, Depends, Response, status

from app.api.dependencies import DbSession
from app.api.rbac import IdentityContext, require_role
from app.models.teacher_note import TeacherNote
from app.schemas.student_note import TeacherNoteWrite
from app.services import push
from app.services.student_notes import note_of_student
from app.services.teacher_note_notifications import (
    announce_teacher_note,
    teacher_note_deleted,
)
from app.services.teacher_notes import write_teacher_note

# Written by the teacher once the band is published, then never changed;
# read in the diary of its subjects, deleted by administrators only.
router = APIRouter(tags=["people"])

Teacher = Annotated[IdentityContext, Depends(require_role("TEACHER"))]
Administrator = Annotated[IdentityContext, Depends(require_role("ADMIN"))]


@router.post(
    "/lessons/{lesson_id}/teacher-notes/",
    status_code=status.HTTP_201_CREATED,
)
async def create_teacher_note(
    lesson_id: int,
    payload: TeacherNoteWrite,
    identity: Teacher,
    db: DbSession,
    background: BackgroundTasks,
) -> dict[str, int]:
    note = await write_teacher_note(
        db,
        teacher_tax_code=identity.tax_code,
        lesson_id=lesson_id,
        payload=payload,
    )
    batch = await announce_teacher_note(db, note)
    await db.commit()
    background.add_task(push.deliver, batch)

    return {"id": note.id}


@router.delete(
    "/people/{tax_code}/teacher-notes/{note_id}",
    status_code=status.HTTP_204_NO_CONTENT,
)
async def delete_teacher_note(
    tax_code: str,
    note_id: int,
    _: Administrator,
    db: DbSession,
    background: BackgroundTasks,
) -> Response:
    note = await note_of_student(
        db,
        TeacherNote,
        student_tax_code=tax_code.upper(),
        note_id=note_id,
    )

    batch = await teacher_note_deleted(db, note.id)
    await db.delete(note)
    await db.commit()
    background.add_task(push.deliver, batch)

    return Response(status_code=status.HTTP_204_NO_CONTENT)
