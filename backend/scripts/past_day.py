# Opens the app as it stood on a past day, to try the calendar generation on real
# days. It only ever writes to its own copies, in the local Postgres container.
#
#     python -m scripts.past_day source ~/casamichela-prod.dump
#     uv run --with time-machine python -m scripts.past_day open 2026-11-10
#     python -m scripts.past_day drop
#
# source: restores a dump into casamichela_past_source, migrates it to this code
#   and strips contacts, notes and sessions (--copy-of takes a local database).
#   Run again on a newer dump, it takes the place of the source before.
# open: copies the source into casamichela_past_<day>, takes away that day's
#   calendar and all that came after, then serves API and web app with database,
#   server and browser clocks on that morning (--at 08:00, --fresh starts over).
#   A day still to come opens too, its bookings as the dump left them.
#   Teachers with few disciplines on record get those they taught before it.
# drop: removes every copy.
#
# The web app is built once, and again when the frontend changes:
#
#     flutter build web --release --wasm -o build/past_web \
#         --dart-define=API_BASE_URL=http://localhost:8013

import argparse
import json
import os
import subprocess
import sys
import threading
from datetime import UTC, date, datetime, time
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Final
from zoneinfo import ZoneInfo

from dotenv import dotenv_values
from sqlalchemy import Connection, Engine, create_engine, text
from sqlalchemy.engine import URL, make_url

_BACKEND_DIR: Final[Path] = Path(__file__).resolve().parents[1]
_WEB_DIR: Final[Path] = _BACKEND_DIR.parent / "frontend" / "build" / "past_web"

_CONTAINER: Final[str] = "casamichela-postgres-local"
_PREFIX: Final[str] = "casamichela_past_"
_SOURCE: Final[str] = f"{_PREFIX}source"
# A source is built here, then takes the place of the one before.
_SOURCE_NEXT: Final[str] = f"{_PREFIX}source_next"

_API_PORT: Final[int] = 8013
_WEB_PORT: Final[int] = 5140
_ROME: Final[ZoneInfo] = ZoneInfo("Europe/Rome")

_CLOCK_FILE: Final[str] = "past_clock.js"
_CLOCK_TAG: Final[str] = f'<script src="/{_CLOCK_FILE}"></script>'

# Nothing leaves a copy: no mail, no push, no payment.
_SILENCED: Final[tuple[str, ...]] = (
    "RESEND_API_KEY",
    "FCM_CREDENTIALS_FILE",
    "APNS_KEY_FILE",
    "VAPID_PUBLIC_KEY",
    "VAPID_PRIVATE_KEY",
    "STRIPE_SECRET_KEY",
    "STRIPE_WEBHOOK_SECRET",
)

_SCRUB: Final[tuple[tuple[str, str], ...]] = (
    (
        "people",
        "update people set email = lower(tax_code) || '@example.invalid', "
        "phone = '0000000000', residence_address = 'Via di prova 1', "
        "profile_image_url = null",
    ),
    ("members", "update members set emergency_contact_phone = null"),
    ("staff", "update staff set iban = null"),
    *(
        (table, f"delete from {table}")
        for table in (
            "push_devices",
            "refresh_tokens",
            "known_devices",
            "calendar_band_locks",
            "notifications",
            "report_reads",
            "reports",
            "student_note_images",
            "psychological_supports",
            "methodological_notes",
            "technical_notes",
            "teacher_notes",
        )
    ),
)

# What composing the day's calendar left behind, the day itself included.
_OUTCOMES: Final[tuple[str, ...]] = (
    "lessons",
    "calendar_publications",
    "room_supervisions",
    "teacher_room_assignments",
    "calendar_teacher_notes",
    "confirmed_bands",
    "confirmed_hours",
    "confirmed_volunteering",
    "hours_corrections",
    "student_confirmed_bands",
    "student_confirmed_hours",
    "student_hours_corrections",
)

# What the day was composed from: its own rows stay, later ones go.
_GIVEN: Final[tuple[str, ...]] = (
    "calendar_activities",
    "calendar_teacher_exclusions",
    "presences",
    "availabilities",
)

