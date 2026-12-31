import asyncio
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager, suppress

from fastapi import FastAPI
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from uvicorn.middleware.proxy_headers import ProxyHeadersMiddleware

from app.api import (
    accounting_opening,
    accounting_stats,
    administrator_notes,
    annual_renewals,
    app_updates,
    association_subjects,
    auth,
    availabilities,
    booking_history,
    bookings,
    calendar_activities,
    calendar_generations,
    calendar_locks,
    calendar_publications,
    calendar_teacher_exclusions,
    calendar_teacher_notes,
    compensation,
    courses,
    documents,
    home,
    lesson_requests,
    lessons,
    methodological_notes,
    ministry_subjects,
    note_reads,
    notices,
    notifications,
    online_payments,
    opening_days,
    payments_month,
    people,
    person_accounts,
    person_collaboration,
    person_re_enrollment,
    presences,
    profile_images,
    push,
    reports,
    room_supervisions,
    rooms,
    schools,
    services,
    standard_tariffs,
    statistics,
    student_hours,
    student_month,
    student_payments,
    study_programs,
    support,
    teacher_evaluation,
    teacher_hours,
    teacher_month,
    teacher_notes,
    teacher_room_assignments,
    technical_notes,
    to_settle,
    tours,
    weekly_templates,
)
from app.core.config import settings
from app.core.exception_handlers import (
    request_validation_exception_handler,
    value_error_exception_handler,
)
from app.middleware import (
    LanguageMiddleware,
    PersonRefsMiddleware,
    audit_logging_middleware,
)
from app.services.calendar_bootstrap import bootstrap_calendar_on_startup
from app.services.calendar_generation import runner as calendar_generation
from app.services.close_sweep import sweep_after_every_close
from app.services.minute_sweep import sweep_every_minute


@asynccontextmanager
async def lifespan(_: FastAPI) -> AsyncIterator[None]:
    tasks = (
        asyncio.create_task(bootstrap_calendar_on_startup()),
        asyncio.create_task(sweep_after_every_close()),
        asyncio.create_task(sweep_every_minute()),
    )

    try:
        yield

    finally:
        await calendar_generation.stop_all()

        for task in tasks:
            task.cancel()

        for task in tasks:
            with suppress(asyncio.CancelledError):
                await task


app = FastAPI(
    title="Casa Michela API",
    version="0.1.0",
    lifespan=lifespan,
    # None drops /docs and /redoc too: they load their assets from CDNs.
    openapi_url="/openapi.json" if settings.debug else None,
)

app.add_exception_handler(ValueError, value_error_exception_handler)
app.add_exception_handler(
    RequestValidationError,
    request_validation_exception_handler,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origins_list,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
    # A file's own name travels in this header; hidden from the page otherwise.
    expose_headers=["Content-Disposition"],
)

app.middleware("http")(audit_logging_middleware)

# Outside the audit, which logs tax codes; inside GZip, so it reads plain bodies.
app.add_middleware(PersonRefsMiddleware)

# Every layer inside it, exception handlers too, answers in the request's language.
app.add_middleware(LanguageMiddleware)

# nginx reaches the container through Docker's gateway, so the peer is always
# a private address: only then is X-Forwarded-For believed, and its rightmost
# public entry (the one nginx added) becomes the client.
app.add_middleware(
    ProxyHeadersMiddleware,
    trusted_hosts=[
        "127.0.0.0/8",
        "::1",
        "10.0.0.0/8",
        "172.16.0.0/12",
        "192.168.0.0/16",
    ],
)

# Added last, so outermost: the audit middleware keeps reading plain bodies.
app.add_middleware(GZipMiddleware, minimum_size=1024)

app.include_router(auth.router)
app.include_router(association_subjects.router)
app.include_router(schools.router)
app.include_router(services.router)
app.include_router(courses.router)
app.include_router(study_programs.router)
app.include_router(ministry_subjects.router)
app.include_router(opening_days.router)
app.include_router(people.router)
app.include_router(profile_images.router)
app.include_router(person_accounts.router)
app.include_router(person_collaboration.router)
app.include_router(person_re_enrollment.router)
app.include_router(methodological_notes.router)
app.include_router(technical_notes.router)
app.include_router(administrator_notes.router)
app.include_router(teacher_evaluation.router)
app.include_router(teacher_notes.router)
app.include_router(note_reads.router)
app.include_router(documents.router)
app.include_router(support.router)
app.include_router(statistics.router)
app.include_router(statistics.personal_router)
app.include_router(home.router)
app.include_router(compensation.router)
app.include_router(accounting_stats.router)
app.include_router(student_hours.router)
app.include_router(student_month.router)
app.include_router(to_settle.router)
app.include_router(annual_renewals.router)
app.include_router(accounting_opening.router)
app.include_router(payments_month.router)
app.include_router(student_payments.router)
app.include_router(online_payments.router)
app.include_router(standard_tariffs.router)
app.include_router(booking_history.router)
app.include_router(teacher_hours.router)
app.include_router(teacher_month.router)
app.include_router(availabilities.router)
app.include_router(presences.router)
app.include_router(bookings.router)
app.include_router(lesson_requests.router)
app.include_router(weekly_templates.router)
app.include_router(rooms.router)
app.include_router(lessons.router)
app.include_router(teacher_room_assignments.router)
app.include_router(room_supervisions.router)
app.include_router(calendar_publications.router)
app.include_router(calendar_locks.router)
app.include_router(calendar_activities.router)
app.include_router(calendar_generations.router)
app.include_router(calendar_teacher_exclusions.router)
app.include_router(calendar_teacher_notes.router)
app.include_router(notices.router)
app.include_router(notifications.router)
app.include_router(reports.router)
app.include_router(app_updates.router)
app.include_router(push.router)
app.include_router(tours.router)


@app.get("/health")
def health_check() -> dict[str, str]:
    return {
        "status": "ok",
        "environment": settings.environment,
        "app_name": settings.app_name,
    }
