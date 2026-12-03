from collections.abc import Sequence
from datetime import date, time
from typing import Final

from fastapi import HTTPException, status
from sqlalchemy import select

from app.api.rbac import IdentityContext
from app.core.booking_close import assert_still_open, bands_of
from app.core.booking_window import assert_within_booking_window
from app.core.i18n import request_language
from app.core.integrity import integrity_guard
from app.core.labels import opening_mode_label
from app.core.optimistic_concurrency import assert_not_stale
from app.models.availability import Availability
from app.models.person import GenderEnum
from app.models.teacher import Teacher
from app.repositories.availability_repository import AvailabilityRepository
from app.repositories.calendar_activity_repository import (
    CalendarActivityRepository,
)
from app.repositories.person_repository import PersonRepository
from app.schemas.availability import AvailabilityCreate, AvailabilityUpdate
from app.services.bilingual import Bilingual
from app.services.calendar_freeze import (
    assert_hours_not_begun,
    assert_only_ahead_moves,
    has_begun,
    refuse_begun_hours,
)
from app.services.collaboration import assert_admin_may_name, settle_collaboration
from app.services.lesson_guard import (
    find_availability_lessons,
)
from app.services.opening_window import assert_within_opening
from app.services.schedule_cascade import unassign, unschedule
from app.services.teacher_band_mode import rehome_online_lessons, settle_teacher_days
from app.services.two_hats import assert_not_booked_as_pupil

_ENTITY_LABEL: Final[Bilingual] = Bilingual(
    "le disponibilità",
    "the availability",
)
_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Disponibilità non trovata",
    "Availability not found",
)
_TEACHER_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Docente non trovato",
    "Teacher not found",
)
_FORBIDDEN_TEACHER_TAX_CODE_ERROR: Final[Bilingual] = Bilingual(
    "Puoi gestire solo le tue disponibilità",
    "You can only manage your own availability",
)
_CREATE_ERROR: Final[Bilingual] = Bilingual(
    "Errore durante la creazione della disponibilità.",
    "Something went wrong while creating the availability.",
)
_UPDATE_ERROR: Final[Bilingual] = Bilingual(
    "Errore durante l'aggiornamento.",
    "Something went wrong while saving.",
)

_OUTSIDE_OPENING_ERROR: Final[Bilingual] = Bilingual(
    "La disponibilità deve stare dentro l'apertura {mode}: {windows}.",
    "The availability must fall within the {mode} opening: {windows}.",
)
_OVERLAP_ERRORS: Final[dict[GenderEnum, Bilingual]] = {
    GenderEnum.M: Bilingual(
        "Il docente ha già una disponibilità {mode} che si sovrappone a questo orario.",
        "The teacher already has {mode} availability overlapping this time.",
    ),
    GenderEnum.F: Bilingual(
        "La docente ha già una disponibilità {mode} che si sovrappone a questo orario.",
        "The teacher already has {mode} availability overlapping this time.",
    ),
}


