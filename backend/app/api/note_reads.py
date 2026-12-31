from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Response, status

from app.api.dependencies import DbSession
from app.api.rbac import IdentityContext, require_role
from app.core.i18n import tr
from app.schemas.student_note import NotesRead
from app.services.student_notes import taught_subjects
from app.services.teaching_diary import record_reads

router = APIRouter(prefix="/people/{tax_code}/notes", tags=["people"])

Teacher = Annotated[IdentityContext, Depends(require_role("TEACHER"))]


# The notes a teacher has just opened: no longer marked as unread for them.
@router.put("/read", status_code=status.HTTP_204_NO_CONTENT)
async def mark_notes_read(
    tax_code: str,
    opened: NotesRead,
    identity: Teacher,
    db: DbSession,
) -> Response:
    code = tax_code.upper()

    if await taught_subjects(db, identity, code) is None:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(
                "Non hai accesso ai dati di questa persona.",
                "You don't have access to this person's data.",
            ),
        )

    await record_reads(
        db,
        reader=identity.tax_code,
        student_tax_code=code,
        opened=opened,
    )
    await db.commit()

    return Response(status_code=status.HTTP_204_NO_CONTENT)
