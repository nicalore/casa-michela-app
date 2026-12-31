from collections import defaultdict
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta
from typing import Final

from fastapi import HTTPException, status
from sqlalchemy import and_, delete, exists, func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import InstrumentedAttribute
from sqlalchemy.sql import ColumnElement

from app.core.booking_window import now_in_rome
from app.core.time_band import DAY_END, DAY_START, TimeBandEnum
from app.models.booking import Booking
from app.models.calendar_publication import CalendarPublication
from app.models.lesson import Lesson
from app.models.lesson_booking import LessonBooking
from app.models.person import GenderEnum, Person
from app.models.presence import Presence
from app.models.student import Student
from app.models.student_hours import (
    StudentConfirmedBand,
    StudentConfirmedHours,
    StudentHoursCorrection,
)
from app.repositories.person_repository import PersonRepository
from app.services.bilingual import Bilingual
from app.services.enrollment_spans import enrolled_on, hours_spans, is_enrolled_on
from app.services.paid_not_done import leave_ahead, left_hours, paid_for_band
from app.services.student_payments import (
    BandSituation,
    PupilAccount,
    PupilLesson,
    band_situation,
    band_unit,
    pupil_account,
    unit_lesson,
)
from app.services.teacher_hours import (
    STEP_MINUTES,
    SUMMARY_BOUNDS,
    BandStatus,
    assert_apart,
    band_timing,
    confirm_from_error,
)
from app.services.worked_hours import (
    ONLINE,
    PRESENCE,
    Span,
    merge,
    minutes_of,
    published_pairs,
    span_minutes,
    time_of,
)

_CONFIRMED_ERROR: Final[Bilingual] = Bilingual(
    "La fascia è confermata: premi «MODIFICA ORE» per correggerla.",
    "The time slot is confirmed: press “EDIT HOURS” to correct it.",
)
_NOT_CONFIRMED_ERROR: Final[Bilingual] = Bilingual(
    "La fascia non è confermata.",
    "The time slot is not confirmed.",
)
_ALREADY_CONFIRMED_ERROR: Final[Bilingual] = Bilingual(
    "La fascia è già confermata.",
    "The time slot is already confirmed.",
)
_NOTHING_TO_CONFIRM_ERROR: Final[Bilingual] = Bilingual(
    "Non ci sono ore da confermare.",
    "There are no hours to confirm.",
)
_NOT_IN_BAND_ERRORS: Final[dict[GenderEnum, Bilingual]] = {
    GenderEnum.M: Bilingual(
        "Lo studente non è nel riepilogo di questa fascia.",
        "The student is not in this time slot's summary.",
    ),
    GenderEnum.F: Bilingual(
        "La studentessa non è nel riepilogo di questa fascia.",
        "The student is not in this time slot's summary.",
    ),
}
_NOT_ENROLLED_ERRORS: Final[dict[GenderEnum, Bilingual]] = {
    GenderEnum.M: Bilingual(
        "In questo giorno non risulta iscritto.",
        "Not enrolled on this day.",
    ),
    GenderEnum.F: Bilingual(
        "In questo giorno non risulta iscritta.",
        "Not enrolled on this day.",
    ),
}
_ALREADY_IN_BAND_ERRORS: Final[dict[GenderEnum, Bilingual]] = {
    GenderEnum.M: Bilingual(
        "Lo studente è già nel riepilogo di questa fascia.",
        "The student is already in this time slot's summary.",
    ),
    GenderEnum.F: Bilingual(
        "La studentessa è già nel riepilogo di questa fascia.",
        "The student is already in this time slot's summary.",
    ),
}
_STUDENT_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Studente non trovato",
    "Student not found",
)
_NO_HOURS_ERROR: Final[Bilingual] = Bilingual(
    "Indica almeno un orario.",
    "Enter at least one time.",
)
_BAD_TIME_ERROR: Final[Bilingual] = Bilingual(
    f"Gli orari vanno a quarti d'ora, fra le {DAY_START:%H:%M} e le {DAY_END:%H:%M}.",
    f"Times go by quarter hours, between {DAY_START:%H:%M} and {DAY_END:%H:%M}.",
)
_OVERLAP_ERROR: Final[Bilingual] = Bilingual(
    "Gli orari non possono sovrapporsi.",
    "Times cannot overlap.",
)
_NOT_ONLINE_ERROR: Final[Bilingual] = Bilingual(
    "Solo le ore online si possono contare a parte.",
    "Only online hours can be counted separately.",
)

