import logging
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta
from typing import Final

from sqlalchemy import and_, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.labels import month_name
from app.models.account import Account
from app.models.notification import Notification, NotificationKindEnum
from app.models.student_payment import HoursKindEnum
from app.models.student_tariff import TariffKindEnum
from app.services import push
from app.services.bilingual import Bilingual, by_count
from app.services.booking_notifications import family_readers
from app.services.enrollment_spans import EnrolledSpan, enrolled_days
from app.services.notifications import (
    dismissals,
    languages_of,
    notify,
    reachable_identities,
    sentence,
    worded,
)
from app.services.opening_state import collaborating as collaborating_pupils
from app.services.push import PushBatch, joined
from app.services.role_service import RoleService
from app.services.student_payments import PaymentStatus, pupil_books
from app.services.worked_hours import month_after

logger = logging.getLogger("renewal-reminders")

# Before the end: «Rinnovo in anticipo».
_RENEWAL: Final[NotificationKindEnum] = NotificationKindEnum.RENEWAL_REMINDER

# Once it has ended, and hours due: one switch for the three.
_PAYMENT: Final[NotificationKindEnum] = NotificationKindEnum.PAYMENT_REMINDER

# His texts: parents read the child's name, the pupil none.
_PACKAGE_TITLE: Final[Bilingual] = Bilingual(
    "Mancano meno di 2 ore alla fine del pacchetto di {name}",
    "Less than 2 hours left before the end of {name}'s package",
)
_OWN_PACKAGE_TITLE: Final[Bilingual] = Bilingual(
    "Mancano meno di 2 ore alla fine del pacchetto",
    "Less than 2 hours left before the end of the package",
)
_PACKAGE_BODY: Final[Bilingual] = Bilingual(
    "Puoi rinnovarlo recandoti in Associazione o direttamente dall'app",
    "You can renew it by going to the Association or directly in the app",
)
_MONTH_TITLE: Final[Bilingual] = Bilingual(
    "Manca poco alla fine del mese",
    "The month is almost over",
)
_MONTH_BODY: Final[Bilingual] = Bilingual(
    "Puoi rinnovare la quota recandoti in Associazione o direttamente dall'app",
    "You can renew the fee by going to the Association or directly in the app",
)
# Parents read the names of the children still to renew.
_CHILD_MONTH_BODY: Final[Bilingual] = Bilingual(
    "Puoi rinnovare la quota di {name} recandoti in Associazione o direttamente "
    "dall'app",
    "You can renew the fee for {name} by going to the Association or directly in "
    "the app",
)
_CHILDREN_MONTH_BODY: Final[Bilingual] = Bilingual(
    "Puoi rinnovare le quote di {name} recandoti in Associazione o direttamente "
    "dall'app",
    "You can renew the fees for {name} by going to the Association or directly in "
    "the app",
)
_ENDED_TITLE: Final[Bilingual] = Bilingual(
    "Il pacchetto di {name} è esaurito",
    "{name}'s package is used up",
)
_OWN_ENDED_TITLE: Final[Bilingual] = Bilingual(
    "Il pacchetto è esaurito",
    "The package is used up",
)
_NEW_MONTH_TITLE: Final[Bilingual] = Bilingual(
    "È iniziato un nuovo mese",
    "A new month has begun",
)
_HOURS_TITLE: Final[Bilingual] = Bilingual(
    "{name} ha {hours} di lezione da pagare",
    "{name} has {hours} of lessons due",
)
_OWN_HOURS_TITLE: Final[Bilingual] = Bilingual(
    "Hai {hours} di lezione da pagare",
    "You have {hours} of lessons due",
)
# «Le» agrees with the last unit: «1h» la, «2h» le, «1h 30m» li.
_HOURS_BODY: Final[Bilingual] = Bilingual(
    "Puoi saldar{them} recandoti in Associazione o direttamente dall'app",
    "You can settle {them} by going to the Association or directly in the app",
)

