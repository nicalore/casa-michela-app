from collections.abc import Collection, Sequence
from dataclasses import dataclass, field
from datetime import date, datetime, time
from typing import Final

from fastapi import HTTPException, status
from sqlalchemy import ColumnElement, and_, func, or_, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.api.rbac import IdentityContext
from app.core.booking_close import first_close
from app.core.booking_window import now_in_rome
from app.models.availability import Availability
from app.models.booking import Booking, mark_swept
from app.models.booking_preferred_teacher import BookingPreferredTeacher
from app.models.lesson import Lesson
from app.models.member import Member
from app.models.person import GenderEnum
from app.models.presence import Presence
from app.models.tariff_to_agree import TariffToAgree
from app.models.teacher_room_assignment import TeacherRoomAssignment
from app.repositories.calendar_activity_repository import (
    CalendarActivityRepository,
)
from app.repositories.person_repository import PersonRepository
from app.services.availability_cleanup import PurgedHours, lessons_standing_on
from app.services.bilingual import Bilingual
from app.services.pupil_lock import lock_pupil
from app.services.role_service import RoleService
from app.services.schedule_cascade import unassign, unschedule

_NOT_COLLABORATING_ERRORS: Final[dict[GenderEnum, Bilingual]] = {
    GenderEnum.M: Bilingual(
        "Questa persona non è un collaboratore attivo",
        "This person is not an active collaborator",
    ),
    GenderEnum.F: Bilingual(
        "Questa persona non è una collaboratrice attiva",
        "This person is not an active collaborator",
    ),
}


# Mirrors activeCollaborators in frontend/lib/features/people/models/person_item.dart.
def is_collaborating(member: Member | None) -> bool:
    return (
        member is not None
        and member.collaborating_active
        and RoleService.is_enrolled(member)
    )


async def collaborating_tax_codes(
    session: AsyncSession,
    tax_codes: Collection[str],
) -> set[str]:
    if not tax_codes:
        return set()

    members = await session.scalars(
        select(Member)
        .options(selectinload(Member.memberships))
        .where(Member.tax_code.in_(tax_codes)),
    )

    return {member.tax_code for member in members if is_collaborating(member)}


# Binds only admins acting for others; people and parents book regardless.
async def assert_admin_may_name(
    session: AsyncSession,
    identity: IdentityContext,
    tax_code: str,
) -> None:
    if (
        not identity.is_admin
        or tax_code == identity.tax_code
        or tax_code in identity.child_tax_codes
    ):
        return

    if not is_collaborating(await _member(session, tax_code)):
        gender = await PersonRepository(session).gender(tax_code)

        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=_NOT_COLLABORATING_ERRORS[gender].for_request(),
        )


async def _member(session: AsyncSession, tax_code: str) -> Member | None:
    return await session.scalar(
        select(Member)
        .options(selectinload(Member.memberships))
        .where(Member.tax_code == tax_code),
    )


# Who comes back: the pause each was seen under, and for pupils back by a booking
# the first day booked.
@dataclass
class _DueBack:
    paused: dict[str, datetime] = field(default_factory=dict)
    booked_from: dict[str, date] = field(default_factory=dict)


# Hours entered since the pause count once their bookings close.
async def _due_back(
    session: AsyncSession,
    now: datetime,
    tax_code: str | None,
) -> _DueBack:
    due = _DueBack()

    for model, owner in (
        (Presence, Presence.student_tax_code),
        (Availability, Availability.teacher_tax_code),
    ):
        query = (
            select(
                owner,
                Member.collaboration_paused_at,
                model.date,
                model.start_time,
                model.end_time,
            )
            .join(Member, Member.tax_code == owner)
            .where(
                Member.collaborating_active.is_(False),
                model.created_at >= Member.collaboration_paused_at,
            )
        )

        if tax_code is not None:
            query = query.where(owner == tax_code)

        for owner_tax_code, paused_at, day, start_time, end_time in (
            await session.execute(query)
        ):
            if first_close(day, start_time, end_time) > now:
                continue

            due.paused[owner_tax_code] = paused_at

            if model is Presence:
                first = due.booked_from.get(owner_tax_code, day)
                due.booked_from[owner_tax_code] = min(first, day)

    return due


# Locked and checked again: a pause in between keeps the person out. A pupil back
# by a booking has the rate to agree from that day on.
async def _resume(session: AsyncSession, due: _DueBack) -> None:
    if not due.paused:
        return

    members = await session.scalars(
        select(Member)
        .options(selectinload(Member.memberships))
        .where(Member.tax_code.in_(due.paused))
        .order_by(Member.tax_code)
        .with_for_update(of=Member)
        .execution_options(populate_existing=True),
    )

    for member in members:
        if (
            not member.collaborating_active
            and member.collaboration_paused_at == due.paused[member.tax_code]
            and RoleService.is_enrolled(member)
        ):
            member.collaborating_active = True
            since = due.booked_from.get(member.tax_code)

            if since is not None:
                await session.execute(
                    insert(TariffToAgree)
                    .values(student_tax_code=member.tax_code, since=since)
                    .on_conflict_do_nothing(),
                )

    await session.flush()


# Enrolled only, for hours already closed when entered; the caller commits.
async def settle_collaboration(session: AsyncSession, tax_code: str) -> None:
    await _resume(session, await _due_back(session, now_in_rome(), tax_code))


# Run at every close; the caller commits.
async def settle_collaborations(
    session: AsyncSession,
    now: datetime | None = None,
) -> None:
    await _resume(session, await _due_back(session, now or now_in_rome(), None))


