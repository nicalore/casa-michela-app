from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date, time
from typing import Final, Protocol

from fastapi import HTTPException, status
from sqlalchemy import Select, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Mapped

from app.api.rbac import IdentityContext
from app.core.integrity import integrity_guard
from app.core.optimistic_concurrency import assert_not_stale
from app.core.time_band import TimeBandEnum, assert_within_single_band, band_of
from app.core.time_step import fits_a_window
from app.models.association_subject import AssociationSubject
from app.models.availability import Availability
from app.models.booking import Booking
from app.models.competence_waiver import CompetenceWaiver
from app.models.lesson import Lesson
from app.models.lesson_booking import LessonBooking
from app.models.lesson_discipline import LessonDiscipline
from app.models.ministry_association_subject import MinistryAssociationSubject
from app.models.person import GenderEnum
from app.models.presence import Presence
from app.models.school_enrollment import SchoolEnrollment
from app.models.student_not_preferred_teacher import StudentNotPreferredTeacher
from app.models.study_program import EducationLevelEnum, StudyProgram
from app.models.study_program_subject import StudyProgramSubject
from app.models.teacher_service import TeacherService
from app.models.teaching_competence import TeachingCompetence
from app.repositories.booking_repository import BOOKING_EAGER_LOADER
from app.repositories.calendar_activity_repository import (
    CalendarActivityRepository,
)
from app.repositories.lesson_repository import LessonRepository, LessonVisibility
from app.repositories.person_repository import PersonRepository
from app.schemas.lesson import LessonCreate, LessonUpdate
from app.services.bilingual import Bilingual
from app.services.calendar_freeze import assert_not_started
from app.services.lesson_guard import (
    assert_band_claimed,
    assert_band_editable,
    assert_bands_claimed,
    assert_bands_editable,
    assert_teacher_not_excluded,
)
from app.services.teacher_band_mode import (
    BandHour,
    assert_one_mode,
    settle_teacher_band,
)
from app.services.teacher_occupancy import (
    MAX_CONCURRENT_STUDENTS,
    UNCAPPED_LEVELS,
    online_cannot_overlap_error,
    overcrowded,
    overlaps_an_online_hour,
    spans_with,
    students_of,
    too_many_students_error,
)
from app.services.teaching_competence import lacks_competence

_ENTITY_LABEL: Final[Bilingual] = Bilingual(
    "la lezione",
    "the lesson",
)
_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Lezione non trovata",
    "Lesson not found",
)
_CREATE_ERROR: Final[Bilingual] = Bilingual(
    "Errore durante la creazione della lezione.",
    "Something went wrong while creating the lesson.",
)
_UPDATE_ERROR: Final[Bilingual] = Bilingual(
    "Errore durante l'aggiornamento.",
    "Something went wrong while saving.",
)

_AVAILABILITY_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Disponibilità non trovata",
    "Availability not found",
)

_UNKNOWN_BOOKINGS_ERROR: Final[Bilingual] = Bilingual(
    "Alcune prenotazioni non esistono: {ids}.",
    "Some bookings do not exist: {ids}.",
)

_UNKNOWN_DISCIPLINES_ERROR: Final[Bilingual] = Bilingual(
    "Alcune discipline non esistono: {ids}.",
    "Some disciplines do not exist: {ids}.",
)

_OUTSIDE_AVAILABILITY_ERROR: Final[Bilingual] = Bilingual(
    "Fuori dalla disponibilità del docente ({start} - {end}).",
    "Outside the teacher's availability ({start} - {end}).",
)

_MIXED_MODES_ERROR: Final[Bilingual] = Bilingual(
    "Una lezione si deve svolgere interamente nella stessa modalità.",
    "A lesson must take place entirely in the same mode.",
)

_ONE_PUPIL_ERROR: Final[Bilingual] = Bilingual(
    "Una lezione è di un solo studente: per più studenti crea lezioni separate.",
    "A lesson has a single student: for more students create separate lessons.",
)

