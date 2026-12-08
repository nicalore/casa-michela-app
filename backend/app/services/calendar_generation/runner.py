from __future__ import annotations

import asyncio
import json
import logging
import sys
import time
from contextlib import suppress
from dataclasses import dataclass, field
from datetime import date
from enum import StrEnum
from pathlib import Path
from typing import Any, Final
from uuid import uuid4

from fastapi import HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.rbac import IdentityContext
from app.core.config import settings
from app.core.database import AsyncSessionLocal
from app.core.time_band import TimeBandEnum
from app.repositories.lesson_repository import LessonRepository
from app.schemas.lesson import LessonCreate
from app.services.bilingual import Bilingual
from app.services.calendar_freeze import has_begun
from app.services.calendar_generation.band_data import (
    BandData,
    first_start,
    read_band,
)
from app.services.calendar_generation.codec import (
    HALTED,
    IMPOSSIBLE,
    STEP_MARK,
    STEP_WRITING,
    TIMED_OUT,
    decode_remedy,
    encode,
    encode_leeway,
)
from app.services.calendar_generation.evaluation import Assignment, evaluate
from app.services.calendar_generation.model import (
    ONLINE,
    PRESENCE,
    STOP_LEVELS,
    Limits,
    Remedy,
    Weights,
    top_rank,
)
from app.services.lesson_guard import assert_band_claimed, assert_band_editable
from app.services.lesson_service import LessonService

_logger: Final[logging.Logger] = logging.getLogger(__name__)

_BACKEND_DIR: Final[Path] = Path(__file__).resolve().parents[3]
_WORKER_MODULE: Final[str] = "app.services.calendar_generation.worker"

_MODE_NAMES: Final[dict[str, str]] = {PRESENCE: "presence", ONLINE: "online"}

# Seconds to find what would make room for a calendar that cannot exist.
_DIAGNOSIS_SECONDS: Final[int] = 60
# Seconds the solver's process has on top of its own limits.
_GRACE_SECONDS: Final[int] = 15
# Seconds between two looks at a running solver.
_WATCH_SECONDS: Final[float] = 0.5
# The longest line read from the solver's stderr, a traceback's included.
_LINE_LIMIT: Final[int] = 1 << 20
_STEP_BYTES: Final[bytes] = STEP_MARK.encode()
# Seconds a finished generation is still answered for: a page left hidden asks
# when it is looked at again.
_KEPT_SECONDS: Final[int] = 3600

_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Generazione non trovata.",
    "Generation not found.",
)

_ALREADY_RUNNING_ERROR: Final[Bilingual] = Bilingual(
    "Qualcun altro sta generando il calendario in questo momento. Riprova fra poco.",
    "Someone else is generating the calendar right now. Try again shortly.",
)

_BUSY_ERROR: Final[Bilingual] = Bilingual(
    "Qualcun altro sta generando un calendario in questo momento. Riprova fra poco.",
    "Someone else is generating a calendar right now. Try again shortly.",
)

_BEGUN_ERROR: Final[Bilingual] = Bilingual(
    "A lezioni iniziate non è possibile generare automaticamente il calendario.",
    "Once lessons have started the calendar cannot be generated automatically.",
)

_IMPOSSIBLE_ERROR: Final[Bilingual] = Bilingual(
    "Non è stato possibile generare il calendario.",
    "The calendar could not be generated.",
)

# Why a generation stops to ask whether to go on.
_NO_CALENDAR_SO_FAR: Final[Bilingual] = Bilingual(
    "Con le regole seguite finora non esiste un calendario che svolga tutte le "
    "lezioni.",
    "With the rules followed so far, no calendar holds every booking.",
)

# What going on allows, by the stop.
_PROSPECTS: Final[tuple[Bilingual, ...]] = (
    Bilingual(
        "Proseguendo, un docente potrà seguire insieme due studenti anche in "
        "lezioni che non sono compiti e in lezioni di studenti delle superiori, "
        "cominciando dagli studenti più simili tra loro.",
        "If you continue, a teacher may take two students together also in "
        "lessons that are not homework and in lessons of upper secondary "
        "students, starting from the students most alike.",
    ),
    Bilingual(
        "Proseguendo, un docente potrà seguire insieme due studenti anche "
        "quando uno dei due ha una certificazione.",
        "If you continue, a teacher may take two students together also when "
        "one of them has a certification.",
    ),
)

