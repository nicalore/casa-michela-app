from __future__ import annotations

from dataclasses import dataclass, field

from app.services.calendar_generation.model import (
    FLOOR_LOAD,
    ONLINE,
    PART_SLOTS,
    PRESENCE,
    SPLIT_RANK,
    TOP_RANK,
    Booking,
    Instance,
    Limits,
    Starts,
    Teacher,
    Weights,
    allowed_modes,
    block,
    brought_in,
    candidate_starts,
    covered_by,
    crowding,
    crowding_unit,
    fixed_student_slots,
    fixed_teacher_slots,
    gap_cost,
    gap_excess,
    held_slots,
    inside,
    is_divisible,
    is_weighed,
    lesson_value,
    minimum_load,
    presence_slots,
    seats,
    share_rank,
    shortfall_cost,
    student_gap_cost,
    teacher_cost,
    wanted_bookings,
    window_slots,
)

# booking -> its lessons as (teacher, first slot, slots): the whole of it, or
# the two parts it is split in, the second right after the first.
type Assignment = dict[str, list[tuple[str, int, int]]]

# A lesson as it is judged: what it is of, where it starts, how long it is.
type _Lesson = tuple[Booking, int, int]


# The pass that counts the slots shared at that rank or a higher one.
def ranked_pass(rank: int) -> str:
    return f"overlaps_{rank}"


# A calendar judged from its assignments alone, pass by pass as it is solved.
@dataclass
class Evaluation:
    idle_new: int = 0
    # Slots of teachers called in for less than an hour, short of it.
    under_floor: int = 0
    unwanted: int = 0
    # Slots of teachers' gaps past the limits.
    excess: int = 0
    overlaps: int = 0
    # rank -> slots a teacher holds two lessons of that rank at once.
    ranked: dict[int, int] = field(default_factory=dict)
    # Bookings split in two.
    split: int = 0
    # What the time beside another pupil weighs, lesson by lesson: the more
    # the more of it falls on one.
    crowding: int = 0
    weighted: float = 0.0
    paid_slots: int = 0
    spread: int = 0
    # Slots short of the least loads: weighed already, not a pass.
    shortfall: int = 0
    # Teachers called in only.
    modes: dict[str, str] = field(default_factory=dict)
    loads: dict[str, int] = field(default_factory=dict)
    gaps: dict[str, int] = field(default_factory=dict)
    student_gaps: dict[str, int] = field(default_factory=dict)
    idle_new_teachers: list[str] = field(default_factory=list)
    short_teachers: dict[str, int] = field(default_factory=dict)
    shared_bookings: list[str] = field(default_factory=list)
    # lesson -> slots beside another pupil, where that time is weighed: a
    # booking, or a lesson in place by the name it is ranked with.
    crowded: dict[str, int] = field(default_factory=dict)
    unwanted_bookings: list[str] = field(default_factory=list)
    split_bookings: list[str] = field(default_factory=list)

    # Slots with two lessons at once of that rank or a higher one.
    def shared_from(self, rank: int) -> int:
        return sum(slots for held, slots in self.ranked.items() if held >= rank)

    @property
    def passes(self) -> dict[str, float]:
        return {
            "idle_new": self.idle_new,
            "under_floor": self.under_floor,
            "unwanted": self.unwanted,
            "excess": self.excess,
            **{
                ranked_pass(rank): self.shared_from(rank)
                for rank in range(TOP_RANK, SPLIT_RANK - 1, -1)
            },
            "split": self.split,
            **{
                ranked_pass(rank): self.shared_from(rank)
                for rank in range(SPLIT_RANK - 1, 1, -1)
            },
            "overlaps": self.overlaps,
            "crowding": self.crowding,
            "weighted": self.weighted,
            "paid_slots": self.paid_slots,
            "spread": self.spread,
        }


def _gap(occupied: set[int], counted: set[int]) -> int:
    if not occupied:
        return 0

    first, last = min(occupied), max(occupied)

    return sum(
        1 for slot in counted if first < slot < last and slot not in occupied
    )