# Rows with a validity: opened later they go, closed later they are open again.
_RANGES: Final[tuple[str, ...]] = (
    "teaching_competences",
    "teacher_services",
    "student_not_preferred_teachers",
)

_WAIVERS: Final[str] = (
    "delete from competence_waivers where booking_id in ("
    "select b.id from bookings b join presences p on p.id = b.presence_id "
    "where p.date >= :day)"
)

# Who taught which discipline to a pupil of which programme: each pupil's own,
# not that of who shared the lesson.
_TAUGHT: Final[str] = (
    "create temporary table past_taught on commit drop as "
    "select distinct a.teacher_tax_code, d.association_subject_id, "
    "e.study_program_id from lessons l "
    "join availabilities a on a.id = l.availability_id "
    "join lesson_disciplines d on d.lesson_id = l.id "
    "join lesson_bookings k on k.lesson_id = l.id "
    "join bookings b on b.id = k.booking_id "
    "join presences p on p.id = b.presence_id "
    "left join subjects_requested r on r.booking_id = b.id "
    "join lateral (select s.study_program_id from school_enrollments s "
    "where s.student_tax_code = p.student_tax_code "
    "order by s.start_year desc limit 1) e on true "
    "where d.association_subject_id = "
    "coalesce(b.association_subject_id, r.association_subject_id)"
)

_TAUGHT_ROW: Final[str] = (
    "c.teacher_tax_code = t.teacher_tax_code "
    "and c.association_subject_id = t.association_subject_id "
    "and c.study_program_id = t.study_program_id"
)

# As band_data._FEW_DISCIPLINES, whose import would load the server's settings
# before they point at the copy.
_FEW_DISCIPLINES: Final[int] = 25

# With enough on record only the records count, as in the generation.
_ON_RECORD: Final[str] = (
    "delete from past_taught t where (select count(distinct "
    "c.association_subject_id) from teaching_competences c "
    "where c.teacher_tax_code = t.teacher_tax_code "
    "and c.valid_to is null) >= :enough"
)


def _rewind_steps() -> list[tuple[str, str]]:
    steps = [("competence_waivers", _WAIVERS)]
    steps += [(t, f"delete from {t} where date >= :day") for t in _OUTCOMES]
    steps += [(t, f"delete from {t} where date > :day") for t in _GIVEN]

    for table in _RANGES:
        steps += [
            (table, f"delete from {table} where valid_from > :day"),
            (table, f"update {table} set valid_to = null where valid_to > :day"),
        ]

    return [*steps, ("calendar_band_locks", "delete from calendar_band_locks")]

# The copy's own now(): the server's clock, whatever the real one says.
_CLOCK: Final[tuple[str, ...]] = (
    "create schema if not exists past",
    "create table if not exists past.clock (shift interval not null)",
    "insert into past.clock select interval '0' "
    "where not exists (select 1 from past.clock)",
    "create or replace function past.now() returns timestamptz language sql "
    "stable as 'select pg_catalog.now() - (select shift from past.clock)'",
    "do $$ declare c record; begin for c in select table_name, column_name "
    "from information_schema.columns where table_schema = 'public' "
    "and column_default = 'now()' loop execute 'alter table public.' "
    "|| quote_ident(c.table_name) || ' alter column ' "
    "|| quote_ident(c.column_name) || ' set default past.now()'; "
    "end loop; end $$",
)

_CLOCK_SCRIPT: Final[str] = """(() => {
  const shift = %d;
  const Real = Date;

  class Past extends Real {
    constructor(...args) {
      if (args.length === 0) {
        super(Real.now() - shift);
      } else {
        super(...args);
      }
    }

    static now() {
      return Real.now() - shift;
    }
  }

  window.Date = Past;
})();
"""


def _local_url() -> URL:
    values = dotenv_values(_BACKEND_DIR / ".env")
    whole = values.get("DATABASE_URL")

    if whole:
        return make_url(whole)

    return URL.create(
        drivername="postgresql",
        username=values["POSTGRES_USER"],
        password=values["POSTGRES_PASSWORD"],
        host=values["POSTGRES_HOST"],
        port=int(values["POSTGRES_PORT"] or 5432),
        database=values["POSTGRES_DB"],
    )