# Not begun yet: today's later hours count as ahead.
def _ahead(
    model: type[Availability] | type[Presence],
    today: date,
    clock: time,
) -> ColumnElement[bool]:
    return or_(
        model.date > today,
        and_(model.date == today, model.start_time > clock),
    )


# Rooms on days left without in-person lessons go; supervisions cascade.
async def _drop_idle_rooms(
    session: AsyncSession,
    teacher_tax_code: str,
    days: Collection[date],
) -> None:
    if not days:
        return

    still_teaching = set(
        await session.scalars(
            select(Lesson.date)
            .join(Availability, Availability.id == Lesson.availability_id)
            .where(
                Availability.teacher_tax_code == teacher_tax_code,
                Lesson.date.in_(days),
                Lesson.teacher_mode == "presence",
            ),
        ),
    )

    for assignment in await session.scalars(
        select(TeacherRoomAssignment).where(
            TeacherRoomAssignment.teacher_tax_code == teacher_tax_code,
            TeacherRoomAssignment.date.in_(days),
        ),
    ):
        if assignment.date not in still_teaching:
            await session.delete(assignment)

    await session.flush()


# teaching: the person's availabilities; learning: their presences as a pupil.
async def _hours_ahead(
    session: AsyncSession,
    tax_code: str,
    *,
    teaching: bool = True,
    learning: bool = True,
) -> tuple[Sequence[Availability], Sequence[Presence]]:
    now = now_in_rome()
    today, clock = now.date(), now.time()

    availabilities = (
        (
            await session.scalars(
                select(Availability).where(
                    Availability.teacher_tax_code == tax_code,
                    _ahead(Availability, today, clock),
                ),
            )
        ).all()
        if teaching
        else []
    )
    presences = (
        (
            await session.scalars(
                select(Presence).where(
                    Presence.student_tax_code == tax_code,
                    _ahead(Presence, today, clock),
                ),
            )
        ).all()
        if learning
        else []
    )

    return availabilities, presences


# Hours already begun: what a role's history is made of.
async def has_begun_hours(
    session: AsyncSession,
    tax_code: str,
    *,
    teaching: bool,
) -> bool:
    now = now_in_rome()
    model = Availability if teaching else Presence
    owner = (
        Availability.teacher_tax_code if teaching else Presence.student_tax_code
    )

    found = await session.scalar(
        select(model.id)
        .where(owner == tax_code, ~_ahead(model, now.date(), now.time()))
        .limit(1),
    )

    return found is not None


# What switching the collaboration off would drop.
async def count_hours_ahead(
    session: AsyncSession,
    tax_code: str,
    *,
    teaching: bool = True,
    learning: bool = True,
) -> PurgedHours:
    availabilities, presences = await _hours_ahead(
        session,
        tax_code,
        teaching=teaching,
        learning=learning,
    )
    lessons = await lessons_standing_on(
        session,
        {availability.id for availability in availabilities},
        {presence.id for presence in presences},
    )

    return PurgedHours(len(availabilities), len(presences), len(lessons))


# The pupil's lessons not begun yet as the families count them: one per booking.
async def count_bookings_ahead(session: AsyncSession, tax_code: str) -> int:
    _, presences = await _hours_ahead(session, tax_code, teaching=False)

    if not presences:
        return 0

    found = await session.scalar(
        select(func.count(Booking.id)).where(
            Booking.presence_id.in_([presence.id for presence in presences]),
        ),
    )

    return found or 0


# Drops presences and availabilities ahead, with their lessons; the caller commits.
async def drop_hours_ahead(
    session: AsyncSession,
    tax_code: str,
    *,
    teaching: bool = True,
    learning: bool = True,
) -> None:
    await lock_pupil(session, tax_code)

    availabilities, presences = await _hours_ahead(
        session,
        tax_code,
        teaching=teaching,
        learning=learning,
    )

    if not availabilities and not presences:
        return

    await unschedule(
        session,
        await lessons_standing_on(
            session,
            {availability.id for availability in availabilities},
            {presence.id for presence in presences},
        ),
    )

    activities = CalendarActivityRepository(session)

    for availability in availabilities:
        await unassign(session, await activities.find_for_availability(availability.id))
        await session.delete(availability)

    # Bookings cascade with their presence.
    for presence in presences:
        mark_swept(session.sync_session, presence)
        await session.delete(presence)

    await session.flush()

    await _drop_idle_rooms(
        session,
        tax_code,
        {availability.date for availability in availabilities},
    )


# Bookings not begun yet stop asking for the teacher; begun ones keep the record.
async def _drop_preferences_ahead(
    session: AsyncSession,
    teacher_tax_code: str,
) -> None:
    now = now_in_rome()

    for preference in await session.scalars(
        select(BookingPreferredTeacher)
        .join(Booking, Booking.id == BookingPreferredTeacher.booking_id)
        .join(Presence, Presence.id == Booking.presence_id)
        .where(
            BookingPreferredTeacher.teacher_tax_code == teacher_tax_code,
            _ahead(Presence, now.date(), now.time()),
        ),
    ):
        await session.delete(preference)

    await session.flush()


# Only hours entered from now on can bring the person back; the caller commits.
async def stop_collaboration(session: AsyncSession, member: Member) -> None:
    member.collaborating_active = False
    member.collaboration_paused_at = func.now()

    await drop_hours_ahead(session, member.tax_code)
    await _drop_preferences_ahead(session, member.tax_code)
