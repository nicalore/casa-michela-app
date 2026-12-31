from typing import Annotated, Final

from fastapi import APIRouter, Depends, HTTPException, Response, status

from app.api.dependencies import DbSession
from app.api.rbac import CurrentIdentity, IdentityContext, require_role
from app.core.i18n import tr
from app.models.technical_note import TechnicalNote
from app.schemas.student_note import StudentNoteResponse, TechnicalNoteWrite
from app.services.student_notes import (
    check_technical_note_reader,
    load_note,
    note_image,
    note_of_student,
    note_response,
    student_or_404,
)

_NOT_THE_AUTHOR_ERROR: Final[tuple[str, str]] = (
    "Non hai i permessi per accedere a questa risorsa",
    "You don't have permission to access this resource",
)

# The administrators' notes in the diary: each changes their own, any deletes any.
router = APIRouter(prefix="/people/{tax_code}/technical-notes", tags=["people"])

Administrator = Annotated[IdentityContext, Depends(require_role("ADMIN"))]


@router.post(
    "/",
    status_code=status.HTTP_201_CREATED,
    response_model=StudentNoteResponse,
)
async def create_technical_note(
    tax_code: str,
    payload: TechnicalNoteWrite,
    identity: Administrator,
    db: DbSession,
) -> StudentNoteResponse:
    student = await student_or_404(db, tax_code)

    note = TechnicalNote(
        student_tax_code=student.tax_code,
        author_tax_code=identity.tax_code,
        text=payload.text,
    )
    db.add(note)
    await db.commit()

    return note_response(await load_note(db, TechnicalNote, note.id))


@router.put("/{note_id}", response_model=StudentNoteResponse)
async def update_technical_note(
    tax_code: str,
    note_id: int,
    payload: TechnicalNoteWrite,
    identity: Administrator,
    db: DbSession,
) -> StudentNoteResponse:
    note = await note_of_student(
        db,
        TechnicalNote,
        student_tax_code=tax_code.upper(),
        note_id=note_id,
    )

    if note.author_tax_code != identity.tax_code:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(*_NOT_THE_AUTHOR_ERROR),
        )

    # The new text is plain: what a Markdown note showed goes with its marks.
    await db.refresh(note, ["images"])
    note.text = payload.text
    note.markdown = False
    note.images = []
    await db.commit()

    return note_response(await load_note(db, TechnicalNote, note_id))


@router.get("/{note_id}/images/{image_key}")
async def get_technical_note_image(
    tax_code: str,
    note_id: int,
    image_key: str,
    identity: CurrentIdentity,
    db: DbSession,
) -> Response:
    code = tax_code.upper()
    await check_technical_note_reader(db, identity, code)
    image = await note_image(
        db,
        TechnicalNote,
        student_tax_code=code,
        note_id=note_id,
        image_key=image_key,
    )

    return Response(content=image.content, media_type=image.content_type)


@router.delete("/{note_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_technical_note(
    tax_code: str,
    note_id: int,
    _: Administrator,
    db: DbSession,
) -> Response:
    note = await note_of_student(
        db,
        TechnicalNote,
        student_tax_code=tax_code.upper(),
        note_id=note_id,
    )

    await db.delete(note)
    await db.commit()

    return Response(status_code=status.HTTP_204_NO_CONTENT)
