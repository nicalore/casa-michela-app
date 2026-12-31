from __future__ import annotations

from collections.abc import Collection, Sequence
from dataclasses import dataclass
from datetime import date, time

from sqlalchemy import Exists, Select, func, or_, select
from sqlalchemy.orm import selectinload

from app.models.association_subject import AssociationSubject
from app.models.availability import Availability
from app.models.booking import Booking
from app.models.calendar_publication import CalendarPublication
from app.models.lesson import Lesson
from app.models.lesson_booking import LessonBooking
from app.models.lesson_discipline import LessonDiscipline
from app.models.ministry_subject import MinistrySubject
from app.models.presence import Presence
from app.models.subject_requested import SubjectRequested
from app.repositories.base import WritableRepository
from app.repositories.booking_repository import BOOKING_EAGER_LOADER

_EAGER_LOADER = (
    selectinload(Lesson.availability),
    selectinload(Lesson.lesson_bookings)
    .selectinload(LessonBooking.booking)
    .options(*BOOKING_EAGER_LOADER),
    selectinload(Lesson.lesson_disciplines).selectinload(
        LessonDiscipline.association_subject,
    ),
)


# Correlated on Lesson, so it only makes sense inside a query over it.
def _taught_by(teacher_tax_code: str) -> Exists:
    return (
        select(Availability.id)
        .where(
            Availability.id == Lesson.availability_id,
            Availability.teacher_tax_code == teacher_tax_code,
        )
        .exists()
    )


def _published() -> Exists:
    return (
        select(CalendarPublication.date)
        .where(
            CalendarPublication.date == Lesson.date,
            CalendarPublication.band == Lesson.band,
        )
        .exists()
    )


# Branches are OR-ed: an account can be a parent and a teacher at once.
@dataclass(frozen=True)
class LessonVisibility:
    teacher_tax_code: str | None = None
    student_tax_codes: frozenset[str] = frozenset()
    booker_tax_code: str | None = None
    published_only: bool = False

    @property
    def is_unrestricted(self) -> bool:
        return (
            self.teacher_tax_code is None
            and not self.student_tax_codes
            and self.booker_tax_code is None
            and not self.published_only
        )