_SATURDAY: Final[int] = 5

# A pupil's lesson in the calendar: its mode and times.
PupilStretch = tuple[str, time, time]

# What a band was confirmed with for a pupil: mode, hours, online paid apart.
ConfirmedWork = tuple[str, list[Span], bool | None]

_NO_WORK: Final[ConfirmedWork] = (PRESENCE, [], None)


# Left out of a partial update: not the same as None, which clears.
class _Unset:
    pass


UNSET: Final[_Unset] = _Unset()


@dataclass(frozen=True)
class PupilRow:
    tax_code: str
    first_name: str
    last_name: str
    mode: str
    absent: bool
    added: bool
    planned: list[Span] | None
    work: list[Span]
    situation: BandSituation
    # Online paid apart at its own rate, or in the tariff; None follows the day.
    online_apart: bool | None = None
    # As it comes out: in person always in the tariff.
    in_tariff: bool = True

    @property
    def minutes(self) -> int:
        return span_minutes(self.work)


@dataclass(frozen=True)
class PupilBandSummary:
    day: date
    band: str
    status: BandStatus
    rows: list[PupilRow]
    last_end: int | None
    # A lesson is over at least: there is something to look at.
    lessons_over: bool
    # Today only: when the status changes by itself.
    next_change: int | None
    reopened: bool


def _span_of(start: str, end: str) -> Span:
    return (minutes_of(_time(start)), minutes_of(_time(end)))


def _time(text: str) -> time:
    hours, minutes = text.split(":")

    return time_of(int(hours) * 60 + int(minutes))


def _dump(spans: Iterable[Span]) -> list[list[str]]:
    return [
        [time_of(start).strftime("%H:%M"), time_of(end).strftime("%H:%M")]
        for start, end in spans
    ]


def _load(work: list[list[str]]) -> list[Span]:
    return [_span_of(start, end) for start, end in work]


def _bad_request(detail: str) -> HTTPException:
    return HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=detail)


def _conflict(detail: str) -> HTTPException:
    return HTTPException(status_code=status.HTTP_409_CONFLICT, detail=detail)


# Unless chosen otherwise: online hours apart at the weekend, in the tariff on weekdays.
def _apart_by_default(day: date) -> bool:
    return day.weekday() >= _SATURDAY


# A gap between two lessons is not a lesson: stretches stay apart.
def _planned_of(stretches: Sequence[PupilStretch]) -> tuple[str, list[Span]]:
    online = all(mode == ONLINE for mode, _, _ in stretches)
    spans = merge(
        (minutes_of(start), minutes_of(end)) for _, start, end in stretches
    )

    return (ONLINE if online else PRESENCE), spans


# What the published calendar says of a band, pupil by pupil.
async def pupil_band_rows(
    db: AsyncSession,
    day: date,
    band: str,
) -> dict[str, list[PupilStretch]]:
    if (day, band) not in await published_pairs(db, day, day + timedelta(days=1)):
        return {}

    rows = await db.execute(
        select(
            Presence.student_tax_code,
            Lesson.id,
            Lesson.mode,
            Lesson.start_time,
            Lesson.end_time,
        )
        .join(LessonBooking, LessonBooking.lesson_id == Lesson.id)
        .join(Booking, Booking.id == LessonBooking.booking_id)
        .join(Presence, Presence.id == Booking.presence_id)
        .where(Lesson.date == day, Lesson.band == band),
    )

    seen: set[tuple[str, int]] = set()
    by_pupil: dict[str, list[PupilStretch]] = defaultdict(list)

    # A lesson shared by two of the pupil's subjects counts once.
    for tax_code, lesson_id, mode, start, end in rows.tuples():
        if (tax_code, lesson_id) in seen:
            continue

        seen.add((tax_code, lesson_id))
        by_pupil[tax_code].append((mode, start, end))

    return dict(by_pupil)


