from __future__ import annotations

import time
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field, replace
from itertools import combinations, takewhile
from typing import Final

from ortools.sat.python import cp_model

from app.services.calendar_generation.evaluation import (
    Assignment,
    evaluate,
    ranked_pass,
)
from app.services.calendar_generation.model import (
    FLOOR_LOAD,
    ONLINE,
    PRESENCE,
    SPLIT_RANK,
    STOP_LEVELS,
    TOP_RANK,
    Booking,
    Instance,
    Leeway,
    Limits,
    Parts,
    Remedy,
    Starts,
    Teacher,
    Weights,
    allowed_modes,
    block,
    brought_in,
    candidate_starts,
    crowding_unit,
    fixed_student_slots,
    fixed_teacher_slots,
    gap_cost,
    held_slots,
    is_weighed,
    lesson_value,
    limits_first,
    minimum_load,
    part_starts,
    presence_slots,
    seats,
    share_rank,
    shortfall_cost,
    splits,
    student_gap_cost,
    teacher_cost,
    top_rank,
    useful_levels,
    wanted_bookings,
    window_slots,
)

# The solver counts in whole numbers: one teacher called in is this many.
_SCALE: Final[int] = 400_000

# Solved one after the other, each kept at its best before the next. Between
# the two rows come the slots shared, from the highest rank down: one pass for
# each rank the day has, counting that rank and the higher ones. The bookings
# split come among them, right after the ranks a booking is split to spare.
_FIRST_PASSES: Final[tuple[str, ...]] = (
    "idle_new",
    "under_floor",
    "unwanted",
    "excess",
)
_SPLIT_PASS: Final[str] = "split"
_LAST_PASSES: Final[tuple[str, ...]] = (
    "overlaps",
    "crowding",
    "weighted",
    "paid_slots",
    "spread",
)
PASSES: Final[tuple[str, ...]] = (*_FIRST_PASSES, _SPLIT_PASS, *_LAST_PASSES)

# What a calendar inside the gap limits is not let past: kept at their best
# before the limits at every level.
_BEFORE_LIMITS: Final[tuple[str, ...]] = ("idle_new", "under_floor")

# Share of the time still left that a pass may take: the tie-breaks are slow to
# prove and must not starve the passes before them, nor be starved.
_SHARE: Final[float] = 0.5
_SHARES: Final[dict[str, float]] = {"weighted": 0.7, "spread": 1.0}

# Seconds a pass is given at least, while there are any.
_LEAST_TIME: Final[float] = 1.0

# The lowest rank of sharing with a pass of its own.
_LEAST_RANKED: Final[int] = 2

# A step of a remedy: a teacher qualified, called in, or asked for other hours,
# or a pupil asked to be there at another time.
_STEP: Final[int] = 100
# Hours alone weigh by their length: whoever is asked is worth this many slots.
_ASKED: Final[int] = 4

type _Terms = list[tuple[cp_model.IntVar, int]]


# No calendar was found in the time given.
class TimedOut(Exception):
    pass


@dataclass
class Solution:
    assignment: Assignment
    # Teachers called in only.
    modes: dict[str, str]
    passes: dict[str, float]
    # The level it took to stay inside the gap limits; at the last one the day
    # can use the calendar may go past them, as its passes tell.
    level: int
    # False when a pass stopped at the time limit short of its proof.
    proven: bool


# No level so far stays inside the gap limits, and the next one is past a stop:
# whether to go on is asked first.
@dataclass
class Halt:
    # The level the generation would go on from.
    resume: int
    # The highest rank two lessons at once could have so far.
    rank_limit: int
    # The passes before the gap limits at their best; None with no calendar.
    kept: dict[str, int] | None


# The passes in the order a level solves them; [ranks] are the ranks of sharing
# the day has.
def pass_order(level: int, ranks: Iterable[int] = ()) -> tuple[str, ...]:
    first = list(_FIRST_PASSES)

    if limits_first(level):
        unwanted, excess = first.index("unwanted"), first.index("excess")
        first[unwanted], first[excess] = first[excess], first[unwanted]

    held = sorted(ranks, reverse=True)
    spared = [ranked_pass(rank) for rank in held if rank >= SPLIT_RANK]
    shared = [ranked_pass(rank) for rank in held if rank < SPLIT_RANK]

    return (*first, *spared, _SPLIT_PASS, *shared, *_LAST_PASSES)


def _scaled(value: float) -> int:
    return round(value * _SCALE)


def _total(terms: _Terms, constant: int = 0) -> cp_model.LinearExprT:
    return (
        cp_model.LinearExpr.weighted_sum(
            [variable for variable, _ in terms],
            [coefficient for _, coefficient in terms],
        )
        + constant
    )


