from __future__ import annotations

from collections.abc import Iterable, Iterator
from dataclasses import dataclass, field
from itertools import combinations
from math import lcm
from typing import Final

PRESENCE: Final[str] = "P"
ONLINE: Final[str] = "O"

PRIMARY: Final[str] = "primary"
MIDDLE: Final[str] = "middle"
HIGH: Final[str] = "high"

# The younger pupils: their lessons are the first a teacher may hold two at a time.
_YOUNGER_LEVELS: Final[frozenset[str]] = frozenset({PRIMARY, MIDDLE})

# How alike two pupils are, from the same year, course, school and subject (1)
# to nothing in common (5): a condition less at each step.
_STEPS: Final[int] = 5

# Two lessons at once have a rank, lowest first tried: homework of the younger
# pupils by step (1 to 5), their other lessons (6 to 10), the older pupils (11
# to 15), then the certified, younger (16) and older (17).
_YOUNGER_CERTIFIED_RANK: Final[int] = 3 * _STEPS + 1
TOP_RANK: Final[int] = _YOUNGER_CERTIFIED_RANK + 1

# The lowest rank a booking is split to spare: below it, the younger pupils'
# homework goes together before a booking is split.
SPLIT_RANK: Final[int] = _STEPS + 1

# Tried in turn until one stays inside the gap limits, each allowing more than
# the one before: 0 holds every lesson whole and shares homework only, 1 may
# split a booking in two, from 2 a teacher the pupil would rather avoid comes
# before a gap past the limits, and from 3 a rank of sharing more at each one.
_SPLIT_LEVEL: Final[int] = 1
_LIMITS_FIRST_LEVEL: Final[int] = 2
TOP_LEVEL: Final[int] = TOP_RANK - _STEPS + _LIMITS_FIRST_LEVEL

# The levels the generation stops before, to ask whether to go on: the ones
# that first share other lessons than homework, and the certified pupils'.
STOP_LEVELS: Final[tuple[int, ...]] = (
    _LIMITS_FIRST_LEVEL + 1,
    _YOUNGER_CERTIFIED_RANK - _STEPS + _LIMITS_FIRST_LEVEL,
)

# Two hours, one hour: what a called-in teacher should be given, in slots, by
# the hours they gave.
_FULL_LOAD: Final[int] = 8
_HALF_LOAD: Final[int] = 4

# One hour: nobody is called in for less, whatever they gave.
FLOOR_LOAD: Final[int] = 4

_STARS: Final[int] = 5
_SLOTS_PER_HOUR: Final[int] = 4

# Half an hour: the least a lesson lasts, so each of the two parts of a booking.
PART_SLOTS: Final[int] = 2

# What the id of a lesson in place starts with, where it is ranked as a booking.
_SEAT: Final[str] = "fixed:"


# Exchange rates against one more teacher called in, heaviest first: an hour
# with the pupil's usual teacher is worth calling that teacher in for it alone.
@dataclass(frozen=True)
class Weights:
    continuity: float = 2.0
    # An hour a teacher called in stays short of their least load.
    shortfall: float = 1.25
    teacher: float = 1.0
    gap: float = 0.85
    paid_gap: float = 0.10
    preferred: float = 0.28
    match: float = 0.25
    stars: float = 0.02
    frequency: float = 0.02
    student_gap: float = 0.01


# The most a teacher in the building waits between lessons, alone and all of
# them together, in slots: a calendar goes past either only when none stays in.
@dataclass(frozen=True)
class Limits:
    gap: int = 3
    gaps: int = 4


# Slots are numbered from 1 and every range is closed on both ends.
@dataclass
class Teacher:
    id: str
    # (mode, first slot, last slot) of each availability inside the band.
    stretches: list[tuple[str, int, int]]
    paid: bool = False
    university: bool = True
    stars: float = 0.0
    frequency: float = 0.0
    new: bool = False
    activity_slots: set[int] = field(default_factory=set)


@dataclass
class Student:
    id: str
    level: str
    certified: bool
    mode: str
    windows: list[tuple[int, int]]
    # School year, course of study and school: one not known is never the same
    # as another pupil's.
    grade: int | None = None
    course: str | None = None
    school: str | None = None


@dataclass
class Booking:
    id: str
    student: str
    # None for a service.
    subject: str | None
    slots: int
    preferred: set[str] = field(default_factory=set)
    # Tagged as homework and nothing else.
    homework: bool = False
    # A lesson in place holds a part of it: what is left stays in one piece.
    begun: bool = False