class AvailabilityService:
    def __init__(self, repository: AvailabilityRepository) -> None:
        self.repository = repository

    async def _assert_within_opening(
        self,
        target_date: date,
        mode: str,
        start_time: time,
        end_time: time,
    ) -> None:
        await assert_within_opening(
            self.repository.session,
            target_date=target_date,
            mode=mode,
            start_time=start_time,
            end_time=end_time,
            outside_opening_error=_OUTSIDE_OPENING_ERROR.for_request(),
        )

    async def _assert_no_overlap(
        self,
        teacher_tax_code: str,
        target_date: date,
        mode: str,
        start_time: time,
        end_time: time,
        *,
        exclude_id: int | None,
    ) -> None:
        stmt = select(Availability).where(
            Availability.teacher_tax_code == teacher_tax_code,
            Availability.date == target_date,
            Availability.mode == mode,
            Availability.start_time < end_time,
            Availability.end_time > start_time,
        )

        if exclude_id is not None:
            stmt = stmt.where(Availability.id != exclude_id)

        if (await self.repository.session.execute(stmt)).scalars().first() is not None:
            gender = await PersonRepository(self.repository.session).gender(
                teacher_tax_code
            )

            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=_OVERLAP_ERRORS[gender].for_request().format(
                    mode=opening_mode_label(mode, request_language()),
                ),
            )

    async def _unschedule_what_no_longer_fits(
        self,
        availability: Availability,
        payload: AvailabilityUpdate,
    ) -> int:
        lessons = await find_availability_lessons(
            self.repository.session,
            availability.id,
        )

        if not lessons:
            return 0

        moved = (
            payload.date != availability.date
            or payload.mode.value != availability.mode
        )

        dropped = [
            lesson
            for lesson in lessons
            if moved
            or lesson.start_time < payload.start_time
            or lesson.end_time > payload.end_time
        ]

        return await unschedule(
            self.repository.session,
            await rehome_online_lessons(self.repository.session, dropped, availability),
        )

    # Activities are handed back to the panel rather than lost, so not counted.
    async def _unassign_what_no_longer_fits(
        self,
        availability: Availability,
        payload: AvailabilityUpdate,
    ) -> None:
        activities = await CalendarActivityRepository(
            self.repository.session,
        ).find_for_availability(availability.id)

        if not activities:
            return

        moved = (
            payload.date != availability.date
            or payload.mode.value != availability.mode
        )

        await unassign(
            self.repository.session,
            [
                activity
                for activity in activities
                if moved
                or activity.start_time is None
                or activity.end_time is None
                or activity.start_time < payload.start_time
                or activity.end_time > payload.end_time
            ],
        )

    async def _assert_teacher_exists(self, teacher_tax_code: str) -> None:
        teacher = await self.repository.session.scalar(
            select(Teacher).where(Teacher.tax_code == teacher_tax_code)
        )

        if teacher is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=_TEACHER_NOT_FOUND_ERROR.for_request(),
            )

    def _resolve_teacher_tax_code_for_create(
        self,
        identity: IdentityContext,
        payload_value: str | None,
    ) -> str:
        if payload_value is None:
            return identity.tax_code

        if not identity.is_admin and payload_value != identity.tax_code:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=_FORBIDDEN_TEACHER_TAX_CODE_ERROR.for_request(),
            )

        return payload_value

    async def list_for(
        self,
        identity: IdentityContext,
        *,
        teacher_tax_code: str | None,
        date_from: date | None,
        date_to: date | None,
    ) -> Sequence[Availability]:
        effective_teacher_tax_code = (
            teacher_tax_code if identity.reads_everything else identity.tax_code
        )

        return await self.repository.list(
            teacher_tax_code=effective_teacher_tax_code,
            date_from=date_from,
            date_to=date_to,
        )

    async def get_owned_or_404(
        self,
        identity: IdentityContext,
        availability_id: int,
    ) -> Availability:
        owner_tax_code = None if identity.is_admin else identity.tax_code

        availability = await self.repository.get_by_id(
            availability_id,
            owner_tax_code=owner_tax_code,
        )

        if availability is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=_NOT_FOUND_ERROR.for_request(),
            )

        return availability

    def _assert_still_theirs(
        self,
        identity: IdentityContext,
        day: date,
        start_time: time,
        end_time: time,
    ) -> None:
        assert_still_open(
            day,
            bands_of(start_time, end_time),
            is_admin=identity.overrides_closures,
        )

    async def create(
        self,
        identity: IdentityContext,
        payload: AvailabilityCreate,
    ) -> Availability:
        assert_within_booking_window(payload.date)
        self._assert_still_theirs(
            identity,
            payload.date,
            payload.start_time,
            payload.end_time,
        )
        assert_hours_not_begun(payload.date, payload.start_time)

        teacher_tax_code = self._resolve_teacher_tax_code_for_create(
            identity,
            payload.teacher_tax_code,
        )
        await self._assert_teacher_exists(teacher_tax_code)
        await assert_admin_may_name(
            self.repository.session,
            identity,
            teacher_tax_code,
        )
        await self._assert_within_opening(
            payload.date,
            payload.mode,
            payload.start_time,
            payload.end_time,
        )
        await self._assert_no_overlap(
            teacher_tax_code,
            payload.date,
            payload.mode,
            payload.start_time,
            payload.end_time,
            exclude_id=None,
        )
        await assert_not_booked_as_pupil(
            self.repository.session,
            identity,
            teacher_tax_code,
            payload.date,
            payload.start_time,
            payload.end_time,
        )

        availability = Availability(
            teacher_tax_code=teacher_tax_code,
            date=payload.date,
            mode=payload.mode.value,
            start_time=payload.start_time,
            end_time=payload.end_time,
        )

        async with integrity_guard(
            self.repository.session,
            _CREATE_ERROR.for_request(),
        ):
            await self.repository.create(availability)
            await settle_collaboration(self.repository.session, teacher_tax_code)
            await settle_teacher_days(
                self.repository.session,
                teacher_tax_code,
                [availability.date],
            )
            await self.repository.commit()

        return availability

    async def update(
        self,
        identity: IdentityContext,
        availability_id: int,
        payload: AvailabilityUpdate,
    ) -> Availability:
        availability = await self.get_owned_or_404(identity, availability_id)
        await assert_admin_may_name(
            self.repository.session,
            identity,
            payload.teacher_tax_code or availability.teacher_tax_code,
        )
        before = (availability.teacher_tax_code, availability.date)
        hours_before = (
            availability.teacher_tax_code,
            availability.date,
            availability.start_time,
            availability.end_time,
        )

        assert_not_stale(
            availability,
            payload.expected_updated_at,
            entity_label=_ENTITY_LABEL.for_request(),
        )

        if (
            payload.teacher_tax_code is not None
            and payload.teacher_tax_code != availability.teacher_tax_code
        ):
            if not identity.is_admin:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=_FORBIDDEN_TEACHER_TAX_CODE_ERROR.for_request(),
                )

            await self._assert_teacher_exists(payload.teacher_tax_code)
            availability.teacher_tax_code = payload.teacher_tax_code

        self._assert_still_theirs(
            identity,
            availability.date,
            availability.start_time,
            availability.end_time,
        )
        self._assert_still_theirs(
            identity,
            payload.date,
            payload.start_time,
            payload.end_time,
        )

        # Begun, it stays the same teacher's and mode's.
        if has_begun(availability.date, availability.start_time) and (
            availability.teacher_tax_code != before[0]
            or payload.mode.value != availability.mode
        ):
            raise refuse_begun_hours()

        assert_only_ahead_moves(
            (availability.date, availability.start_time, availability.end_time),
            (payload.date, payload.start_time, payload.end_time),
        )

        await self._unschedule_what_no_longer_fits(availability, payload)
        await self._unassign_what_no_longer_fits(availability, payload)

        if payload.date != availability.date:
            assert_within_booking_window(payload.date)

        await self._assert_within_opening(
            payload.date,
            payload.mode,
            payload.start_time,
            payload.end_time,
        )
        await self._assert_no_overlap(
            availability.teacher_tax_code,
            payload.date,
            payload.mode,
            payload.start_time,
            payload.end_time,
            exclude_id=availability.id,
        )

        # Unchanged hours stay editable, as they were before the rule.
        if hours_before != (
            availability.teacher_tax_code,
            payload.date,
            payload.start_time,
            payload.end_time,
        ):
            await assert_not_booked_as_pupil(
                self.repository.session,
                identity,
                availability.teacher_tax_code,
                payload.date,
                payload.start_time,
                payload.end_time,
            )

        availability.date = payload.date
        availability.mode = payload.mode.value
        availability.start_time = payload.start_time
        availability.end_time = payload.end_time

        async with integrity_guard(
            self.repository.session,
            _UPDATE_ERROR.for_request(),
        ):
            await self.repository.session.flush()

            for teacher_tax_code, day in dict.fromkeys(
                [before, (availability.teacher_tax_code, availability.date)],
            ):
                await settle_teacher_days(
                    self.repository.session,
                    teacher_tax_code,
                    [day],
                )

            await self.repository.commit()
            await self.repository.refresh(availability)

        return availability

    async def delete(self, identity: IdentityContext, availability_id: int) -> None:
        availability = await self.get_owned_or_404(identity, availability_id)

        self._assert_still_theirs(
            identity,
            availability.date,
            availability.start_time,
            availability.end_time,
        )
        assert_hours_not_begun(availability.date, availability.start_time)

        await unschedule(
            self.repository.session,
            await rehome_online_lessons(
                self.repository.session,
                await find_availability_lessons(
                    self.repository.session,
                    availability.id,
                ),
                availability,
            ),
        )
        await unassign(
            self.repository.session,
            await CalendarActivityRepository(
                self.repository.session,
            ).find_for_availability(availability.id),
        )

        teacher_tax_code = availability.teacher_tax_code
        day = availability.date

        await self.repository.delete(availability)
        await settle_teacher_days(self.repository.session, teacher_tax_code, [day])
        await self.repository.commit()