# In the building once a pupil or an activity is there; else from home where the
# online hours hold everything; else in the building.
def _mode_of(
    instance: Instance,
    teacher: Teacher,
    lessons: list[_Lesson],
) -> str | None:
    allowed = allowed_modes(instance, teacher.id)
    in_building = brought_in(instance, teacher.id) or any(
        instance.students[booking.student].mode == PRESENCE
        for booking, _, _ in lessons
    )

    def holds(mode: str) -> bool:
        return mode in allowed and all(
            (mode == PRESENCE or instance.students[booking.student].mode == ONLINE)
            and covered_by(teacher, mode, start, slots)
            for booking, start, slots in lessons
        )

    order = (PRESENCE, ONLINE) if in_building else (ONLINE, PRESENCE)

    return next((mode for mode in order if holds(mode)), None)


# [beside] are the slots of the teacher's lessons in place a second pupil may
# sit beside: whether this one may is judged with the lessons held at once.
def _placement_refusal(
    instance: Instance,
    booking: Booking,
    teacher_id: str,
    start: int,
    slots: int,
    beside: set[int],
) -> str | None:
    teacher = instance.teachers.get(teacher_id)

    if teacher is None:
        return f"{booking.id}: unknown teacher {teacher_id}"

    if (teacher_id, booking.id) not in instance.competent:
        return f"{booking.id}: {teacher_id} is not qualified"

    if start < 1 or start + slots - 1 > instance.slots:
        return f"{booking.id}: outside the band"

    student = instance.students[booking.student]

    if not any(inside(start, slots, first, last) for first, last in student.windows):
        return f"{booking.id}: outside the pupil's windows"

    taken = block(start, slots)

    if not (held_slots(instance, teacher_id) - beside).isdisjoint(taken):
        return f"{booking.id}: over an activity or a lesson in place of {teacher_id}"

    if not fixed_student_slots(instance, student.id).isdisjoint(taken):
        return f"{booking.id}: over a lesson in place of {student.id}"

    return None


# Whole, or where it may be split in two parts of half an hour at least, one
# right after the other.
def _is_covered(
    instance: Instance,
    booking: Booking,
    lessons: list[tuple[str, int, int]],
) -> bool:
    if len(lessons) == 1:
        return lessons[0][2] == booking.slots

    if len(lessons) != 2 or not is_divisible(instance, booking):
        return False

    (_, first, early), (_, second, late) = sorted(
        lessons,
        key=lambda lesson: lesson[1],
    )

    return (
        min(early, late) >= PART_SLOTS
        and early + late == booking.slots
        and first + early == second
    )