_TIMED_OUT_ERROR: Final[Bilingual] = Bilingual(
    "Nessun calendario trovato nel tempo massimo.",
    "No calendar was found within the time limit.",
)

_CHANGED_ERROR: Final[Bilingual] = Bilingual(
    "Prenotazioni, disponibilità o lezioni sono cambiate durante la generazione. "
    "Riprova.",
    "Bookings, availability or lessons changed during generation. Try again.",
)

_UNEXPECTED_ERROR: Final[Bilingual] = Bilingual(
    "La generazione si è interrotta per un errore imprevisto.",
    "The generation stopped because of an unexpected error.",
)


class GenerationState(StrEnum):
    RUNNING = "running"
    # Stopped to ask whether to go on with rules that allow more.
    PAUSED = "paused"
    DONE = "done"
    FAILED = "failed"
    CANCELLED = "cancelled"


# One thing to do for a calendar to exist: let a teacher take a discipline
# ("grant"), give more hours ("hours"), call one in ("call"), or have a pupil come
# at other times ("window"). [mode] where it must be said.
@dataclass(frozen=True)
class RemedyStep:
    kind: str
    person: str
    subject: str | None = None
    hours: tuple[str, ...] = ()
    before: tuple[str, ...] = ()
    mode: str | None = None


@dataclass
class Generation:
    id: str
    day: date
    band: TimeBandEnum
    state: GenerationState = GenerationState.RUNNING
    reason: str | None = None
    # Ways to a calendar where none exists, each a few steps.
    remedies: list[list[RemedyStep]] = field(default_factory=list)
    # While running: what the solver is at, as the worker names it.
    step: str | None = None
    # While paused: what going on allows, and the level it would go on from.
    prospect: str | None = None
    resume: int = 0
    # The band as it was read: what a generation gone on with solves again.
    data: BandData | None = None
    finished: float | None = None
    # Its lessons are being committed: too late to cancel.
    sealed: bool = False
    process: asyncio.subprocess.Process | None = None
    task: asyncio.Task[None] | None = None


# One server process serves the app, so its memory is the registry.
_generations: dict[str, Generation] = {}


def _forget_old() -> None:
    now = time.monotonic()

    for generation in list(_generations.values()):
        if generation.finished is not None and (
            now - generation.finished > _KEPT_SECONDS
        ):
            del _generations[generation.id]


def _fail(
    generation: Generation,
    reason: str,
    remedies: list[list[RemedyStep]] | None = None,
) -> None:
    if generation.state is GenerationState.RUNNING:
        generation.state = GenerationState.FAILED
        generation.reason = reason
        generation.remedies = remedies or []


def _kill(generation: Generation) -> None:
    process = generation.process

    if process is not None and process.returncode is None:
        with suppress(ProcessLookupError):
            process.kill()


def _refuse(error: Bilingual) -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_409_CONFLICT,
        detail=error.for_request(),
    )


# Refuses at once, saying why, a band that cannot be generated; the solver then
# runs behind the answer.
async def start(
    session: AsyncSession,
    identity: IdentityContext,
    day: date,
    band: TimeBandEnum,
) -> Generation:
    _forget_old()

    running = next(
        (
            generation
            for generation in _generations.values()
            if generation.state is GenerationState.RUNNING
        ),
        None,
    )

    # One solver at a time: it takes every core it is given.
    if running is not None:
        same = (running.day, running.band) == (day, band)

        raise _refuse(_ALREADY_RUNNING_ERROR if same else _BUSY_ERROR)

    generation = Generation(id=uuid4().hex, day=day, band=band)
    _generations[generation.id] = generation

    try:
        await assert_band_editable(session, day, band)

        begins = await first_start(session, day, band)

        if begins is not None and has_begun(day, begins):
            raise _refuse(_BEGUN_ERROR)

        await assert_band_claimed(session, identity, day, band)
        data = await read_band(session, day, band)
        await session.commit()

    except BaseException:
        del _generations[generation.id]

        raise

    generation.data = data
    generation.task = asyncio.create_task(_run(generation, identity, data))

    return generation


