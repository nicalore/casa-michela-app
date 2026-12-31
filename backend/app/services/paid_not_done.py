from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from datetime import date, datetime

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.member import PaymentMethodEnum
from app.models.payment_balance import PaymentBalance
from app.models.student_payment import (
    HoursKindEnum,
    StudentPayment,
    StudentPaymentBand,
    StudentPaymentKindEnum,
)
from app.services.accounting_lock import lock_account
from app.services.payment_balances import balances_after
from app.services.student_payments import (
    LeftHours,
    PupilAccount,
    band_unit,
    hour_cents,
    student_payment_status,
)


# What a payment of hours loses with some of them. The balance still owed shrinks
# first: only money already paid stays, as hours ahead.
@dataclass(frozen=True)
class _Loss:
    off_balance_cents: int
    left_cents: int
    left_minutes: int


def _loss(payment: StudentPayment, total: int, off: int, owed_cents: int) -> _Loss:
    price = payment.price_cents
    rate = payment.cents_per_hour or 0

    if off >= total:
        worth = price
    elif price == hour_cents(total, rate):
        worth = price - hour_cents(total - off, rate)
    else:
        # Lessons at more than one rate: each minute its share of the price.
        worth = price * off // total

    off_balance = min(worth, owed_cents)
    left = worth - off_balance

    return _Loss(
        off_balance,
        left,
        off if off_balance == 0 else off * left // worth,
    )


def _is_weekend(payment: StudentPayment) -> bool:
    return payment.hours_kind == HoursKindEnum.WEEKEND_ONLINE


def left_hours(account: PupilAccount, day: date, band: str, minutes: int) -> LeftHours:
    """What would stay ahead of the hours paid for the band, confirmed with these
    minutes."""
    unit = band_unit(day, band)
    surplus = account.settled.get(unit, 0) - minutes

    if surplus <= 0:
        return LeftHours()

    payments = {item.id: item for item in account.payments}
    totals: dict[int, int] = {}

    for share in account.shares:
        totals[share.payment_id] = totals.get(share.payment_id, 0) + share.minutes

    left = 0
    weekend = False

    # The last paid goes first, as when the band is confirmed.
    for share in sorted(account.shares, key=lambda item: -item.payment_id):
        if share.lesson.id != unit or surplus <= 0:
            continue

        payment = payments[share.payment_id]
        off = min(surplus, share.minutes)
        surplus -= off
        owed = account.owed.get(payment.id, 0)
        left += _loss(payment, totals[payment.id], off, owed).left_minutes
        weekend = weekend or _is_weekend(payment)

    return LeftHours(left, weekend)


async def paid_for_band(db: AsyncSession, day: date, band: str) -> list[str]:
    """The pupils with hours paid for the band, whatever the calendar says now."""
    rows = await db.scalars(
        select(StudentPayment.student_tax_code)
        .join(StudentPaymentBand, StudentPaymentBand.payment_id == StudentPayment.id)
        .where(StudentPaymentBand.date == day, StudentPaymentBand.band == band)
        .distinct(),
    )

    return sorted(rows)


async def paid_bands(
    db: AsyncSession,
    start: date,
    end: date,
) -> set[tuple[date, str]]:
    """The bands somebody has paid hours for, within [start, end)."""
    rows = await db.execute(
        select(StudentPaymentBand.date, StudentPaymentBand.band)
        .where(StudentPaymentBand.date >= start, StudentPaymentBand.date < end)
        .distinct(),
    )

    return set(rows.tuples())


async def leave_ahead(
    db: AsyncSession,
    day: date,
    band: str,
    done: Mapping[str, int],
    now: datetime,
) -> None:
    """The band confirmed: the hours paid for it and not done become hours ahead.

    done: the minutes each pupil was confirmed with.
    """
    for tax_code in await paid_for_band(db, day, band):
        await lock_account(db, tax_code)
        paid = await _paid_here(db, tax_code, day, band)
        surplus = sum(row.minutes for row, _ in paid) - done.get(tax_code, 0)

        if surplus <= 0:
            continue

        current = (await student_payment_status(db, tax_code, now)).status

        # The last paid goes first.
        for row, payment in paid:
            # Hours ahead hang on a tariff, but for those online at the weekend.
            if current is None and not _is_weekend(payment):
                continue

            off = min(surplus, row.minutes)

            if off > 0:
                surplus -= off
                tariff_id = None if current is None else current.tariff.id
                await _take_off(db, payment, row, off, tariff_id)


async def _paid_here(
    db: AsyncSession,
    tax_code: str,
    day: date,
    band: str,
) -> Sequence[tuple[StudentPaymentBand, StudentPayment]]:
    rows = await db.execute(
        select(StudentPaymentBand, StudentPayment)
        .join(StudentPayment, StudentPayment.id == StudentPaymentBand.payment_id)
        .where(
            StudentPayment.student_tax_code == tax_code,
            StudentPaymentBand.date == day,
            StudentPaymentBand.band == band,
        )
        .order_by(StudentPayment.id.desc()),
    )

    return rows.tuples().all()


# Money with a day and a way of its own: the payment's, or that of a balance of it.
@dataclass(frozen=True)
class _Money:
    cents: int
    paid_on: date | None
    method: PaymentMethodEnum | None
    method_other: str | None
    online_payment_id: int | None


def _money(source: StudentPayment | PaymentBalance, cents: int) -> _Money:
    return _Money(
        cents,
        source.paid_on,
        source.payment_method,
        source.payment_method_other,
        source.online_payment_id,
    )