class _Build:
    def __init__(
        self,
        instance: Instance,
        weights: Weights,
        starts: Starts,
        *,
        compact: bool,
        limits: Limits | None = None,
        parts: Parts | None = None,
        rank_limit: int = top_rank(0),
    ) -> None:
        self.instance = instance
        self.weights = weights
        self.limits = limits or Limits()
        self.starts = starts
        # None while every lesson stays whole.
        self.parts = parts or Parts()
        self.compact = compact
        # The highest rank two lessons at once may have.
        self.rank_limit = rank_limit
        # The bookings, and the lessons in place a second pupil may sit beside.
        self._lessons = dict(instance.bookings)
        # (lesson, lesson) -> the rank the two may be held at once with.
        self._pairs: dict[tuple[str, str], int | None] = {}
        # lesson -> the slots it is held beside another pupil in, where the
        # time beside one is weighed.
        self._crowded: dict[str, _Terms] = {}
        # (booking, slot) -> held beside another pupil then, whoever holds it.
        self._beside: dict[tuple[str, int], cp_model.IntVar] = {}
        # rank -> the slots some teacher shares at that rank.
        self._ranked: dict[int, _Terms] = {}
        self.model = cp_model.CpModel()
        self.variables: list[cp_model.IntVar] = []
        # (teacher, booking, first slot) -> the booking held whole from there.
        self.place: dict[tuple[str, str, int], cp_model.IntVar] = {}
        # (teacher, booking, first slot, slots, whether the second) -> one of
        # its two parts there.
        self.part: dict[tuple[str, str, int, int, bool], cp_model.IntVar] = {}
        self.called: dict[str, tuple[cp_model.IntVar, cp_model.IntVar]] = {}
        self.objectives: dict[str, tuple[_Terms, int]] = {
            name: ([], 0) for name in PASSES
        }
        self._whole: dict[str, list[cp_model.IntVar]] = {
            booking: [] for booking in instance.bookings
        }
        # booking -> every first part it could be held in.
        self._firsts: dict[str, list[cp_model.IntVar]] = {
            booking: [] for booking in instance.bookings
        }
        # (booking, slot the second part starts at, slots of the first) -> the
        # first parts that end there and the second ones that start there.
        self._joints: dict[
            tuple[str, int, int],
            tuple[list[cp_model.IntVar], list[cp_model.IntVar]],
        ] = {}
        # student -> slot -> lessons of theirs that would run then.
        self._attending: dict[str, dict[int, list[cp_model.IntVar]]] = {}
        self._loads: list[tuple[_Terms, int, cp_model.LinearExprT]] = []
        self._gaps: list[cp_model.IntVar] = []
        # False when some booking has nowhere to go.
        self.coverable = True

        for teacher in instance.teachers:
            self._add_teacher(teacher)

        # The ranks with a pass of their own, highest first.
        self.ranks = sorted(self._ranked, reverse=True)

        for rank in self.ranks:
            self.objectives[ranked_pass(rank)] = (self.shared_from(rank), 0)

        self._add_cover()
        self._add_crowding()
        self._add_students()
        self._add_limits()
        self._add_spread()

    def _bool(self) -> cp_model.IntVar:
        variable = self.model.new_bool_var("")
        self.variables.append(variable)

        return variable

    def _int(self, upper: int) -> cp_model.IntVar:
        variable = self.model.new_int_var(0, upper, "")
        self.variables.append(variable)

        return variable

    # The slots shared at that rank or a higher one.
    def shared_from(self, rank: int) -> _Terms:
        return [
            term
            for held, terms in self._ranked.items()
            if held >= rank
            for term in terms
        ]

    # The rank two lessons may be held at once with, None when they may not.
    def _rank(self, one: str, other: str) -> int | None:
        pair = (one, other)

        if pair not in self._pairs:
            lessons = self._lessons
            rank = share_rank(self.instance, lessons[one], lessons[other])
            self._pairs[pair] = (
                rank if rank is not None and rank <= self.rank_limit else None
            )

        return self._pairs[pair]

    def _count(self, level: str, terms: _Terms, constant: int = 0) -> None:
        held, base = self.objectives[level]
        held.extend(terms)
        self.objectives[level] = (held, base + constant)

    # Each booking whole once, or in a first part with the second right after.
    def _add_cover(self) -> None:
        for booking, whole in self._whole.items():
            firsts = self._firsts[booking]

            if not firsts:
                if whole:
                    self.model.add_exactly_one(whole)
                else:
                    self.coverable = False

                continue

            divided = self._bool()
            self.model.add(sum(whole) + divided == 1)
            self.model.add(sum(firsts) == divided)
            self._count("split", [(divided, 1)])

        # A second part starts where a first one ends, and makes up the booking.
        for firsts, seconds in self._joints.values():
            self.model.add(sum(firsts) == sum(seconds))

    def _add_teacher(self, teacher_id: str) -> None:
        instance = self.instance
        model = self.model
        teacher = instance.teachers[teacher_id]
        mine = [
            booking
            for booking in instance.bookings.values()
            if (teacher_id, booking.id) in self.starts
            or (teacher_id, booking.id) in self.parts.first
            or (teacher_id, booking.id) in self.parts.second
        ]
        held = held_slots(instance, teacher_id)

        if not mine and not held:
            return

        beside = seats(instance, teacher_id)
        self._lessons.update((seat.id, seat) for seat in beside.values())
        allowed = allowed_modes(instance, teacher_id)
        in_presence = self._bool()
        online = self._bool()
        called = in_presence + online
        self.called[teacher_id] = (in_presence, online)

        model.add(called <= 1)

        if PRESENCE not in allowed:
            model.add(in_presence == 0)

        if ONLINE not in allowed:
            model.add(online == 0)

        if held:
            model.add(called == 1)

        lessons: list[cp_model.IntVar] = []
        from_the_building: list[cp_model.IntVar] = []
        of_booking: dict[str, list[cp_model.IntVar]] = {}
        # slot -> booking -> starts of it that would cover the slot.
        covering: dict[int, dict[str, list[cp_model.IntVar]]] = {}
        length: _Terms = []

        for booking in mine:
            key = (teacher_id, booking.id)
            # (slots, where, which part: None for the whole booking).
            pieces = [
                (booking.slots, start, None) for start in self.starts.get(key, [])
            ]

            for second, pieces_of in enumerate((self.parts.first, self.parts.second)):
                pieces += [
                    (slots, start, second)
                    for slots, found in pieces_of.get(key, {}).items()
                    for start in found
                ]

            avoided = (teacher_id, booking.student) in instance.unwanted
            # A whole lesson counts two and a part one: two parts make a lesson.
            choices: _Terms = []
            only_presence: _Terms = []
            only_online: _Terms = []

            for slots, start, second in pieces:
                variable = self._bool()
                whole = second is None
                counted = (variable, 2 if whole else 1)
                choices.append(counted)
                length.append((variable, slots))

                if whole:
                    self.place[(*key, start.slot)] = variable
                    self._whole[booking.id].append(variable)
                else:
                    self.part[(*key, start.slot, slots, bool(second))] = variable
                    joint = (
                        (booking.id, start.slot, booking.slots - slots)
                        if second
                        else (booking.id, start.slot + slots, slots)
                    )
                    self._joints.setdefault(joint, ([], []))[second].append(variable)

                    if not second:
                        self._firsts[booking.id].append(variable)

                if not start.online:
                    only_presence.append(counted)
                    from_the_building.append(variable)
                elif not start.in_presence:
                    only_online.append(counted)

                for slot in block(start.slot, slots):
                    covering.setdefault(slot, {}).setdefault(booking.id, []).append(
                        variable,
                    )
                    self._attending.setdefault(booking.student, {}).setdefault(
                        slot,
                        [],
                    ).append(variable)

                value = lesson_value(instance, self.weights, teacher, booking, slots)
                self._count("weighted", [(variable, -_scaled(value))])

                if avoided:
                    self._count("unwanted", [(variable, slots)])

            model.add(_total(choices) <= 2 * called)

            if only_presence:
                model.add(_total(only_presence) <= 2 * in_presence)

            if only_online:
                model.add(_total(only_online) <= 2 * online)

            of_booking[booking.id] = [variable for variable, _ in choices]
            lessons.extend(of_booking[booking.id])

        # In the building only for a lesson that cannot be given from home.
        already_in = int(brought_in(instance, teacher_id))
        model.add(in_presence <= sum(from_the_building) + already_in)
        model.add(called <= sum(lessons) + int(bool(held)))

        busy, shared = self._add_slots(covering, called, beside)
        load_terms: _Terms = [*length, *((both, -1) for both in shared)]
        load = _total(load_terms, len(held))
        self._loads.append((load_terms, len(held), called))
        self._count("overlaps", [(both, 1) for both in shared])

        # Slots short of the hour nobody is called in for less than.
        under = self._int(FLOOR_LOAD)
        model.add(load + under >= FLOOR_LOAD * called)
        self._count("under_floor", [(under, 1)])

        least_presence = minimum_load(teacher, PRESENCE)
        least_online = minimum_load(teacher, ONLINE)

        # Slots short of the least load: a cost among the weights.
        if least_presence or least_online:
            short = self._int(max(least_presence, least_online))
            model.add(
                load + short >= least_presence * in_presence + least_online * online,
            )
            self._count(
                "weighted",
                [(short, _scaled(shortfall_cost(self.weights)))],
            )

        if teacher.new and not fixed_teacher_slots(instance, teacher_id):
            wanted = wanted_bookings(instance, self.starts, teacher_id)

            if wanted:
                idle = self._bool()
                model.add(
                    sum(choice for booking in wanted for choice in of_booking[booking])
                    + idle
                    >= 1,
                )
                self._count("idle_new", [(idle, 1)])

        cost = _scaled(teacher_cost(self.weights, teacher))
        self._count("weighted", [(in_presence, cost), (online, cost)])

        if teacher.paid:
            self._count(
                "paid_slots",
                load_terms,
                len(fixed_teacher_slots(instance, teacher_id)),
            )

        if PRESENCE in allowed:
            gap = self._add_gap(
                busy,
                held,
                presence_slots(teacher),
                away=online,
            )

            if gap is not None:
                self._gaps.append(gap)
                self._count(
                    "weighted",
                    [(gap, _scaled(gap_cost(self.weights, teacher)))],
                )

    # Per slot: what the teacher teaches of the bookings (a shared slot once)
    # and the shared slots. [beside] are the lessons in place a second pupil
    # may sit beside: their slots are held already and not counted as taught.
    def _add_slots(
        self,
        covering: dict[int, dict[str, list[cp_model.IntVar]]],
        called: cp_model.LinearExprT,
        beside: dict[int, Booking],
    ) -> tuple[dict[int, cp_model.LinearExprT], list[cp_model.IntVar]]:
        model = self.model
        busy: dict[int, cp_model.LinearExprT] = {}
        shared = []

        for slot, running in covering.items():
            lesson: dict[str, cp_model.LinearExprT] = {
                booking: sum(choices) for booking, choices in running.items()
            }
            seat = beside.get(slot)

            # A lesson in place is there whatever the calendar becomes.
            if seat is not None:
                lesson[seat.id] = 1

            total = sum(lesson.values())
            pairs = {
                (one, other): rank
                for one, other in combinations(sorted(lesson), 2)
                if (rank := self._rank(one, other)) is not None
            }

            if not pairs:
                model.add(total <= called)

                if seat is None:
                    busy[slot] = total

                continue

            sharing = sorted({booking for pair in pairs for booking in pair})

            if self.compact:
                # One lesson that shares with none here, or those that may.
                working = self._bool()

                for booking in sharing:
                    model.add(working >= lesson[booking])

                alone = [
                    held for booking, held in lesson.items() if booking not in sharing
                ]
                model.add(sum(alone) + working <= called)
                apart = combinations(sharing, 2)
            else:
                apart = combinations(sorted(lesson), 2)

            for one, other in apart:
                if (one, other) not in pairs:
                    model.add(lesson[one] + lesson[other] <= 1)

            both = self._bool()
            model.add(total <= 2)
            model.add(total - 1 <= both)
            model.add(2 * both <= total)
            shared.append(both)
            taught = total - both

            if not self.compact:
                model.add(taught <= called)

            if seat is None:
                busy[slot] = taught

            # Time beside another pupil, for each lesson it weighs on.
            for booking in sharing:
                if not is_weighed(self.instance, self._lessons[booking]):
                    continue

                if seat is not None and booking == seat.id:
                    self._crowded.setdefault(booking, []).append((both, 1))

                    continue

                key = (booking, slot)

                if key not in self._beside:
                    self._beside[key] = self._bool()
                    self._crowded.setdefault(booking, []).append(
                        (self._beside[key], 1),
                    )

                model.add(self._beside[key] >= lesson[booking] + both - 1)

            by_rank: dict[int, list[tuple[str, str]]] = {}

            for pair, rank in pairs.items():
                by_rank.setdefault(rank, []).append(pair)

            # The lowest rank has no pass of its own: all the shared slots do.
            for rank, held in by_rank.items():
                if rank < _LEAST_RANKED:
                    continue

                ranked = self._bool()

                for one, other in held:
                    model.add(ranked >= lesson[one] + lesson[other] - 1)

                self._ranked.setdefault(rank, []).append((ranked, 1))

        return busy, shared

    # What the time beside another pupil weighs on each lesson: its square, by
    # the lines through the whole numbers, over the lesson's length.
    def _add_crowding(self) -> None:
        unit = crowding_unit(self.instance)

        for lesson, terms in self._crowded.items():
            slots = self._lessons[lesson].slots
            square = self._int(max(slots, len(terms)) ** 2)
            shared = _total(terms)

            for count in range(1, min(slots, len(terms)) + 1):
                self.model.add(
                    square >= (2 * count - 1) * shared - count * (count - 1),
                )

            self._count("crowding", [(square, unit // slots)])

    # Free slots between the first and the last taken one, counted on [counted];
    # [away] switches the whole count off.
    def _add_gap(
        self,
        busy: dict[int, cp_model.LinearExprT],
        held: set[int],
        counted: set[int],
        *,
        away: cp_model.IntVar | None = None,
    ) -> cp_model.IntVar | None:
        model = self.model
        possible = set(busy) | held

        if len(possible) < 2:
            return None

        first, last = min(possible), max(possible)
        inner = [slot for slot in range(first + 1, last) if slot in counted]

        if not inner:
            return None

        def taken(slot: int) -> cp_model.LinearExprT:
            return busy.get(slot, 0) + int(slot in held)

        begun: dict[int, cp_model.IntVar] = {}
        unfinished: dict[int, cp_model.IntVar] = {}

        for slot in range(first, last + 1):
            begun[slot] = self._bool()
            unfinished[slot] = self._bool()
            model.add(begun[slot] >= taken(slot) - (away if away is not None else 0))
            model.add(
                unfinished[slot] >= taken(slot) - (away if away is not None else 0),
            )

        for slot in range(first + 1, last + 1):
            model.add(begun[slot] >= begun[slot - 1])
            model.add(unfinished[slot - 1] >= unfinished[slot])

        between = []

        for slot in inner:
            spanned = self._bool()
            model.add(spanned >= begun[slot] + unfinished[slot] - 1)
            between.append(spanned - taken(slot))

        gap = self._int(len(inner))
        model.add(gap >= sum(between))

        return gap

    def _add_students(self) -> None:
        instance = self.instance
        requests: dict[str, int] = {}

        # The two parts of a booking are in a row: one lesson to the pupil.
        for booking in instance.bookings.values():
            requests[booking.student] = requests.get(booking.student, 0) + 1

        # Pupils with nothing to place count too: lessons in place can leave a gap.
        for student_id, student in instance.students.items():
            count = requests.get(student_id, 0)
            attending = self._attending.get(student_id, {})
            in_place = fixed_student_slots(instance, student_id)

            if count > 1:
                for lessons in attending.values():
                    if len(lessons) > 1:
                        self.model.add(sum(lessons) <= 1)

            # A single lesson has no gap.
            if student.mode != PRESENCE or (count < 2 and not in_place):
                continue

            gap = self._add_gap(
                {slot: sum(lessons) for slot, lessons in attending.items()},
                in_place,
                window_slots(student),
            )

            if gap is not None:
                self._count(
                    "weighted",
                    [(gap, _scaled(student_gap_cost(self.weights)))],
                )

    # Slots of gap past what one teacher may wait, and all of them together.
    def _add_limits(self) -> None:
        if not self._gaps:
            return

        slots = self.instance.slots
        together = self._int(slots * len(self._gaps))
        self.model.add(together >= sum(self._gaps) - self.limits.gaps)
        self._count("excess", [(together, 1)])

        for gap in self._gaps:
            alone = self._int(slots)
            self.model.add(alone >= gap - self.limits.gap)
            self._count("excess", [(alone, 1)])

    def _add_spread(self) -> None:
        if not self._loads:
            return

        slots = self.instance.slots
        most = self._int(slots)
        least = self._int(slots)

        for terms, constant, called in self._loads:
            load = _total(terms, constant)
            self.model.add(most >= load)
            self.model.add(least <= load + slots * (1 - called))

        self._count("spread", [(most, 1), (least, -1)])


# None once the time is over; [share] of what is left otherwise.
def _solver(
    *,
    deadline: float | None,
    workers: int,
    share: float = 1.0,
) -> cp_model.CpSolver | None:
    solver = cp_model.CpSolver()
    solver.parameters.num_workers = workers
    solver.parameters.random_seed = 1

    if deadline is not None:
        left = deadline - time.monotonic()

        if left <= 0:
            return None

        solver.parameters.max_time_in_seconds = max(
            left * share,
            min(left, _LEAST_TIME),
        )

    return solver


def _value(terms: _Terms, constant: int, found: dict[int, int]) -> int:
    return constant + sum(
        coefficient * found[variable.index] for variable, coefficient in terms
    )


# What became of one level.
@dataclass
class _Level:
    build: _Build
    level: int = 0
    # Its best calendar, each variable's value by its index: None with none.
    found: dict[int, int] | None = None
    # False when a pass stopped at the time limit short of its proof.
    proven: bool = True
    # Past the gap limits whatever it does.
    over: bool = False
    # The passes kept at their best, by name.
    kept: dict[str, int] = field(default_factory=dict)


# The passes of a level in its order, each kept at its best before the next. A
# level that cannot stay inside the gap limits stops there, unless it is the
# [last]: that one keeps the least it goes past them by and carries on.
# [carried] are the passes solved already on the same model, [found] the
# calendar they left.
def _descend(
    build: _Build,
    order: tuple[str, ...],
    *,
    deadline: float | None,
    workers: int,
    last: bool = False,
    carried: dict[str, int] | None = None,
    found: dict[int, int] | None = None,
    on_pass: Callable[[str], None] | None = None,
) -> _Level:
    level = _Level(build, found=found)
    model = build.model

    for name in order:
        terms, constant = build.objectives[name]

        if carried is not None and name in carried:
            model.add(_total(terms, constant) <= carried[name])
            level.kept[name] = carried[name]

            continue

        # A pass nothing can move is solved only to find a first calendar.
        if not terms and level.found is not None:
            continue

        if on_pass is not None:
            on_pass(name)

        # The first calendar may take all the time there is.
        solver = _solver(
            deadline=deadline,
            workers=workers,
            share=1.0 if level.found is None else _SHARES.get(name, _SHARE),
        )

        if solver is None:
            level.proven = False

            break

        if terms:
            model.minimize(_total(terms, constant))
        else:
            model.clear_objective()

        if level.found is not None:
            model.clear_hints()

            for variable in build.variables:
                model.add_hint(variable, level.found[variable.index])

        status = solver.solve(model)

        if status == cp_model.INFEASIBLE and level.found is None:
            return level

        if status == cp_model.UNKNOWN:
            level.proven = False

            if level.found is None:
                break

            continue

        if status not in (cp_model.OPTIMAL, cp_model.FEASIBLE):
            raise RuntimeError(f"calendar model: {solver.status_name(status)}")

        level.proven = level.proven and status == cp_model.OPTIMAL
        level.found = {
            variable.index: solver.value(variable) for variable in build.variables
        }

        if not terms:
            continue

        best = _value(terms, constant, level.found)

        if name == "excess" and best > 0:
            level.over = True

            if not last:
                break

        model.add(_total(terms, constant) <= best)

        # Proven, it goes no lower: said, so that no later pass proves it again.
        if status == cp_model.OPTIMAL:
            model.add(_total(terms, constant) >= best)

        level.kept[name] = best

    return level


def _read(build: _Build, found: dict[int, int]) -> Assignment:
    assignment: Assignment = {}

    for (teacher, booking, slot), placed in build.place.items():
        if found[placed.index]:
            slots = build.instance.bookings[booking].slots
            assignment.setdefault(booking, []).append((teacher, slot, slots))

    for (teacher, booking, slot, slots, _), placed in build.part.items():
        if found[placed.index]:
            assignment.setdefault(booking, []).append((teacher, slot, slots))

    return {
        booking: sorted(lessons, key=lambda lesson: lesson[1])
        for booking, lessons in assignment.items()
    }


# Whether the two levels solve one model, in another order at most.
def _alike(one: int, other: int, parts: Parts) -> bool:
    return top_rank(one) == top_rank(other) and (
        splits(one) == splits(other) or not parts.first
    )


# The calendar of a level before is one of this too: where to start from.
def _hint(build: _Build, before: _Level) -> None:
    found = before.found
    old = before.build

    if found is None:
        return

    for key, variable in build.place.items():
        if key in old.place:
            build.model.add_hint(variable, found[old.place[key].index])

    for key, variable in build.part.items():
        if key in old.part:
            build.model.add_hint(variable, found[old.part[key].index])

    for teacher, modes in build.called.items():
        if teacher in old.called:
            for variable, other in zip(modes, old.called[teacher], strict=True):
                build.model.add_hint(variable, found[other.index])


# The levels the day can use from [start] on, each tried until one stays
# inside the gap limits. None when no calendar holds every booking at any of
# them. Where none stays inside the limits the calendar is the last level's,
# past them by the least there is. A level past one of the [stops] is not
# tried: the answer is where the generation would go on from. [time_limit] in
# seconds, for all levels together: past it the best calendar found so far is
# returned, not proven. [workers] 0 leaves the solver every core. [on_pass]
# hears the name of each pass as it begins.
def solve(
    instance: Instance,
    weights: Weights | None = None,
    *,
    limits: Limits | None = None,
    compact: bool = True,
    time_limit: float | None = None,
    workers: int = 0,
    start: int = 0,
    stops: tuple[int, ...] = STOP_LEVELS,
    on_pass: Callable[[str], None] | None = None,
) -> Solution | Halt | None:
    weights = weights or Weights()
    limits = limits or Limits()
    starts = candidate_starts(instance)
    parts = part_starts(instance)
    deadline = None if time_limit is None else time.monotonic() + time_limit
    levels = [
        level for level in useful_levels(instance, starts, parts) if level >= start
    ] or [start]
    reached: _Level | None = None
    proven = True

    for before, level in zip([None, *levels], levels, strict=False):
        if before is not None and any(before < stop <= level for stop in stops):
            return Halt(
                resume=level,
                rank_limit=top_rank(before),
                kept=(
                    None
                    if reached is None
                    else {name: reached.kept.get(name, 0) for name in _BEFORE_LIMITS}
                ),
            )

        build = _Build(
            instance,
            weights,
            starts,
            compact=compact,
            limits=limits,
            parts=parts if splits(level) else None,
            rank_limit=top_rank(level),
        )
        order = pass_order(level, build.ranks)
        carried = None

        # The same model in another order: the passes both open with are solved
        # already, and its calendar is one of this too.
        if reached is not None and _alike(reached.level, level, parts):
            alike = takewhile(
                lambda names: names[0] == names[1],
                zip(order, pass_order(reached.level, build.ranks), strict=True),
            )
            carried = {
                name: reached.kept[name] for name, _ in alike if name in reached.kept
            }
        elif reached is not None:
            _hint(build, reached)

        result = (
            _Level(build)
            if not build.coverable
            else _descend(
                build,
                order,
                deadline=deadline,
                workers=workers,
                last=level == levels[-1],
                carried=carried,
                found=None if carried is None else reached.found,
                on_pass=on_pass,
            )
        )
        result.level = level
        proven = proven and result.proven

        if result.found is None:
            if not result.proven:
                raise TimedOut

            # A level that allows more may still hold every booking.
            continue

        reached = result

        if not result.over:
            break

    if reached is None:
        return None

    found = reached.found
    build = reached.build
    assignment = _read(build, found)
    passes: dict[str, float] = {
        name: _value(*build.objectives[name], found) for name in PASSES
    }
    passes["weighted"] /= _SCALE

    for rank in range(_LEAST_RANKED, TOP_RANK + 1):
        passes[ranked_pass(rank)] = _value(build.shared_from(rank), 0, found)

    # Short of the proof the solver's own counts may be loose: count again.
    if reached.over or not proven:
        judged, refusal = evaluate(
            instance,
            assignment,
            weights,
            limits=limits,
            starts=starts,
            rank_limit=build.rank_limit,
        )

        if judged is None:
            raise RuntimeError(f"calendar model: {refusal}")

        passes = judged.passes

    return Solution(
        assignment=assignment,
        modes={
            teacher: PRESENCE if found[in_presence.index] else ONLINE
            for teacher, (in_presence, online) in build.called.items()
            if found[in_presence.index] or found[online.index]
        },
        passes=passes,
        level=reached.level,
        proven=proven,
    )


def _ranges(slots: Iterable[int]) -> list[tuple[int, int]]:
    ranges: list[tuple[int, int]] = []

    for slot in sorted(slots):
        if ranges and ranges[-1][1] == slot - 1:
            ranges[-1] = (ranges[-1][0], slot)
        else:
            ranges.append((slot, slot))

    return ranges


def _given(teacher: Teacher) -> dict[str, set[int]]:
    return {
        mode: {
            slot
            for kind, first, last in teacher.stretches
            if kind == mode
            for slot in range(first, last + 1)
        }
        for mode in (PRESENCE, ONLINE)
    }


# Where a pupil there from [first] to [last] would be instead, the lessons
# taking [slots]: as long as before unless they take longer, and as near.
def _stay(first: int, last: int, slots: set[int]) -> tuple[int, int]:
    width = max(last - first, max(slots) - min(slots))
    start = min(min(slots), max(first, max(slots) - width))

    return start, start + width


# The slots the association is open in, of the openings that touch [around]
# when given.
def _open(
    instance: Instance,
    leeway: Leeway,
    mode: str,
    around: set[int] | None = None,
) -> set[int]:
    return {
        slot
        for first, last in leeway.opening.get(mode, [(1, instance.slots)])
        if around is None or not around.isdisjoint(range(first, last + 1))
        for slot in range(first, last + 1)
    }


# The instance with all that the kinds let in could give, while the association
# is open.
def _eased(
    instance: Instance,
    leeway: Leeway,
    *,
    grants: bool,
    hours: bool,
    calls: bool,
    windows: bool,
) -> Instance:
    teachers = dict(instance.teachers)
    students = dict(instance.students)
    competent = set(instance.competent)

    if windows:
        for student in instance.students.values():
            if student.id not in leeway.tied_pupils:
                there = window_slots(student)
                # One opening holds a time there: no moving to another.
                students[student.id] = replace(
                    student,
                    windows=_ranges(
                        there | _open(instance, leeway, student.mode, there),
                    ),
                )

    if hours:
        for teacher in instance.teachers.values():
            if teacher.id in leeway.tied:
                continue

            teachers[teacher.id] = replace(
                teacher,
                stretches=[
                    (mode, first, last)
                    for mode, slots in _given(teacher).items()
                    if slots
                    for first, last in _ranges(
                        slots | _open(instance, leeway, mode),
                    )
                ],
            )

    if grants:
        competent |= {
            (teacher, booking.id)
            for teacher in instance.teachers
            for booking in instance.bookings.values()
            if booking.subject is not None
        }

    if calls:
        for teacher in sorted(leeway.bench - set(teachers)):
            teachers[teacher] = Teacher(
                id=teacher,
                stretches=[
                    (mode, first, last)
                    for mode in (PRESENCE, ONLINE)
                    for first, last in _ranges(_open(instance, leeway, mode))
                ],
            )

        competent |= leeway.competent

    return replace(
        instance,
        teachers=teachers,
        students=students,
        competent=competent,
    )


# The cheapest calendar the kinds let in make room for, as what it takes: None
# when they make none, or none was found in the solver's time. With [limits]
# the calendar stays inside them, each of the passes before them no worse than
# [kept] says.
def _remedy(
    instance: Instance,
    leeway: Leeway,
    solver: cp_model.CpSolver,
    *,
    grants: bool,
    hours: bool,
    calls: bool,
    windows: bool,
    rank_limit: int,
    limits: Limits | None,
    kept: dict[str, int],
) -> Remedy | None:
    eased = _eased(
        instance,
        leeway,
        grants=grants,
        hours=hours,
        calls=calls,
        windows=windows,
    )
    starts = candidate_starts(eased)
    build = _Build(
        eased,
        Weights(),
        starts,
        compact=True,
        limits=limits,
        rank_limit=rank_limit,
    )

    if not build.coverable:
        return None

    model = build.model

    if limits is not None:
        for name in ("excess", *_BEFORE_LIMITS):
            terms, constant = build.objectives[name]

            if terms:
                model.add(_total(terms, constant) <= kept.get(name, 0))

    asking = _STEP if grants or calls else _ASKED
    given = {teacher.id: _given(teacher) for teacher in instance.teachers.values()}
    there = {
        student.id: window_slots(student) for student in instance.students.values()
    }
    # Pupils there in one piece: moved, they are told the whole of the new one.
    stays = {
        student.id: student.windows[0]
        for student in instance.students.values()
        if len(student.windows) == 1
    }
    # student -> booking -> (place, first slot) of each place it could take.
    lessons: dict[str, dict[str, _Terms]] = {}
    fits = {
        (teacher, booking, start.slot): start
        for (teacher, booking), found in starts.items()
        for start in found
    }
    cost: _Terms = []
    granted: dict[tuple[str, str | None], cp_model.IntVar] = {}
    added: dict[tuple[str, str, int], cp_model.IntVar] = {}
    asked: dict[str, cp_model.IntVar] = {}
    moved: dict[tuple[str, int], cp_model.IntVar] = {}
    shifted: dict[str, cp_model.IntVar] = {}
    spans: dict[str, tuple[cp_model.IntVar, cp_model.IntVar]] = {}

    for (teacher, booking_id, slot), placed in build.place.items():
        booking = eased.bookings[booking_id]
        in_presence, online = build.called[teacher]
        lessons.setdefault(booking.student, {}).setdefault(booking_id, []).append(
            (placed, slot),
        )

        # A lesson outside the time its pupil is there, whoever holds it.
        for taken in block(slot, booking.slots):
            if taken in there[booking.student]:
                continue

            spot = (booking.student, taken)

            if spot not in moved:
                moved[spot] = build._bool()
                cost.append((moved[spot], 1))

                if booking.student not in shifted:
                    shifted[booking.student] = build._bool()
                    cost.append((shifted[booking.student], asking))

                model.add(shifted[booking.student] >= moved[spot])

            model.add(moved[spot] >= placed)

        # Called in: one step each, for hours as short as they can be.
        if teacher not in instance.teachers:
            if teacher not in spans:
                first, last = build._int(eased.slots), build._int(eased.slots)
                spans[teacher] = (first, last)
                model.add(last >= first)
                cost += [(in_presence, _STEP), (online, _STEP), (last, 1), (first, -1)]

            first, last = spans[teacher]
            model.add(first <= slot).only_enforce_if(placed)
            model.add(last >= slot + booking.slots - 1).only_enforce_if(placed)

            continue

        if (teacher, booking_id) not in instance.competent:
            pair = (teacher, booking.subject)

            if pair not in granted:
                granted[pair] = build._bool()
                cost.append((granted[pair], _STEP + (pair not in leeway.taught)))

            model.add(placed <= granted[pair])

        start = fits[(teacher, booking_id, slot)]

        for mode, possible, called in (
            (PRESENCE, start.in_presence, in_presence),
            (ONLINE, start.online, online),
        ):
            if not possible:
                continue

            for taken in block(slot, booking.slots):
                if taken in given[teacher][mode]:
                    continue

                key = (teacher, mode, taken)

                if key not in added:
                    added[key] = build._bool()
                    cost.append((added[key], 1))

                    if teacher not in asked:
                        asked[teacher] = build._bool()
                        cost.append((asked[teacher], asking))

                    model.add(asked[teacher] >= added[key])

                model.add(added[key] >= placed + called - 1)

    # A pupil moved stays no longer than before, where the lessons allow.
    for student in shifted:
        if student not in stays:
            continue

        first, last = stays[student]
        begun, ended = build._int(eased.slots), build._int(eased.slots)
        longer = build._int(eased.slots)

        for booking_id, places in lessons[student].items():
            model.add(begun <= _total(places))
            model.add(ended >= _total(places, eased.bookings[booking_id].slots - 1))

        for held in instance.fixed:
            if held.student == student:
                model.add(begun <= held.start)
                model.add(ended >= held.start + held.slots - 1)

        model.add(longer >= ended - begun - (last - first))
        cost.append((longer, 1))

    # Nothing gave: as impossible as it was.
    if not cost:
        return None

    model.minimize(_total(cost))

    if solver.solve(model) not in (cp_model.OPTIMAL, cp_model.FEASIBLE):
        return None

    # Read off the lessons: short of the proof the solver's own counts may be loose.
    qualified: set[tuple[str, str]] = set()
    outside: dict[tuple[str, str], set[int]] = {}
    brought: dict[tuple[str, str], set[int]] = {}
    elsewhere: dict[str, set[int]] = {}
    attended: dict[str, set[int]] = {}

    for held in instance.fixed:
        attended.setdefault(held.student, set()).update(block(held.start, held.slots))

    for (teacher, booking_id, slot), placed in build.place.items():
        if not solver.value(placed):
            continue

        booking = eased.bookings[booking_id]
        mode = PRESENCE if solver.value(build.called[teacher][0]) else ONLINE
        taken = set(block(slot, booking.slots))
        away = taken - there[booking.student]
        attended.setdefault(booking.student, set()).update(taken)

        if away:
            elsewhere.setdefault(booking.student, set()).update(away)

        if teacher not in instance.teachers:
            brought.setdefault((teacher, mode), set()).update(taken)

            continue

        if (teacher, booking_id) not in instance.competent and booking.subject:
            qualified.add((teacher, booking.subject))

        beyond = taken - given[teacher][mode]

        if beyond:
            outside.setdefault((teacher, mode), set()).update(beyond)

    # Nothing to change: the calendar is one that exists already.
    if not (qualified or outside or brought or elsewhere):
        return None

    return Remedy(
        grants=sorted(qualified),
        hours=[
            (teacher, mode, first, last)
            for (teacher, mode), slots in sorted(outside.items())
            for first, last in _ranges(slots)
        ],
        calls=[
            (teacher, mode, min(inside), max(inside))
            for (teacher, mode), slots in sorted(brought.items())
            for first, last in _ranges(_open(instance, leeway, mode))
            if (inside := slots & set(range(first, last + 1)))
        ],
        windows=[
            (student, first, last)
            for student, slots in sorted(elsewhere.items())
            for first, last in (
                [_stay(*stays[student], attended[student])]
                if student in stays
                else _ranges(there[student] | slots)
            )
        ],
    )


# Where no calendar exists, the ways to one: the cheapest of each kind that
# makes room alone (teachers qualified, hours added, teachers called in, pupils
# there at another time), else the cheapest of all kinds together. Empty when
# nothing in the leeway does. With [limits] the ways are to a calendar inside
# them that leaves the passes before them no worse than [kept]: at their best
# where it names none. Lessons stay whole and share up to [rank_limit].
def remedies(
    instance: Instance,
    leeway: Leeway,
    *,
    rank_limit: int = top_rank(0),
    limits: Limits | None = None,
    kept: dict[str, int] | None = None,
    time_limit: float | None = None,
    workers: int = 0,
) -> list[Remedy]:
    deadline = None if time_limit is None else time.monotonic() + time_limit

    def cheapest(left: int, *kinds: str) -> Remedy | None:
        solver = _solver(deadline=deadline, workers=workers, share=1 / left)

        if solver is None:
            return None

        return _remedy(
            instance,
            leeway,
            solver,
            grants="grants" in kinds,
            hours="hours" in kinds,
            calls="calls" in kinds,
            windows="windows" in kinds,
            rank_limit=rank_limit,
            limits=limits,
            kept=kept or {},
        )

    kinds = ("grants", "hours", "calls", "windows")
    alone: list[Remedy] = []

    # The mix is the slowest to find and wanted only when no kind does alone:
    # once one does, its share of the time goes to the kinds still to try.
    for tried, kind in enumerate(kinds):
        remedy = cheapest(len(kinds) - tried + (not alone), kind)

        if remedy is not None:
            alone.append(remedy)

    if alone:
        return alone

    together = cheapest(1, *kinds)

    return [] if together is None else [together]