# When each published band's last pupil lesson ends, over a stretch of days.
async def pupil_band_ends(
    db: AsyncSession,
    start: date,
    end: date,
) -> dict[tuple[date, str], time]:
    published = await published_pairs(db, start, end)
    rows = (
        await db.execute(
            select(
                Presence.student_tax_code,
                Lesson.date,
                Lesson.band,
                func.max(Lesson.end_time),
            )
            .join(LessonBooking, LessonBooking.lesson_id == Lesson.id)
            .join(Booking, Booking.id == LessonBooking.booking_id)
            .join(Presence, Presence.id == Booking.presence_id)
            .where(Lesson.date >= start, Lesson.date < end)
            .group_by(Presence.student_tax_code, Lesson.date, Lesson.band),
        )
    ).tuples().all()
    # As the daily summary: nobody has hours on a day they were not enrolled.
    spans = await hours_spans(db, {pupil for pupil, _, _, _ in rows})
    ends: dict[tuple[date, str], time] = {}

    for pupil, day, band, finish in rows:
        key = (day, band)

        if key in published and is_enrolled_on(day, spans.get(pupil, [])):
            ends[key] = max(ends.get(key, finish), finish)

    return ends


async def _names(
    db: AsyncSession,
    tax_codes: Iterable[str],
) -> dict[str, tuple[str, str]]:
    codes = set(tax_codes)

    if not codes:
        return {}

    rows = await db.execute(
        select(Person.tax_code, Person.first_name, Person.last_name).where(
            Person.tax_code.in_(codes),
        ),
    )

    return {code: (first, last) for code, first, last in rows.tuples()}


async def _corrections(
    db: AsyncSession,
    day: date,
    band: str,
) -> dict[str, StudentHoursCorrection]:
    rows = await db.scalars(
        select(StudentHoursCorrection).where(
            StudentHoursCorrection.date == day,
            StudentHoursCorrection.band == band,
        ),
    )

    return {row.student_tax_code: row for row in rows}


# A pupil's hours in a band still to confirm: the calendar's, or those by hand.
@dataclass(frozen=True)
class _Standing:
    mode: str
    planned: list[Span] | None
    work: list[Span]
    absent: bool
    apart: bool | None


def _standing(
    planned_rows: Sequence[PupilStretch] | None,
    correction: StudentHoursCorrection | None,
) -> _Standing:
    planned: list[Span] | None = None

    if planned_rows:
        mode, planned = _planned_of(planned_rows)
    else:
        mode = correction.mode if correction is not None else PRESENCE

    if correction is not None and correction.absent:
        work: list[Span] = []
    elif correction is not None and correction.work is not None:
        work = _load(correction.work)
    else:
        work = planned or []

    return _Standing(
        mode=mode,
        planned=planned,
        work=work,
        absent=correction is not None and correction.absent,
        apart=correction.online_apart if correction is not None else None,
    )


def _row(
    tax_code: str,
    name: tuple[str, str],
    planned_rows: Sequence[PupilStretch] | None,
    correction: StudentHoursCorrection | None,
    account: PupilAccount,
    day: date,
    band: str,
    confirmed: ConfirmedWork | None = None,
) -> PupilRow:
    standing = _standing(planned_rows, correction)
    mode, work, apart = standing.mode, standing.work, standing.apart
    # Paid for and then out of the calendar: nothing was done.
    gone = not planned_rows and correction is None and confirmed is None

    # A confirmed band shows the hours it was confirmed with: payments read those.
    if confirmed is not None:
        work = confirmed[1]
        mode = confirmed[0] if work else mode
        apart = confirmed[2]

    apart = apart if mode == ONLINE else None
    in_tariff = mode != ONLINE or not (
        _apart_by_default(day) if apart is None else apart
    )

    return PupilRow(
        tax_code=tax_code,
        first_name=name[0],
        last_name=name[1],
        mode=mode,
        absent=standing.absent or gone,
        added=correction is not None and correction.added,
        planned=standing.planned,
        work=work,
        situation=band_situation(
            account,
            day,
            band,
            [(time_of(start), time_of(end)) for start, end in work],
            mode == ONLINE,
            apart=apart,
            # Confirmed, they are hours ahead already.
            left=(
                left_hours(account, day, band, span_minutes(work))
                if confirmed is None
                else None
            ),
        ),
        online_apart=apart,
        in_tariff=in_tariff,
    )