def _url(name: str) -> URL:
    return _local_url().set(drivername="postgresql+psycopg", database=name)


def _address(name: str) -> str:
    return _url(name).render_as_string(hide_password=False)


# Only this script's copies are ever written to.
def _own(name: str) -> str:
    if not name.startswith(_PREFIX) or not name.replace("_", "").isalnum():
        raise SystemExit(f"{name} is not a copy of this script.")

    return name


def _engine(name: str) -> Engine:
    return create_engine(_url(_own(name)))


def _server() -> Engine:
    return create_engine(_url("postgres"), isolation_level="AUTOCOMMIT")


def _copies() -> list[str]:
    with _server().connect() as db:
        rows = db.execute(
            text("select datname from pg_database where datname like :mine"),
            {"mine": f"{_PREFIX}%"},
        )

        return sorted(rows.scalars())


def _drop(name: str) -> None:
    with _server().connect() as db:
        db.execute(text(f'drop database if exists "{_own(name)}" with (force)'))


def _create(name: str, *, template: str | None = None) -> None:
    made = f'create database "{_own(name)}"'

    if template is not None:
        made += f' template "{_own(template)}"'

    with _server().connect() as db:
        db.execute(text(made))


# When the data of a copy was taken and from which dump file, kept as the
# database's comment; None for a copy made before this was written down.
def _origin(name: str) -> tuple[datetime, str] | None:
    with _server().connect() as db:
        note = db.execute(
            text(
                "select shobj_description(oid, 'pg_database') "
                "from pg_database where datname = :name",
            ),
            {"name": name},
        ).scalar()

    if not note:
        return None

    origin = json.loads(note)

    return datetime.fromisoformat(origin["taken"]), origin["dump"]


def _stamp(name: str, taken: datetime, dump: str) -> None:
    note = json.dumps({"taken": taken.isoformat(), "dump": dump})
    quoted = note.replace("'", "''")

    with _server().connect() as db:
        db.exec_driver_sql(f'comment on database "{_own(name)}" is \'{quoted}\'')


def _told(origin: tuple[datetime, str] | None) -> str:
    if origin is None:
        return "data of an earlier dump"

    return f"data of {origin[0].astimezone(_ROME):%d/%m %H:%M}"


def _tables(db: Connection) -> set[str]:
    rows = db.execute(
        text("select tablename from pg_tables where schemaname = 'public'"),
    )

    return set(rows.scalars())


def _in_container(command: str, *, dump: Path | None = None) -> None:
    call = ["docker", "exec", "-i", _CONTAINER, "sh", "-c", command]

    if dump is None:
        subprocess.run(call, check=True)

        return

    with dump.open("rb") as stream:
        subprocess.run(call, check=True, stdin=stream)


# Few records fall short of what a teacher does: a discipline taught is held
# too. After the rewind, so only lessons before the day count. Returns how many
# were missing.
def _grant_taught(db: Connection) -> int:
    since = db.execute(
        text(
            "select least((select min(valid_from) from teaching_competences), "
            "(select min(date) from lessons))",
        ),
    ).scalar()

    if since is None:
        return 0

    db.execute(text(_TAUGHT))
    db.execute(text(_ON_RECORD), {"enough": _FEW_DISCIPLINES})
    missing = db.execute(
        text(
            "select count(*) from past_taught t where not exists (select 1 "
            f"from teaching_competences c where {_TAUGHT_ROW} "
            "and c.valid_to is null)",
        ),
    ).scalar_one()
    # Closed rows go too: a rewind would open them again beside the new one.
    db.execute(
        text(
            "delete from teaching_competences c using past_taught t "
            f"where {_TAUGHT_ROW}",
        ),
    )
    db.execute(
        text(
            "insert into teaching_competences (teacher_tax_code, "
            "association_subject_id, study_program_id, valid_from) "
            "select t.teacher_tax_code, t.association_subject_id, "
            "t.study_program_id, :since from past_taught t",
        ),
        {"since": since},
    )

    return missing


