from __future__ import annotations

from collections.abc import Sequence
from datetime import date, timedelta
from typing import Final

from fastapi import HTTPException, status

from app.core.holidays import holiday_label
from app.core.integrity import integrity_guard
from app.core.optimistic_concurrency import assert_not_stale
from app.models.opening_day import OpeningDay
from app.repositories.opening_day_repository import OpeningDayRepository
from app.repositories.weekly_template_repository import WeeklyTemplateRepository
from app.schemas.opening_day import (
    OpeningDayCreate,
    OpeningDayReplace,
    OpeningDayUpdate,
)
from app.services.availability_cleanup import (
    PurgedHours,
    purge_hours_outside_openings,
)
from app.services.bilingual import Bilingual
from app.services.calendar_hours_sync import CalendarHoursWatch
from app.services.started_hours import StartedHoursGuard

_ENTITY_LABEL: Final[Bilingual] = Bilingual(
    "le aperture",
    "the openings",
)
_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Apertura non trovata",
    "Opening not found",
)
_CREATE_ERROR: Final[Bilingual] = Bilingual(
    "Errore durante la creazione dell'apertura.",
    "Something went wrong while creating the opening.",
)
_UPDATE_ERROR: Final[Bilingual] = Bilingual(
    "Errore durante l'aggiornamento.",
    "Something went wrong while saving.",
)
_RESTORE_ERROR: Final[Bilingual] = Bilingual(
    "Errore durante il ripristino dell'orario standard.",
    "Something went wrong while restoring the standard hours.",
)
_VARIATION_TAKEN_ERROR: Final[Bilingual] = Bilingual(
    "Il giorno {day} ha già una chiusura o apertura straordinaria.",
    "{day} already has a special closing or opening.",
)


# Holidays are seeded closures, not variations: a special opening may replace them.
def _is_holiday_closure(row: OpeningDay) -> bool:
    label = holiday_label(row.date)

    return row.start_time is None and label is not None and label == row.note