# A paused generation goes on from the level it stopped before, on the band as
# it was read: what changed meanwhile is caught before its lessons go in.
async def proceed(
    session: AsyncSession,
    identity: IdentityContext,
    generation_id: str,
) -> Generation:
    generation = find(generation_id)
    data = generation.data

    if generation.state is not GenerationState.PAUSED or data is None:
        return generation

    if any(
        other.state is GenerationState.RUNNING for other in _generations.values()
    ):
        raise _refuse(_BUSY_ERROR)

    generation.state = GenerationState.RUNNING

    try:
        await assert_band_editable(session, data.day, data.band)

        begins = await first_start(session, data.day, data.band)

        if begins is not None and has_begun(data.day, begins):
            raise _refuse(_BEGUN_ERROR)

        await assert_band_claimed(session, identity, data.day, data.band)
        await session.commit()

    except BaseException:
        generation.state = GenerationState.PAUSED

        raise

    generation.reason = None
    generation.remedies = []
    generation.prospect = None
    generation.step = None
    generation.finished = None
    generation.task = asyncio.create_task(
        _run(generation, identity, data, start=generation.resume),
    )

    return generation


def find(generation_id: str) -> Generation:
    generation = _generations.get(generation_id)

    if generation is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=_NOT_FOUND_ERROR.for_request(),
        )

    return generation


# Nothing of a cancelled generation reaches the calendar. One already committing
# is past that: it answers as it ends.
async def cancel(generation_id: str) -> Generation:
    generation = find(generation_id)

    if generation.state is GenerationState.PAUSED or (
        generation.state is GenerationState.RUNNING and not generation.sealed
    ):
        generation.state = GenerationState.CANCELLED
        _kill(generation)

    if generation.task is not None:
        await asyncio.wait({generation.task})

    return generation


async def stop_all() -> None:
    tasks = []

    for generation in _generations.values():
        if generation.state is GenerationState.RUNNING and not generation.sealed:
            generation.state = GenerationState.CANCELLED
            _kill(generation)

        if generation.task is not None:
            tasks.append(generation.task)

    if tasks:
        await asyncio.wait(tasks)


async def _run(
    generation: Generation,
    identity: IdentityContext,
    data: BandData,
    *,
    start: int = 0,
) -> None:
    try:
        answer = await _solve(generation, data, start)

        if answer is not None and generation.state is GenerationState.RUNNING:
            await _conclude(generation, identity, data, answer)

    except HTTPException as refusal:
        _fail(generation, str(refusal.detail))

    except Exception:
        _logger.exception("Calendar generation %s failed", generation.id)
        _fail(generation, _UNEXPECTED_ERROR.for_request())

    finally:
        generation.process = None
        generation.finished = time.monotonic()


# The order in, the answer out; on stderr, as they come, the steps it reaches
# among whatever else it says.
async def _talk(
    generation: Generation,
    process: asyncio.subprocess.Process,
    order: bytes,
) -> tuple[bytes, bytes]:
    assert process.stdin is not None
    assert process.stdout is not None
    assert process.stderr is not None

    errors = process.stderr
    said: list[bytes] = []

    async def listen() -> None:
        async for line in errors:
            if line.startswith(_STEP_BYTES):
                generation.step = line[len(_STEP_BYTES) :].strip().decode()
            else:
                said.append(line)

    # Gone already, it answers through its exit code.
    with suppress(BrokenPipeError, ConnectionResetError):
        process.stdin.write(order)
        await process.stdin.drain()
        process.stdin.close()

    output, _ = await asyncio.gather(process.stdout.read(), listen())
    await process.wait()

    return output, b"".join(said)


