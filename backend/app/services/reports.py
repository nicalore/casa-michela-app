import asyncio
import logging
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from functools import partial
from html import escape
from typing import Final

import resend.exceptions
from sqlalchemy import func, inspect, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.i18n import tr_for
from app.models.account import AccountStatusEnum
from app.models.administrator import Administrator, AdministratorRoleEnum
from app.models.notification import Notification, NotificationKindEnum
from app.models.person import Person
from app.models.report import Report, ReportKindEnum, ReportRead
from app.repositories.identity_repository import IdentityRepository
from app.services import email_service, notice_mail
from app.services.notice_mail import day_and_time
from app.services.notifications import (
    Bilingual,
    Words,
    dismissals,
    notify,
    reachable_identities,
    worded,
)
from app.services.push import PushBatch
from app.services.report_readers import audience, reader_role

logger = logging.getLogger("reports")

_KIND: Final[NotificationKindEnum] = NotificationKindEnum.REPORT_RECEIVED

_TITLE: Final[Bilingual] = Bilingual(
    "Nuova segnalazione da {full_name}",
    "New report from {full_name}",
)
_BODY: Final[Bilingual] = Bilingual("Tocca per leggerla", "Tap to read it")
_WEB_BODY: Final[Bilingual] = Bilingual("Clicca per leggerla", "Click to read it")

_GREETING: Final[Bilingual] = Bilingual("Ciao {first_name},", "Hi {first_name},")

_RESOLVED_SUBJECT: Final[Bilingual] = Bilingual(
    "Segnalazione risolta",
    "Report resolved",
)
_RESOLVED_THANKS: Final[Bilingual] = Bilingual(
    "La segnalazione che hai inviato il giorno {day} è stata risolta. Grazie!",
    "The report you sent on {day} has been resolved. Thank you!",
)
_RESOLVED_BODY: Final[str] = """
    <p>{thanks}</p>
    <div style="margin: 24px 0; padding: 18px 20px; background-color: {paper};
                border: 1px solid {line}; border-radius: 18px;">
        {fields}
    </div>
"""
_FIELD: Final[str] = """
        <p style="margin: 0 0 4px 0; color: {muted}; font-size: 11px; font-weight: 600;
                  letter-spacing: 1.4px; text-transform: uppercase;">{label}</p>
        <p style="margin: 0;">{value}</p>
"""
_FIELD_GAP: Final[str] = '<div style="height: 16px;"></div>'

SPACING_SECONDS: float = notice_mail.SPACING_SECONDS
BACKOFF_SECONDS: float = 1

_ATTEMPTS: Final[int] = 3


class ReportNotSentError(Exception):
    pass


# Somebody with no account is not suspended.
def _suspended(person: Person) -> bool:
    account = person.account

    return account is not None and account.status != AccountStatusEnum.ACTIVE


async def _holders(
    db: AsyncSession,
    roles: frozenset[AdministratorRoleEnum],
) -> list[Person]:
    tax_codes = await db.scalars(
        select(Administrator.tax_code)
        .where(Administrator.role.in_(roles))
        .order_by(Administrator.tax_code)
    )
    repository = IdentityRepository(db)
    people = [await repository.get_person_identity(code) for code in tax_codes]

    return [
        person
        for person in people
        if person is not None
        and reader_role(person) in roles
        and not _suspended(person)
    ]


# Refused for going too fast: tried again a little later; the last refusal stands.
def _send_patiently(send: Callable[[], None]) -> None:
    for attempt in range(1, _ATTEMPTS):
        try:
            send()

            return
        except resend.exceptions.RateLimitError:
            time.sleep(BACKOFF_SECONDS * attempt)

    send()


def _account_language(person: Person) -> str | None:
    if "account" in inspect(person).unloaded or person.account is None:
        return None

    return person.account.language


# One email per reader but its author, in the reader's language; with no reader at
# all, the association's mailbox, in Italian. Waits only for the first that leaves
# and fails only if none does; the rest are returned for deliver_rest.
async def send_to_readers(
    db: AsyncSession,
    report: Report,
    *,
    subject: Words,
    heading: Words,
    body: Words,
    reply_to: str | None = email_service.CONTACT_ADDRESS,
) -> list[Callable[[], None]]:
    holders = await _holders(db, audience(report))
    recipients = [
        (
            person.email,
            _GREETING.to(language).format(first_name=escape(person.first_name)),
            language,
        )
        for person in holders
        if person.tax_code != report.reporter_tax_code
        for language in [_account_language(person)]
    ]

    if not holders:
        recipients = [(email_service.CONTACT_ADDRESS, email_service.GREETING, None)]

    sends: list[Callable[[], None]] = [
        partial(
            email_service.send_email,
            recipient=address,
            subject=worded(subject, language),
            heading=worded(heading, language),
            body=worded(body, language),
            reply_to=reply_to,
            greeting=greeting,
            language=language,
        )
        for address, greeting, language in recipients
    ]

    # Its author is its only reader: they have it in the app already.
    if not sends:
        return []

    failure: Exception | None = None

    for index, send in enumerate(sends):
        if index > 0:
            await asyncio.sleep(SPACING_SECONDS)

        try:
            await asyncio.to_thread(_send_patiently, send)
        except Exception as err:
            logger.exception("Report not delivered to one reader")
            failure = err
            continue

        return sends[index + 1 :]

    raise ReportNotSentError(str(failure)) from failure