async def band_summary(
    db: AsyncSession,
    day: date,
    band: str,
    now: datetime,
) -> PupilBandSummary:
    calendar = await pupil_band_rows(db, day, band)
    corrections = await _corrections(db, day, band)

    # Nobody has hours on a day they were not enrolled.
    enrolled = await enrolled_on(db, [*calendar, *corrections], day)
    calendar = {key: rows for key, rows in calendar.items() if key in enrolled}
    corrections = {
        key: row for key, row in corrections.items() if key in enrolled
    }
    confirmation = await db.get(StudentConfirmedBand, (day, band))

    added = [
        tax_code
        for tax_code, correction in corrections.items()
        if correction.added and tax_code not in calendar
    ]

    is_confirmed = confirmation is not None and not confirmation.reopened
    stored = await _confirmed_spans(db, day, band) if is_confirmed else {}
    # Whoever was confirmed, or has paid for hours still to confirm, and no longer
    # shows from the calendar still counts.
    listed = stored if is_confirmed else await paid_for_band(db, day, band)
    kept = [tax_code for tax_code in listed if tax_code not in {*calendar, *added}]

    # Corrected and then out of the calendar: the correction no longer counts.
    if not is_confirmed:
        corrections = {
            key: row for key, row in corrections.items() if key not in kept
        }

    names = await _names(db, [*calendar, *added, *kept])

    rows = [
        _row(
            tax_code,
            names.get(tax_code, ("", "")),
            calendar.get(tax_code),
            corrections.get(tax_code),
            await pupil_account(db, tax_code, now),
            day,
            band,
            stored.get(tax_code, _NO_WORK) if is_confirmed else None,
        )
        for tax_code in [*calendar, *added, *kept]
    ]
    rows.sort(key=lambda row: (row.first_name.casefold(), row.last_name.casefold()))

    timing = band_timing(
        day,
        now,
        [
            *(
                (minutes_of(start), minutes_of(end))
                for stretches in calendar.values()
                for _, start, end in stretches
            ),
            *(span for row in rows for span in row.work),
        ],
        has_rows=bool(rows),
        reopened=None if confirmation is None else confirmation.reopened,
    )

    return PupilBandSummary(
        day=day,
        band=band,
        status=timing.status,
        rows=rows,
        last_end=timing.last_end,
        lessons_over=timing.lessons_over,
        next_change=timing.next_change,
        reopened=confirmation is not None and confirmation.reopened,
    )


# The hours a band was confirmed with, pupil by pupil, with their mode.
async def _confirmed_spans(
    db: AsyncSession,
    day: date,
    band: str,
) -> dict[str, ConfirmedWork]:
    rows = await db.execute(
        select(
            StudentConfirmedHours.student_tax_code,
            StudentConfirmedHours.mode,
            StudentConfirmedHours.start_time,
            StudentConfirmedHours.end_time,
            StudentConfirmedHours.online_apart,
        ).where(
            StudentConfirmedHours.date == day,
            StudentConfirmedHours.band == band,
        ),
    )
    spans: dict[str, ConfirmedWork] = {}

    for tax_code, mode, start, end, apart in rows.tuples():
        spans.setdefault(tax_code, (mode, [], apart))[1].append(
            (minutes_of(start), minutes_of(end)),
        )

    return {
        code: (mode, sorted(listed), apart)
        for code, (mode, listed, apart) in spans.items()
    }