# The solver in its own process, so that killing it cancels it. None when the
# generation was cancelled meanwhile.
async def _solve(
    generation: Generation,
    data: BandData,
    start: int,
) -> dict[str, Any] | None:
    limit = settings.calendar_generation_seconds
    order = {
        "start": start,
        "instance": encode(data.instance),
        "leeway": encode_leeway(data.leeway),
        "weights": settings.calendar_generation_weights,
        "limits": settings.calendar_generation_limits,
        "time_limit": limit,
        "diagnosis_time_limit": _DIAGNOSIS_SECONDS,
        "workers": settings.calendar_generation_workers,
    }
    process = await asyncio.create_subprocess_exec(
        sys.executable,
        "-m",
        _WORKER_MODULE,
        stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
        cwd=_BACKEND_DIR,
        limit=_LINE_LIMIT,
    )
    generation.process = process
    talk = asyncio.ensure_future(
        _talk(generation, process, json.dumps(order).encode()),
    )
    deadline = time.monotonic() + limit + _DIAGNOSIS_SECONDS + _GRACE_SECONDS
    overdue = False

    try:
        while not talk.done():
            await asyncio.wait({talk}, timeout=_WATCH_SECONDS)
            overdue = time.monotonic() > deadline

            if generation.state is not GenerationState.RUNNING or overdue:
                _kill(generation)

                break

        output, errors = await talk

    finally:
        _kill(generation)

    if generation.state is not GenerationState.RUNNING:
        return None

    if overdue:
        return {"outcome": TIMED_OUT}

    if process.returncode != 0:
        raise RuntimeError(errors.decode(errors="replace")[-2000:])

    return json.loads(output)


def _spans(data: BandData, ranges: list[tuple[int, int]]) -> tuple[str, ...]:
    return tuple(
        f"{data.time_of(first):%H:%M}–{data.time_of(last + 1):%H:%M}"
        for first, last in ranges
    )


# The hours a teacher would have given with those added, whole.
def _extended(
    data: BandData,
    teacher: str,
    mode: str,
    added: list[tuple[int, int]],
) -> tuple[str, ...]:
    return tuple(
        f"{start:%H:%M}–{end:%H:%M}"
        for start, end in data.extended(teacher, mode, added)
    )


# One step per teacher or pupil: disciplines, hours, calls, then pupils' times.
def _remedy_steps(data: BandData, remedy: Remedy) -> list[RemedyStep]:
    def name(person: str) -> str:
        return data.people.get(person, "")

    added: dict[tuple[str, str], list[tuple[int, int]]] = {}

    for teacher, mode, first, last in remedy.hours:
        added.setdefault((teacher, mode), []).append((first, last))

    # Who each pupil with something to place is.
    pupils = {
        data.instance.bookings[key].student: wanted.student_tax_code
        for key, wanted in data.wanted.items()
    }
    moved: dict[str, list[tuple[int, int]]] = {}

    for student, first, last in remedy.windows:
        moved.setdefault(student, []).append((first, last))

    def both_ways(student: str) -> bool:
        return list(pupils.values()).count(pupils.get(student)) > 1

    return [
        *(
            RemedyStep(
                kind="grant",
                person=name(teacher),
                subject=data.subjects.get(subject, ""),
            )
            for teacher, subject in remedy.grants
        ),
        *(
            RemedyStep(
                kind="hours",
                person=name(teacher),
                hours=_extended(data, teacher, mode, ranges),
                mode=_MODE_NAMES[mode] if _gave_both_ways(data, teacher) else None,
            )
            for (teacher, mode), ranges in added.items()
        ),
        *(
            RemedyStep(
                kind="call",
                person=name(teacher),
                hours=_spans(data, [(first, last)]),
                mode=_MODE_NAMES[mode],
            )
            for teacher, mode, first, last in remedy.calls
        ),
        *(
            RemedyStep(
                kind="window",
                person=name(pupils.get(student, "")),
                hours=_spans(data, ranges),
                before=_spans(data, sorted(data.instance.students[student].windows)),
                mode=(
                    _MODE_NAMES[data.instance.students[student].mode]
                    if both_ways(student)
                    else None
                ),
            )
            for student, ranges in moved.items()
        ),
    ]


def _gave_both_ways(data: BandData, teacher: str) -> bool:
    return len({mode for mode, _, _ in data.instance.teachers[teacher].stretches}) > 1