_TEACHER_AT_HOME_ERROR: Final[Bilingual] = Bilingual(
    "Un docente collegato da casa non può tenere una lezione in presenza.",
    "A teacher connected from home cannot teach a lesson in person.",
)

_WRONG_DAY_ERROR: Final[Bilingual] = Bilingual(
    "La prenotazione di {student} non è nel giorno della disponibilità.",
    "{student}'s booking is not on the day of the availability.",
)

_OUTSIDE_PRESENCE_ERROR: Final[Bilingual] = Bilingual(
    "La lezione non rientra nelle ore di presenza di {student} ({hours}).",
    "The lesson does not fall within {student}'s attendance hours ({hours}).",
)

_STUDENT_OVERLAP_ERROR: Final[Bilingual] = Bilingual(
    "Uno studente ha già un'altra lezione a quest'ora.",
    "A student already has another lesson at this time.",
)

# An activity occupies the teacher outright: unlike lessons, it never overlaps.
_MISSING_COMPETENCE_ERROR: Final[Bilingual] = Bilingual(
    "Il docente non ha la competenza per: {subjects}.",
    "The teacher is not qualified for: {subjects}.",
)

_MISSING_SERVICE_ERROR: Final[Bilingual] = Bilingual(
    "Il docente non ha la competenza per: {services}.",
    "The teacher is not qualified for: {services}.",
)

_NOT_PREFERRED_WARNINGS: Final[dict[GenderEnum, Bilingual]] = {
    GenderEnum.M: Bilingual(
        "Il docente {teacher} è indicato come non preferito da {student}.",
        "The teacher {teacher} is marked as not preferred by {student}.",
    ),
    GenderEnum.F: Bilingual(
        "La docente {teacher} è indicata come non preferita da {student}.",
        "The teacher {teacher} is marked as not preferred by {student}.",
    ),
}


class _HasId(Protocol):
    id: Mapped[int]


def _format_time(value: time) -> str:
    return value.strftime("%H:%M")


def _person_label(person: object) -> str:
    first = getattr(person, "first_name", "") or ""
    last = getattr(person, "last_name", "") or ""

    return f"{first} {last}".strip()


@dataclass(frozen=True)
class _ValidatedLesson:
    availability: Availability
    mode: str
    bookings: list[Booking]
    disciplines: list[AssociationSubject]
    warnings: list[str]
    waivers: list[CompetenceWaiver]

    def links(self) -> list[LessonBooking]:
        return [LessonBooking(booking=booking) for booking in self.bookings]

    def discipline_rows(self) -> list[LessonDiscipline]:
        return [
            LessonDiscipline(association_subject_id=subject.id)
            for subject in self.disciplines
        ]


