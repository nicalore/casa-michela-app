from fastapi import APIRouter, Depends, status

from app.api.dependencies import DbSession
from app.api.rbac import CurrentIdentity, require_role
from app.core.config import settings
from app.schemas.calendar_generation import (
    CalendarGenerationResponse,
    CalendarGenerationStart,
    RemedyStepResponse,
)
from app.services.calendar_generation import runner
from app.services.calendar_generation.runner import Generation

router = APIRouter(
    prefix="/calendar-generations",
    tags=["calendar-generations"],
    dependencies=[Depends(require_role("ADMIN"))],
)


def _to_response(generation: Generation) -> CalendarGenerationResponse:
    return CalendarGenerationResponse(
        id=generation.id,
        state=generation.state,
        reason=generation.reason,
        remedies=[
            [
                RemedyStepResponse(
                    kind=step.kind,
                    person=step.person,
                    subject=step.subject,
                    hours=list(step.hours),
                    before=list(step.before),
                    mode=step.mode,
                )
                for step in way
            ]
            for way in generation.remedies
        ],
        prospect=generation.prospect,
        step=generation.step,
        seconds=settings.calendar_generation_seconds,
    )


# Answers as soon as the solver starts; the client then asks how it goes.
@router.post(
    "/",
    response_model=CalendarGenerationResponse,
    status_code=status.HTTP_202_ACCEPTED,
)
async def start_generation(
    payload: CalendarGenerationStart,
    identity: CurrentIdentity,
    db: DbSession,
) -> CalendarGenerationResponse:
    return _to_response(
        await runner.start(db, identity, payload.date, payload.band),
    )


@router.get("/{generation_id}", response_model=CalendarGenerationResponse)
async def get_generation(generation_id: str) -> CalendarGenerationResponse:
    return _to_response(runner.find(generation_id))


# A paused generation goes on with the rules that allow more.
@router.post("/{generation_id}/proceed", response_model=CalendarGenerationResponse)
async def proceed_generation(
    generation_id: str,
    identity: CurrentIdentity,
    db: DbSession,
) -> CalendarGenerationResponse:
    return _to_response(await runner.proceed(db, identity, generation_id))


# Answers with how it ended: done, when its lessons were already going in.
@router.delete("/{generation_id}", response_model=CalendarGenerationResponse)
async def cancel_generation(generation_id: str) -> CalendarGenerationResponse:
    return _to_response(await runner.cancel(generation_id))