# A package or a month's fee not renewed while the lessons go on.
_STILL_PACKAGE_TITLE: Final[Bilingual] = Bilingual(
    "Il pacchetto di {name} è ancora da rinnovare",
    "{name}'s package is still to be renewed",
)
_OWN_STILL_PACKAGE_TITLE: Final[Bilingual] = Bilingual(
    "Il pacchetto è ancora da rinnovare",
    "The package is still to be renewed",
)
_STILL_PACKAGE_BODY: Final[Bilingual] = Bilingual(
    "Ore svolte con pacchetto esaurito: {hours}. Puoi rinnovarlo recandoti in "
    "Associazione o direttamente dall'app",
    "Hours done with the package used up: {hours}. You can renew it by going to the "
    "Association or directly in the app",
)
# By how many months are to pay: one, or several.
_STILL_FEE_TITLES: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "La quota di {month} di {name} è ancora da pagare",
        "{name}'s {month} fee is still due",
    ),
    Bilingual(
        "Le quote di {month} di {name} sono ancora da pagare",
        "{name}'s {month} fees are still due",
    ),
)
_OWN_STILL_FEE_TITLES: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "La quota di {month} è ancora da pagare",
        "The {month} fee is still due",
    ),
    Bilingual(
        "Le quote di {month} sono ancora da pagare",
        "The {month} fees are still due",
    ),
)
_STILL_FEE_BODIES: Final[tuple[Bilingual, Bilingual]] = (
    Bilingual(
        "Puoi pagarla recandoti in Associazione o direttamente dall'app",
        "You can pay it by going to the Association or directly in the app",
    ),
    Bilingual(
        "Puoi pagarle recandoti in Associazione o direttamente dall'app",
        "You can pay them by going to the Association or directly in the app",
    ),
)

# Marks a renewal still due among the reminders without a package or a month.
_RENEWAL_KEY: Final[str] = "renewal"

# Told when what is left of the package falls under two hours.
_PACKAGE_LEFT: Final[int] = 120

# Told from the month's third-last day, at ten.
_MONTH_DAYS: Final[int] = 3
_MONTH_AT: Final[time] = time(10)

# A package used up longer ago is no news: nothing is told of it.
_ENDED_FRESH: Final[int] = 7

# Hours to pay: by the hour, online at the weekend. Those past a package or without
# a fee wait for the renewal, which has its own reminder.
_DUE_LINES: Final[frozenset[HoursKindEnum]] = frozenset(
    {HoursKindEnum.HOURLY, HoursKindEnum.WEEKEND_ONLINE},
)

# Hours still due and none new: told again a week after the last time.
_REMIND_EVERY: Final[timedelta] = timedelta(days=7)

# Nothing is sent at night: what falls due then waits for the morning.
_DAY_STARTS: Final[time] = time(8)
_DAY_ENDS: Final[time] = time(21)

# Kind, account, package, month, and, for what has neither (hours due, a renewal
# still due), the pupil and whether it is the renewal.
_Key = tuple[NotificationKindEnum, str, int | None, date | None, str | None, bool]


@dataclass(frozen=True)
class _Wanted:
    kind: NotificationKindEnum
    account: str
    pupil: str
    title: Bilingual
    body: Bilingual
    package_id: int | None = None
    month: date | None = None
    ends: datetime | None = None
    # Whether it may be told now, the night apart; once told it holds while due.
    sendable: bool = True
    # Hours due, or done without a renewal: their lessons, so new ones are told again.
    lessons: frozenset[int] = frozenset()
    # Hours done without a renewal, rather than hours due.
    renewal: bool = False

    @property
    def key(self) -> _Key:
        hours = self.package_id is None and self.month is None

        return (
            self.kind,
            self.account,
            self.package_id,
            self.month,
            self.pupil if hours else None,
            self.renewal,
        )


def _hours_due_row(row: Notification) -> bool:
    return (
        row.kind == _PAYMENT
        and row.student_payment_id is None
        and row.calendar_date is None
    )


# Hours due, a renewal still due and a package used up are told by episodes: one
# ends (expires_at set)
# when paid, renewed or no longer due, and the next one is news, even deleted.
def _episode_row(row: Notification) -> bool:
    return row.kind == _PAYMENT and row.calendar_date is None