def _fill_source(name: str, dump: Path | None, copy_of: str | None) -> None:
    user = _local_url().username

    if dump is not None:
        _in_container(
            f"pg_restore --no-owner --no-acl -U {user} -d {name}",
            dump=dump,
        )
    else:
        _in_container(
            f"pg_dump -U {user} {copy_of} | psql -q -U {user} {name} > /dev/null",
        )

    subprocess.run(
        [sys.executable, "-m", "alembic", "upgrade", "head"],
        check=True,
        cwd=_BACKEND_DIR,
        env={**os.environ, "DATABASE_URL": _address(name)},
    )

    engine = _engine(name)

    with engine.begin() as db:
        known = _tables(db)

        for table, statement in _SCRUB:
            if table in known:
                db.execute(text(statement))

    engine.dispose()


def make_source(dump: Path | None, copy_of: str | None) -> None:
    if copy_of is not None and not copy_of.replace("_", "").isalnum():
        raise SystemExit(f"{copy_of} is not the name of a database.")

    if dump is not None and not dump.is_file():
        raise SystemExit(f"No dump at {dump}.")

    taken = (
        datetime.now(UTC)
        if dump is None
        else datetime.fromtimestamp(dump.stat().st_mtime, UTC)
    )

    # Built aside: a dump that fails leaves the source before as it was.
    _drop(_SOURCE_NEXT)
    _create(_SOURCE_NEXT)

    try:
        _fill_source(_SOURCE_NEXT, dump, copy_of)

    except BaseException:
        # Never left half done: it would still hold what the scrub takes away.
        _drop(_SOURCE_NEXT)

        raise

    _drop(_SOURCE)

    with _server().connect() as db:
        db.execute(text(f'alter database "{_SOURCE_NEXT}" rename to "{_SOURCE}"'))

    origin = (taken, "" if dump is None else str(dump.resolve()))
    _stamp(_SOURCE, *origin)
    print(f"{_SOURCE} is ready, without contacts, notes and sessions: {_told(origin)}.")

    stale = [
        name
        for name in _copies()
        if name not in (_SOURCE, _SOURCE_NEXT) and _origin(name) != origin
    ]

    if stale:
        print(f"Still as they were, --fresh makes them again: {', '.join(stale)}.")

    if dump is not None:
        print(f"The dump is no longer needed: delete {dump}.")


def _rewind(db: Connection, day: date) -> None:
    known = _tables(db)

    for table, step in _rewind_steps():
        if table in known:
            db.execute(text(step), {"day": day})


def _prepare(name: str, day: date) -> None:
    _create(name, template=_SOURCE)
    engine = _engine(name)

    try:
        with engine.begin() as db:
            _rewind(db, day)
            granted = _grant_taught(db)

            for statement in _CLOCK:
                db.exec_driver_sql(statement)

            db.exec_driver_sql(
                f'alter database "{name}" set search_path = '
                "past, pg_catalog, public",
            )

    except BaseException:
        # Half a copy would open as if it were the day.
        engine.dispose()
        _drop(name)

        raise

    engine.dispose()
    origin = _origin(_SOURCE)

    if origin is not None:
        _stamp(name, *origin)

    print(f"Disciplines taught before the day, now on record: {granted}.")


# What the copy about to open does not hold, and how to get it in.
def _behind(name: str) -> list[str]:
    source, mine = _origin(_SOURCE), _origin(name)
    notes = []

    if source is not None and source[1]:
        dump = Path(source[1])

        if dump.is_file() and (
            datetime.fromtimestamp(dump.stat().st_mtime, UTC) > source[0]
        ):
            notes.append(
                f"{dump} is newer than the source ({_told(source)}): "
                "the source command takes it in.",
            )

    if mine != source:
        notes.append(
            f"{name} holds {_told(mine)}, the source {_told(source)}: "
            "--fresh makes it again.",
        )

    return notes