async def _conclude(
    generation: Generation,
    identity: IdentityContext,
    data: BandData,
    answer: dict[str, Any],
) -> None:
    outcome = answer["outcome"]

    if outcome == TIMED_OUT:
        _fail(generation, _TIMED_OUT_ERROR.for_request())

        return

    remedies = [
        _remedy_steps(data, decode_remedy(remedy))
        for remedy in answer.get("remedies", [])
    ]

    if outcome == IMPOSSIBLE:
        _fail(generation, _IMPOSSIBLE_ERROR.for_request(), remedies)

        return

    if outcome == HALTED:
        stop = sum(answer["resume"] >= level for level in STOP_LEVELS) - 1
        generation.reason = _NO_CALENDAR_SO_FAR.for_request()
        generation.remedies = remedies
        generation.prospect = _PROSPECTS[stop].for_request()
        generation.resume = answer["resume"]
        generation.state = GenerationState.PAUSED

        return

    assignment: Assignment = {
        booking: [(teacher, slot, slots) for teacher, slot, slots in lessons]
        for booking, lessons in answer["assignment"].items()
    }
    judged, refusal = evaluate(
        data.instance,
        assignment,
        Weights(**settings.calendar_generation_weights),
        limits=Limits(**settings.calendar_generation_limits),
        rank_limit=top_rank(answer["level"]),
    )

    if judged is None:
        raise RuntimeError(f"calendar generation: {refusal}")

    generation.step = STEP_WRITING

    async with AsyncSessionLocal() as session:
        await _write(
            session,
            generation,
            identity,
            data,
            assignment,
            answer["modes"],
        )


def _payloads(
    data: BandData,
    assignment: Assignment,
    modes: dict[str, str],
) -> list[LessonCreate]:
    ordered = []
    held = (
        (booking_id, *lesson)
        for booking_id, lessons in assignment.items()
        for lesson in lessons
    )

    # A booking split in two gives two lessons, each on its teacher's hours.
    for booking_id, teacher, slot, slots in held:
        request = data.instance.bookings[booking_id]
        wanted = data.wanted[booking_id]
        start_time = data.time_of(slot)
        end_time = data.time_of(slot + slots)
        mode = _MODE_NAMES[modes[teacher]]
        stretch = next(
            (
                stretch
                for stretch in data.stretches[teacher]
                if stretch.mode == mode and stretch.covers(start_time, end_time)
            ),
            None,
        )

        if stretch is None:
            raise RuntimeError(f"calendar generation: no hours for {booking_id}")

        subject = wanted.association_subject_id
        from_home = data.instance.students[request.student].mode != PRESENCE
        ordered.append(
            (
                (from_home, teacher, slot),
                LessonCreate(
                    availability_id=stretch.id,
                    booking_ids=[wanted.booking_id],
                    association_subject_ids=[] if subject is None else [subject],
                    start_time=start_time,
                    end_time=end_time,
                    # Taught already and not on record: as an admin's exception.
                    waive_competence=(teacher, booking_id) in data.unrecorded,
                ),
            ),
        )

    # Pupils in the building first: they settle each teacher's mode at once.
    return [payload for _, payload in sorted(ordered, key=lambda pair: pair[0])]


# Every lesson through the checks of a lesson made by hand, in one transaction:
# all of them or none.
async def _write(
    session: AsyncSession,
    generation: Generation,
    identity: IdentityContext,
    data: BandData,
    assignment: Assignment,
    modes: dict[str, str],
) -> None:
    current = await read_band(session, data.day, data.band, checked=False)

    if current.fingerprint != data.fingerprint:
        _fail(generation, _CHANGED_ERROR.for_request())

        return

    lessons = LessonService(LessonRepository(session))
    committed = False

    try:
        for payload in _payloads(data, assignment, modes):
            if generation.state is not GenerationState.RUNNING:
                return

            await lessons.stage(identity, payload)

        generation.sealed = True
        await session.commit()
        committed = True

    # The models' own checks speak through ValueError.
    except ValueError as refusal:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=str(refusal),
        ) from refusal

    finally:
        if not committed:
            await session.rollback()

    generation.state = GenerationState.DONE