def _key(row: Notification) -> _Key:
    return (
        row.kind,
        row.account_tax_code,
        row.student_payment_id,
        row.calendar_date,
        row.pupil_tax_code if _hours_due_row(row) else None,
        _RENEWAL_KEY in (row.known or {}),
    )


# The renewal the pupil's lessons go on without: the package's hours, or the months.
def _still_due(
    name: str | None,
    minutes: int,
    months: Sequence[date],
) -> tuple[Bilingual, Bilingual]:
    said = {} if name is None else {"name": name}

    if not months:
        title = _OWN_STILL_PACKAGE_TITLE if name is None else _STILL_PACKAGE_TITLE

        return (
            title.format(**said),
            _STILL_PACKAGE_BODY.format(hours=_minutes_said(minutes)),
        )

    titles = by_count(
        _OWN_STILL_FEE_TITLES if name is None else _STILL_FEE_TITLES,
        len(months),
    )

    def filled(language: str, conjunction: str) -> str:
        names = [month_name(month.month, language) for month in months]
        listed = (
            names[0]
            if len(names) == 1
            else f"{', '.join(names[:-1])} {conjunction} {names[-1]}"
        )

        return titles.to(language).format(month=listed, **said)

    return (
        Bilingual(filled("it", "e"), filled("en", "and")),
        by_count(_STILL_FEE_BODIES, len(months)),
    )


def _named(text: Bilingual, name: str) -> Bilingual:
    return Bilingual(text.to("it").format(name=name), text.to("en").format(name=name))


# «Anna, Luca e Marco», «Anna, Luca and Marco».
def _listed(text: Bilingual, names: Sequence[str]) -> Bilingual:
    def joined(conjunction: str) -> str:
        if len(names) == 1:
            return names[0]

        return f"{', '.join(names[:-1])} {conjunction} {names[-1]}"

    return Bilingual(
        text.to("it").format(name=joined("e")),
        text.to("en").format(name=joined("and")),
    )


# The pupil alone reads no name; a parent the children still to renew.
def _month_body(names: Sequence[str]) -> Bilingual:
    if not names:
        return _MONTH_BODY

    return _listed(
        _CHILD_MONTH_BODY if len(names) == 1 else _CHILDREN_MONTH_BODY,
        names,
    )


# «4h 45m», «45m», «2h» like formatMinutes in the app, never broken across lines.
def _minutes_said(minutes: int) -> str:
    hours, rest = divmod(minutes, 60)

    if not hours:
        return f"{rest}m"

    return f"{hours}h {rest}m" if rest else f"{hours}h"


def _hours_title(name: str | None, minutes: int) -> Bilingual:
    said = _minutes_said(minutes)

    if name is None:
        return Bilingual(
            _OWN_HOURS_TITLE.to("it").format(hours=said),
            _OWN_HOURS_TITLE.to("en").format(hours=said),
        )

    return Bilingual(
        _HOURS_TITLE.to("it").format(name=name, hours=said),
        _HOURS_TITLE.to("en").format(name=name, hours=said),
    )


def _hours_body(minutes: int) -> Bilingual:
    if minutes % 60:
        them = ("li", "them")
    elif minutes == 60:
        them = ("la", "it")
    else:
        them = ("le", "them")

    return Bilingual(
        _HOURS_BODY.to("it").format(them=them[0]),
        _HOURS_BODY.to("en").format(them=them[1]),
    )


# Hours due told again: lessons not told yet, or a week since the last time.
def _due_again(row: Notification, item: _Wanted, now: datetime) -> bool:
    if item.lessons - set(row.item_ids or ()):
        return True

    return row.created_at <= now - _REMIND_EVERY


def _midnight(day: date, now: datetime) -> datetime:
    return datetime.combine(day, time(0), tzinfo=now.tzinfo)


# The pupils an account pays for: a parent's enrolled children by first name, and
# the account's own pupil when nobody answers for them, without a name.
def _paid_by(account: Account) -> dict[str, str | None]:
    person = account.person
    paid: dict[str, str | None] = {}
    parent = person.parent_profile
    children = RoleService.pupil_children_tax_codes(person)

    if parent is not None:
        for row in parent.children_relationships:
            if row.child_tax_code in children:
                paid[row.child_tax_code] = row.child.first_name

    if "STUDENT" in RoleService.get_available_roles(
        person,
    ) and not RoleService.is_answered_for(person):
        paid[account.tax_code] = None

    return paid


