from datetime import date, time
from typing import Final

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.rbac import IdentityContext, pupil_as_read
from app.models.availability import Availability
from app.models.person import GenderEnum
from app.models.presence import Presence
from app.services.bilingual import Bilingual

# Each pair: as the person reads it, then as others do.
_BOOKED_AS_PUPIL_ERRORS: Final[dict[GenderEnum, tuple[Bilingual, Bilingual]]] = {
    GenderEnum.M: (
        Bilingual(
            "Sei già prenotato come studente in quelle ore.",
            "You are already booked as a student at those hours.",
        ),
        Bilingual(
            "{name} è già prenotato come studente in quelle ore.",
            "{name} is already booked as a student at those hours.",
        ),
    ),
    GenderEnum.F: (
        Bilingual(
            "Sei già prenotata come studentessa in quelle ore.",
            "You are already booked as a student at those hours.",
        ),
        Bilingual(
            "{name} è già prenotata come studentessa in quelle ore.",
            "{name} is already booked as a student at those hours.",
        ),
    ),
}
# «Docente» reads the same for both sexes.
_AVAILABLE_AS_TEACHER_ERROR: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "Sei già disponibile come docente in quelle ore.",
        "You are already available as a teacher at those hours.",
    ),
    Bilingual(
        "{name} è già disponibile come docente in quelle ore.",
        "{name} is already available as a teacher at those hours.",
    ),
)
_AVAILABLE_AS_TEACHER_ERRORS: Final[dict[GenderEnum, tuple[Bilingual, Bilingual]]] = {
    GenderEnum.M: _AVAILABLE_AS_TEACHER_ERROR,
    GenderEnum.F: _AVAILABLE_AS_TEACHER_ERROR,
}


async def _refuse(
    session: AsyncSession,
    identity: IdentityContext,
    tax_code: str,
    errors: dict[GenderEnum, tuple[Bilingual, Bilingual]],
) -> HTTPException:
    name, gender = await pupil_as_read(session, identity, tax_code)
    own, theirs = errors[gender]

    return HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail=(
            own.for_request()
            if name is None
            else theirs.for_request().format(name=name)
        ),
    )


# Whoever teaches and studies is never both at once, whatever the mode.
async def assert_not_booked_as_pupil(
    session: AsyncSession,
    identity: IdentityContext,
    tax_code: str,
    day: date,
    start_time: time,
    end_time: time,
) -> None:
    booked = await session.scalar(
        select(Presence.id)
        .where(
            Presence.student_tax_code == tax_code,
            Presence.date == day,
            Presence.start_time < end_time,
            Presence.end_time > start_time,
        )
        .limit(1),
    )

    if booked is not None:
        raise await _refuse(session, identity, tax_code, _BOOKED_AS_PUPIL_ERRORS)


async def assert_not_available_as_teacher(
    session: AsyncSession,
    identity: IdentityContext,
    tax_code: str,
    day: date,
    start_time: time,
    end_time: time,
) -> None:
    available = await session.scalar(
        select(Availability.id)
        .where(
            Availability.teacher_tax_code == tax_code,
            Availability.date == day,
            Availability.start_time < end_time,
            Availability.end_time > start_time,
        )
        .limit(1),
    )

    if available is not None:
        raise await _refuse(
            session,
            identity,
            tax_code,
            _AVAILABLE_AS_TEACHER_ERRORS,
        )
