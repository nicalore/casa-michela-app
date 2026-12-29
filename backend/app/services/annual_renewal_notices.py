"""«Rinnovo»: in January, whoever has an enrolment to renew is told on the 1st and
again on the 25th, until it is renewed."""

import logging
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta
from typing import Final

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.account import Account
from app.models.notification import Notification, NotificationKindEnum
from app.models.parental_responsibility import ParentalResponsibility
from app.repositories.identity_repository import IdentityRepository
from app.services import push
from app.services.annual_renewal import last_day, renews, window_year
from app.services.bilingual import Bilingual
from app.services.notifications import (
    dismissals,
    is_reachable,
    notify,
    reachable_identities,
)
from app.services.push import PushBatch, joined
from app.services.role_service import RoleService

logger = logging.getLogger("annual-renewal-notices")

_KIND: Final[NotificationKindEnum] = NotificationKindEnum.ANNUAL_RENEWAL

# His texts; the title without the period, as titles are.
_TITLE: Final[Bilingual] = Bilingual(
    "Entro il 30/01 è necessario rinnovare l'iscrizione e l'assicurazione annuali",
    "The annual enrolment and insurance must be renewed by 30/01",
)
_BODY: Final[Bilingual] = Bilingual(
    "Puoi pagare direttamente dall'applicazione o recandoti in Associazione",
    "You can pay directly in the app or by going to the Association",
)

# Told on these days of January, from 10:00; never in the evening.
_DAYS: Final[tuple[int, ...]] = (1, 25)
_FROM: Final[time] = time(10)
_UNTIL: Final[time] = time(21)


@dataclass(frozen=True, slots=True)
class _Wanted:
    account: str
    # The child the tap opens; none when the reader renews themself.
    pupil: str | None


def _wanted(account: Account, today: date) -> _Wanted | None:
    """Someone to renew among the reader and the pupils they answer for."""
    person = account.person
    member = person.member_profile

    # The reader's own, if they have a page to pay it from; a pupil answered for
    # leaves it to the family.
    own = (
        member is not None
        and renews(member.memberships, today) is not None
        and not RoleService.is_answered_for(person)
        and not RoleService.ROLES_WITH_UI.isdisjoint(
            RoleService.get_available_roles(person),
        )
    )

    if own:
        return _Wanted(account.tax_code, None)

    parent = person.parent_profile
    children = sorted(
        (
            relationship.child
            for relationship in (parent.children_relationships if parent else [])
            if relationship.child.member_profile is not None
            and relationship.child.member_profile.student_profile is not None
            and renews(relationship.child.member_profile.memberships, today)
            is not None
        ),
        key=lambda child: (child.first_name.lower(), child.last_name.lower()),
    )

    if not children:
        return None

    return _Wanted(account.tax_code, children[0].tax_code)


def _midnight(day: date, now: datetime) -> datetime:
    return datetime.combine(day, time(0), tzinfo=now.tzinfo)


# The notices as they should stand now for these accounts (every reachable one by
# default): withdrawn once nothing is left to renew, told on the 1st and the 25th.
# send=False only withdraws. The caller commits, then delivers the pushes.
async def sync(
    db: AsyncSession,
    now: datetime,
    *,
    accounts: Sequence[Account] | None = None,
    send: bool = True,
) -> PushBatch:
    today = now.date()
    year = window_year(today)

    # Gone by themselves once the window closes.
    if year is None:
        return joined([])

    sending = send and today.day in _DAYS and _FROM <= now.time() < _UNTIL
    owners = None if accounts is None else [account.tax_code for account in accounts]
    query = select(Notification).where(
        Notification.kind == _KIND,
        Notification.calendar_date >= date(year, 1, 1),
    )

    if owners is not None:
        query = query.where(Notification.account_tax_code.in_(owners))

    rows = list(await db.scalars(query))
    live = [row for row in rows if row.withdrawn_at is None]

    if not live and not sending:
        return joined([])

    readers = (
        list(accounts) if accounts is not None else await reachable_identities(db)
    )
    wanted = {
        item.account: item
        for item in (_wanted(account, today) for account in readers)
        if item is not None
    }
    day = date(year, 1, today.day)
    told = {row.account_tax_code for row in rows if row.calendar_date == day}
    gone: list[Notification] = []

    for row in live:
        item = wanted.get(row.account_tax_code)

        # Renewed; or told again today, the older notice gives way.
        if item is None or (sending and row.calendar_date != day):
            row.withdrawn_at = now
            gone.append(row)

            continue

        # One child renewed, another not yet: the tap opens that one.
        row.pupil_tax_code = item.pupil

    await db.flush()
    batches = [await dismissals(db, [row for row in gone if row.read_at is None])]

    if sending:
        ends = _midnight(last_day(year) + timedelta(days=1), now)
        by_pupil: dict[str | None, list[str]] = {}

        for item in wanted.values():
            if item.account not in told:
                by_pupil.setdefault(item.pupil, []).append(item.account)

        for pupil, tax_codes in by_pupil.items():
            batches.append(
                await notify(
                    db,
                    tax_codes,
                    kind=_KIND,
                    title=_TITLE,
                    body=_BODY,
                    calendar=day,
                    expires_at=ends,
                    pupil_tax_code=pupil,
                ),
            )

    return joined(batches)


async def _accounts_of(db: AsyncSession, tax_code: str) -> list[Account]:
    parents = await db.scalars(
        select(ParentalResponsibility.parent_tax_code).where(
            ParentalResponsibility.child_tax_code == tax_code,
        )
    )
    repository = IdentityRepository(db)
    found: list[Account] = []

    for code in dict.fromkeys([tax_code, *parents]):
        account = await repository.get_account_identity(code)

        if account is not None and is_reachable(account):
            found.append(account)

    return found


# After a renewal: the member's and their parents' notices go at once. Apart in a
# savepoint, so a failure never undoes the payment; the pushes go with the
# caller's queued ones.
async def after_renewal(db: AsyncSession, tax_code: str, now: datetime) -> None:
    if window_year(now.date()) is None:
        return

    try:
        async with db.begin_nested():
            batch = await sync(
                db,
                now,
                accounts=await _accounts_of(db, tax_code),
                send=False,
            )

    except Exception:
        logger.exception("Renewal of %s recorded, notices not updated", tax_code)

        return

    push.queue(db, batch)

