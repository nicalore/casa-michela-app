from __future__ import annotations

from collections.abc import Collection, Hashable, Iterable
from dataclasses import dataclass
from datetime import date, time, timedelta
from typing import Final

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.booking_window import today_in_rome
from app.core.time_band import TimeBandEnum, band_bounds, band_of
from app.core.time_step import MINIMUM_LESSON_MINUTES, minutes_between
from app.models.association_subject import AssociationSubject
from app.models.availability import Availability
from app.models.booking import Booking, BookingTagEnum
from app.models.calendar_activity import CalendarActivity
from app.models.calendar_teacher_exclusion import CalendarTeacherExclusion
from app.models.collaboration_type import CollaborationTypeEnum
from app.models.compensation_term import CompensationTerm
from app.models.competence_waiver import CompetenceWaiver
from app.models.lesson import Lesson
from app.models.lesson_booking import LessonBooking
from app.models.lesson_discipline import LessonDiscipline
from app.models.membership import Membership
from app.models.ministry_association_subject import MinistryAssociationSubject
from app.models.opening_day import OpeningDay
from app.models.presence import Presence
from app.models.school_enrollment import SchoolEnrollment
from app.models.staff import Staff
from app.models.student import Student as StudentRow
from app.models.student_not_preferred_teacher import StudentNotPreferredTeacher
from app.models.study_program import EducationLevelEnum, StudyProgram
from app.models.study_program_subject import StudyProgramSubject
from app.models.subject_requested import SubjectRequested
from app.models.teacher import Teacher as TeacherRow
from app.models.teacher_service import TeacherService
from app.models.teaching_competence import TeachingCompetence
from app.repositories.person_repository import PersonRepository
from app.services.bilingual import Bilingual
from app.services.calendar_generation.model import (
    HIGH,
    MIDDLE,
    ONLINE,
    PRESENCE,
    PRIMARY,
    Fixed,
    Instance,
    Leeway,
    Student,
    Teacher,
    candidate_starts,
    part_starts,
)
from app.services.calendar_generation.model import Booking as Request
from app.services.collaboration import collaborating_tax_codes
from app.services.teacher_evaluation import teacher_rating
from app.services.teaching_competence import lacks_competence, select_teachable_pairs

_SLOT_MINUTES: Final[int] = 15

_IN_PERSON: Final[str] = "presence"
_MODES: Final[dict[str, str]] = {_IN_PERSON: PRESENCE, "online": ONLINE}

_LEVELS: Final[dict[EducationLevelEnum, str]] = {
    EducationLevelEnum.PRIMARY_SCHOOL: PRIMARY,
    EducationLevelEnum.MIDDLE_SCHOOL: MIDDLE,
    EducationLevelEnum.HIGH_SCHOOL: HIGH,
}

# A teacher is new for this long after their first enrollment.
_NEW_TEACHER_DAYS: Final[int] = 14

# Under this many disciplines on record, what a teacher taught counts too.
_FEW_DISCIPLINES: Final[int] = 25

# Minutes every pupil's history on a discipline is padded with.
_CONTINUITY_PADDING: Final[int] = 120

# Calling frequency: days looked back, days counted at most, days of padding.
_FREQUENCY_DAYS: Final[int] = 120
_FREQUENCY_SAMPLE: Final[int] = 20
_FREQUENCY_PADDING: Final[int] = 3

_NOTHING_TO_PLACE_ERROR: Final[Bilingual] = Bilingual(
    "Non ci sono prenotazioni da collocare.",
    "There are no bookings to place.",
)

_NO_ENROLLMENT_ERROR: Final[Bilingual] = Bilingual(
    "Manca l'iscrizione scolastica di: {students}. Senza un percorso di studi non è "
    "possibile scegliere i docenti.",
    "School enrolment is missing for: {students}. Without a study programme the "
    "teachers cannot be chosen.",
)

_NOT_COMPLETABLE_ERROR: Final[Bilingual] = Bilingual(
    "Queste prenotazioni hanno già lezioni che non le coprono per intero e non si "
    "possono completare in automatico: {bookings}.",
    "These bookings already have lessons that do not cover them in full and cannot "
    "be completed automatically: {bookings}.",
)

_NO_TEACHER_ERROR: Final[Bilingual] = Bilingual(
    "Nessun docente disponibile può svolgere: {bookings}.",
    "No available teacher can take: {bookings}.",
)

_BOOKING_LABEL: Final[Bilingual] = Bilingual(
    "{subject} di {student} ({duration})",
    "{subject} for {student} ({duration})",
)


# One availability of a teacher, as a lesson is hung on it.
@dataclass(frozen=True)
class Stretch:
    id: int
    mode: str
    start_time: time
    end_time: time

    def covers(self, start_time: time, end_time: time) -> bool:
        return self.start_time <= start_time and self.end_time >= end_time