# In the background: the first pause spaces it from the email already sent.
def deliver_rest(sends: Sequence[Callable[[], None]]) -> None:
    for send in sends:
        time.sleep(SPACING_SECONDS)

        try:
            _send_patiently(send)
        except Exception:
            logger.exception("Report not delivered to one reader")


# Kept and told to its readers in the app, but its author, who has read it.
async def record_report(
    db: AsyncSession,
    reporter: Person,
    reporter_role: str | None,
    kind: ReportKindEnum,
    *,
    person_tax_code: str | None = None,
    title: str | None = None,
    description: str | None = None,
    corrections: Sequence[tuple[str, str]] | None = None,
) -> tuple[Report, PushBatch]:
    report = Report(
        kind=kind,
        reporter_tax_code=reporter.tax_code,
        reporter_role=reporter_role,
        person_tax_code=person_tax_code,
        title=title,
        description=description,
        corrections=(
            None
            if corrections is None
            else [{"field": field, "value": value} for field, value in corrections]
        ),
    )
    db.add(report)
    await db.flush()

    roles = audience(report)
    readers = [
        account.tax_code
        for account in await reachable_identities(db)
        if reader_role(account.person) in roles
    ]

    if reporter.tax_code in readers:
        db.add(ReportRead(report_id=report.id, account_tax_code=reporter.tax_code))

    batch = await notify(
        db,
        [code for code in readers if code != reporter.tax_code],
        kind=_KIND,
        title=Bilingual(
            _TITLE.it.format(full_name=f"{reporter.first_name} {reporter.last_name}"),
            _TITLE.en.format(full_name=f"{reporter.first_name} {reporter.last_name}"),
        ),
        body=_BODY,
        web_body=_WEB_BODY,
        report_id=report.id,
    )

    return report, batch


# Opened by one reader: read for them only; its news stays until it is resolved.
async def report_opened(db: AsyncSession, report_id: int, tax_code: str) -> None:
    await db.execute(
        insert(ReportRead)
        .values(report_id=report_id, account_tax_code=tax_code)
        .on_conflict_do_nothing(index_elements=["report_id", "account_tax_code"])
    )


# Resolved for everyone: off every list, and every reader's news of it goes.
async def resolve_report(db: AsyncSession, report: Report, tax_code: str) -> PushBatch:
    report.resolved_at = func.now()
    report.resolved_by_tax_code = tax_code

    rows = await db.scalars(
        update(Notification)
        .where(
            Notification.kind == _KIND,
            Notification.report_id == report.id,
            Notification.withdrawn_at.is_(None),
        )
        .values(withdrawn_at=func.now())
        .returning(Notification)
    )

    # Read ones too: the push is what makes every device drop it from its card.
    return await dismissals(db, list(rows))


@dataclass(frozen=True)
class ResolvedMail:
    report_id: int
    address: str
    greeting: str
    body: str
    language: str | None = None


def _fields(report: Report, language: str | None) -> list[tuple[str, str]]:
    description = tr_for(language, "Descrizione", "Description")

    if report.kind == ReportKindEnum.PERSONAL_DATA:
        return [
            (correction["field"], correction["value"])
            for correction in report.corrections or []
        ]

    if report.kind == ReportKindEnum.MISSING_SUBJECT:
        return [
            (tr_for(language, "Disciplina", "Discipline"), report.title or ""),
            (description, report.description or ""),
        ]

    return [(description, report.description or "")]


# The reporter's thanks in their language, with what they sent below. Without
# language, the reporter's loaded account tells it; failing that, Italian.
def resolved_mail(
    report: Report,
    reporter: Person,
    language: str | None = None,
) -> ResolvedMail:
    language = language or _account_language(reporter)
    day, _ = day_and_time(report.created_at, language)
    fields = [(label, value) for label, value in _fields(report, language) if value]

    return ResolvedMail(
        report_id=report.id,
        address=reporter.email,
        greeting=_GREETING.to(language).format(first_name=escape(reporter.first_name)),
        language=language,
        body=_RESOLVED_BODY.format(
            thanks=_RESOLVED_THANKS.to(language).format(day=day),
            fields=_FIELD_GAP.join(
                _FIELD.format(
                    label=escape(label),
                    value=escape(value).replace("\n", "<br>"),
                    muted=email_service.MUTED,
                )
                for label, value in fields
            ),
            paper=email_service.PAPER,
            line=email_service.LINE,
        ),
    )


# In the background: the resolution stands whether the email goes or not.
def deliver_resolved(mail: ResolvedMail) -> None:
    try:
        _send_patiently(
            partial(
                email_service.send_email,
                recipient=mail.address,
                subject=_RESOLVED_SUBJECT.to(mail.language),
                heading=_RESOLVED_SUBJECT.to(mail.language),
                body=mail.body,
                greeting=mail.greeting,
                idempotency_key=f"report-{mail.report_id}-resolved",
                language=mail.language,
            )
        )
    except Exception:
        logger.exception("Report %s resolved but its author not told", mail.report_id)