# A band still to confirm: never confirmed, or opened again since.
def _unconfirmed(
    day: InstrumentedAttribute[date],
    band: InstrumentedAttribute[str],
) -> ColumnElement[bool]:
    return ~exists().where(
        StudentConfirmedBand.date == day,
        StudentConfirmedBand.band == band,
        StudentConfirmedBand.reopened.is_(False),
    )


async def hours_to_confirm(
    db: AsyncSession,
    tax_code: str,
    now: datetime,
) -> dict[int, PupilLesson | None]:
    """The pupil's bands up to today still to confirm, with the hours the summary
    shows; None for one opened again and left without."""
    until = now.date() + timedelta(days=1)
    planned: dict[tuple[date, str], dict[int, PupilStretch]] = defaultdict(dict)
    lessons = await db.execute(
        select(
            Lesson.date,
            Lesson.band,
            Lesson.id,
            Lesson.mode,
            Lesson.start_time,
            Lesson.end_time,
        )
        .join(LessonBooking, LessonBooking.lesson_id == Lesson.id)
        .join(Booking, Booking.id == LessonBooking.booking_id)
        .join(Presence, Presence.id == Booking.presence_id)
        .join(
            CalendarPublication,
            and_(
                CalendarPublication.date == Lesson.date,
                CalendarPublication.band == Lesson.band,
            ),
        )
        .where(
            Presence.student_tax_code == tax_code,
            Lesson.date < until,
            _unconfirmed(Lesson.date, Lesson.band),
        ),
    )

    # A lesson shared by two of the pupil's subjects counts once.
    for day, band, lesson_id, mode, start, end in lessons.tuples():
        planned[(day, band)][lesson_id] = (mode, start, end)

    corrections = {
        (row.date, row.band): row
        for row in await db.scalars(
            select(StudentHoursCorrection).where(
                StudentHoursCorrection.student_tax_code == tax_code,
                StudentHoursCorrection.date < until,
                _unconfirmed(StudentHoursCorrection.date, StudentHoursCorrection.band),
            ),
        )
    }
    reopened = await db.execute(
        select(StudentConfirmedHours.date, StudentConfirmedHours.band)
        .where(
            StudentConfirmedHours.student_tax_code == tax_code,
            StudentConfirmedHours.date < until,
            _unconfirmed(StudentConfirmedHours.date, StudentConfirmedHours.band),
        )
        .distinct(),
    )
    found: dict[int, PupilLesson | None] = {
        band_unit(day, band): None for day, band in reopened.tuples()
    }
    spans = (await hours_spans(db, [tax_code])).get(tax_code, [])

    for key in {*planned, *corrections}:
        day, band = key
        correction = corrections.get(key)

        # Corrected and then out of the calendar: no longer in the band.
        if key not in planned and (correction is None or not correction.added):
            continue

        standing = _standing(list(planned[key].values()), correction)

        if not standing.work or not is_enrolled_on(day, spans):
            continue

        found[band_unit(day, band)] = unit_lesson(
            day,
            band,
            [
                (time_of(start), time_of(end), standing.mode)
                for start, end in standing.work
            ],
            apart=standing.apart if standing.mode == ONLINE else None,
        )

    return found


async def _assert_editable(db: AsyncSession, day: date, band: str) -> None:
    confirmation = await db.get(StudentConfirmedBand, (day, band))

    if confirmation is not None and not confirmation.reopened:
        raise _conflict(_CONFIRMED_ERROR.for_request())


def _check_span(span: Span) -> None:
    low, high = SUMMARY_BOUNDS
    start, end = span

    if (
        start % STEP_MINUTES
        or end % STEP_MINUTES
        or end <= start
        or start < low
        or end > high
    ):
        raise _bad_request(_BAD_TIME_ERROR.for_request())


def _check_work(work: Sequence[Span]) -> list[Span]:
    if not work:
        raise _bad_request(_NO_HOURS_ERROR.for_request())

    for span in work:
        _check_span(span)

    ordered = sorted(work)

    for before, after in zip(ordered, ordered[1:], strict=False):
        if after[0] < before[1]:
            raise _bad_request(_OVERLAP_ERROR.for_request())

    return ordered


