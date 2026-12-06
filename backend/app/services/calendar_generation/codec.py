from __future__ import annotations

from dataclasses import asdict
from typing import Any, Final

from app.services.calendar_generation.model import (
    Booking,
    Fixed,
    Instance,
    Leeway,
    Remedy,
    Student,
    Teacher,
)

# What the solver's process answers.
SOLVED: Final[str] = "solved"
IMPOSSIBLE: Final[str] = "impossible"
TIMED_OUT: Final[str] = "timed_out"
# Stopped before the levels that allow more, to ask whether to go on.
HALTED: Final[str] = "halted"

# A line on the process's stderr naming the step it has reached; the app says
# each in its own words.
STEP_MARK: Final[str] = "@step "
STEP_REMEDIES: Final[str] = "remedies"
STEP_WRITING: Final[str] = "writing"

# The steps of the passes, alike ones together.
PASS_STEPS: Final[dict[str, str]] = {
    "idle_new": "teachers",
    "under_floor": "teachers",
    "unwanted": "unwanted",
    "excess": "gaps",
    "split": "split",
    "overlaps": "together",
    "crowding": "together",
    "weighted": "matching",
    "paid_slots": "paid",
    "spread": "balance",
}


# The step of a pass; the ranked ones are lessons together too.
def pass_step(name: str) -> str:
    return PASS_STEPS.get(name, "together")


# An instance as plain JSON, for the solver's own process.
def encode(instance: Instance) -> dict[str, Any]:
    return {
        "slots": instance.slots,
        "teachers": [
            {
                **asdict(teacher),
                "activity_slots": sorted(teacher.activity_slots),
            }
            for teacher in instance.teachers.values()
        ],
        "students": [asdict(student) for student in instance.students.values()],
        "bookings": [
            {**asdict(booking), "preferred": sorted(booking.preferred)}
            for booking in instance.bookings.values()
        ],
        "competent": sorted(instance.competent),
        "unwanted": sorted(instance.unwanted),
        "continuity": [
            [teacher, booking, share]
            for (teacher, booking), share in sorted(instance.continuity.items())
        ],
        "fixed": [asdict(lesson) for lesson in instance.fixed],
    }


def encode_leeway(leeway: Leeway) -> dict[str, Any]:
    return {
        "bench": sorted(leeway.bench),
        "competent": sorted(leeway.competent),
        "taught": sorted(leeway.taught),
        "tied": sorted(leeway.tied),
        "tied_pupils": sorted(leeway.tied_pupils),
        "opening": leeway.opening,
    }


def decode_leeway(data: dict[str, Any]) -> Leeway:
    return Leeway(
        bench=set(data["bench"]),
        competent={(teacher, booking) for teacher, booking in data["competent"]},
        taught={(teacher, subject) for teacher, subject in data["taught"]},
        tied=set(data["tied"]),
        tied_pupils=set(data["tied_pupils"]),
        opening={
            mode: [(first, last) for first, last in spans]
            for mode, spans in data["opening"].items()
        },
    )


def encode_remedy(remedy: Remedy) -> dict[str, Any]:
    return asdict(remedy)


def decode_remedy(data: dict[str, Any]) -> Remedy:
    return Remedy(
        grants=[(teacher, subject) for teacher, subject in data["grants"]],
        hours=[
            (teacher, mode, first, last)
            for teacher, mode, first, last in data["hours"]
        ],
        calls=[
            (teacher, mode, first, last)
            for teacher, mode, first, last in data["calls"]
        ],
        windows=[(student, first, last) for student, first, last in data["windows"]],
    )


def decode(data: dict[str, Any]) -> Instance:
    teachers = [
        Teacher(
            **{
                **row,
                "stretches": [tuple(stretch) for stretch in row["stretches"]],
                "activity_slots": set(row["activity_slots"]),
            },
        )
        for row in data["teachers"]
    ]
    students = [
        Student(**{**row, "windows": [tuple(window) for window in row["windows"]]})
        for row in data["students"]
    ]
    bookings = [
        Booking(**{**row, "preferred": set(row["preferred"])})
        for row in data["bookings"]
    ]

    return Instance(
        slots=data["slots"],
        teachers={teacher.id: teacher for teacher in teachers},
        students={student.id: student for student in students},
        bookings={booking.id: booking for booking in bookings},
        competent={(teacher, booking) for teacher, booking in data["competent"]},
        unwanted={(teacher, student) for teacher, student in data["unwanted"]},
        continuity={
            (teacher, booking): share for teacher, booking, share in data["continuity"]
        },
        fixed=[Fixed(**row) for row in data["fixed"]],
    )