# The running package with under two hours left, nothing bought or changed after it.
def _package_ending(status: PaymentStatus, today: date) -> int | None:
    package = status.package

    if (
        status.tariff.kind != TariffKindEnum.PACKAGE
        or status.queued is not None
        or status.started_on > today
        or package is None
        or not package.running
    ):
        return None

    left = package.hours * 60 - package.used_minutes

    return package.payment_id if left < _PACKAGE_LEFT else None


# In the month's last three days: the next month, when its fee is not bought yet,
# none before it is to pay, no change waits and the pupil is still enrolled in it.
def _month_to_renew(
    status: PaymentStatus,
    spans: Sequence[EnrolledSpan],
    today: date,
) -> date | None:
    after = month_after(today.replace(day=1))

    if (
        (after - today).days > _MONTH_DAYS
        or status.tariff.kind != TariffKindEnum.MONTHLY
        or status.queued is not None
        or status.fees_due
        or status.started_on > today
        or enrolled_days(spans, after, month_after(after)) == 0
    ):
        return None

    return after


# The last package used up, nothing bought or changed after it: its id, and
# whether it ran out recently enough to be told.
def _package_used_up(status: PaymentStatus, today: date) -> tuple[int, bool] | None:
    package = status.package

    if (
        status.tariff.kind != TariffKindEnum.PACKAGE
        or status.state != "RENEW"
        or status.queued is not None
        or status.started_on > today
        or package is None
        or package.running
        or package.payment_id is None
    ):
        return None

    fresh = (
        package.ended_on is not None
        and (today - package.ended_on).days <= _ENDED_FRESH
    )

    return package.payment_id, fresh


# This month's fee not bought while the pupil is enrolled in it: the month.
def _month_unpaid(status: PaymentStatus, today: date) -> date | None:
    month = today.replace(day=1)

    if status.tariff.kind != TariffKindEnum.MONTHLY or month not in status.fees_due:
        return None

    return month


# Hours done past the package or without the month's fee, and whether to tell of
# them: a package that just ended has its own notice, until a lesson of another day
# or a week later.
def _renewal_missed(
    status: PaymentStatus,
    today: date,
) -> tuple[int, frozenset[int], bool]:
    package = status.package
    ended = None if package is None else package.ended_on

    return (
        sum(part.minutes for part in status.over),
        frozenset(part.lesson_id for part in status.over),
        status.queued != "CHANGE"
        and (
            ended is None
            or (today - ended).days >= _ENDED_FRESH
            or any(part.day > ended for part in status.over)
        ),
    )


# The hours still to pay, in minutes, and the lessons they come from.
def _hours_due(status: PaymentStatus) -> tuple[int, frozenset[int]]:
    parts = [
        part
        for line in status.lines
        if line.kind in _DUE_LINES
        for part in line.parts
    ]

    return (
        sum(part.minutes for part in parts),
        frozenset(part.lesson_id for part in parts),
    )


@dataclass
class _PupilState:
    ending: int | None = None
    to_renew: date | None = None
    used_up: tuple[int, bool] | None = None
    unpaid: date | None = None
    due_minutes: int = 0
    due_lessons: frozenset[int] = frozenset()
    # Done without the renewal: minutes, lessons and the months to pay.
    missed_minutes: int = 0
    missed_lessons: frozenset[int] = frozenset()
    missed_months: tuple[date, ...] = ()


# One per account for the month, naming the children; its tap opens the first.
def _month_wanted(
    kind: NotificationKindEnum,
    account: str,
    pupils: dict[str, str | None],
    months: dict[str, date],
    title: Bilingual,
    now: datetime,
    sendable: bool,
) -> _Wanted | None:
    due = sorted(
        (pupil for pupil in pupils if pupil in months),
        key=lambda pupil: (pupils[pupil] or "").casefold(),
    )

    if not due:
        return None

    month = months[due[0]]

    return _Wanted(
        kind,
        account,
        due[0],
        title,
        _month_body([name for pupil in due if (name := pupils[pupil])]),
        month=month,
        ends=_midnight(
            month if kind == _RENEWAL else month_after(month),
            now,
        ),
        sendable=sendable,
    )


