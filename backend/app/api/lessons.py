from collections.abc import Sequence
from datetime import date, time

from fastapi import APIRouter, Depends

from app.api.booking_presentation import (
    AvoidedTeachers,
    booking_people,
    booking_summary,
)
from app.api.dependencies import DbSession
from app.api.rbac import CurrentIdentity, IdentityContext, require_role
from app.core.i18n import tr
from app.core.time_band import TimeBandEnum
from app.models.lesson import Lesson
from app.models.lesson_booking import LessonBooking
from app.models.person import Person
from app.models.teacher_room_assignment import TeacherRoomAssignment
from app.repositories.calendar_publication_repository import (
    CalendarPublicationRepository,
)
from app.repositories.lesson_repository import LessonRepository
from app.repositories.teacher_room_assignment_repository import (
    TeacherRoomAssignmentRepository,
)
from app.schemas.association_subject import AssociationSubjectOption
from app.schemas.booking import BookingResponse, PresenceSummary
from app.schemas.lesson import (
    LessonCreate,
    LessonOverlap,
    LessonResponse,
    LessonUpdate,
)
from app.schemas.opening_day import OpeningModeEnum
from app.schemas.person import PersonOption
from app.schemas.room import RoomOption
from app.services.lesson_overlaps import overlaps_of
from app.services.lesson_service import LessonService
from app.services.room_occupancy import stretch_at

router = APIRouter(
    prefix="/lessons",
    tags=["lessons"],
    dependencies=[Depends(require_role("ADMIN", "TEACHER", "STUDENT", "PARENT"))],
)

_ADMIN_ONLY = [Depends(require_role("ADMIN"))]


# Its teacher and the administrators see every pupil; a family only its own.
def _visible_links(lesson: Lesson, identity: IdentityContext) -> list[LessonBooking]:
    if identity.is_admin or lesson.availability.teacher_tax_code == identity.tax_code:
        return list(lesson.lesson_bookings)

    return [
        link
        for link in lesson.lesson_bookings
        if link.booking.presence.student_tax_code in identity.own_student_tax_codes
        or link.booking.presence.booker_tax_code == identity.tax_code
    ]


def _booking_responses(
    links: Sequence[LessonBooking],
    people: dict[str, Person],
    avoided: AvoidedTeachers,
    identity: IdentityContext,
) -> list[BookingResponse]:
    responses = []

    for link in links:
        booking = link.booking
        presence = booking.presence
        summary = booking_summary(
            booking,
            people,
            avoided.get(presence.student_tax_code, []),
        )

        # A pupil's wishes are for the pupil, the parents and the administrators.
        if (
            not identity.is_admin
            and presence.student_tax_code not in identity.own_student_tax_codes
        ):
            summary = summary.model_copy(update={"preferred_teachers": []})

        responses.append(
            BookingResponse(
                **summary.model_dump(),
                presence_id=booking.presence_id,
                presence=PresenceSummary(
                    id=presence.id,
                    date=presence.date,
                    start_time=presence.start_time,
                    end_time=presence.end_time,
                    student=PersonOption.model_validate(
                        people[presence.student_tax_code],
                    ),
                ),
            ),
        )

    return responses


TeacherHours = dict[tuple[date, str], list[tuple[int, time, time]]]


def _overlaps(lesson: Lesson, hours: TeacherHours) -> list[LessonOverlap]:
    others = [
        (start_time, end_time)
        for lesson_id, start_time, end_time in hours.get(
            (lesson.date, lesson.availability.teacher_tax_code),
            [],
        )
        if lesson_id != lesson.id
    ]

    return [
        LessonOverlap(start_time=start_time, end_time=end_time)
        for start_time, end_time in overlaps_of(
            lesson.start_time,
            lesson.end_time,
            others,
        )
    ]


def _to_response(
    lesson: Lesson,
    links: Sequence[LessonBooking],
    people: dict[str, Person],
    avoided: AvoidedTeachers,
    rooms: dict[tuple[date, str], list[TeacherRoomAssignment]],
    settled: set[tuple[date, str]],
    hours: TeacherHours,
    warnings: list[str],
    identity: IdentityContext,
) -> LessonResponse:
    teacher_tax_code = lesson.availability.teacher_tax_code

    # The teacher's room at that hour, for a lesson in person only: none online,
    # even from the association, nor across a room change.
    assignment = (
        stretch_at(
            rooms.get((lesson.date, teacher_tax_code), []),
            lesson.start_time,
            lesson.end_time,
        )
        if lesson.mode == "presence"
        else None
    )

    return LessonResponse(
        id=lesson.id,
        availability_id=lesson.availability_id,
        teacher_tax_code=teacher_tax_code,
        teacher=PersonOption.model_validate(people[teacher_tax_code]),
        date=lesson.date,
        teacher_mode=OpeningModeEnum(lesson.teacher_mode),
        mode=OpeningModeEnum(lesson.mode),
        band=TimeBandEnum(lesson.band),
        start_time=lesson.start_time,
        end_time=lesson.end_time,
        room=(
            RoomOption.model_validate(assignment.room)
            if assignment is not None
            else None
        ),
        disciplines=[
            AssociationSubjectOption.model_validate(row.association_subject)
            for row in lesson.lesson_disciplines
        ],
        bookings=_booking_responses(links, people, avoided, identity),
        is_locked=(lesson.date, lesson.band) in settled,
        overlaps=_overlaps(lesson, hours),
        warnings=warnings,
        created_at=lesson.created_at,
        updated_at=lesson.updated_at,
    )