# None with the reason when the calendar breaks a rule that cannot be bought.
# Gaps past the limits are counted, not refused. [rank_limit] is the highest
# rank two lessons at once may have.
def evaluate(
    instance: Instance,
    assignment: Assignment,
    weights: Weights | None = None,
    *,
    limits: Limits | None = None,
    starts: Starts | None = None,
    rank_limit: int = TOP_RANK,
) -> tuple[Evaluation | None, str]:
    weights = weights or Weights()
    limits = limits or Limits()

    if set(assignment) != set(instance.bookings):
        return None, "not every booking is placed"

    result = Evaluation()
    by_teacher: dict[str, list[_Lesson]] = {}
    by_student: dict[str, list[_Lesson]] = {}
    # teacher -> slot -> the lesson in place a second pupil may sit beside.
    open_seats = {teacher: seats(instance, teacher) for teacher in instance.teachers}
    lengths: dict[str, int] = {}

    for booking_id, lessons in assignment.items():
        booking = instance.bookings[booking_id]

        if not _is_covered(instance, booking, lessons):
            return None, f"{booking_id}: neither whole nor in two parts in a row"

        if len(lessons) > 1:
            result.split += 1
            result.split_bookings.append(booking_id)

        for teacher_id, start, slots in lessons:
            refusal = _placement_refusal(
                instance,
                booking,
                teacher_id,
                start,
                slots,
                set(open_seats.get(teacher_id, ())),
            )

            if refusal is not None:
                return None, refusal

            by_teacher.setdefault(teacher_id, []).append((booking, start, slots))
            by_student.setdefault(booking.student, []).append((booking, start, slots))

    for student_id, lessons in by_student.items():
        seen: set[int] = set()

        for _, start, slots in lessons:
            taken = set(block(start, slots))

            if seen & taken:
                return None, f"{student_id}: two lessons at once"

            seen |= taken

    starts = candidate_starts(instance) if starts is None else starts

    for teacher in instance.teachers.values():
        lessons = by_teacher.get(teacher.id, [])
        held = held_slots(instance, teacher.id)
        given = {booking.id for booking, _, _ in lessons}

        if (
            teacher.new
            and not fixed_teacher_slots(instance, teacher.id)
            and (wanted := wanted_bookings(instance, starts, teacher.id))
            and given.isdisjoint(wanted)
        ):
            result.idle_new += 1
            result.idle_new_teachers.append(teacher.id)

        if not lessons and not held:
            continue

        mode = _mode_of(instance, teacher, lessons)

        if mode is None:
            return None, f"{teacher.id}: no single mode holds every lesson"

        running: dict[int, list[Booking]] = {}

        for booking, start, slots in lessons:
            for slot in block(start, slots):
                running.setdefault(slot, []).append(booking)

        for slot, seat in open_seats[teacher.id].items():
            running.setdefault(slot, []).append(seat)

        for together in running.values():
            if len(together) > 2:
                return None, f"{teacher.id}: more than two lessons at once"

            if len(together) == 2:
                rank = share_rank(instance, together[0], together[1])

                if rank is None or rank > rank_limit:
                    return None, f"{teacher.id}: lessons that cannot be shared"

                result.overlaps += 1
                result.ranked[rank] = result.ranked.get(rank, 0) + 1
                result.shared_bookings.extend(
                    booking.id for booking in together if booking.id in assignment
                )

                for booking in together:
                    if is_weighed(instance, booking):
                        lengths[booking.id] = booking.slots
                        result.crowded[booking.id] = (
                            result.crowded.get(booking.id, 0) + 1
                        )

        occupied = set(running) | held
        load = len(occupied)
        least = minimum_load(teacher, mode)
        gap = _gap(occupied, presence_slots(teacher)) if mode == PRESENCE else 0

        result.modes[teacher.id] = mode
        result.loads[teacher.id] = load
        result.gaps[teacher.id] = gap

        result.under_floor += max(0, FLOOR_LOAD - load)

        if load < least:
            result.shortfall += least - load
            result.short_teachers[teacher.id] = least - load
            result.weighted += shortfall_cost(weights) * (least - load)

        if teacher.paid:
            result.paid_slots += len(
                set(running) | fixed_teacher_slots(instance, teacher.id),
            )

        result.weighted += teacher_cost(weights, teacher)
        result.weighted += gap_cost(weights, teacher) * gap

        for booking, _, slots in lessons:
            result.weighted -= lesson_value(instance, weights, teacher, booking, slots)

            if (teacher.id, booking.student) in instance.unwanted:
                result.unwanted += slots
                result.unwanted_bookings.append(booking.id)

    for student in instance.students.values():
        if student.mode != PRESENCE:
            continue

        occupied = fixed_student_slots(instance, student.id)

        for _, start, slots in by_student.get(student.id, []):
            occupied = occupied | set(block(start, slots))

        gap = _gap(occupied, window_slots(student))

        if gap:
            result.student_gaps[student.id] = gap
            result.weighted += student_gap_cost(weights) * gap

    if result.loads:
        result.spread = max(result.loads.values()) - min(result.loads.values())

    unit = crowding_unit(instance)
    result.crowding = sum(
        crowding(unit, lengths[lesson], shared)
        for lesson, shared in result.crowded.items()
    )
    result.excess = gap_excess(limits, result.gaps.values())
    result.shared_bookings = sorted(set(result.shared_bookings))
    result.unwanted_bookings = sorted(set(result.unwanted_bookings))

    return result, ""