async def _wanted(
    db: AsyncSession,
    accounts: Sequence[Account],
    now: datetime,
) -> list[_Wanted]:
    paid = {account.tax_code: _paid_by(account) for account in accounts}
    books = await pupil_books(
        db,
        sorted({pupil for pupils in paid.values() for pupil in pupils}),
        now,
    )
    today = now.date()
    states: dict[str, _PupilState] = {}
    collaborating = await collaborating_pupils(db, list(books))

    for pupil, found in books.items():
        status = None if found.pending else found.status(today)

        if status is None:
            continue

        minutes, lessons = _hours_due(status)

        # Not collaborating, or the rate to agree: only what is owed is told.
        if pupil not in collaborating or found.agree_from is not None:
            states[pupil] = _PupilState(due_minutes=minutes, due_lessons=lessons)
            continue

        missed, missed_lessons, tell = _renewal_missed(status, today)
        still = missed > 0 and tell
        states[pupil] = _PupilState(
            ending=_package_ending(status, today),
            to_renew=_month_to_renew(status, found.spans, today),
            # Lessons gone on without it: the reminder below takes its place.
            used_up=None if still else _package_used_up(status, today),
            unpaid=_month_unpaid(status, today),
            due_minutes=minutes,
            due_lessons=lessons,
            missed_minutes=missed if still else 0,
            missed_lessons=missed_lessons,
            missed_months=tuple(status.fees_due),
        )

    renew_from = datetime.combine(
        month_after(today.replace(day=1)) - timedelta(days=_MONTH_DAYS),
        _MONTH_AT,
        tzinfo=now.tzinfo,
    )
    wanted: list[_Wanted] = []

    for account, pupils in paid.items():
        for pupil, name in pupils.items():
            state = states.get(pupil)

            if state is None:
                continue

            if state.ending is not None:
                wanted.append(
                    _Wanted(
                        _RENEWAL,
                        account,
                        pupil,
                        _OWN_PACKAGE_TITLE
                        if name is None
                        else _named(_PACKAGE_TITLE, name),
                        _PACKAGE_BODY,
                        package_id=state.ending,
                    ),
                )

            if state.used_up is not None:
                package_id, fresh = state.used_up
                wanted.append(
                    _Wanted(
                        _PAYMENT,
                        account,
                        pupil,
                        _OWN_ENDED_TITLE
                        if name is None
                        else _named(_ENDED_TITLE, name),
                        _PACKAGE_BODY,
                        package_id=package_id,
                        sendable=fresh,
                    ),
                )

            if state.missed_minutes:
                title, body = _still_due(
                    name,
                    state.missed_minutes,
                    state.missed_months,
                )
                wanted.append(
                    _Wanted(
                        _PAYMENT,
                        account,
                        pupil,
                        title,
                        body,
                        lessons=state.missed_lessons,
                        renewal=True,
                    ),
                )

            if state.due_minutes:
                wanted.append(
                    _Wanted(
                        _PAYMENT,
                        account,
                        pupil,
                        _hours_title(name, state.due_minutes),
                        _hours_body(state.due_minutes),
                        lessons=state.due_lessons,
                    ),
                )

        for item in (
            _month_wanted(
                _RENEWAL,
                account,
                pupils,
                {
                    pupil: state.to_renew
                    for pupil, state in states.items()
                    if state.to_renew is not None
                },
                _MONTH_TITLE,
                now,
                now >= renew_from,
            ),
            # Told on the first day of the month, from ten.
            _month_wanted(
                _PAYMENT,
                account,
                pupils,
                {
                    pupil: state.unpaid
                    for pupil, state in states.items()
                    if state.unpaid is not None
                },
                _NEW_MONTH_TITLE,
                now,
                today.day == 1 and now.time() >= _MONTH_AT,
            ),
        ):
            if item is not None:
                wanted.append(item)

    return wanted