# A lesson already in the calendar: it stays where it is, and a second pupil
# may sit beside it as beside any other lesson.
@dataclass
class Fixed:
    teacher: str
    student: str
    start: int
    slots: int
    # Teacher modes that can hold it: "P", "O" or "PO".
    modes: str = PRESENCE
    # None for a service.
    subject: str | None = None
    # Tagged as homework and nothing else.
    homework: bool = False


@dataclass
class Instance:
    slots: int
    teachers: dict[str, Teacher]
    students: dict[str, Student]
    bookings: dict[str, Booking]
    # (teacher, booking) pairs the teacher is qualified for.
    competent: set[tuple[str, str]]
    # (teacher, student) pairs the student would rather avoid.
    unwanted: set[tuple[str, str]] = field(default_factory=set)
    # (teacher, booking) -> share of the pupil's past hours on the subject.
    continuity: dict[tuple[str, str], float] = field(default_factory=dict)
    fixed: list[Fixed] = field(default_factory=list)


# What could give for a calendar to exist where none does.
@dataclass
class Leeway:
    # Teachers with no hours in the band who could be called in.
    bench: set[str] = field(default_factory=set)
    # (teacher, booking) pairs the bench is qualified for.
    competent: set[tuple[str, str]] = field(default_factory=set)
    # (teacher, subject) pairs already taught: the first to think of.
    taught: set[tuple[str, str]] = field(default_factory=set)
    # Teachers whose hours stay as given: pupils themselves in the band.
    tied: set[str] = field(default_factory=set)
    # The same people as pupils: the time they are there stays as given.
    tied_pupils: set[str] = field(default_factory=set)
    # mode -> (first slot, last slot) the association is open: hours and times
    # there fall inside. A mode not named is open all through.
    opening: dict[str, list[tuple[int, int]]] = field(default_factory=dict)


# One way to make room for a calendar; it takes every step of it.
@dataclass
class Remedy:
    # (teacher, subject) pairs to qualify.
    grants: list[tuple[str, str]] = field(default_factory=list)
    # (teacher, mode, first slot, last slot) to add to the hours given.
    hours: list[tuple[str, str, int, int]] = field(default_factory=list)
    # (teacher, mode, first slot, last slot) of teachers to call in.
    calls: list[tuple[str, str, int, int]] = field(default_factory=list)
    # (student, first slot, last slot) a pupil would be there instead.
    windows: list[tuple[str, int, int]] = field(default_factory=list)


# One place a teacher can hold a booking, and in which of their modes.
@dataclass(frozen=True)
class Start:
    slot: int
    in_presence: bool
    online: bool


type Starts = dict[tuple[str, str], list[Start]]

# (teacher, booking) -> slots of a part -> where the part could go.
type Pieces = dict[tuple[str, str], dict[int, list[Start]]]


# The two parts of a booking split in two, the second right after the first:
# where each teacher could hold either.
@dataclass
class Parts:
    first: Pieces = field(default_factory=dict)
    second: Pieces = field(default_factory=dict)


def block(start: int, slots: int) -> range:
    return range(start, start + slots)


def inside(start: int, slots: int, first: int, last: int) -> bool:
    return first <= start and start + slots - 1 <= last


def fixed_teacher_slots(instance: Instance, teacher: str) -> set[int]:
    return {
        slot
        for lesson in instance.fixed
        if lesson.teacher == teacher
        for slot in block(lesson.start, lesson.slots)
    }


def fixed_student_slots(instance: Instance, student: str) -> set[int]:
    return {
        slot
        for lesson in instance.fixed
        if lesson.student == student
        for slot in block(lesson.start, lesson.slots)
    }


# Time the teacher is taken for whatever the calendar becomes.
def held_slots(instance: Instance, teacher: str) -> set[int]:
    return instance.teachers[teacher].activity_slots | fixed_teacher_slots(
        instance,
        teacher,
    )


# Modes still open to the teacher: activities and lessons in place narrow them.
def allowed_modes(instance: Instance, teacher: str) -> frozenset[str]:
    allowed = {PRESENCE, ONLINE}

    if instance.teachers[teacher].activity_slots:
        allowed &= {PRESENCE}

    for lesson in instance.fixed:
        if lesson.teacher == teacher:
            allowed &= set(lesson.modes)

    return frozenset(allowed)