async def _take_off(
    db: AsyncSession,
    payment: StudentPayment,
    row: StudentPaymentBand,
    off: int,
    tariff_id: int | None,
) -> None:
    minutes = await db.scalars(
        select(StudentPaymentBand.minutes).where(
            StudentPaymentBand.payment_id == payment.id,
        ),
    )
    total = sum(minutes)
    chain = await balances_after(db, payment_id=payment.id)
    owed = chain[-1].amount_cents if chain and chain[-1].paid_on is None else 0
    loss = _loss(payment, total, off, owed)
    rate = payment.cents_per_hour or payment.price_cents * 60 // total
    day, band = row.date, row.band

    if row.minutes == off:
        await db.delete(row)
    else:
        row.minutes -= off

    taken = await _take_money(db, payment, chain, loss)
    # Nothing is left of the payment but the hours ahead: it becomes them.
    becomes = taken.pop() if off == total and taken else None
    weekend = _is_weekend(payment)
    ahead = _Ahead(
        payment.student_tax_code,
        weekend,
        None if weekend else tariff_id,
        rate,
        day,
        band,
    )
    shares = _shares(
        loss.left_minutes,
        [money.cents for money in taken] + ([becomes.cents] if becomes else []),
    )

    for money, share in zip(taken, shares, strict=False):
        await _add_ahead(db, ahead, money, share)

    if becomes is not None:
        await _become_ahead(db, payment, ahead, becomes, shares[-1])

    await db.flush()


# The hours not done come off the balance still owed, then off the money paid, the
# last first.
async def _take_money(
    db: AsyncSession,
    payment: StudentPayment,
    chain: Sequence[PaymentBalance],
    loss: _Loss,
) -> list[_Money]:
    left = loss.left_cents
    taken: list[_Money] = []
    # Still owed after a balance: nothing past the last one.
    rest = 0

    for balance in reversed(chain):
        paid = balance.paid_on is not None
        cents = balance.cash_cents if paid else balance.amount_cents
        off = min(left, cents) if paid else loss.off_balance_cents

        if paid and off:
            left -= off
            taken.append(_money(balance, off))

        cents -= off

        if cents == 0:
            # The one it is left of goes after it.
            await db.delete(balance)
            await db.flush()
            continue

        balance.paid_cents = cents if paid and rest else None
        balance.amount_cents = cents + rest
        rest += cents

    if left:
        taken.append(_money(payment, left))

    # Whole gone, its money stays on it as hours ahead.
    kept = payment.amount_cents - left or payment.amount_cents
    payment.whole_cents = kept + rest if rest else None
    payment.amount_cents = kept

    return taken


# The minutes each sum pays for, all of them in the end.
def _shares(minutes: int, cents: Sequence[int]) -> list[int]:
    found: list[int] = []
    paid = 0
    given = 0

    for part in cents:
        paid += part
        reached = minutes * paid // sum(cents)
        found.append(reached - given)
        given = reached

    return found


@dataclass(frozen=True)
class _Ahead:
    tax_code: str
    weekend: bool
    tariff_id: int | None
    cents_per_hour: int
    day: date
    band: str

    @property
    def kind(self) -> StudentPaymentKindEnum:
        if self.weekend:
            return StudentPaymentKindEnum.WEEKEND_AHEAD

        return StudentPaymentKindEnum.AHEAD


# Left by the band before, of the same money: the two are one.
async def _same(
    db: AsyncSession,
    ahead: _Ahead,
    money: _Money,
) -> StudentPayment | None:
    rows = await db.scalars(
        select(StudentPayment).where(
            StudentPayment.student_tax_code == ahead.tax_code,
            StudentPayment.kind == ahead.kind,
            StudentPayment.left_day == ahead.day,
            StudentPayment.left_band == ahead.band,
            StudentPayment.tariff_id.is_not_distinct_from(ahead.tariff_id),
            StudentPayment.cents_per_hour == ahead.cents_per_hour,
            StudentPayment.paid_on == money.paid_on,
            StudentPayment.payment_method == money.method,
            StudentPayment.payment_method_other.is_not_distinct_from(
                money.method_other,
            ),
            StudentPayment.online_payment_id.is_not_distinct_from(
                money.online_payment_id,
            ),
        ),
    )

    return rows.first()


async def _add_ahead(
    db: AsyncSession,
    ahead: _Ahead,
    money: _Money,
    minutes: int,
) -> None:
    same = await _same(db, ahead, money)

    if same is not None:
        same.ahead_minutes = (same.ahead_minutes or 0) + minutes
        same.amount_cents += money.cents
        return

    db.add(
        StudentPayment(
            student_tax_code=ahead.tax_code,
            kind=ahead.kind,
            tariff_id=ahead.tariff_id,
            ahead_minutes=max(minutes, 1),
            cents_per_hour=ahead.cents_per_hour,
            amount_cents=money.cents,
            paid_on=money.paid_on,
            payment_method=money.method,
            payment_method_other=money.method_other,
            online_payment_id=money.online_payment_id,
            left_day=ahead.day,
            left_band=ahead.band,
        ),
    )


async def _become_ahead(
    db: AsyncSession,
    payment: StudentPayment,
    ahead: _Ahead,
    money: _Money,
    minutes: int,
) -> None:
    same = await _same(db, ahead, money)
    minutes = max(minutes, 1)

    if same is not None:
        minutes += same.ahead_minutes or 0
        payment.amount_cents += same.amount_cents
        await db.delete(same)

    payment.kind = ahead.kind
    payment.hours_kind = None
    payment.tariff_id = ahead.tariff_id
    payment.cents_per_hour = ahead.cents_per_hour
    payment.ahead_minutes = minutes
    payment.left_day = ahead.day
    payment.left_band = ahead.band
