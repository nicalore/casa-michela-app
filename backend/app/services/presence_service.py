from collections.abc import Sequence
from datetime import date, time
from typing import Final

from fastapi import HTTPException, status
from sqlalchemy import select

from app.api.rbac import (
    IdentityContext,
    assert_may_book_for,
    assert_not_blocked,
    pupil_as_read,
)
from app.core.booking_close import assert_still_open, bands_of
from app.core.booking_window import assert_within_booking_window
from app.core.i18n import request_language
from app.core.integrity import integrity_guard
from app.core.labels import opening_mode_label
from app.core.optimistic_concurrency import assert_not_stale
from app.core.time_band import band_of
from app.core.time_step import fits_a_window
from app.models.lesson import Lesson
from app.models.presence import Presence
from app.models.student import Student
from app.repositories.presence_repository import PresenceRepository
from app.schemas.presence import PresenceCreate, PresenceUpdate
from app.services.bilingual import Bilingual
from app.services.calendar_freeze import (
    assert_hours_not_begun,
    assert_only_ahead_moves,
    has_begun,
    refuse_begun_hours,
)
from app.services.collaboration import assert_admin_may_name, settle_collaboration
from app.services.lesson_guard import (
    find_presence_lessons,
    find_student_day_lessons,
)
from app.services.opening_window import assert_within_opening
from app.services.pupil_lock import (
    lock_pupil,
    lock_pupil_of_presence,
    lock_pupils,
    pupil_of_presence,
)
from app.services.schedule_cascade import unschedule
from app.services.two_hats import assert_not_available_as_teacher

_ENTITY_LABEL: Final[Bilingual] = Bilingual(
    "la presenza",
    "the attendance",
)
_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Presenza non trovata",
    "Attendance not found",
)
_STUDENT_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Studente non trovato",
    "Student not found",
)
_FORBIDDEN_STUDENT_TAX_CODE_ERROR: Final[Bilingual] = Bilingual(
    "Puoi gestire solo le tue presenze o quelle dei tuoi figli",
    "You can only manage your own attendance or your children's",
)
_FORBIDDEN_BOOKER_TAX_CODE_ERROR: Final[Bilingual] = Bilingual(
    "Puoi gestire solo le tue prenotazioni",
    "You can only manage your own bookings",
)
_UPDATE_ERROR: Final[Bilingual] = Bilingual(
    "Errore durante l'aggiornamento.",
    "Something went wrong while saving.",
)

_OUTSIDE_OPENING_ERROR: Final[Bilingual] = Bilingual(
    "La presenza deve stare dentro l'apertura {mode}: {windows}.",
    "The attendance must fall within the {mode} opening: {windows}.",
)
# Each pair: as the pupil reads it, then as a parent or an admin does.
_OVERLAP_ERRORS: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "Hai già una prenotazione {mode} che si sovrappone a questo orario.",
        "You already have an {mode} booking overlapping this time.",
    ),
    Bilingual(
        "{name} ha già una prenotazione {mode} che si sovrappone a questo orario.",
        "{name} already has an {mode} booking overlapping this time.",
    ),
)
_CROSS_MODE_OVERLAP_ERRORS: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "Sei già {mode} in quelle ore: non puoi essere in due posti "
        "nello stesso momento.",
        "You are already {mode} at those hours: you cannot be in two places "
        "at the same time.",
    ),
    Bilingual(
        "{name} è già {mode} in quelle ore: non può essere in due posti "
        "nello stesso momento.",
        "{name} is already {mode} at those hours: they cannot be in two places "
        "at the same time.",
    ),
)
_MODE_TAKEN_IN_BAND_ERRORS: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "Hai già una prenotazione {mode} in questa fascia.",
        "You already have an {mode} booking in this time slot.",
    ),
    Bilingual(
        "{name} ha già una prenotazione {mode} in questa fascia.",
        "{name} already has an {mode} booking in this time slot.",
    ),
)