# What a booking to place is in the database.
@dataclass(frozen=True)
class Wanted:
    booking_id: int
    student_tax_code: str
    # None for a service.
    association_subject_id: int | None
    subject_name: str


@dataclass
class BandData:
    day: date
    band: TimeBandEnum
    instance: Instance
    # By the instance's booking id.
    wanted: dict[str, Wanted]
    stretches: dict[str, list[Stretch]]
    # Pupils, teachers and whoever could be called in, by name.
    people: dict[str, str]
    # By the instance's subject.
    subjects: dict[str, str]
    # Where a calendar that cannot exist could find room.
    leeway: Leeway
    # (teacher, booking) pairs held by what the teacher taught and not by the
    # records: their lessons are written under a waiver.
    unrecorded: set[tuple[str, str]]
    # All the generation reads of the band: a change in it makes a solution stale.
    fingerprint: Hashable

    def duration_of(self, slots: int) -> str:
        return duration_said(slots * _SLOT_MINUTES)

    def time_of(self, slot: int) -> time:
        start, _ = band_bounds(self.band)
        minutes = _minutes(start) + (slot - 1) * _SLOT_MINUTES

        return time(minutes // 60, minutes % 60)

    # The hours a teacher would have given in that mode with [added] too,
    # each from its start to its end: only those something is added to.
    def extended(
        self,
        teacher: str,
        mode: str,
        added: list[tuple[int, int]],
    ) -> list[tuple[time, time]]:
        new = [(self.time_of(first), self.time_of(last + 1)) for first, last in added]
        given = [
            (stretch.start_time, stretch.end_time)
            for stretch in self.stretches.get(teacher, [])
            if _MODES[stretch.mode] == mode
        ]
        whole: list[tuple[time, time]] = []

        for start, end in sorted(new + given):
            if whole and start <= whole[-1][1]:
                whole[-1] = (whole[-1][0], max(whole[-1][1], end))
            else:
                whole.append((start, end))

        return [
            (start, end)
            for start, end in whole
            if any(start <= first and last <= end for first, last in new)
        ]

    def label(self, booking_id: str) -> Bilingual:
        wanted = self.wanted[booking_id]
        slots = self.instance.bookings[booking_id].slots

        return _BOOKING_LABEL.format(
            subject=wanted.subject_name,
            student=self.people.get(wanted.student_tax_code, ""),
            duration=self.duration_of(slots),
        )

    def labels(self, booking_ids: Iterable[str]) -> Bilingual:
        labels = sorted(
            (self.label(booking_id) for booking_id in booking_ids),
            key=lambda label: label.it,
        )

        return Bilingual(
            "; ".join(label.it for label in labels),
            "; ".join(label.en for label in labels),
        )


def _minutes(moment: time) -> int:
    return moment.hour * 60 + moment.minute


def duration_said(minutes: int) -> str:
    hours, rest = divmod(minutes, 60)

    if not hours:
        return f"{rest}m"

    return f"{hours}h {rest}m" if rest else f"{hours}h"


def _refuse(error: Bilingual) -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail=error.for_request(),
    )


def _listing(error: Bilingual, bookings: Bilingual) -> Bilingual:
    return Bilingual(
        error.it.format(bookings=bookings.it),
        error.en.format(bookings=bookings.en),
    )


def _pupil(tax_code: str, mode: str) -> str:
    return f"{tax_code}:{mode}"


