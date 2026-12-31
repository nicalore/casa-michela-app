from typing import Final

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import joinedload

from app.models.booking import Booking
from app.models.lesson import Lesson
from app.models.lesson_booking import LessonBooking
from app.models.ministry_subject import MinistrySubject
from app.models.teacher_note import TeacherNote, TeacherNoteSubject
from app.repositories.calendar_publication_repository import (
    CalendarPublicationRepository,
)
from app.schemas.student_note import TeacherNoteResponse, TeacherNoteWrite
from app.services.bilingual import Bilingual

_LESSON_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Lezione non trovata",
    "Lesson not found",
)
_BOOKING_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Prenotazione non trovata",
    "Booking not found",
)
_NOT_THEIR_LESSON_ERROR: Final[Bilingual] = Bilingual(
    "Non hai i permessi per accedere a questa risorsa",
    "You don't have permission to access this resource",
)

# The frontend's fallback for a ministry subject it cannot name.
_UNNAMED_SUBJECT: Final[str] = "Materia"


def teacher_note_response(note: TeacherNote) -> TeacherNoteResponse:
    parts = (note.worked_on, note.left_to_do, note.difficulties)

    return TeacherNoteResponse(
        id=note.id,
        text=note.text or "\n".join(part for part in parts if part),
        worked_on=note.worked_on,
        left_to_do=note.left_to_do,
        difficulties=note.difficulties,
        author_tax_code=note.author_tax_code,
        author_name=f"{note.author.first_name} {note.author.last_name}",
        created_at=note.created_at,
        lesson_date=note.lesson_date,
        subject=note.subject,
        subjects=note.subject_names,
    )


async def _subject_of(
    db: AsyncSession,
    booking: Booking,
) -> tuple[str, TeacherNoteSubject | None]:
    if booking.service_name is not None:
        name = booking.service_name

        return name, TeacherNoteSubject(service_name=name)

    if booking.association_subject is not None:
        discipline = booking.association_subject

        return discipline.name, TeacherNoteSubject(association_subject=discipline)

    for requested in booking.subjects_requested:
        subject = await db.get(MinistrySubject, requested.ministry_subject_id)

        if subject is not None:
            return subject.name, TeacherNoteSubject(ministry_subject=subject)

    return _UNNAMED_SUBJECT, None


async def write_teacher_note(
    db: AsyncSession,
    *,
    teacher_tax_code: str,
    lesson_id: int,
    payload: TeacherNoteWrite,
) -> TeacherNote:
    booking_load = joinedload(Lesson.lesson_bookings).joinedload(LessonBooking.booking)
    stmt = (
        select(Lesson)
        .options(
            joinedload(Lesson.availability),
            booking_load.joinedload(Booking.presence),
            booking_load.joinedload(Booking.association_subject),
            booking_load.selectinload(Booking.subjects_requested),
        )
        .where(Lesson.id == lesson_id)
    )
    lesson = (await db.execute(stmt)).unique().scalar_one_or_none()

    if lesson is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=_LESSON_NOT_FOUND_ERROR.for_request(),
        )

    if lesson.availability.teacher_tax_code != teacher_tax_code:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=_NOT_THEIR_LESSON_ERROR.for_request(),
        )

    # Unpublished, the lesson is not shown to its teacher yet.
    publications = CalendarPublicationRepository(db)

    if not await publications.is_published(lesson.date, lesson.band):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=_LESSON_NOT_FOUND_ERROR.for_request(),
        )

    bookings = [link.booking for link in lesson.lesson_bookings]

    if not bookings:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=_BOOKING_NOT_FOUND_ERROR.for_request(),
        )

    # The note is about the whole lesson: every subject in it, each named once.
    subjects = dict([await _subject_of(db, booking) for booking in bookings])

    note = TeacherNote(
        student_tax_code=bookings[0].presence.student_tax_code,
        author_tax_code=teacher_tax_code,
        lesson_id=lesson.id,
        lesson_date=lesson.date,
        subject=", ".join(subjects),
        subjects=[subject for subject in subjects.values() if subject is not None],
        text=payload.text,
        worked_on=payload.worked_on,
        left_to_do=payload.left_to_do,
        difficulties=payload.difficulties,
    )
    db.add(note)

    return note