# What the summary holds of a pupil in a band: confirmed, by hand or planned.
async def _band_work(
    db: AsyncSession,
    day: date,
    band: str,
    tax_code: str,
) -> list[Span]:
    confirmation = await db.get(StudentConfirmedBand, (day, band))

    if confirmation is not None and not confirmation.reopened:
        return (await _confirmed_spans(db, day, band)).get(tax_code, _NO_WORK)[1]

    correction = await db.get(StudentHoursCorrection, (day, band, tax_code))
    planned_rows = (await pupil_band_rows(db, day, band)).get(tax_code)

    # Taken out of the calendar after being corrected: no longer in the band.
    if not planned_rows and (correction is None or not correction.added):
        return []

    if correction is not None and correction.absent:
        return []

    if correction is not None and correction.work is not None:
        return _load(correction.work)

    return _planned_of(planned_rows)[1] if planned_rows else []


async def _assert_apart_from_other_bands(
    db: AsyncSession,
    day: date,
    band: str,
    tax_code: str,
    work: Sequence[Span],
) -> None:
    others = [
        span
        for other in TimeBandEnum
        if other.value != band
        for span in await _band_work(db, day, other.value, tax_code)
    ]

    assert_apart(work, others)


async def update_row(
    db: AsyncSession,
    day: date,
    band: str,
    tax_code: str,
    *,
    work: Sequence[Span] | _Unset = UNSET,
    absent: bool | _Unset = UNSET,
    in_tariff: bool | _Unset = UNSET,
) -> None:
    await _assert_editable(db, day, band)

    planned_rows = (await pupil_band_rows(db, day, band)).get(tax_code)
    correction = await db.get(StudentHoursCorrection, (day, band, tax_code))
    planned: list[Span] = []

    if planned_rows is not None:
        mode, planned = _planned_of(planned_rows)

        if correction is None:
            correction = StudentHoursCorrection(
                date=day,
                band=band,
                student_tax_code=tax_code,
                mode=mode,
            )
            db.add(correction)

        correction.mode = mode

    if correction is None or (planned_rows is None and not correction.added):
        gender = await PersonRepository(db).gender(tax_code)

        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=_NOT_IN_BAND_ERRORS[gender].for_request(),
        )

    if not isinstance(in_tariff, _Unset) and correction.mode != ONLINE:
        raise _bad_request(_NOT_ONLINE_ERROR.for_request())

    ordered = None if isinstance(work, _Unset) else _check_work(work)
    away = correction.absent if isinstance(absent, _Unset) else absent

    # Checked before anything changes: a refusal leaves the row as it was.
    if (ordered is not None or not isinstance(absent, _Unset)) and not away:
        if ordered is not None:
            mine = ordered
        elif correction.work is not None:
            mine = _load(correction.work)
        else:
            mine = planned

        await _assert_apart_from_other_bands(db, day, band, tax_code, mine)

    if not isinstance(absent, _Unset):
        correction.absent = absent

    # The day's own way is kept as no choice at all.
    if not isinstance(in_tariff, _Unset):
        apart = not in_tariff
        correction.online_apart = None if apart == _apart_by_default(day) else apart

    if ordered is not None:
        correction.work = _dump(ordered)

    await db.flush()


async def add_row(
    db: AsyncSession,
    day: date,
    band: str,
    tax_code: str,
    mode: str,
    work: Sequence[Span],
) -> None:
    # Any band of any day, open or not, planned or not: somebody may come anyway.
    await _assert_editable(db, day, band)

    if await db.get(Student, tax_code) is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=_STUDENT_NOT_FOUND_ERROR.for_request(),
        )

    if tax_code not in await enrolled_on(db, [tax_code], day):
        gender = await PersonRepository(db).gender(tax_code)

        raise _conflict(_NOT_ENROLLED_ERRORS[gender].for_request())

    left = await db.get(StudentHoursCorrection, (day, band, tax_code))

    if tax_code in await pupil_band_rows(db, day, band) or (
        left is not None and left.added
    ):
        gender = await PersonRepository(db).gender(tax_code)

        raise _conflict(_ALREADY_IN_BAND_ERRORS[gender].for_request())

    ordered = _check_work(work)
    await _assert_apart_from_other_bands(db, day, band, tax_code, ordered)

    # Corrected ahead, then taken out of the calendar: nothing of it stays.
    if left is not None:
        await db.delete(left)
        await db.flush()

    db.add(
        StudentHoursCorrection(
            date=day,
            band=band,
            student_tax_code=tax_code,
            mode=mode,
            added=True,
            work=_dump(ordered),
        )
    )
    await db.flush()