class LessonRepository(WritableRepository[Lesson]):
    def _visible(
        self,
        stmt: Select[tuple[Lesson]],
        visibility: LessonVisibility,
    ) -> Select[tuple[Lesson]]:
        if visibility.is_unrestricted:
            return stmt

        if visibility.published_only:
            stmt = stmt.where(_published())

        branches = []

        if visibility.teacher_tax_code is not None:
            branches.append(_taught_by(visibility.teacher_tax_code))

        # When a parent books, both pupil and booker must see the lesson.
        pupil_branch = []

        if visibility.student_tax_codes:
            pupil_branch.append(
                Presence.student_tax_code.in_(visibility.student_tax_codes),
            )

        if visibility.booker_tax_code is not None:
            pupil_branch.append(
                Presence.booker_tax_code == visibility.booker_tax_code,
            )

        if pupil_branch:
            branches.append(
                select(LessonBooking.lesson_id)
                .join(Booking, Booking.id == LessonBooking.booking_id)
                .join(Presence, Presence.id == Booking.presence_id)
                .where(LessonBooking.lesson_id == Lesson.id, or_(*pupil_branch))
                .exists(),
            )

        if branches:
            stmt = stmt.where(or_(*branches))

        return stmt

    async def list(
        self,
        *,
        visibility: LessonVisibility,
        date_from: date | None = None,
        date_to: date | None = None,
        band: str | None = None,
        mode: str | None = None,
        teacher_tax_code: str | None = None,
    ) -> Sequence[Lesson]:
        stmt = (
            select(Lesson)
            .options(*_EAGER_LOADER)
            .order_by(Lesson.date, Lesson.start_time, Lesson.id)
        )

        if date_from is not None:
            stmt = stmt.where(Lesson.date >= date_from)

        if date_to is not None:
            stmt = stmt.where(Lesson.date <= date_to)

        if band is not None:
            stmt = stmt.where(Lesson.band == band)

        if mode is not None:
            stmt = stmt.where(Lesson.mode == mode)

        if teacher_tax_code is not None:
            stmt = stmt.where(_taught_by(teacher_tax_code))

        return (await self.session.scalars(self._visible(stmt, visibility))).all()

    # Hours of every lesson for the given teachers and days, keyed by (day, teacher).
    async def hours_of_teachers(
        self,
        days: Collection[date],
        teacher_tax_codes: Collection[str],
    ) -> dict[tuple[date, str], list[tuple[int, time, time]]]:
        rows = (
            await self.session.execute(
                select(
                    Lesson.id,
                    Lesson.date,
                    Availability.teacher_tax_code,
                    Lesson.start_time,
                    Lesson.end_time,
                )
                .join(Availability, Availability.id == Lesson.availability_id)
                .where(
                    Lesson.date.in_(days),
                    Availability.teacher_tax_code.in_(teacher_tax_codes),
                ),
            )
        ).all()

        hours: dict[tuple[date, str], list[tuple[int, time, time]]] = {}

        for lesson_id, day, teacher_tax_code, start_time, end_time in rows:
            hours.setdefault((day, teacher_tax_code), []).append(
                (lesson_id, start_time, end_time),
            )

        return hours

    # Whether a published lesson paired the two, on `since` or later when given.
    async def has_paired(
        self,
        teacher_tax_code: str,
        student_tax_code: str,
        *,
        since: date | None = None,
    ) -> bool:
        stmt = select(Lesson).where(_taught_by(teacher_tax_code)).limit(1)

        if since is not None:
            stmt = stmt.where(Lesson.date >= since)

        visibility = LessonVisibility(
            student_tax_codes=frozenset({student_tax_code}),
            published_only=True,
        )

        return await self.session.scalar(self._visible(stmt, visibility)) is not None

    # What the two still have published lessons about, by the name shown on them;
    # None without any lesson. A lesson may have lost its subject.
    async def paired_subjects(
        self,
        teacher_tax_code: str,
        student_tax_code: str,
        *,
        since: date,
    ) -> frozenset[str] | None:
        stmt = (
            select(
                func.coalesce(
                    MinistrySubject.name,
                    AssociationSubject.name,
                    Booking.service_name,
                ),
            )
            .select_from(Lesson)
            .join(LessonBooking, LessonBooking.lesson_id == Lesson.id)
            .join(Booking, Booking.id == LessonBooking.booking_id)
            .join(Presence, Presence.id == Booking.presence_id)
            .outerjoin(SubjectRequested, SubjectRequested.booking_id == Booking.id)
            .outerjoin(
                MinistrySubject,
                MinistrySubject.id == SubjectRequested.ministry_subject_id,
            )
            .outerjoin(
                AssociationSubject,
                AssociationSubject.id == Booking.association_subject_id,
            )
            .where(
                _taught_by(teacher_tax_code),
                _published(),
                Lesson.date >= since,
                Presence.student_tax_code == student_tax_code,
            )
            .distinct()
        )
        names = (await self.session.scalars(stmt)).all()

        return frozenset(name for name in names if name is not None) if names else None

    async def get_by_id(
        self,
        lesson_id: int,
        *,
        visibility: LessonVisibility,
    ) -> Lesson | None:
        stmt = select(Lesson).options(*_EAGER_LOADER).where(Lesson.id == lesson_id)

        return await self.session.scalar(self._visible(stmt, visibility))

    # Eager-loads relations that would otherwise lazy-load under async.
    async def _list_for_day(
        self,
        day: date,
        band: str | None = None,
    ) -> Sequence[Lesson]:
        stmt = (
            select(Lesson)
            .options(*_EAGER_LOADER)
            .where(Lesson.date == day)
            .order_by(Lesson.start_time, Lesson.id)
        )

        if band is not None:
            stmt = stmt.where(Lesson.band == band)

        return (await self.session.scalars(stmt)).all()

    async def list_for_band(self, day: date, band: str) -> Sequence[Lesson]:
        return await self._list_for_day(day, band)

    async def list_for_day(self, day: date) -> Sequence[Lesson]:
        return await self._list_for_day(day)

    async def list_for_teacher_in_band(
        self,
        day: date,
        band: str,
        teacher_tax_code: str,
    ) -> Sequence[Lesson]:
        return (
            await self.session.scalars(
                select(Lesson)
                .options(*_EAGER_LOADER)
                .where(
                    Lesson.date == day,
                    Lesson.band == band,
                    _taught_by(teacher_tax_code),
                )
                .order_by(Lesson.start_time, Lesson.id),
            )
        ).all()

    # Loads pupils (the rule counts pupils at once) and does not filter by mode.
    async def find_overlapping_teacher_lessons(
        self,
        *,
        teacher_tax_code: str,
        day: date,
        start_time: time,
        end_time: time,
        exclude_ids: Collection[int] = (),
    ) -> Sequence[Lesson]:
        stmt = (
            select(Lesson)
            .join(Availability, Availability.id == Lesson.availability_id)
            .options(
                selectinload(Lesson.lesson_bookings)
                .selectinload(LessonBooking.booking)
                .selectinload(Booking.presence),
            )
            .where(
                Availability.teacher_tax_code == teacher_tax_code,
                Lesson.date == day,
                Lesson.start_time < end_time,
                Lesson.end_time > start_time,
            )
        )

        if exclude_ids:
            stmt = stmt.where(Lesson.id.notin_(exclude_ids))

        return (await self.session.scalars(stmt)).all()

    async def find_student_overlap(
        self,
        *,
        student_tax_codes: Collection[str],
        day: date,
        start_time: time,
        end_time: time,
        exclude_id: int | None = None,
    ) -> str | None:
        if not student_tax_codes:
            return None

        stmt = (
            select(Presence.student_tax_code)
            .join(Booking, Booking.presence_id == Presence.id)
            .join(LessonBooking, LessonBooking.booking_id == Booking.id)
            .join(Lesson, Lesson.id == LessonBooking.lesson_id)
            .where(
                Presence.student_tax_code.in_(student_tax_codes),
                Lesson.date == day,
                Lesson.start_time < end_time,
                Lesson.end_time > start_time,
            )
        )

        if exclude_id is not None:
            stmt = stmt.where(Lesson.id != exclude_id)

        return await self.session.scalar(stmt)

    async def find_for_availability(
        self,
        availability_id: int,
    ) -> Sequence[Lesson]:
        stmt = (
            select(Lesson)
            .where(Lesson.availability_id == availability_id)
            .order_by(Lesson.start_time)
        )

        return (await self.session.scalars(stmt)).all()

    async def find_scheduled_booking_ids(
        self,
        booking_ids: Collection[int],
    ) -> set[int]:
        if not booking_ids:
            return set()

        rows = await self.session.scalars(
            select(LessonBooking.booking_id).where(
                LessonBooking.booking_id.in_(booking_ids),
            ),
        )

        return set(rows)

    async def find_scheduled_booking_ids_for_presence(
        self,
        presence_id: int,
    ) -> set[int]:
        rows = await self.session.scalars(
            select(LessonBooking.booking_id)
            .join(Booking, Booking.id == LessonBooking.booking_id)
            .where(Booking.presence_id == presence_id),
        )

        return set(rows)

    async def list_links_for_bookings(
        self,
        booking_ids: Collection[int],
    ) -> Sequence[tuple[int, int, time, time]]:
        if not booking_ids:
            return []

        stmt = (
            select(
                LessonBooking.booking_id,
                Lesson.id,
                Lesson.start_time,
                Lesson.end_time,
            )
            .join(Lesson, Lesson.id == LessonBooking.lesson_id)
            .where(LessonBooking.booking_id.in_(booking_ids))
        )

        return (await self.session.execute(stmt)).tuples().all()

    # Every lesson of the bookings with its teacher, earliest first.
    async def list_parts_for_bookings(
        self,
        booking_ids: Collection[int],
    ) -> Sequence[tuple[int, int, date, time, time, str, str]]:
        if not booking_ids:
            return []

        stmt = (
            select(
                LessonBooking.booking_id,
                Lesson.id,
                Lesson.date,
                Lesson.start_time,
                Lesson.end_time,
                Lesson.mode,
                Availability.teacher_tax_code,
            )
            .join(Lesson, Lesson.id == LessonBooking.lesson_id)
            .join(Availability, Availability.id == Lesson.availability_id)
            .where(LessonBooking.booking_id.in_(booking_ids))
            .order_by(Lesson.start_time, Lesson.id)
        )

        return (await self.session.execute(stmt)).tuples().all()

    async def list_disciplines_for_lessons(
        self,
        lesson_ids: Collection[int],
    ) -> Sequence[tuple[int, int]]:
        if not lesson_ids:
            return []

        stmt = select(
            LessonDiscipline.lesson_id,
            LessonDiscipline.association_subject_id,
        ).where(LessonDiscipline.lesson_id.in_(lesson_ids))

        return (await self.session.execute(stmt)).tuples().all()