# Whether something already in the calendar brings the teacher into the building.
def brought_in(instance: Instance, teacher: str) -> bool:
    return bool(instance.teachers[teacher].activity_slots) or any(
        lesson.teacher == teacher and lesson.modes == PRESENCE
        for lesson in instance.fixed
    )


def given_slots(teacher: Teacher, mode: str) -> set[int]:
    return {
        slot
        for given, first, last in teacher.stretches
        if given == mode
        for slot in range(first, last + 1)
    }


def presence_slots(teacher: Teacher) -> set[int]:
    return given_slots(teacher, PRESENCE)


def window_slots(student: Student) -> set[int]:
    return {
        slot for first, last in student.windows for slot in range(first, last + 1)
    }


def covered_by(teacher: Teacher, mode: str, start: int, slots: int) -> bool:
    return any(
        stretch_mode == mode and inside(start, slots, first, last)
        for stretch_mode, first, last in teacher.stretches
    )


# Where the teacher could hold [slots] in a row of the booking: whole inside
# one availability of a fitting mode and one window of the pupil, clear of the
# teacher's activities and of the lessons already in place, but for those the
# two could ever be held beside.
def _fitting(
    instance: Instance,
    teacher: Teacher,
    booking: Booking,
    slots: int,
) -> list[Start]:
    allowed = allowed_modes(instance, teacher.id)
    student = instance.students[booking.student]
    beside = seats(instance, teacher.id)
    taken = fixed_student_slots(instance, student.id) | {
        slot
        for slot in held_slots(instance, teacher.id)
        if slot not in beside or share_rank(instance, booking, beside[slot]) is None
    }
    found = []

    for slot in range(1, instance.slots - slots + 2):
        if not taken.isdisjoint(block(slot, slots)):
            continue

        if not any(inside(slot, slots, first, last) for first, last in student.windows):
            continue

        in_presence = PRESENCE in allowed and covered_by(
            teacher,
            PRESENCE,
            slot,
            slots,
        )
        online = (
            ONLINE in allowed
            and student.mode == ONLINE
            and covered_by(teacher, ONLINE, slot, slots)
        )

        if in_presence or online:
            found.append(Start(slot, in_presence, online))

    return found


def _qualified(instance: Instance) -> Iterator[tuple[Teacher, Booking]]:
    for teacher in instance.teachers.values():
        for booking in instance.bookings.values():
            if (teacher.id, booking.id) in instance.competent:
                yield teacher, booking


# Where each teacher could hold each booking whole.
def candidate_starts(instance: Instance) -> Starts:
    starts: Starts = {}

    for teacher, booking in _qualified(instance):
        found = _fitting(instance, teacher, booking, booking.slots)

        if found:
            starts[(teacher.id, booking.id)] = found

    return starts


# In two from an hour up, never online, and only while no lesson holds a
# part of it.
def is_divisible(instance: Instance, booking: Booking) -> bool:
    return (
        booking.slots >= 2 * PART_SLOTS
        and not booking.begun
        and instance.students[booking.student].mode == PRESENCE
    )


# Where each teacher could hold the first part of a booking and where the
# second, by the part's length: only where some teacher could hold the other
# one right after or right before, to make up the booking. The two parts need
# not share an availability or a window.
def part_starts(instance: Instance) -> Parts:
    fitting: Pieces = {}
    # booking -> (first slot, slots) of the parts somebody could hold.
    open_to: dict[str, set[tuple[int, int]]] = {}

    for teacher, booking in _qualified(instance):
        if not is_divisible(instance, booking):
            continue

        for slots in range(PART_SLOTS, booking.slots - PART_SLOTS + 1):
            found = _fitting(instance, teacher, booking, slots)

            if found:
                fitting.setdefault((teacher.id, booking.id), {})[slots] = found
                open_to.setdefault(booking.id, set()).update(
                    (start.slot, slots) for start in found
                )

    parts = Parts()

    for (teacher_id, booking_id), by_length in fitting.items():
        held = open_to[booking_id]

        for slots, found in by_length.items():
            rest = instance.bookings[booking_id].slots - slots
            first = [start for start in found if (start.slot + slots, rest) in held]
            second = [start for start in found if (start.slot - rest, rest) in held]

            if first:
                parts.first.setdefault((teacher_id, booking_id), {})[slots] = first

            if second:
                parts.second.setdefault((teacher_id, booking_id), {})[slots] = second

    return parts


