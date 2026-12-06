from __future__ import annotations

import json
import os
import sys
import time
from contextlib import suppress
from typing import Any, Final

from app.services.calendar_generation.codec import (
    HALTED,
    IMPOSSIBLE,
    SOLVED,
    STEP_MARK,
    STEP_REMEDIES,
    TIMED_OUT,
    decode,
    decode_leeway,
    encode_remedy,
    pass_step,
)
from app.services.calendar_generation.model import (
    TOP_RANK,
    Instance,
    Leeway,
    Limits,
    Remedy,
    Weights,
)
from app.services.calendar_generation.solver import (
    Halt,
    Solution,
    TimedOut,
    remedies,
    solve,
)

# The server answers its requests first.
_NICENESS: Final[int] = 10

# Share of the diagnosis spent on the ways to a calendar inside the gap limits,
# where the ways to any calendar may still be wanted after.
_INSIDE_SHARE: Final[float] = 0.6


class _Steps:
    def __init__(self) -> None:
        self._last: str | None = None

    # Told once, when it changes: the server shows the last one.
    def tell(self, step: str) -> None:
        if step != self._last:
            self._last = step
            print(f"{STEP_MARK}{step}", file=sys.stderr, flush=True)

    def on_pass(self, name: str) -> None:
        self.tell(pass_step(name))


# The ways to a calendar inside the gap limits. With no calendar at all ([kept]
# None) and no way to one inside them, the ways to any.
def _ways(
    instance: Instance,
    leeway: Leeway,
    *,
    limits: Limits,
    rank_limit: int,
    kept: dict[str, int] | None,
    time_limit: float,
    workers: int,
) -> list[Remedy]:
    begun = time.monotonic()
    inside = remedies(
        instance,
        leeway,
        rank_limit=rank_limit,
        limits=limits,
        kept=kept,
        time_limit=time_limit * (_INSIDE_SHARE if kept is None else 1),
        workers=workers,
    )

    if inside or kept is not None:
        return inside

    return remedies(
        instance,
        leeway,
        rank_limit=rank_limit,
        time_limit=time_limit - (time.monotonic() - begun),
        workers=workers,
    )


def run(order: dict[str, Any]) -> dict[str, Any]:
    instance = decode(order["instance"])
    limits = Limits(**order["limits"])
    workers = order["workers"]
    steps = _Steps()

    try:
        result = solve(
            instance,
            Weights(**order["weights"]),
            limits=limits,
            time_limit=order["time_limit"],
            workers=workers,
            start=order["start"],
            on_pass=steps.on_pass,
        )

    except TimedOut:
        return {"outcome": TIMED_OUT}

    if isinstance(result, Solution):
        return {
            "outcome": SOLVED,
            "assignment": result.assignment,
            "modes": result.modes,
            "level": result.level,
            "proven": result.proven,
        }

    halted = isinstance(result, Halt)
    steps.tell(STEP_REMEDIES)
    # What would make room for one; nothing, when the time is too short.
    found = _ways(
        instance,
        decode_leeway(order["leeway"]),
        limits=limits,
        rank_limit=result.rank_limit if halted else TOP_RANK,
        kept=result.kept if halted else None,
        time_limit=order["diagnosis_time_limit"],
        workers=workers,
    )
    answer = {"remedies": [encode_remedy(remedy) for remedy in found]}

    if halted:
        return {
            "outcome": HALTED,
            "resume": result.resume,
            **answer,
        }

    return {"outcome": IMPOSSIBLE, **answer}


# The order on stdin, the answer on stdout: killing the process cancels it.
def main() -> None:
    order = json.load(sys.stdin)

    with suppress(OSError):
        os.nice(_NICENESS)

    json.dump(run(order), sys.stdout)


if __name__ == "__main__":
    main()