class _Pages(SimpleHTTPRequestHandler):
    # Any path the build has no file for is a page of the app.
    def send_head(self):
        if not Path(self.translate_path(self.path)).exists():
            self.path = "/index.html"

        return super().send_head()

    def end_headers(self) -> None:
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def log_message(self, format: str, *args: object) -> None:
        return


def _serve_web(shift_ms: int) -> None:
    index = _WEB_DIR / "index.html"

    if not index.exists():
        raise SystemExit(
            "No web build: from frontend/ run\n"
            "  flutter build web --release --wasm -o build/past_web "
            f"--dart-define=API_BASE_URL=http://localhost:{_API_PORT}",
        )

    page = index.read_text()

    if _CLOCK_TAG not in page:
        index.write_text(page.replace("<head>", f"<head>\n  {_CLOCK_TAG}", 1))

    (_WEB_DIR / _CLOCK_FILE).write_text(_CLOCK_SCRIPT % shift_ms)

    pages = ThreadingHTTPServer(
        ("127.0.0.1", _WEB_PORT),
        partial(_Pages, directory=str(_WEB_DIR)),
    )
    threading.Thread(target=pages.serve_forever, daemon=True).start()


def open_day(day: date, at: time, *, fresh: bool) -> None:
    try:
        import time_machine
    except ImportError as missing:
        raise SystemExit(
            "Run it with the clock library:\n"
            "  uv run --with time-machine python -m scripts.past_day open ...",
        ) from missing

    if _SOURCE not in _copies():
        raise SystemExit(f"No {_SOURCE} yet: make it with the source command.")

    name = f"{_PREFIX}{day:%Y%m%d}"

    if fresh:
        _drop(name)

    if name not in _copies():
        _prepare(name, day)

    notes = _behind(name)
    held = _told(_origin(name))
    moment = datetime.combine(day, at, tzinfo=_ROME)
    # Negative for a day still to come: the clocks then run ahead.
    shift = datetime.now(UTC) - moment

    # Right after the shift is read: the three clocks then agree to the instant.
    time_machine.travel(moment, tick=True).start()

    with _engine(name).begin() as db:
        db.execute(text("update past.clock set shift = :shift"), {"shift": shift})

    _serve_web(round(shift.total_seconds() * 1000))

    os.environ["DATABASE_URL"] = _address(name)
    os.environ["CORS_ORIGINS"] = f"http://localhost:{_WEB_PORT}"
    os.environ["AUDIT_LOG_PATH"] = "logs/past_day/audit_{date}.log"

    for key in _SILENCED:
        os.environ[key] = ""

    import uvicorn

    from app.core.config import settings

    if make_url(settings.sync_database_url).database != name:
        raise SystemExit("The server would not open the copy: stopped.")

    print(f"{moment:%d/%m/%Y %H:%M} on http://localhost:{_WEB_PORT} ({name}, {held})")

    for note in notes:
        print(f"! {note}")

    uvicorn.run("app.main:app", host="127.0.0.1", port=_API_PORT)


def drop_all() -> None:
    for name in _copies():
        _drop(name)
        print(f"{name} removed.")


def main() -> None:
    parser = argparse.ArgumentParser(description="The app on a past day.")
    commands = parser.add_subparsers(dest="command", required=True)

    source = commands.add_parser("source")
    source.add_argument("dump", nargs="?", type=Path)
    source.add_argument("--copy-of")

    opened = commands.add_parser("open")
    opened.add_argument("day", type=date.fromisoformat)
    opened.add_argument("--at", type=time.fromisoformat, default=time(8))
    opened.add_argument("--fresh", action="store_true")

    commands.add_parser("drop")

    asked = parser.parse_args()

    if asked.command == "source":
        if (asked.dump is None) == (asked.copy_of is None):
            parser.error("give a dump file or --copy-of, one of the two")

        dump = None if asked.dump is None else asked.dump.expanduser()

        make_source(dump, asked.copy_of)
    elif asked.command == "open":
        open_day(asked.day, asked.at, fresh=asked.fresh)
    else:
        drop_all()


if __name__ == "__main__":
    main()