# Bookings the teacher could hold for pupils who do not avoid them.
def wanted_bookings(instance: Instance, starts: Starts, teacher: str) -> list[str]:
    return [
        booking.id
        for booking in instance.bookings.values()
        if (teacher, booking.id) in starts
        and (teacher, booking.student) not in instance.unwanted
    ]


def _minimum_load(given: int) -> int:
    if given >= _FULL_LOAD:
        return _FULL_LOAD

    return _HALF_LOAD if given >= _HALF_LOAD else 0


# The least load of a teacher called in that mode, stepped on the hours they
# gave in it: what they are qualified for and the day's bookings do not move it.
def minimum_load(teacher: Teacher, mode: str) -> int:
    return _minimum_load(len(given_slots(teacher, mode)))


def splits(level: int) -> bool:
    return level >= _SPLIT_LEVEL


# Whether the gap limits come before a teacher the pupil would rather avoid.
def limits_first(level: int) -> bool:
    return level >= _LIMITS_FIRST_LEVEL


# The highest rank of two lessons at once the level allows.
def top_rank(level: int) -> int:
    return _STEPS + max(0, level - _LIMITS_FIRST_LEVEL)


# 0 homework of the younger pupils, 1 their other lessons, 2 the older pupils,
# 3 and 4 the certified, younger and older; None for a lesson never shared, a
# service or a pupil at home.
def _share_group(instance: Instance, booking: Booking) -> int | None:
    student = instance.students.get(booking.student)

    if student is None or student.mode != PRESENCE or booking.subject is None:
        return None

    younger = student.level in _YOUNGER_LEVELS

    if student.certified:
        return 3 if younger else 4

    if not younger:
        return 2

    return 0 if booking.homework else 1


def _share_step(instance: Instance, one: Booking, other: Booking) -> int:
    first = instance.students[one.student]
    second = instance.students[other.student]

    def same(left: object, right: object) -> bool:
        return left is not None and left == right

    if not same(one.subject, other.subject):
        return 5

    if not same(first.course, second.course):
        return 4

    if not same(first.grade, second.grade):
        return 3

    return 1 if same(first.school, second.school) else 2


# The rank of the two held at once by one teacher, by the less shareable of
# them: None when they never are.
def share_rank(instance: Instance, one: Booking, other: Booking) -> int | None:
    if one.student == other.student:
        return None

    groups = (_share_group(instance, one), _share_group(instance, other))

    if groups[0] is None or groups[1] is None:
        return None

    group = max(groups)

    if group > 2:
        return _YOUNGER_CERTIFIED_RANK + group - 3

    return _STEPS * group + _share_step(instance, one, other)


# The lessons in place of the teacher a second pupil may sit beside, by slot:
# the only thing the teacher has then, held in the building for a subject. Each
# as the booking it holds, to rank it beside another.
def seats(instance: Instance, teacher: str) -> dict[int, Booking]:
    busy = instance.teachers[teacher].activity_slots
    held: dict[int, list[Booking]] = {}

    for index, lesson in enumerate(instance.fixed):
        if lesson.teacher != teacher:
            continue

        seat = Booking(
            id=f"{_SEAT}{index}",
            student=lesson.student,
            subject=lesson.subject,
            slots=lesson.slots,
            homework=lesson.homework,
        )

        for slot in block(lesson.start, lesson.slots):
            held.setdefault(slot, []).append(seat)

    return {
        slot: together[0]
        for slot, together in held.items()
        if len(together) == 1
        and slot not in busy
        and _share_group(instance, together[0]) is not None
    }


# Whether the time the lesson is held beside another pupil is weighed, to keep
# it from piling on one lesson: all that may be shared but the younger pupils'
# homework.
def is_weighed(instance: Instance, lesson: Booking) -> bool:
    return bool(_share_group(instance, lesson))


# What a lesson shared all through weighs for each slot it lasts: with it the
# weights are whole numbers whatever the lengths.
def crowding_unit(instance: Instance) -> int:
    held = [
        seat
        for teacher in instance.teachers
        for seat in seats(instance, teacher).values()
    ]

    return lcm(
        *(
            lesson.slots
            for lesson in (*instance.bookings.values(), *held)
            if is_weighed(instance, lesson)
        ),
    )


