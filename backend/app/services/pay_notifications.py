from datetime import date
from decimal import Decimal
from typing import Final

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.labels import month_name, translate_collaboration_type
from app.models.notification import Notification, NotificationKindEnum
from app.models.staff import CollaborationTypeEnum
from app.repositories.identity_repository import IdentityRepository
from app.services.bilingual import Bilingual
from app.services.compensation import Terms, net_of
from app.services.notification_kinds import holds_kind
from app.services.notifications import dismissals, is_reachable, notify
from app.services.push import PushBatch, joined

_KIND: Final[NotificationKindEnum] = NotificationKindEnum.PAY_CHANGED

_TITLE: Final[Bilingual] = Bilingual(
    "Il tuo compenso è cambiato",
    "Your pay has changed",
)

# «Dal mese di dicembre: € 15,00 lordi all'ora (€ 12,00 netti).»
_PAID_IT: Final[str] = "Dal mese di {month}: {gross} lordi all'ora ({net} netti)."
_PAID_EN: Final[str] = "From {month}: {gross} gross an hour ({net} net)."
_UNPAID_IT: Final[str] = "Dal mese di {month}: nessun compenso ({kind})."
_UNPAID_EN: Final[str] = "From {month}: no pay ({kind})."

# His words of the volunteering notice: the phone's «Tocca», the computer's.
_TAP: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "Tocca per visualizzare la paga aggiornata",
        "Tap to view your updated pay",
    ),
    Bilingual(
        "Clicca per visualizzare la paga aggiornata",
        "Click to view your updated pay",
    ),
)

# What the notice keeps: the month's terms before its news.
_KIND_KEY: Final[str] = "type"
_GROSS_KEY: Final[str] = "gross"


def _euro(amount: Decimal, english: bool) -> str:
    cents = int((amount * 100).to_integral_value())
    units, fraction = divmod(cents, 100)

    if english:
        return f"€{units:,}.{fraction:02d}"

    # The no-break space keeps «€» with its amount.
    return f"€ {units:,}".replace(",", ".") + f",{fraction:02d}"


def _line(month: date, terms: Terms, language: str) -> str:
    english = language == "en"
    name = month_name(month.month, language)

    if english:
        name = name.capitalize()

    rate = terms.rate

    if rate is None:
        kind = translate_collaboration_type(terms.collaboration_type.value, language)

        return (_UNPAID_EN if english else _UNPAID_IT).format(month=name, kind=kind)

    return (_PAID_EN if english else _PAID_IT).format(
        month=name,
        gross=_euro(rate, english),
        net=_euro(net_of(rate), english),
    )


def _body(month: date, terms: Terms, tap: Bilingual) -> Bilingual:
    return Bilingual(
        f"{_line(month, terms, 'it')} {tap.to('it')}",
        f"{_line(month, terms, 'en')} {tap.to('en')}",
    )


def _known(terms: Terms) -> dict[str, object]:
    rate = terms.rate

    return {
        _KIND_KEY: terms.collaboration_type.value,
        _GROSS_KEY: None if rate is None else str(rate),
    }


def _terms_of(known: dict[str, object]) -> Terms:
    gross = known.get(_GROSS_KEY)

    return Terms(
        CollaborationTypeEnum(str(known.get(_KIND_KEY))),
        None if gross is None else Decimal(str(gross)),
    )


# The teacher hears how a month's pay changed, from that month on, unless they
# changed it themself. A notice of the same month goes; if it was not read yet
# and the month is back to what the teacher knew, nothing new is told. The
# caller commits, then delivers.
async def announce_pay_change(
    db: AsyncSession,
    tax_code: str,
    month: date,
    before: Terms,
    after: Terms,
    author_tax_code: str | None,
) -> PushBatch:
    if tax_code == author_tax_code:
        return joined([])

    account = await IdentityRepository(db).get_account_identity(tax_code)

    if account is None or not is_reachable(account) or not holds_kind(account, _KIND):
        return joined([])

    rows = list(
        await db.scalars(
            select(Notification)
            .where(
                Notification.kind == _KIND,
                Notification.account_tax_code == tax_code,
                Notification.calendar_date == month,
                Notification.withdrawn_at.is_(None),
            )
            .order_by(Notification.id),
        )
    )
    unread = [row for row in rows if row.read_at is None]
    knew = _terms_of(unread[0].known or {}) if unread else before

    for row in rows:
        row.withdrawn_at = func.now()

    await db.flush()
    gone = await dismissals(db, unread)

    if knew.collaboration_type == after.collaboration_type and knew.rate == after.rate:
        return gone

    told = await notify(
        db,
        [tax_code],
        kind=_KIND,
        title=_TITLE,
        body=_body(month, after, _TAP[0]),
        web_body=_body(month, after, _TAP[1]),
        calendar=month,
        known=_known(knew),
    )

    return joined([gone, told])