# The reminders as they should stand now for these accounts (every reachable one
# by default): new ones told, those no longer due withdrawn, the others reworded.
# send=False only withdraws. The caller commits, then delivers the pushes.
async def sync(
    db: AsyncSession,
    now: datetime,
    *,
    accounts: Sequence[Account] | None = None,
    send: bool = True,
) -> PushBatch:
    if accounts is None:
        readers = await reachable_identities(db)
    else:
        readers = list(accounts)

    if not readers:
        return joined([])

    wanted = await _wanted(db, readers, now)
    by_key = {item.key: item for item in wanted}
    packages = [item.package_id for item in wanted if item.package_id is not None]
    months = [item.month for item in wanted if item.month is not None]
    rows = list(
        await db.scalars(
            select(Notification).where(
                Notification.kind.in_([_RENEWAL, _PAYMENT]),
                Notification.account_tax_code.in_(
                    [account.tax_code for account in readers],
                ),
                or_(
                    Notification.withdrawn_at.is_(None),
                    Notification.student_payment_id.in_(packages),
                    Notification.calendar_date.in_(months),
                    # Episodes not over yet, deleted or not.
                    and_(
                        Notification.kind == _PAYMENT,
                        Notification.calendar_date.is_(None),
                        Notification.expires_at.is_(None),
                    ),
                ),
            ),
        )
    )
    live = [row for row in rows if row.withdrawn_at is None]
    languages = await languages_of(db, [row.account_tax_code for row in live])
    sending = send and _DAY_STARTS <= now.time() < _DAY_ENDS
    gone: list[Notification] = []

    for row in rows:
        item = by_key.get(_key(row))
        open_episode = _episode_row(row) and row.expires_at is None
        hours_again = (
            open_episode
            and _hours_due_row(row)
            and sending
            and item is not None
            and _due_again(row, item, now)
        )

        # Paid, renewed, or due again: this notice is over, the next one is news.
        if item is None or hours_again:
            if open_episode:
                row.expires_at = func.now()

            if row.withdrawn_at is None:
                row.withdrawn_at = func.now()
                gone.append(row)

            continue

        if row.withdrawn_at is not None:
            continue

        # A child renewed, another not yet: the tap opens that one, the text
        # names only those left; hours due count what is left.
        language = languages.get(row.account_tax_code)
        row.pupil_tax_code = item.pupil
        row.title = worded(item.title, language)
        row.body = sentence(worded(item.body, language))

    # Months and packages running low are told once; episodes until they are
    # over, so a reader who deleted one hears again only of the next.
    told = {
        _key(row)
        for row in rows
        if not _episode_row(row) or row.expires_at is None
    }
    # A package used up again after an episode over is news however long ago.
    again = {
        _key(row)
        for row in rows
        if _episode_row(row)
        and row.student_payment_id is not None
        and row.expires_at is not None
    }
    await db.flush()
    batches = [await dismissals(db, [row for row in gone if row.read_at is None])]

    if sending:
        for item in wanted:
            if item.key in told or not (item.sendable or item.key in again):
                continue

            batches.append(
                await notify(
                    db,
                    [item.account],
                    kind=item.kind,
                    title=item.title,
                    body=item.body,
                    calendar=item.month,
                    expires_at=item.ends,
                    pupil_tax_code=item.pupil,
                    student_payment_id=item.package_id,
                    item_ids=sorted(item.lessons) if item.lessons else None,
                    known={_RENEWAL_KEY: True} if item.renewal else None,
                ),
            )

    return joined(batches)


# After a payment: what it renewed or paid leaves the reminders of the pupil's
# family at once; new ones are left to the sweep. Apart in a savepoint, so a
# failure never undoes the payment; the pushes go with the caller's queued ones.
async def after_payment(db: AsyncSession, tax_code: str, now: datetime) -> None:
    try:
        async with db.begin_nested():
            batch = await sync(
                db,
                now,
                accounts=await family_readers(db, tax_code),
                send=False,
            )

    except Exception:
        logger.exception("Payment of %s recorded, reminders not updated", tax_code)

        return

    push.queue(db, batch)