# What [shared] slots beside another pupil weigh on a lesson of [slots]: their
# square over its length, so half of two lessons weighs less than one whole.
def crowding(unit: int, slots: int, shared: int) -> int:
    return unit // slots * shared * shared


# The ranks of the pairs one teacher could hold at once: two bookings, or a
# booking beside a lesson in place.
def shared_ranks(instance: Instance, starts: Starts, parts: Parts) -> set[int]:
    # teacher -> slot -> bookings a lesson of theirs could cover it with.
    running: dict[str, dict[int, set[str]]] = {}
    pieces = [
        (key, start.slot, instance.bookings[key[1]].slots)
        for key, found in starts.items()
        for start in found
    ]

    for held in (parts.first, parts.second):
        pieces += [
            (key, start.slot, slots)
            for key, by_length in held.items()
            for slots, found in by_length.items()
            for start in found
        ]

    for (teacher, booking), first, slots in pieces:
        for slot in block(first, slots):
            running.setdefault(teacher, {}).setdefault(slot, set()).add(booking)

    lessons = dict(instance.bookings)
    pairs: set[tuple[str, str]] = set()

    for teacher, slots in running.items():
        beside = seats(instance, teacher)

        for slot, together in slots.items():
            seat = beside.get(slot)

            # Beside a lesson in place there is room for one more only.
            if seat is None:
                pairs.update(combinations(sorted(together), 2))
            else:
                lessons[seat.id] = seat
                pairs.update((booking, seat.id) for booking in together)

    ranks = {
        share_rank(instance, lessons[one], lessons[other]) for one, other in pairs
    }

    return {rank for rank in ranks if rank is not None}


# The levels that allow something the day can use: the others would solve the
# model of the level before again.
def useful_levels(instance: Instance, starts: Starts, parts: Parts) -> list[int]:
    held = {*starts, *parts.first, *parts.second}
    avoided = any(
        (teacher, instance.bookings[booking].student) in instance.unwanted
        for teacher, booking in held
    )
    ranks = shared_ranks(instance, starts, parts)
    levels = [0]

    for level in range(1, TOP_LEVEL + 1):
        if level == _SPLIT_LEVEL:
            useful = bool(parts.first)
        elif level == _LIMITS_FIRST_LEVEL:
            useful = avoided
        else:
            useful = top_rank(level) in ranks

        if useful:
            levels.append(level)

    return levels


# University teachers with older or certified pupils, the others with the rest.
def is_matched(teacher: Teacher, student: Student) -> bool:
    if teacher.university:
        return student.level == HIGH or student.certified

    return student.level in _YOUNGER_LEVELS and not student.certified


# What an hour of the booking with that teacher is worth.
def lesson_score(
    instance: Instance,
    weights: Weights,
    teacher: Teacher,
    booking: Booking,
) -> float:
    student = instance.students[booking.student]

    return (
        weights.preferred * (teacher.id in booking.preferred)
        + weights.match * is_matched(teacher, student)
        + weights.continuity * instance.continuity.get((teacher.id, booking.id), 0.0)
        + weights.stars * teacher.stars / _STARS
    )


def teacher_cost(weights: Weights, teacher: Teacher) -> float:
    return weights.teacher - weights.frequency * teacher.frequency


# Per slot of gap.
def gap_cost(weights: Weights, teacher: Teacher) -> float:
    return (weights.gap + weights.paid_gap * teacher.paid) / _SLOTS_PER_HOUR


def student_gap_cost(weights: Weights) -> float:
    return weights.student_gap / _SLOTS_PER_HOUR


# Per slot short of the least load.
def shortfall_cost(weights: Weights) -> float:
    return weights.shortfall / _SLOTS_PER_HOUR


# Slots of gap past the limits: each teacher's own, and all of them together.
def gap_excess(limits: Limits, gaps: Iterable[int]) -> int:
    gaps = list(gaps)

    return sum(max(0, gap - limits.gap) for gap in gaps) + max(
        0,
        sum(gaps) - limits.gaps,
    )


# What [slots] of the booking with that teacher are worth.
def lesson_value(
    instance: Instance,
    weights: Weights,
    teacher: Teacher,
    booking: Booking,
    slots: int,
) -> float:
    return slots * lesson_score(instance, weights, teacher, booking) / _SLOTS_PER_HOUR