# Back to the calendar, or out of the summary for a row added by hand.
async def drop_row(db: AsyncSession, day: date, band: str, tax_code: str) -> None:
    await _assert_editable(db, day, band)

    correction = await db.get(StudentHoursCorrection, (day, band, tax_code))

    if correction is not None:
        # Back to the calendar's hours: they too keep clear of the other bands.
        planned_rows = (await pupil_band_rows(db, day, band)).get(tax_code)

        if planned_rows:
            planned = _planned_of(planned_rows)[1]
            await _assert_apart_from_other_bands(db, day, band, tax_code, planned)

        # The hours only: online hours counted otherwise than the day says stay so.
        keep = correction.online_apart is not None and not correction.added

        if planned_rows and keep:
            correction.work = None
            correction.absent = False
        else:
            await db.delete(correction)

        await db.flush()


# Again on the same band, the new hours replace the old; a pupil left out has
# done nothing in it. What was settled of the band stays settled, up to its hours:
# those paid and not done become hours ahead.
async def confirm_pupils(
    db: AsyncSession,
    day: date,
    band: str,
    rows: Sequence[PupilRow],
    *,
    by: str | None = None,
    at: datetime | None = None,
) -> None:
    await db.execute(
        delete(StudentConfirmedBand).where(
            StudentConfirmedBand.date == day,
            StudentConfirmedBand.band == band,
        ),
    )

    confirmed = StudentConfirmedBand(date=day, band=band, confirmed_by_tax_code=by)

    if at is not None:
        confirmed.confirmed_at = at

    db.add(confirmed)
    await db.flush()

    db.add_all(
        StudentConfirmedHours(
            student_tax_code=row.tax_code,
            date=day,
            band=band,
            mode=row.mode,
            start_time=time_of(start),
            end_time=time_of(end),
            online_apart=row.online_apart,
        )
        for row in rows
        if not row.absent
        for start, end in merge(row.work)
    )
    await db.flush()
    await leave_ahead(
        db,
        day,
        band,
        {row.tax_code: span_minutes(merge(row.work)) for row in rows if not row.absent},
        at or now_in_rome(),
    )


async def confirm(
    db: AsyncSession,
    day: date,
    band: str,
    now: datetime,
    by: str | None,
) -> None:
    summary = await band_summary(db, day, band, now)

    if summary.status == BandStatus.CONFIRMED:
        raise _conflict(_ALREADY_CONFIRMED_ERROR.for_request())

    waiting = summary.status in (BandStatus.WAITING, BandStatus.LIVE)

    if waiting and summary.last_end is not None:
        raise _conflict(confirm_from_error(summary.last_end))

    if summary.status == BandStatus.EMPTY:
        raise _conflict(_NOTHING_TO_CONFIRM_ERROR.for_request())

    # Emptied after confirming: the old confirmation goes and its hours with it.
    if not summary.rows:
        await db.execute(
            delete(StudentConfirmedBand).where(
                StudentConfirmedBand.date == day,
                StudentConfirmedBand.band == band,
            ),
        )
        await db.flush()

        return

    await confirm_pupils(db, day, band, summary.rows, by=by, at=now)


async def reopen(db: AsyncSession, day: date, band: str) -> None:
    confirmation = await db.get(StudentConfirmedBand, (day, band))

    if confirmation is None or confirmation.reopened:
        raise _conflict(_NOT_CONFIRMED_ERROR.for_request())

    confirmation.reopened = True
    await db.flush()