# First and last slot of a stretch cut to the band; None when nothing is left.
def _span(
    band: TimeBandEnum,
    start_time: time,
    end_time: time,
) -> tuple[int, int] | None:
    band_start, band_end = (_minutes(bound) for bound in band_bounds(band))
    start = max(_minutes(start_time), band_start) - band_start
    end = min(_minutes(end_time), band_end) - band_start
    first = -(-start // _SLOT_MINUTES) + 1
    last = end // _SLOT_MINUTES

    return (first, last) if last >= first else None


def _discipline_of(booking: Booking) -> int | None:
    if booking.association_subject_id is not None:
        return booking.association_subject_id

    requested = booking.subjects_requested

    return requested[0].association_subject_id if requested else None


def _is_homework(booking: Booking) -> bool:
    return list(booking.tags) == [BookingTagEnum.HOMEWORK]


# What a lesson in place is of: None with a service in it, and with more than
# one discipline a subject like no other's.
def _held_subject(lesson_id: int, disciplines: set[int | None]) -> str | None:
    if None in disciplines:
        return None

    if len(disciplines) == 1:
        return str(next(iter(disciplines)))

    return f"lesson:{lesson_id}"


async def _excluded(session: AsyncSession, day: date, band: TimeBandEnum) -> set[str]:
    return set(
        await session.scalars(
            select(CalendarTeacherExclusion.teacher_tax_code).where(
                CalendarTeacherExclusion.date == day,
                CalendarTeacherExclusion.band == str(band),
            ),
        ),
    )


# When the band's first pupil comes in; None with no pupil.
async def first_start(
    session: AsyncSession,
    day: date,
    band: TimeBandEnum,
) -> time | None:
    starts = await session.scalars(
        select(Presence.start_time).where(Presence.date == day),
    )

    return min((start for start in starts if band_of(start) == band), default=None)


async def _presences(
    session: AsyncSession,
    day: date,
    band: TimeBandEnum,
) -> list[Presence]:
    rows = await session.scalars(
        select(Presence)
        .options(
            selectinload(Presence.bookings).options(
                selectinload(Booking.subjects_requested),
                selectinload(Booking.preferred_teachers),
            ),
        )
        .where(Presence.date == day)
        .order_by(Presence.start_time, Presence.id),
    )

    return [presence for presence in rows if band_of(presence.start_time) == band]


async def _lessons(
    session: AsyncSession,
    day: date,
    band: TimeBandEnum,
) -> list[Lesson]:
    rows = await session.scalars(
        select(Lesson)
        .options(
            selectinload(Lesson.availability),
            selectinload(Lesson.lesson_bookings)
            .selectinload(LessonBooking.booking)
            .options(
                selectinload(Booking.presence),
                selectinload(Booking.subjects_requested),
            ),
        )
        .where(Lesson.date == day, Lesson.band == str(band))
        .order_by(Lesson.id),
    )

    return list(rows)


# Given to a teacher and timed: the others take nobody's time yet.
async def _activities(
    session: AsyncSession,
    day: date,
    band: TimeBandEnum,
) -> list[CalendarActivity]:
    rows = await session.scalars(
        select(CalendarActivity)
        .options(selectinload(CalendarActivity.availability))
        .where(
            CalendarActivity.date == day,
            CalendarActivity.band == str(band),
            CalendarActivity.availability_id.is_not(None),
            CalendarActivity.start_time.is_not(None),
            CalendarActivity.end_time.is_not(None),
        )
        .order_by(CalendarActivity.id),
    )

    return list(rows)


# Paid in the month of the day: the history of changes, else what Staff says.
async def _paid(
    session: AsyncSession,
    teachers: Collection[str],
    day: date,
) -> set[str]:
    standing = await session.execute(
        select(Staff.tax_code, Staff.collaboration_type).where(
            Staff.tax_code.in_(teachers),
        ),
    )
    kinds = dict(standing.tuples().all())
    changes = await session.execute(
        select(CompensationTerm.staff_tax_code, CompensationTerm.collaboration_type)
        .where(
            CompensationTerm.staff_tax_code.in_(teachers),
            CompensationTerm.starts_on <= day.replace(day=1),
        )
        .order_by(CompensationTerm.starts_on),
    )

    for tax_code, kind in changes.tuples():
        kinds[tax_code] = kind

    return {
        tax_code
        for tax_code, kind in kinds.items()
        if kind == CollaborationTypeEnum.PAID
    }


# Counted from the first enrollment ever: a renewal makes nobody new again.
async def _new(session: AsyncSession, teachers: Collection[str], day: date) -> set[str]:
    first = await session.execute(
        select(Membership.member_tax_code, func.min(Membership.start_date))
        .where(Membership.member_tax_code.in_(teachers))
        .group_by(Membership.member_tax_code),
    )

    return {
        tax_code
        for tax_code, started in first.tuples()
        if started > day - timedelta(days=_NEW_TEACHER_DAYS)
    }


# Of the latest days offered in person, the share with a lesson there or an
# activity; closed days only.
async def _frequencies(
    session: AsyncSession,
    teachers: Collection[str],
    day: date,
) -> dict[str, float]:
    since = day - timedelta(days=_FREQUENCY_DAYS)
    until = min(day, today_in_rome())
    offered: dict[str, set[date]] = {}
    called: dict[str, set[date]] = {}

    rows = await session.execute(
        select(Availability.teacher_tax_code, Availability.date)
        .where(
            Availability.teacher_tax_code.in_(teachers),
            Availability.mode == _IN_PERSON,
            Availability.date >= since,
            Availability.date < until,
        )
        .distinct(),
    )

    for tax_code, offered_on in rows.tuples():
        offered.setdefault(tax_code, set()).add(offered_on)

    lessons = await session.execute(
        select(Availability.teacher_tax_code, Lesson.date)
        .join(Lesson, Lesson.availability_id == Availability.id)
        .where(
            Availability.teacher_tax_code.in_(teachers),
            Lesson.teacher_mode == _IN_PERSON,
            Lesson.date >= since,
            Lesson.date < until,
        )
        .distinct(),
    )
    activities = await session.execute(
        select(Availability.teacher_tax_code, CalendarActivity.date)
        .join(CalendarActivity, CalendarActivity.availability_id == Availability.id)
        .where(
            Availability.teacher_tax_code.in_(teachers),
            CalendarActivity.date >= since,
            CalendarActivity.date < until,
        )
        .distinct(),
    )

    for tax_code, called_on in (*lessons.tuples(), *activities.tuples()):
        called.setdefault(tax_code, set()).add(called_on)

    frequencies = {}

    for tax_code, days in offered.items():
        latest = sorted(days, reverse=True)[:_FREQUENCY_SAMPLE]
        answered = len(called.get(tax_code, set()).intersection(latest))
        frequencies[tax_code] = answered / (len(latest) + _FREQUENCY_PADDING)

    return frequencies


# Highest start_year wins, as LessonService reads it.
async def _programmes(
    session: AsyncSession,
    students: Collection[str],
) -> dict[str, tuple[int, EducationLevelEnum]]:
    rows = await session.execute(
        select(
            SchoolEnrollment.student_tax_code,
            StudyProgram.id,
            StudyProgram.level,
        )
        .join(StudyProgram, StudyProgram.id == SchoolEnrollment.study_program_id)
        .where(SchoolEnrollment.student_tax_code.in_(students))
        .order_by(SchoolEnrollment.start_year),
    )

    return {tax_code: (programme, level) for tax_code, programme, level in rows}


# Year, course of study and school of each pupil, for how alike two of them
# are. A course is the same in its first two years and in its last three, which
# are two programmes on record. No school on record is no school in common.
async def _schooling(
    session: AsyncSession,
    students: Collection[str],
) -> dict[str, tuple[int, str, str | None]]:
    rows = await session.execute(
        select(
            SchoolEnrollment.student_tax_code,
            SchoolEnrollment.grade,
            StudyProgram.level,
            StudyProgram.sector,
            StudyProgram.name,
            SchoolEnrollment.school_id,
        )
        .join(StudyProgram, StudyProgram.id == SchoolEnrollment.study_program_id)
        .where(SchoolEnrollment.student_tax_code.in_(students))
        .order_by(SchoolEnrollment.start_year),
    )

    return {
        tax_code: (
            grade,
            f"{level}/{sector or ''}/{name}",
            None if school is None else str(school),
        )
        for tax_code, grade, level, sector, name, school in rows
    }


async def _certified(session: AsyncSession, students: Collection[str]) -> set[str]:
    rows = await session.execute(
        select(StudentRow.tax_code, StudentRow.certification_types).where(
            StudentRow.tax_code.in_(students),
        ),
    )

    return {tax_code for tax_code, kinds in rows.tuples() if kinds}


# Teachers whose records are taken to fall short of what they do.
async def _few_disciplines(
    session: AsyncSession,
    teachers: Collection[str],
) -> set[str]:
    rows = await session.execute(
        select(
            TeachingCompetence.teacher_tax_code,
            func.count(TeachingCompetence.association_subject_id.distinct()),
        )
        .where(
            TeachingCompetence.teacher_tax_code.in_(teachers),
            TeachingCompetence.valid_to.is_(None),
        )
        .group_by(TeachingCompetence.teacher_tax_code),
    )
    held = {tax_code: count for tax_code, count in rows.tuples()}

    return {
        tax_code for tax_code in teachers if held.get(tax_code, 0) < _FEW_DISCIPLINES
    }


# teacher -> (discipline, programme) pairs taught before the day: each pupil's
# own discipline, in the programme they follow now.
async def _history(
    session: AsyncSession,
    teachers: Collection[str],
    subjects: Collection[int],
    day: date,
) -> dict[str, set[tuple[int, int]]]:
    if not teachers or not subjects:
        return {}

    rows = (
        (
            await session.execute(
                select(
                    Availability.teacher_tax_code,
                    Presence.student_tax_code,
                    LessonDiscipline.association_subject_id,
                )
                .select_from(Lesson)
                .join(Availability, Availability.id == Lesson.availability_id)
                .join(LessonDiscipline, LessonDiscipline.lesson_id == Lesson.id)
                .join(LessonBooking, LessonBooking.lesson_id == Lesson.id)
                .join(Booking, Booking.id == LessonBooking.booking_id)
                .join(Presence, Presence.id == Booking.presence_id)
                .outerjoin(
                    SubjectRequested,
                    SubjectRequested.booking_id == Booking.id,
                )
                .where(
                    Lesson.date < day,
                    Availability.teacher_tax_code.in_(teachers),
                    LessonDiscipline.association_subject_id.in_(subjects),
                    LessonDiscipline.association_subject_id
                    == func.coalesce(
                        Booking.association_subject_id,
                        SubjectRequested.association_subject_id,
                    ),
                )
                .distinct(),
            )
        )
        .tuples()
        .all()
    )
    programmes = await _programmes(session, {student for _, student, _ in rows})
    history: dict[str, set[tuple[int, int]]] = {}

    for teacher, student, subject in rows:
        if student in programmes:
            history.setdefault(teacher, set()).add((subject, programmes[student][0]))

    return history


def _knows(
    discipline: int,
    known: set[int],
    within: set[int],
    pairs: set[tuple[int, int]],
) -> bool:
    return not lacks_competence(
        discipline,
        programmes=known,
        within=within,
        granted=pairs,
        any_programme={subject for subject, _ in pairs},
    )


# (teacher, booking) pairs LessonService would accept, waivers included, and
# with them those it would not, of a teacher with few disciplines on record
# who taught the discipline already. The second set says which these are.
async def _competent(
    session: AsyncSession,
    teachers: Collection[str],
    bookings: dict[int, Booking],
    owners: dict[int, str],
    programmes: dict[str, tuple[int, EducationLevelEnum]],
    day: date,
) -> tuple[set[tuple[str, str]], set[tuple[str, str]]]:
    disciplines = {
        booking.id: discipline
        for booking in bookings.values()
        if (discipline := _discipline_of(booking)) is not None
    }
    subjects = set(disciplines.values())
    teachable = set(
        (
            await session.execute(
                select_teachable_pairs().where(
                    MinistryAssociationSubject.association_subject_id.in_(subjects),
                    StudyProgramSubject.study_program_id.in_(
                        {programme for programme, _ in programmes.values()},
                    ),
                ),
            )
        ).tuples(),
    )
    granted: dict[str, set[tuple[int, int]]] = {}
    offered: dict[str, set[str]] = {}

    competences = await session.execute(
        select(
            TeachingCompetence.teacher_tax_code,
            TeachingCompetence.association_subject_id,
            TeachingCompetence.study_program_id,
        ).where(
            TeachingCompetence.teacher_tax_code.in_(teachers),
            TeachingCompetence.association_subject_id.in_(subjects),
            TeachingCompetence.valid_to.is_(None),
        ),
    )

    for tax_code, subject, programme in competences.tuples():
        granted.setdefault(tax_code, set()).add((subject, programme))

    services = await session.execute(
        select(TeacherService.teacher_tax_code, TeacherService.service_name).where(
            TeacherService.teacher_tax_code.in_(teachers),
            TeacherService.valid_to.is_(None),
        ),
    )

    for tax_code, service in services.tuples():
        offered.setdefault(tax_code, set()).add(service)

    waived = set(
        (
            await session.execute(
                select(
                    CompetenceWaiver.teacher_tax_code,
                    CompetenceWaiver.booking_id,
                ).where(CompetenceWaiver.booking_id.in_(list(bookings))),
            )
        ).tuples(),
    )
    history = await _history(
        session,
        await _few_disciplines(session, teachers),
        subjects,
        day,
    )
    competent = set()
    unrecorded = set()

    for booking in bookings.values():
        student = owners[booking.id]
        known = {programmes[student][0]} if student in programmes else set()
        within = {subject for subject, programme in teachable if programme in known}
        discipline = disciplines.get(booking.id)

        for tax_code in teachers:
            pair = (tax_code, str(booking.id))
            pairs = granted.get(tax_code, set())
            past = history.get(tax_code, set())

            if (tax_code, booking.id) in waived:
                competent.add(pair)
            elif discipline is None:
                if booking.service_name in offered.get(tax_code, set()):
                    competent.add(pair)
            elif _knows(discipline, known, within, pairs):
                competent.add(pair)
            elif past and _knows(discipline, known, within, pairs | past):
                competent.add(pair)
                unrecorded.add(pair)

    return competent, unrecorded


# (teacher, booking) -> the teacher's share of the pupil's past hours on the
# discipline, days before this one only.
async def _continuity(
    session: AsyncSession,
    bookings: dict[int, Booking],
    owners: dict[int, str],
    day: date,
) -> dict[tuple[str, str], float]:
    disciplines = {
        booking.id: discipline
        for booking in bookings.values()
        if (discipline := _discipline_of(booking)) is not None
    }

    if not disciplines:
        return {}

    minutes = func.sum(
        func.extract("epoch", Lesson.end_time - Lesson.start_time) / 60,
    )
    rows = await session.execute(
        select(
            Availability.teacher_tax_code,
            Presence.student_tax_code,
            LessonDiscipline.association_subject_id,
            minutes,
        )
        .select_from(Lesson)
        .join(Availability, Availability.id == Lesson.availability_id)
        .join(LessonDiscipline, LessonDiscipline.lesson_id == Lesson.id)
        .join(LessonBooking, LessonBooking.lesson_id == Lesson.id)
        .join(Booking, Booking.id == LessonBooking.booking_id)
        .join(Presence, Presence.id == Booking.presence_id)
        .where(
            Lesson.date < day,
            Presence.student_tax_code.in_(set(owners.values())),
            LessonDiscipline.association_subject_id.in_(set(disciplines.values())),
        )
        .group_by(
            Availability.teacher_tax_code,
            Presence.student_tax_code,
            LessonDiscipline.association_subject_id,
        ),
    )
    taught: dict[tuple[str, int], dict[str, float]] = {}

    for teacher, student, subject, total in rows.tuples():
        taught.setdefault((student, subject), {})[teacher] = float(total)

    continuity = {}

    for booking_id, discipline in disciplines.items():
        by_teacher = taught.get((owners[booking_id], discipline), {})
        history = sum(by_teacher.values()) + _CONTINUITY_PADDING

        for teacher, total in by_teacher.items():
            continuity[(teacher, str(booking_id))] = total / history

    return continuity


async def _unwanted(
    session: AsyncSession,
    pupils: dict[str, set[str]],
) -> set[tuple[str, str]]:
    rows = await session.execute(
        select(
            StudentNotPreferredTeacher.teacher_tax_code,
            StudentNotPreferredTeacher.student_tax_code,
        ).where(
            StudentNotPreferredTeacher.student_tax_code.in_(list(pupils)),
            StudentNotPreferredTeacher.valid_to.is_(None),
        ),
    )

    return {
        (teacher, pupil)
        for teacher, student in rows.tuples()
        for pupil in pupils[student]
    }


# Active collaborators who teach, none of [taken].
async def _bench(session: AsyncSession, taken: Collection[str]) -> set[str]:
    teaching = await session.scalars(
        select(TeacherRow.tax_code).where(TeacherRow.tax_code.not_in(taken)),
    )

    return await collaborating_tax_codes(session, list(teaching))


# mode -> the spans of the band the association is open in.
async def _opening(
    session: AsyncSession,
    day: date,
    band: TimeBandEnum,
) -> dict[str, list[tuple[int, int]]]:
    rows = await session.execute(
        select(OpeningDay.mode, OpeningDay.start_time, OpeningDay.end_time)
        .where(OpeningDay.date == day, OpeningDay.start_time.is_not(None))
        .order_by(OpeningDay.start_time),
    )
    opening: dict[str, list[tuple[int, int]]] = {mode: [] for mode in _MODES.values()}

    for mode, start_time, end_time in rows.tuples():
        span = _span(band, start_time, end_time)

        if span is not None:
            opening[_MODES[mode]].append(span)

    return opening


# (teacher, subject) pairs with a lesson before the day.
async def _taught(
    session: AsyncSession,
    teachers: Collection[str],
    subjects: Collection[int],
    day: date,
) -> set[tuple[str, str]]:
    if not subjects:
        return set()

    rows = await session.execute(
        select(Availability.teacher_tax_code, LessonDiscipline.association_subject_id)
        .select_from(Lesson)
        .join(Availability, Availability.id == Lesson.availability_id)
        .join(LessonDiscipline, LessonDiscipline.lesson_id == Lesson.id)
        .where(
            Lesson.date < day,
            Availability.teacher_tax_code.in_(teachers),
            LessonDiscipline.association_subject_id.in_(subjects),
        )
        .distinct(),
    )

    return {(teacher, str(subject)) for teacher, subject in rows.tuples()}


async def _subject_names(
    session: AsyncSession,
    subjects: Collection[int],
) -> dict[int, str]:
    if not subjects:
        return {}

    rows = await session.execute(
        select(AssociationSubject.id, AssociationSubject.name).where(
            AssociationSubject.id.in_(subjects),
        ),
    )

    return dict(rows.tuples().all())


# The band as the solver takes it. With [checked] it refuses, saying why, a band
# that cannot be generated whatever the solver does.
async def read_band(
    session: AsyncSession,
    day: date,
    band: TimeBandEnum,
    *,
    checked: bool = True,
) -> BandData:
    excluded = await _excluded(session, day, band)
    presences = await _presences(session, day, band)
    lessons = await _lessons(session, day, band)
    activities = await _activities(session, day, band)
    offered = list(
        await session.scalars(
            select(Availability)
            .where(Availability.date == day)
            .order_by(Availability.start_time, Availability.id),
        ),
    )

    stretches: dict[str, list[Stretch]] = {}
    spans: dict[str, list[tuple[str, int, int]]] = {}

    for slot in offered:
        span = _span(band, slot.start_time, slot.end_time)

        if span is None or slot.teacher_tax_code in excluded:
            continue

        stretches.setdefault(slot.teacher_tax_code, []).append(
            Stretch(slot.id, slot.mode, slot.start_time, slot.end_time),
        )
        spans.setdefault(slot.teacher_tax_code, []).append((_MODES[slot.mode], *span))

    placed: dict[int, int] = {}
    parts: dict[int, int] = {}

    for lesson in lessons:
        for link in lesson.lesson_bookings:
            placed[link.booking_id] = placed.get(link.booking_id, 0) + minutes_between(
                lesson.start_time,
                lesson.end_time,
            )
            parts[link.booking_id] = parts.get(link.booking_id, 0) + 1

    open_bookings: dict[int, Booking] = {}
    owners: dict[int, Presence] = {}
    left: dict[int, int] = {}
    stuck: list[int] = []

    for presence in presences:
        for booking in presence.bookings:
            missing = booking.duration - placed.get(booking.id, 0)

            if missing <= 0:
                continue

            open_bookings[booking.id] = booking
            owners[booking.id] = presence
            left[booking.id] = missing

            # A second part at most, and never a quarter of an hour.
            if booking.id in parts and (
                parts[booking.id] > 1 or missing < MINIMUM_LESSON_MINUTES
            ):
                stuck.append(booking.id)

    teachers = sorted(stretches)
    students = sorted({presence.student_tax_code for presence in presences})
    programmes = await _programmes(session, students) if students else {}
    certified = await _certified(session, students) if students else set()
    schooling = await _schooling(session, students) if students else {}
    # Only a band about to be solved needs to know who else could come.
    bench = (
        await _bench(session, {*teachers, *excluded, *students})
        if checked and open_bookings and teachers
        else set()
    )
    people = {
        tax_code: f"{person.first_name} {person.last_name}".strip()
        for tax_code, person in (
            await PersonRepository(session).get_options(
                [*students, *teachers, *sorted(bench)],
            )
        ).items()
    }
    subject_names = await _subject_names(
        session,
        {
            discipline
            for booking in open_bookings.values()
            if (discipline := _discipline_of(booking)) is not None
        },
    )

    paid = await _paid(session, teachers, day) if teachers else set()
    new = await _new(session, teachers, day) if teachers else set()
    frequencies = await _frequencies(session, teachers, day) if teachers else {}
    rows = (
        (
            await session.execute(
                select(
                    TeacherRow.tax_code,
                    TeacherRow.is_high_school_student,
                    TeacherRow.met_criteria,
                ).where(TeacherRow.tax_code.in_(teachers)),
            )
        ).tuples()
        if teachers
        else ()
    )
    profiles = {tax_code: (at_school, met) for tax_code, at_school, met in rows}

    busy: dict[str, set[int]] = {}

    for activity in activities:
        teacher = activity.availability.teacher_tax_code
        span = _span(band, activity.start_time, activity.end_time)

        if span is not None:
            busy.setdefault(teacher, set()).update(range(span[0], span[1] + 1))

    instance = Instance(
        slots=_span(band, *band_bounds(band))[1],
        teachers={},
        students={},
        bookings={},
        competent=set(),
    )

    for tax_code in teachers:
        at_school, met = profiles.get(tax_code, (False, []))
        instance.teachers[tax_code] = Teacher(
            id=tax_code,
            stretches=spans[tax_code],
            paid=tax_code in paid,
            university=not at_school,
            stars=float(teacher_rating(met, collaborating=True)),
            frequency=frequencies.get(tax_code, 0.0),
            new=tax_code in new,
            activity_slots=busy.get(tax_code, set()),
        )

    pupils: dict[str, set[str]] = {}

    for presence in presences:
        span = _span(band, presence.start_time, presence.end_time)

        if span is None:
            continue

        pupil = _pupil(presence.student_tax_code, presence.mode)
        pupils.setdefault(presence.student_tax_code, set()).add(pupil)
        student = instance.students.get(pupil)

        if student is None:
            _, level = programmes.get(presence.student_tax_code, (0, None))
            grade, course, school = schooling.get(
                presence.student_tax_code,
                (None, None, None),
            )
            student = Student(
                id=pupil,
                # Unknown: the level that shares last.
                level=_LEVELS.get(level, HIGH),
                certified=presence.student_tax_code in certified,
                mode=_MODES[presence.mode],
                windows=[],
                grade=grade,
                course=course,
                school=school,
            )
            instance.students[pupil] = student

        student.windows.append(span)

    wanted: dict[str, Wanted] = {}

    for booking in open_bookings.values():
        presence = owners[booking.id]
        discipline = _discipline_of(booking)
        key = str(booking.id)
        instance.bookings[key] = Request(
            id=key,
            student=_pupil(presence.student_tax_code, presence.mode),
            subject=None if discipline is None else str(discipline),
            slots=left[booking.id] // _SLOT_MINUTES,
            preferred={row.teacher_tax_code for row in booking.preferred_teachers},
            homework=_is_homework(booking),
            begun=booking.id in parts,
        )
        wanted[key] = Wanted(
            booking_id=booking.id,
            student_tax_code=presence.student_tax_code,
            association_subject_id=discipline,
            subject_name=(
                booking.service_name or ""
                if discipline is None
                else subject_names.get(discipline, "")
            ),
        )

    for lesson in lessons:
        span = _span(band, lesson.start_time, lesson.end_time)
        links = lesson.lesson_bookings

        if span is None or not links:
            continue

        teacher = lesson.availability.teacher_tax_code
        holding = {
            hour.mode
            for hour in stretches.get(teacher, [])
            if hour.covers(lesson.start_time, lesson.end_time)
        }
        modes = (
            PRESENCE
            if lesson.mode == _IN_PERSON
            else "".join(_MODES[mode] for mode in _MODES if mode in holding)
        )
        taken = [link.booking for link in links]
        instance.fixed.append(
            Fixed(
                teacher=teacher,
                student=_pupil(taken[0].presence.student_tax_code, lesson.mode),
                start=span[0],
                slots=span[1] - span[0] + 1,
                modes=modes or _MODES[lesson.teacher_mode],
                subject=_held_subject(
                    lesson.id,
                    {_discipline_of(booking) for booking in taken},
                ),
                homework=all(_is_homework(booking) for booking in taken),
            ),
        )

    unrecorded: set[tuple[str, str]] = set()

    if open_bookings and teachers:
        students_of = {
            booking_id: presence.student_tax_code
            for booking_id, presence in owners.items()
        }
        instance.competent, unrecorded = await _competent(
            session,
            teachers,
            open_bookings,
            students_of,
            programmes,
            day,
        )
        instance.continuity = await _continuity(
            session,
            open_bookings,
            students_of,
            day,
        )
        instance.unwanted = await _unwanted(session, pupils)

    # Hours given in the band, by excluded teachers too: no pupil is moved onto them.
    giving = {
        slot.teacher_tax_code
        for slot in offered
        if _span(band, slot.start_time, slot.end_time) is not None
    }
    leeway = Leeway(
        tied=set(teachers) & set(students),
        tied_pupils={
            pupil for person in giving for pupil in pupils.get(person, ())
        },
        opening=await _opening(session, day, band),
    )

    if bench:
        leeway.bench = bench
        leeway.competent, _ = await _competent(
            session,
            sorted(bench),
            open_bookings,
            students_of,
            programmes,
            day,
        )
        leeway.taught = await _taught(session, teachers, set(subject_names), day)

    data = BandData(
        day=day,
        band=band,
        instance=instance,
        wanted=wanted,
        stretches=stretches,
        people=people,
        subjects={str(subject): name for subject, name in subject_names.items()},
        leeway=leeway,
        unrecorded=unrecorded,
        fingerprint=(
            tuple(sorted(excluded)),
            tuple(
                (slot.id, slot.mode, slot.start_time, slot.end_time)
                for slot in offered
                if slot.teacher_tax_code in stretches
            ),
            tuple(
                (presence.id, presence.mode, presence.start_time, presence.end_time)
                for presence in presences
            ),
            tuple(
                sorted(
                    (booking.id, booking.updated_at)
                    for presence in presences
                    for booking in presence.bookings
                ),
            ),
            tuple((lesson.id, lesson.updated_at) for lesson in lessons),
            tuple(
                (activity.id, activity.availability_id, activity.updated_at)
                for activity in activities
            ),
        ),
    )

    if checked:
        _check(data, stuck, programmes)

    return data


def _check(
    data: BandData,
    stuck: list[int],
    programmes: dict[str, tuple[int, EducationLevelEnum]],
) -> None:
    if not data.wanted:
        raise _refuse(_NOTHING_TO_PLACE_ERROR)

    unenrolled = sorted(
        {
            data.people.get(wanted.student_tax_code, "")
            for wanted in data.wanted.values()
            if wanted.student_tax_code not in programmes
        },
    )

    if unenrolled:
        raise _refuse(_NO_ENROLLMENT_ERROR.format(students=", ".join(unenrolled)))

    if stuck:
        raise _refuse(
            _listing(
                _NOT_COMPLETABLE_ERROR,
                data.labels(str(booking_id) for booking_id in stuck),
            ),
        )

    # Whole, or in two parts in a row: they may go where the whole does not.
    reachable = {
        booking
        for places in (
            candidate_starts(data.instance),
            part_starts(data.instance).first,
        )
        for _, booking in places
    }
    orphans = [booking for booking in data.wanted if booking not in reachable]

    if orphans:
        raise _refuse(_listing(_NO_TEACHER_ERROR, data.labels(orphans)))