# No overlaps, and one mode per band: never in person and online in the same band.
def _clash(
    mode: str,
    start_time: time,
    end_time: time,
    others: Sequence[tuple[str, time, time]],
) -> tuple[tuple[Bilingual, Bilingual], str] | None:
    for other_mode, other_start, other_end in others:
        if other_start >= end_time or other_end <= start_time:
            continue

        if other_mode == mode:
            return _OVERLAP_ERRORS, mode

        return _CROSS_MODE_OVERLAP_ERRORS, other_mode

    band = band_of(start_time)

    for other_mode, other_start, _ in others:
        if other_mode != mode and band_of(other_start) == band:
            return _MODE_TAKEN_IN_BAND_ERRORS, other_mode

    return None


class PresenceService:
    def __init__(self, repository: PresenceRepository) -> None:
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

    async def _assert_apart(
        self,
        identity: IdentityContext,
        student_tax_code: str,
        mode: str,
        start_time: time,
        end_time: time,
        others: Sequence[tuple[str, time, time]],
    ) -> None:
        clash = _clash(mode, start_time, end_time, others)

        if clash is None:
            return

        (own, theirs), named_mode = clash
        name, _ = await pupil_as_read(
            self.repository.session,
            identity,
            student_tax_code,
        )
        label = opening_mode_label(named_mode, request_language())

        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                own.for_request().format(mode=label)
                if name is None
                else theirs.for_request().format(name=name, mode=label)
            ),
        )

    async def _assert_no_overlap(
        self,
        identity: IdentityContext,
        student_tax_code: str,
        target_date: date,
        mode: str,
        start_time: time,
        end_time: time,
        *,
        exclude_id: int | None,
    ) -> None:
        stmt = select(Presence.mode, Presence.start_time, Presence.end_time).where(
            Presence.student_tax_code == student_tax_code,
            Presence.date == target_date,
        )

        if exclude_id is not None:
            stmt = stmt.where(Presence.id != exclude_id)

        others = (await self.repository.session.execute(stmt)).tuples().all()

        await self._assert_apart(
            identity,
            student_tax_code,
            mode,
            start_time,
            end_time,
            others,
        )

    # `others` are the day's other stretches as they will be after the write.
    async def assert_fits(
        self,
        identity: IdentityContext,
        student_tax_code: str,
        target_date: date,
        mode: str,
        start_time: time,
        end_time: time,
        *,
        others: Sequence[tuple[str, time, time]],
    ) -> None:
        await self._assert_within_opening(target_date, mode, start_time, end_time)
        await self._assert_apart(
            identity,
            student_tax_code,
            mode,
            start_time,
            end_time,
            others,
        )
        await assert_not_available_as_teacher(
            self.repository.session,
            identity,
            student_tax_code,
            target_date,
            start_time,
            end_time,
        )

    async def _assert_student_exists(self, student_tax_code: str) -> None:
        student = await self.repository.session.scalar(
            select(Student).where(Student.tax_code == student_tax_code)
        )

        if student is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=_STUDENT_NOT_FOUND_ERROR.for_request(),
            )

    async def _resolve_student_tax_code_for_create(
        self,
        identity: IdentityContext,
        requested: str,
    ) -> str:
        await assert_may_book_for(self.repository.session, identity, requested)

        return requested

    def resolve_booker(
        self,
        identity: IdentityContext,
        payload_value: str | None,
    ) -> str:
        if payload_value is None:
            return identity.tax_code

        if not identity.is_admin and payload_value != identity.tax_code:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=_FORBIDDEN_BOOKER_TAX_CODE_ERROR.for_request(),
            )

        return payload_value

    async def list_for(
        self,
        identity: IdentityContext,
        *,
        student_tax_code: str | None,
        booker_tax_code: str | None,
        date_from: date | None,
        date_to: date | None,
    ) -> Sequence[Presence]:
        if identity.is_admin:
            return await self.repository.list(
                student_tax_code=student_tax_code,
                booker_tax_code=booker_tax_code,
                date_from=date_from,
                date_to=date_to,
            )

        return await self.repository.list(
            student_tax_code=student_tax_code,
            student_tax_codes=identity.own_student_tax_codes,
            booker_tax_code=None,
            date_from=date_from,
            date_to=date_to,
        )

    async def get_owned_or_404(
        self,
        identity: IdentityContext,
        presence_id: int,
    ) -> Presence:
        scope = None if identity.is_admin else identity.own_student_tax_codes

        presence = await self.repository.get_by_id(
            presence_id,
            student_tax_codes=scope,
        )

        if presence is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=_NOT_FOUND_ERROR.for_request(),
            )

        return presence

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

    # Lessons in no remaining stretch, plus this one's when it moves or goes.
    async def _lessons_left_outside(
        self,
        presence: Presence,
        *,
        becomes: PresenceUpdate | None,
        keeps_bookings: bool = False,
    ) -> list[Lesson]:
        session = self.repository.session

        stays = (
            becomes is not None
            and becomes.date == presence.date
            and becomes.mode.value == presence.mode
            and band_of(becomes.start_time) == band_of(presence.start_time)
        )

        rows = await session.execute(
            select(Presence.start_time, Presence.end_time).where(
                Presence.student_tax_code == presence.student_tax_code,
                Presence.date == presence.date,
                Presence.mode == presence.mode,
                Presence.id != presence.id,
            ),
        )
        windows = [(start, end) for start, end in rows.all()]

        if stays and becomes is not None:
            windows.append((becomes.start_time, becomes.end_time))

        outside = {
            lesson.id: lesson
            for lesson in await find_student_day_lessons(
                session,
                student_tax_code=presence.student_tax_code,
                day=presence.date,
                mode=presence.mode,
            )
            if not fits_a_window(lesson.start_time, lesson.end_time, windows)
        }

        if not stays and not keeps_bookings:
            for lesson in await find_presence_lessons(session, presence.id):
                outside.setdefault(lesson.id, lesson)

        return list(outside.values())

    async def _band_sibling(self, presence: Presence) -> Presence | None:
        rows = await self.repository.session.execute(
            select(Presence.id, Presence.start_time)
            .where(
                Presence.student_tax_code == presence.student_tax_code,
                Presence.date == presence.date,
                Presence.mode == presence.mode,
                Presence.id != presence.id,
            )
            .order_by(Presence.start_time),
        )

        band = band_of(presence.start_time)

        for sibling_id, start_time in rows.all():
            if band_of(start_time) == band:
                return await self.repository.get_by_id(
                    sibling_id,
                    student_tax_codes=None,
                )

        return None

    async def prepare_create(
        self,
        identity: IdentityContext,
        payload: PresenceCreate,
        *,
        notes: str | None = None,
    ) -> Presence:
        # Permission before closure, so a refusal is not masked by a closed day.
        student_tax_code = await self._resolve_student_tax_code_for_create(
            identity,
            payload.student_tax_code,
        )
        await assert_admin_may_name(
            self.repository.session,
            identity,
            student_tax_code,
        )
        await lock_pupil(self.repository.session, student_tax_code)
        await assert_not_blocked(self.repository.session, identity, student_tax_code)

        assert_within_booking_window(payload.date)
        self._assert_still_theirs(
            identity,
            payload.date,
            payload.start_time,
            payload.end_time,
        )
        assert_hours_not_begun(payload.date, payload.start_time)

        booker_tax_code = self.resolve_booker(
            identity,
            payload.booker_tax_code,
        )
        await self._assert_student_exists(student_tax_code)
        await self._assert_within_opening(
            payload.date,
            payload.mode,
            payload.start_time,
            payload.end_time,
        )
        await self._assert_no_overlap(
            identity,
            student_tax_code,
            payload.date,
            payload.mode,
            payload.start_time,
            payload.end_time,
            exclude_id=None,
        )
        await assert_not_available_as_teacher(
            self.repository.session,
            identity,
            student_tax_code,
            payload.date,
            payload.start_time,
            payload.end_time,
        )

        presence = Presence(
            student_tax_code=student_tax_code,
            booker_tax_code=booker_tax_code,
            date=payload.date,
            mode=payload.mode.value,
            start_time=payload.start_time,
            end_time=payload.end_time,
            notes=notes,
            bookings=[],
        )

        await self.repository.create(presence)
        await settle_collaboration(self.repository.session, student_tax_code)

        return presence

    async def update(
        self,
        identity: IdentityContext,
        presence_id: int,
        payload: PresenceUpdate,
    ) -> Presence:
        # Reassigning to another pupil (admins only) locks both.
        await lock_pupils(
            self.repository.session,
            [
                await pupil_of_presence(self.repository.session, presence_id),
                payload.student_tax_code,
            ],
        )
        presence = await self.get_owned_or_404(identity, presence_id)
        hours_before = (
            presence.student_tax_code,
            presence.date,
            presence.start_time,
            presence.end_time,
        )
        await assert_may_book_for(
            self.repository.session,
            identity,
            presence.student_tax_code,
        )
        await assert_admin_may_name(
            self.repository.session,
            identity,
            payload.student_tax_code or presence.student_tax_code,
        )

        assert_not_stale(
            presence,
            payload.expected_updated_at,
            entity_label=_ENTITY_LABEL.for_request(),
        )

        if (
            payload.date != presence.date
            or payload.mode.value != presence.mode
            or payload.start_time != presence.start_time
            or payload.end_time != presence.end_time
        ):
            await unschedule(
                self.repository.session,
                await self._lessons_left_outside(presence, becomes=payload),
            )

        if (
            payload.student_tax_code is not None
            and payload.student_tax_code != presence.student_tax_code
        ):
            if not identity.is_admin:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=_FORBIDDEN_STUDENT_TAX_CODE_ERROR.for_request(),
                )

            await self._assert_student_exists(payload.student_tax_code)
            presence.student_tax_code = payload.student_tax_code

        if (
            payload.booker_tax_code is not None
            and payload.booker_tax_code != presence.booker_tax_code
        ):
            if not identity.is_admin:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=_FORBIDDEN_BOOKER_TAX_CODE_ERROR.for_request(),
                )

            presence.booker_tax_code = payload.booker_tax_code

        self._assert_still_theirs(
            identity,
            presence.date,
            presence.start_time,
            presence.end_time,
        )
        self._assert_still_theirs(
            identity,
            payload.date,
            payload.start_time,
            payload.end_time,
        )

        if has_begun(presence.date, presence.start_time) and (
            payload.mode.value != presence.mode
        ):
            raise refuse_begun_hours()

        assert_only_ahead_moves(
            (presence.date, presence.start_time, presence.end_time),
            (payload.date, payload.start_time, payload.end_time),
        )

        if payload.date != presence.date:
            assert_within_booking_window(payload.date)

        await self._assert_within_opening(
            payload.date,
            payload.mode,
            payload.start_time,
            payload.end_time,
        )
        await self._assert_no_overlap(
            identity,
            presence.student_tax_code,
            payload.date,
            payload.mode,
            payload.start_time,
            payload.end_time,
            exclude_id=presence.id,
        )

        # Unchanged hours stay editable, as they were before the rule.
        if hours_before != (
            presence.student_tax_code,
            payload.date,
            payload.start_time,
            payload.end_time,
        ):
            await assert_not_available_as_teacher(
                self.repository.session,
                identity,
                presence.student_tax_code,
                payload.date,
                payload.start_time,
                payload.end_time,
            )

        presence.date = payload.date
        presence.mode = payload.mode.value
        presence.start_time = payload.start_time
        presence.end_time = payload.end_time

        async with integrity_guard(
            self.repository.session,
            _UPDATE_ERROR.for_request(),
        ):
            await self.repository.commit()
            await self.repository.refresh(presence)

        return presence

    async def delete(self, identity: IdentityContext, presence_id: int) -> None:
        await lock_pupil_of_presence(self.repository.session, presence_id)
        presence = await self.get_owned_or_404(identity, presence_id)
        await assert_may_book_for(
            self.repository.session,
            identity,
            presence.student_tax_code,
        )

        self._assert_still_theirs(
            identity,
            presence.date,
            presence.start_time,
            presence.end_time,
        )
        assert_hours_not_begun(presence.date, presence.start_time)

        # Subjects move to a band sibling; they go only with the band's last stretch.
        sibling = await self._band_sibling(presence)

        await unschedule(
            self.repository.session,
            await self._lessons_left_outside(
                presence,
                becomes=None,
                keeps_bookings=sibling is not None,
            ),
        )

        # Same flush as the deletion, so band minutes are checked without this one.
        if sibling is not None:
            for booking in list(presence.bookings):
                booking.presence = sibling

        await self.repository.delete(presence)
        await self.repository.commit()