class LessonService:
    def __init__(self, repository: LessonRepository) -> None:
        self.repository = repository

    @property
    def session(self) -> AsyncSession:
        return self.repository.session

    def _visibility_for(self, identity: IdentityContext) -> LessonVisibility:
        if identity.reads_everything:
            return LessonVisibility()

        student_tax_codes = set()

        if "STUDENT" in identity.roles:
            student_tax_codes.add(identity.tax_code)

        if "PARENT" in identity.roles:
            student_tax_codes |= set(identity.child_tax_codes)

        return LessonVisibility(
            teacher_tax_code=(
                identity.tax_code if "TEACHER" in identity.roles else None
            ),
            student_tax_codes=frozenset(student_tax_codes),
            booker_tax_code=identity.tax_code,
            published_only=True,
        )

    async def _fetch_in_order_or_400[T: _HasId](
        self,
        stmt: Select[tuple[T]],
        identifiers: Sequence[int],
        *,
        error: str,
    ) -> list[T]:
        found = {row.id: row for row in (await self.session.scalars(stmt)).all()}
        missing = [value for value in identifiers if value not in found]

        if missing:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=error.format(ids=", ".join(str(value) for value in missing)),
            )

        return [found[value] for value in identifiers]

    async def _availability_or_404(self, availability_id: int) -> Availability:
        availability = await self.session.scalar(
            select(Availability).where(Availability.id == availability_id),
        )

        if availability is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=_AVAILABILITY_NOT_FOUND_ERROR.for_request(),
            )

        return availability

    async def _bookings_or_400(self, booking_ids: Sequence[int]) -> list[Booking]:
        return await self._fetch_in_order_or_400(
            select(Booking)
            .options(*BOOKING_EAGER_LOADER)
            .where(Booking.id.in_(booking_ids)),
            booking_ids,
            error=_UNKNOWN_BOOKINGS_ERROR.for_request(),
        )

    async def _disciplines_or_400(
        self,
        association_subject_ids: Sequence[int],
    ) -> list[AssociationSubject]:
        if not association_subject_ids:
            return []

        return await self._fetch_in_order_or_400(
            select(AssociationSubject).where(
                AssociationSubject.id.in_(association_subject_ids),
            ),
            association_subject_ids,
            error=_UNKNOWN_DISCIPLINES_ERROR.for_request(),
        )

    def _assert_within_availability(
        self,
        availability: Availability,
        start_time: time,
        end_time: time,
    ) -> None:
        if start_time < availability.start_time or end_time > availability.end_time:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=_OUTSIDE_AVAILABILITY_ERROR.for_request().format(
                    start=_format_time(availability.start_time),
                    end=_format_time(availability.end_time),
                ),
            )

    # Pupils never share a card: two in the same hour are two lessons side by side.
    @staticmethod
    def _assert_one_pupil(bookings: Sequence[Booking]) -> None:
        if len({booking.presence.student_tax_code for booking in bookings}) > 1:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=_ONE_PUPIL_ERROR.for_request(),
            )

    async def _resolve_mode(
        self,
        availability: Availability,
        bookings: Sequence[Booking],
        start_time: time,
        end_time: time,
    ) -> tuple[str, set[str]]:
        modes = {booking.presence.mode for booking in bookings}

        if len(modes) > 1:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=_MIXED_MODES_ERROR.for_request(),
            )

        mode = modes.pop()

        if availability.mode == "online" and mode == "presence":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=_TEACHER_AT_HOME_ERROR.for_request(),
            )

        students = set()
        people = await PersonRepository(self.session).get_options(
            booking.presence.student_tax_code for booking in bookings
        )
        hours = await self._hours_of(bookings)

        for booking in bookings:
            presence = booking.presence
            student = _person_label(people.get(presence.student_tax_code))

            if presence.date != availability.date:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=_WRONG_DAY_ERROR.for_request().format(student=student),
                )

            windows = hours.get(
                (
                    presence.student_tax_code,
                    presence.date,
                    presence.mode,
                    band_of(presence.start_time),
                ),
                [],
            )

            if not fits_a_window(start_time, end_time, windows):
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=_OUTSIDE_PRESENCE_ERROR.for_request().format(
                        student=student,
                        hours=", ".join(
                            f"{_format_time(start)} - {_format_time(end)}"
                            for start, end in windows
                        ),
                    ),
                )

            students.add(presence.student_tax_code)

        return mode, students

    # Every stretch of that day, mode and band: a lesson may sit in any of the band's.
    async def _hours_of(
        self,
        bookings: Sequence[Booking],
    ) -> dict[tuple[str, date, str, TimeBandEnum], list[tuple[time, time]]]:
        rows = await self.session.execute(
            select(
                Presence.student_tax_code,
                Presence.date,
                Presence.mode,
                Presence.start_time,
                Presence.end_time,
            )
            .where(
                Presence.student_tax_code.in_(
                    {booking.presence.student_tax_code for booking in bookings},
                ),
                Presence.date.in_({booking.presence.date for booking in bookings}),
            )
            .order_by(Presence.start_time),
        )

        hours: dict[tuple[str, date, str, TimeBandEnum], list[tuple[time, time]]] = {}

        for student_tax_code, day, mode, start_time, end_time in rows:
            key = (student_tax_code, day, mode, band_of(start_time))
            hours.setdefault(key, []).append((start_time, end_time))

        return hours

    async def _assert_no_overlaps(
        self,
        *,
        availability: Availability,
        mode: str,
        student_tax_codes: set[str],
        start_time: time,
        end_time: time,
        exclude_id: int | None,
    ) -> None:
        overlapping = await self.repository.find_overlapping_teacher_lessons(
            teacher_tax_code=availability.teacher_tax_code,
            day=availability.date,
            start_time=start_time,
            end_time=end_time,
            exclude_ids=() if exclude_id is None else (exclude_id,),
        )

        if overlaps_an_online_hour(overlapping, mode=mode):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=online_cannot_overlap_error(),
            )

        pupils = student_tax_codes.union(*(students_of(row) for row in overlapping))

        # Levels matter only past the limit.
        uncapped = (
            await self._uncapped_students(pupils)
            if len(pupils) > MAX_CONCURRENT_STUDENTS
            else set()
        )

        crowded = overcrowded(
            spans_with(
                overlapping,
                start_time=start_time,
                end_time=end_time,
                students=student_tax_codes,
                uncapped=uncapped,
            ),
        )

        if crowded:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=too_many_students_error(),
            )

        # Lessons in the building may run alongside an activity; online ones may not.
        if mode == "online":
            occupied = await CalendarActivityRepository(
                self.session,
            ).find_teacher_overlap(
                teacher_tax_code=availability.teacher_tax_code,
                day=availability.date,
                start_time=start_time,
                end_time=end_time,
            )

            if occupied is not None:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=online_cannot_overlap_error(),
                )

        busy = await self.repository.find_student_overlap(
            student_tax_codes=student_tax_codes,
            day=availability.date,
            start_time=start_time,
            end_time=end_time,
            exclude_id=exclude_id,
        )

        if busy is not None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=_STUDENT_OVERLAP_ERROR.for_request(),
            )

    # Highest start_year wins, as the app reads it (api/people.py _latest_enrollment).
    async def _latest_programmes(
        self,
        tax_codes: set[str],
    ) -> dict[str, tuple[int, EducationLevelEnum]]:
        if not tax_codes:
            return {}

        rows = await self.session.execute(
            select(
                SchoolEnrollment.student_tax_code,
                StudyProgram.id,
                StudyProgram.level,
            )
            .join(StudyProgram, StudyProgram.id == SchoolEnrollment.study_program_id)
            .where(SchoolEnrollment.student_tax_code.in_(tax_codes))
            .order_by(SchoolEnrollment.start_year),
        )

        return {
            student_tax_code: (programme, level)
            for student_tax_code, programme, level in rows
        }

    async def _study_programmes_of(
        self,
        bookings: Sequence[Booking],
    ) -> set[int]:
        latest = await self._latest_programmes(
            {booking.presence.student_tax_code for booking in bookings},
        )

        return {programme for programme, _ in latest.values()}

    # Without an enrollment a pupil keeps the limit.
    async def _uncapped_students(self, tax_codes: set[str]) -> set[str]:
        latest = await self._latest_programmes(tax_codes)

        return {
            student_tax_code
            for student_tax_code, (_, level) in latest.items()
            if level in UNCAPPED_LEVELS
        }

    async def _disciplines_within(
        self,
        programmes: set[int],
        disciplines: Sequence[AssociationSubject],
    ) -> set[int]:
        if not programmes or not disciplines:
            return set()

        rows = await self.session.scalars(
            select(MinistryAssociationSubject.association_subject_id)
            .join(
                StudyProgramSubject,
                StudyProgramSubject.ministry_subject_id
                == MinistryAssociationSubject.ministry_subject_id,
            )
            .where(
                StudyProgramSubject.study_program_id.in_(programmes),
                MinistryAssociationSubject.association_subject_id.in_(
                    [subject.id for subject in disciplines],
                ),
            ),
        )

        return set(rows)

    async def _discipline_refusal(
        self,
        teacher_tax_code: str,
        disciplines: Sequence[AssociationSubject],
        bookings: Sequence[Booking],
    ) -> str | None:
        programmes = await self._study_programmes_of(bookings)
        within = await self._disciplines_within(programmes, disciplines)

        rows = (
            await self.session.execute(
                select(
                    TeachingCompetence.association_subject_id,
                    TeachingCompetence.study_program_id,
                ).where(
                    TeachingCompetence.teacher_tax_code == teacher_tax_code,
                    TeachingCompetence.association_subject_id.in_(
                        [subject.id for subject in disciplines],
                    ),
                    TeachingCompetence.valid_to.is_(None),
                ),
            )
        ).all()

        granted = {(subject_id, programme) for subject_id, programme in rows}
        any_programme = {subject_id for subject_id, _ in rows}

        lacking = sorted(
            subject.name
            for subject in disciplines
            if lacks_competence(
                subject.id,
                programmes=programmes,
                within=within,
                granted=granted,
                any_programme=any_programme,
            )
        )

        if not lacking:
            return None

        return _MISSING_COMPETENCE_ERROR.for_request().format(
            subjects=", ".join(lacking),
        )

    async def _service_refusal(
        self,
        teacher_tax_code: str,
        bookings: Sequence[Booking],
    ) -> str | None:
        service_names = {
            booking.service_name
            for booking in bookings
            if booking.service_name is not None
        }

        if not service_names:
            return None

        offered = set(
            await self.session.scalars(
                select(TeacherService.service_name).where(
                    TeacherService.teacher_tax_code == teacher_tax_code,
                    TeacherService.service_name.in_(service_names),
                    TeacherService.valid_to.is_(None),
                ),
            ),
        )

        lacking = sorted(service_names - offered)

        if not lacking:
            return None

        return _MISSING_SERVICE_ERROR.for_request().format(services=", ".join(lacking))

    async def _competence_refusal(
        self,
        teacher_tax_code: str,
        disciplines: Sequence[AssociationSubject],
        bookings: Sequence[Booking],
    ) -> str | None:
        if disciplines:
            return await self._discipline_refusal(
                teacher_tax_code,
                disciplines,
                bookings,
            )

        return await self._service_refusal(teacher_tax_code, bookings)

    # Waivers outlive the lesson, so a moved hour needs none; returns those added.
    async def _competence_waivers(
        self,
        payload: LessonCreate | LessonUpdate,
        teacher_tax_code: str,
        disciplines: Sequence[AssociationSubject],
        bookings: Sequence[Booking],
    ) -> list[CompetenceWaiver]:
        waived = set(
            await self.session.scalars(
                select(CompetenceWaiver.booking_id).where(
                    CompetenceWaiver.teacher_tax_code == teacher_tax_code,
                    CompetenceWaiver.booking_id.in_(
                        [booking.id for booking in bookings],
                    ),
                ),
            ),
        )

        if all(booking.id in waived for booking in bookings):
            return []

        refusal = await self._competence_refusal(
            teacher_tax_code,
            disciplines,
            bookings,
        )

        if refusal is None:
            return []

        if not payload.waive_competence:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=refusal,
            )

        return [
            CompetenceWaiver(booking_id=booking.id, teacher_tax_code=teacher_tax_code)
            for booking in bookings
            if booking.id not in waived
        ]

    # One warning per pupil, however many of their bookings the lesson holds.
    async def _not_preferred_warnings(
        self,
        teacher_tax_code: str,
        bookings: Sequence[Booking],
    ) -> list[str]:
        students = {booking.presence.student_tax_code for booking in bookings}

        if not students:
            return []

        unwanted_by = list(
            await self.session.scalars(
                select(StudentNotPreferredTeacher.student_tax_code)
                .where(
                    StudentNotPreferredTeacher.student_tax_code.in_(students),
                    StudentNotPreferredTeacher.teacher_tax_code == teacher_tax_code,
                    StudentNotPreferredTeacher.valid_to.is_(None),
                )
                .order_by(StudentNotPreferredTeacher.student_tax_code),
            ),
        )

        if not unwanted_by:
            return []

        people = await PersonRepository(self.session).get_options(
            [*unwanted_by, teacher_tax_code],
        )
        teacher_person = people.get(teacher_tax_code)
        teacher = _person_label(teacher_person)
        warning = _NOT_PREFERRED_WARNINGS[
            GenderEnum.M if teacher_person is None else teacher_person.gender
        ].for_request()

        return [
            warning.format(
                teacher=teacher,
                student=_person_label(people.get(student_tax_code)),
            )
            for student_tax_code in unwanted_by
        ]

    async def _validate(
        self,
        identity: IdentityContext,
        payload: LessonCreate | LessonUpdate,
        *,
        exclude_id: int | None,
    ) -> _ValidatedLesson:
        availability = await self._availability_or_404(payload.availability_id)

        band = assert_within_single_band(payload.start_time, payload.end_time)
        await assert_band_editable(self.session, availability.date, band)
        await assert_band_claimed(self.session, identity, availability.date, band)
        await assert_teacher_not_excluded(
            self.session,
            availability.date,
            band,
            availability.teacher_tax_code,
        )

        self._assert_within_availability(
            availability,
            payload.start_time,
            payload.end_time,
        )

        bookings = await self._bookings_or_400(payload.booking_ids)
        self._assert_one_pupil(bookings)

        mode, student_tax_codes = await self._resolve_mode(
            availability,
            bookings,
            payload.start_time,
            payload.end_time,
        )

        await self._assert_no_overlaps(
            availability=availability,
            mode=mode,
            student_tax_codes=student_tax_codes,
            start_time=payload.start_time,
            end_time=payload.end_time,
            exclude_id=exclude_id,
        )
        await assert_one_mode(
            self.session,
            availability.teacher_tax_code,
            availability.date,
            str(band),
            BandHour(
                payload.start_time,
                payload.end_time,
                in_person=mode == "presence",
            ),
            lesson_id=exclude_id,
        )

        disciplines = await self._disciplines_or_400(
            payload.association_subject_ids,
        )
        waivers = await self._competence_waivers(
            payload,
            availability.teacher_tax_code,
            disciplines,
            bookings,
        )

        warnings = await self._not_preferred_warnings(
            availability.teacher_tax_code,
            bookings,
        )

        return _ValidatedLesson(
            availability=availability,
            mode=mode,
            bookings=bookings,
            disciplines=disciplines,
            warnings=warnings,
            waivers=waivers,
        )

    async def list_for(
        self,
        identity: IdentityContext,
        *,
        date_from: date | None,
        date_to: date | None,
        band: str | None,
        mode: str | None,
        teacher_tax_code: str | None,
    ) -> Sequence[Lesson]:
        return await self.repository.list(
            visibility=self._visibility_for(identity),
            date_from=date_from,
            date_to=date_to,
            band=band,
            mode=mode,
            teacher_tax_code=teacher_tax_code,
        )

    async def get_visible_or_404(
        self,
        identity: IdentityContext,
        lesson_id: int,
    ) -> Lesson:
        lesson = await self.repository.get_by_id(
            lesson_id,
            visibility=self._visibility_for(identity),
        )

        if lesson is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=_NOT_FOUND_ERROR.for_request(),
            )

        return lesson

    # Checked and flushed, not committed: several go in one transaction.
    async def stage(
        self,
        identity: IdentityContext,
        payload: LessonCreate,
    ) -> tuple[Lesson, list[str]]:
        validated = await self._validate(identity, payload, exclude_id=None)

        assert_not_started(validated.availability.date, payload.start_time)

        lesson = Lesson(
            availability=validated.availability,
            mode=validated.mode,
            start_time=payload.start_time,
            end_time=payload.end_time,
            lesson_bookings=validated.links(),
            lesson_disciplines=validated.discipline_rows(),
        )

        async with integrity_guard(self.session, _CREATE_ERROR.for_request()):
            self.session.add_all(validated.waivers)
            await self.repository.create(lesson)
            await settle_teacher_band(
                self.session,
                validated.availability.teacher_tax_code,
                validated.availability.date,
                str(band_of(payload.start_time)),
            )

        return lesson, validated.warnings

    async def create(
        self,
        identity: IdentityContext,
        payload: LessonCreate,
    ) -> tuple[Lesson, list[str]]:
        lesson, warnings = await self.stage(identity, payload)

        async with integrity_guard(self.session, _CREATE_ERROR.for_request()):
            await self.repository.commit()

        return await self._reload(lesson.id), warnings

    async def update(
        self,
        identity: IdentityContext,
        lesson_id: int,
        payload: LessonUpdate,
    ) -> tuple[Lesson, list[str]]:
        lesson = await self.get_visible_or_404(identity, lesson_id)

        assert_not_stale(
            lesson,
            payload.expected_updated_at,
            entity_label=_ENTITY_LABEL.for_request(),
        )

        await assert_bands_editable(
            self.session,
            [(lesson.date, lesson.band)],
        )
        # Both the band it leaves and the one it enters are affected.
        await assert_bands_claimed(
            self.session,
            identity,
            [(lesson.date, lesson.band)],
        )

        validated = await self._validate(identity, payload, exclude_id=lesson.id)

        # Begun, it stays as it went; nor can it be moved back before now.
        assert_not_started(lesson.date, lesson.start_time)
        assert_not_started(validated.availability.date, payload.start_time)

        left = (lesson.availability.teacher_tax_code, lesson.date, lesson.band)

        lesson.availability = validated.availability
        lesson.mode = validated.mode
        lesson.start_time = payload.start_time
        lesson.end_time = payload.end_time
        lesson.lesson_bookings = validated.links()
        lesson.lesson_disciplines = validated.discipline_rows()

        async with integrity_guard(self.session, _UPDATE_ERROR.for_request()):
            self.session.add_all(validated.waivers)
            await self.session.flush()

            entered = (
                validated.availability.teacher_tax_code,
                validated.availability.date,
                str(band_of(payload.start_time)),
            )

            for teacher_tax_code, day, band in dict.fromkeys([left, entered]):
                await settle_teacher_band(self.session, teacher_tax_code, day, band)

            await self.repository.commit()

        return await self._reload(lesson.id), validated.warnings

    async def delete(self, identity: IdentityContext, lesson_id: int) -> None:
        lesson = await self.get_visible_or_404(identity, lesson_id)

        await assert_band_editable(self.session, lesson.date, lesson.band)
        await assert_band_claimed(self.session, identity, lesson.date, lesson.band)
        assert_not_started(lesson.date, lesson.start_time)

        teacher_tax_code = lesson.availability.teacher_tax_code
        day = lesson.date
        band = lesson.band

        await self.repository.delete(lesson)
        await settle_teacher_band(self.session, teacher_tax_code, day, band)
        await self.repository.commit()

    # Every lesson of the band in one go; none leaves if one has begun.
    async def clear_band(
        self,
        identity: IdentityContext,
        day: date,
        band: TimeBandEnum,
    ) -> int:
        await assert_band_editable(self.session, day, band)

        lessons = await self.repository.list_for_band(day, str(band))

        if not lessons:
            return 0

        await assert_band_claimed(self.session, identity, day, band)
        assert_not_started(day, *(lesson.start_time for lesson in lessons))

        teachers = dict.fromkeys(
            lesson.availability.teacher_tax_code for lesson in lessons
        )

        for lesson in lessons:
            await self.session.delete(lesson)

        await self.session.flush()

        for teacher_tax_code in teachers:
            await settle_teacher_band(self.session, teacher_tax_code, day, str(band))

        await self.repository.commit()

        return len(lessons)

    async def _reload(self, lesson_id: int) -> Lesson:
        lesson = await self.repository.get_by_id(
            lesson_id,
            visibility=LessonVisibility(),
        )

        if lesson is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=_NOT_FOUND_ERROR.for_request(),
            )

        return lesson