class OpeningDayService:
    def __init__(
        self,
        repository: OpeningDayRepository,
        weekly_template_repository: WeeklyTemplateRepository,
    ) -> None:
        self.repository = repository
        self.weekly_template_repository = weekly_template_repository

    async def list_for(
        self,
        *,
        date_from: date | None,
        date_to: date | None,
        mode: str | None,
    ) -> Sequence[OpeningDay]:
        return await self.repository.list(
            date_from=date_from,
            date_to=date_to,
            mode=mode,
        )

    async def get_or_404(self, opening_day_id: int) -> OpeningDay:
        opening_day = await self.repository.get_by_id(opening_day_id)

        if opening_day is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=_NOT_FOUND_ERROR.for_request(),
            )

        return opening_day

    async def create(self, payload: OpeningDayCreate) -> OpeningDay:
        # is_override is never accepted from the client; API writes are always manual.
        opening_day = OpeningDay(
            date=payload.date,
            mode=payload.mode.value,
            start_time=payload.start_time,
            end_time=payload.end_time,
            is_override=True,
            note=payload.note,
        )

        async with integrity_guard(

            self.repository.session,

            _CREATE_ERROR.for_request(),

        ):
            guard = await self._guard([opening_day.date], opening_day.mode)
            watch = await self._watch([opening_day.date])

            await self.repository.create(opening_day)
            await guard.settle()
            purged = await self._purge_closed([opening_day.date], opening_day.mode)
            await watch.settle(purged=purged)
            await self.repository.commit()

        return opening_day

    # Replaces the day's rows for the mode in one transaction (no bands = closed);
    # row-by-row writes would pass through a no-hours moment that clears the calendar.
    async def replace_day(self, payload: OpeningDayReplace) -> list[OpeningDay]:
        mode = payload.mode.value
        day = payload.date

        if not payload.edits_its_own_day:
            await self._refuse_taken_day(day, mode)

        rows = [
            OpeningDay(
                date=day,
                mode=mode,
                start_time=band.start_time,
                end_time=band.end_time,
                is_override=True,
                note=payload.note,
            )
            for band in payload.bands
        ] or [
            OpeningDay(
                date=day,
                mode=mode,
                start_time=None,
                end_time=None,
                is_override=True,
                note=payload.note,
            )
        ]

        async with integrity_guard(

            self.repository.session,

            _CREATE_ERROR.for_request(),

        ):
            guard = await self._guard([day], mode)
            watch = await self._watch([day])

            await self.repository.delete_for_range_mode(
                date_from=day,
                date_to=day,
                mode=mode,
            )
            await self.repository.create_many(rows)
            await guard.settle()
            purged = await self._purge_closed([day], mode)
            await watch.settle(confirmed=payload.confirm, purged=purged)
            await self.repository.commit()

        return rows

    async def update(
        self,
        opening_day_id: int,
        payload: OpeningDayUpdate,
    ) -> OpeningDay:
        opening_day = await self.get_or_404(opening_day_id)

        assert_not_stale(
            opening_day,
            payload.expected_updated_at,
            entity_label=_ENTITY_LABEL.for_request(),
        )

        # Read before the row is touched: a later query would autoflush the new hours.
        guard = await self._guard([opening_day.date], opening_day.mode)
        watch = await self._watch([opening_day.date])

        opening_day.start_time = payload.start_time
        opening_day.end_time = payload.end_time
        opening_day.note = payload.note
        opening_day.is_override = True

        async with integrity_guard(

            self.repository.session,

            _UPDATE_ERROR.for_request(),

        ):
            await self.repository.session.flush()
            await guard.settle()
            purged = await self._purge_closed([opening_day.date], opening_day.mode)
            await watch.settle(confirmed=payload.confirm, purged=purged)
            await self.repository.commit()
            # updated_at has a server-side onupdate; without a refresh, serializing
            # would lazy-load outside the async context (MissingGreenlet).
            await self.repository.refresh(opening_day)

        return opening_day

    async def delete(self, opening_day_id: int, *, confirmed: bool = False) -> None:
        opening_day = await self.get_or_404(opening_day_id)
        target_date = opening_day.date
        mode = opening_day.mode

        guard = await self._guard([target_date], mode)
        watch = await self._watch([target_date])

        await self.repository.delete(opening_day)
        await guard.settle()
        purged = await self._purge_closed([target_date], mode)
        await watch.settle(confirmed=confirmed, purged=purged)
        await self.repository.commit()

    # Same mode only: one save writes a day's modes one by one, so the other mode
    # may be its own. The wizard checks both before it starts.
    async def _refuse_taken_day(self, day: date, mode: str) -> None:
        rows = await self.repository.overrides_on(day, mode)

        if all(_is_holiday_closure(row) for row in rows):
            return

        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=_VARIATION_TAKEN_ERROR.for_request().format(
                day=day.strftime("%d/%m/%Y"),
            ),
        )

    async def _purge_closed(self, dates: Sequence[date], mode: str) -> PurgedHours:
        return await purge_hours_outside_openings(
            self.repository.session,
            dates,
            mode,
        )

    async def _guard(self, dates: Sequence[date], mode: str) -> StartedHoursGuard:
        return await StartedHoursGuard.taken(self.repository.session, dates, mode)

    # Taken before the write and settled after, so it compares the change itself.
    async def _watch(self, dates: Sequence[date]) -> CalendarHoursWatch:
        return await CalendarHoursWatch.taken(self.repository.session, dates)

    async def _standard_rows_for(
        self,
        dates: Sequence[date],
        mode: str,
    ) -> list[OpeningDay]:
        templates_by_weekday = {
            weekday: [
                template
                for template in await self.weekly_template_repository.list_by_weekday(
                    weekday
                )
                if template.mode == mode
            ]
            for weekday in range(1, 8)
        }

        rows: list[OpeningDay] = []

        for current in dates:
            label = holiday_label(current)

            # Holidays are rewritten as closures, not template hours; otherwise
            # undoing a special opening on a holiday would leave the association open.
            if label is not None:
                rows.append(
                    OpeningDay(
                        date=current,
                        mode=mode,
                        start_time=None,
                        end_time=None,
                        is_override=True,
                        note=label,
                    )
                )
                continue

            rows.extend(
                OpeningDay(
                    date=current,
                    mode=mode,
                    start_time=template.start_time,
                    end_time=template.end_time,
                    is_override=False,
                )
                for template in templates_by_weekday[current.isoweekday()]
                # A rule only applies from its effective date on.
                if template.effective_from <= current
            )

        return rows

    # Rewrites the range from the weekly templates (is_override False), stopping at
    # the last materialised date. Returns (restored days, rows written).
    async def restore_standard(
        self,
        *,
        date_from: date,
        date_to: date,
        mode: str,
        confirmed: bool = False,
    ) -> tuple[int, int]:
        # Read before the deletion: the horizon could be one of the dates removed.
        horizon = await self.repository.last_generated_date(mode)

        dates = [
            date_from + timedelta(days=offset)
            for offset in range((date_to - date_from).days + 1)
        ]

        guard = await self._guard(dates, mode)
        watch = await self._watch(dates)

        await self.repository.delete_for_range_mode(
            date_from=date_from,
            date_to=date_to,
            mode=mode,
        )

        if horizon is None:
            # Nothing materialised for this mode: no standard to rewrite.
            last_date = date_from - timedelta(days=1)
        else:
            last_date = min(date_to, horizon)

        restored_dates = [
            date_from + timedelta(days=offset)
            for offset in range((last_date - date_from).days + 1)
        ]

        to_create = await self._standard_rows_for(restored_dates, mode)

        async with integrity_guard(

            self.repository.session,

            _RESTORE_ERROR.for_request(),

        ):
            await self.repository.create_many(to_create)
            await guard.settle()

            # Restoring standard hours can narrow or shut a day a special opening opened.
            purged = await self._purge_closed(restored_dates, mode)
            await watch.settle(confirmed=confirmed, purged=purged)
            await self.repository.commit()

        return len(restored_dates), len(to_create)