async def _to_responses(
    db: DbSession,
    lessons: Sequence[Lesson],
    identity: IdentityContext,
    *,
    warnings: list[str] | None = None,
) -> list[LessonResponse]:
    if not lessons:
        return []

    visible = {lesson.id: _visible_links(lesson, identity) for lesson in lessons}
    bookings = [link.booking for links in visible.values() for link in links]
    people, avoided = await booking_people(
        db,
        bookings,
        students=(booking.presence.student_tax_code for booking in bookings),
        also=(lesson.availability.teacher_tax_code for lesson in lessons),
    )

    # A pupil's avoided teachers are for the pupil and the parents, not the teacher.
    if not identity.is_admin:
        avoided = {
            code: teachers
            for code, teachers in avoided.items()
            if code in identity.own_student_tax_codes
        }

    assignments = TeacherRoomAssignmentRepository(db)
    rooms: dict[tuple[date, str], list[TeacherRoomAssignment]] = {}

    for assignment in await assignments.list_for_days(
        {lesson.date for lesson in lessons},
    ):
        rooms.setdefault((assignment.date, assignment.teacher_tax_code), []).append(
            assignment,
        )

    settled = await CalendarPublicationRepository(db).find_settled_pairs(
        {(lesson.date, lesson.band) for lesson in lessons},
    )

    hours = await LessonRepository(db).hours_of_teachers(
        {lesson.date for lesson in lessons},
        {lesson.availability.teacher_tax_code for lesson in lessons},
    )

    return [
        _to_response(
            lesson,
            visible[lesson.id],
            people,
            avoided,
            rooms,
            settled,
            hours,
            warnings or [],
            identity,
        )
        for lesson in lessons
    ]


def _service(db: DbSession) -> LessonService:
    return LessonService(LessonRepository(db))


@router.get("/", response_model=list[LessonResponse])
async def list_lessons(
    identity: CurrentIdentity,
    db: DbSession,
    date_from: date | None = None,
    date_to: date | None = None,
    band: TimeBandEnum | None = None,
    mode: OpeningModeEnum | None = None,
    teacher_tax_code: str | None = None,
) -> list[LessonResponse]:
    lessons = await _service(db).list_for(
        identity,
        date_from=date_from,
        date_to=date_to,
        band=str(band) if band is not None else None,
        mode=str(mode) if mode is not None else None,
        teacher_tax_code=teacher_tax_code,
    )

    return await _to_responses(db, lessons, identity)


@router.post("/", response_model=LessonResponse, dependencies=_ADMIN_ONLY)
async def create_lesson(
    payload: LessonCreate,
    identity: CurrentIdentity,
    db: DbSession,
) -> LessonResponse:
    lesson, warnings = await _service(db).create(identity, payload)

    return (await _to_responses(db, [lesson], identity, warnings=warnings))[0]


@router.get("/{lesson_id}", response_model=LessonResponse)
async def get_lesson(
    lesson_id: int,
    identity: CurrentIdentity,
    db: DbSession,
) -> LessonResponse:
    lesson = await _service(db).get_visible_or_404(identity, lesson_id)

    return (await _to_responses(db, [lesson], identity))[0]


@router.put("/{lesson_id}", response_model=LessonResponse, dependencies=_ADMIN_ONLY)
async def update_lesson(
    lesson_id: int,
    payload: LessonUpdate,
    identity: CurrentIdentity,
    db: DbSession,
) -> LessonResponse:
    lesson, warnings = await _service(db).update(identity, lesson_id, payload)

    return (await _to_responses(db, [lesson], identity, warnings=warnings))[0]


@router.delete("/{lesson_id}", dependencies=_ADMIN_ONLY)
async def delete_lesson(
    lesson_id: int,
    identity: CurrentIdentity,
    db: DbSession,
) -> dict[str, str]:
    await _service(db).delete(identity, lesson_id)

    return {"detail": tr("Lezione eliminata", "Lesson deleted")}


@router.delete("/{lesson_date}/{band}", dependencies=_ADMIN_ONLY)
async def clear_band(
    lesson_date: date,
    band: TimeBandEnum,
    identity: CurrentIdentity,
    db: DbSession,
) -> dict[str, int]:
    deleted = await _service(db).clear_band(identity, lesson_date, band)

    return {"deleted": deleted}
