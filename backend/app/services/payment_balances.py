from collections import defaultdict
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date
from typing import Final

from fastapi import HTTPException, status
from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.labels import ENGLISH_MONTH_NAMES, MONTH_NAMES
from app.models.member import PaymentMethodEnum
from app.models.membership_fee import MembershipFee, MembershipFeeKindEnum
from app.models.payment_balance import PaymentBalance
from app.models.student_payment import (
    HoursKindEnum,
    StudentPayment,
    StudentPaymentBand,
    StudentPaymentKindEnum,
)
from app.schemas.student_payments import PaymentData
from app.services.bilingual import Bilingual

_BALANCE_NOT_FOUND_ERROR: Final[Bilingual] = Bilingual(
    "Saldo non trovato.",
    "Balance not found.",
)
_BALANCE_PAID_ERROR: Final[Bilingual] = Bilingual(
    "Questo saldo è già pagato.",
    "This balance is already paid.",
)
_BALANCE_NOT_PAID_ERROR: Final[Bilingual] = Bilingual(
    "Questo saldo non è pagato.",
    "This balance is not paid.",
)
_PAID_IN_FUTURE_ERROR: Final[Bilingual] = Bilingual(
    "La data del pagamento è nel futuro.",
    "The payment date is in the future.",
)
_BEFORE_BALANCE_ERROR: Final[Bilingual] = Bilingual(
    "La data del pagamento non può essere precedente a quella del pagamento "
    "parziale.",
    "The payment date cannot be earlier than that of the part payment.",
)
_NOT_COVERED_ERROR: Final[Bilingual] = Bilingual(
    "L’importo pagato non copre tutte le voci spuntate.",
    "The amount paid does not cover every item ticked.",
)
_OVER_TOTAL_ERROR: Final[Bilingual] = Bilingual(
    "L’importo pagato supera il totale.",
    "The amount paid is more than the total.",
)
_FEES_WHOLE_ERROR: Final[Bilingual] = Bilingual(
    "L’importo pagato deve coprire almeno l’iscrizione e l’assicurazione.",
    "The amount paid must cover at least membership and insurance.",
)

# What a balance is of, inside its title: «Saldo delle ore svolte».
_OF_WORDS: Final[dict[str, Bilingual]] = {
    HoursKindEnum.HOURLY.value: Bilingual("delle ore svolte", "of the hours done"),
    HoursKindEnum.OVER_PACKAGE.value: Bilingual(
        "delle ore oltre il pacchetto",
        "of the hours over the package",
    ),
    HoursKindEnum.OVER_FEE.value: Bilingual(
        "delle ore oltre la quota",
        "of the hours over the fee",
    ),
    HoursKindEnum.WEEKEND_ONLINE.value: Bilingual(
        "delle ore online nel weekend",
        "of the online hours at the weekend",
    ),
}

_FEE_KINDS: Final[dict[MembershipFeeKindEnum, str]] = {
    MembershipFeeKindEnum.MEMBERSHIP: "MEMBERSHIP_FEE",
    MembershipFeeKindEnum.INSURANCE: "INSURANCE_FEE",
}

# Purchases a balance may be left of, as history rows name them.
_BOUGHT_KINDS: Final[dict[StudentPaymentKindEnum, str]] = {
    StudentPaymentKindEnum.PACKAGE: "PACKAGE",
    StudentPaymentKindEnum.MONTH: "MONTH",
    StudentPaymentKindEnum.AHEAD: "AHEAD",
    StudentPaymentKindEnum.WEEKEND_AHEAD: "WEEKEND_AHEAD",
}


@dataclass(frozen=True)
class BalanceOrigin:
    # The hours' line (HOURLY, OVER_PACKAGE, OVER_FEE, WEEKEND_ONLINE), the
    # purchase (PACKAGE, MONTH, AHEAD, WEEKEND_AHEAD) or the fee (MEMBERSHIP_FEE,
    # INSURANCE_FEE) first paid in part.
    kind: str
    year: int | None = None
    package_hours: int | None = None
    # Null for a first fee waiting for a package to end.
    month: date | None = None
    ahead_minutes: int | None = None


# As the advance's own title says them: «10 ore», «7h 30m».
def _hours_said(minutes: int) -> Bilingual:
    hours, rest = divmod(minutes, 60)

    if rest:
        said = f"{hours}h {rest}m" if hours else f"{rest}m"

        return Bilingual(said, said)

    if hours == 1:
        return Bilingual("1 ora", "1 hour")

    return Bilingual(f"{hours} ore", f"{hours} hours")


def _bought_title(origin: BalanceOrigin) -> Bilingual | None:
    if origin.kind == "PACKAGE":
        hours = origin.package_hours or 0

        if hours == 1:
            return Bilingual(
                "Saldo del pacchetto di 1 ora",
                "Balance of the package of 1 hour",
            )

        return Bilingual(
            f"Saldo del pacchetto di {hours} ore",
            f"Balance of the package of {hours} hours",
        )

    if origin.kind == "MONTH":
        if origin.month is None:
            return Bilingual(
                "Saldo della quota mensile",
                "Balance of the monthly fee",
            )

        return Bilingual(
            f"Saldo della quota di {MONTH_NAMES[origin.month.month - 1]}",
            f"Balance of the {ENGLISH_MONTH_NAMES[origin.month.month - 1]} fee",
        )

    said = _hours_said(origin.ahead_minutes or 0)

    if origin.kind == "AHEAD":
        return Bilingual(
            f"Saldo dell’anticipo di {said.it}",
            f"Balance of the advance of {said.en}",
        )

    if origin.kind == "WEEKEND_AHEAD":
        return Bilingual(
            f"Saldo dell’anticipo di {said.it} online nel weekend",
            f"Balance of the advance of {said.en} online at the weekend",
        )

    return None


def balance_title(origin: BalanceOrigin) -> Bilingual:
    bought = _bought_title(origin)

    if bought is not None:
        return bought

    if origin.kind == "MEMBERSHIP_FEE":
        return Bilingual(
            f"Saldo dell’iscrizione {origin.year}",
            f"Balance of membership {origin.year}",
        )

    if origin.kind == "INSURANCE_FEE":
        return Bilingual(
            f"Saldo dell’assicurazione {origin.year}",
            f"Balance of insurance {origin.year}",
        )

    words = _OF_WORDS.get(origin.kind, _OF_WORDS[HoursKindEnum.HOURLY.value])

    return Bilingual(f"Saldo {words.it}", f"Balance {words.en}")


def origin_of(
    balance: PaymentBalance,
    payments: dict[int, StudentPayment],
    fees: dict[int, MembershipFee],
) -> BalanceOrigin:
    if balance.fee_id is not None and balance.fee_id in fees:
        fee = fees[balance.fee_id]

        return BalanceOrigin(_FEE_KINDS[fee.kind], fee.year)

    payment = payments.get(balance.payment_id or 0)

    if payment is not None and payment.kind in _BOUGHT_KINDS:
        return BalanceOrigin(
            _BOUGHT_KINDS[payment.kind],
            package_hours=payment.package_hours,
            month=payment.month,
            ahead_minutes=payment.ahead_minutes,
        )

    kind = payment.hours_kind if payment is not None else None

    return BalanceOrigin((kind or HoursKindEnum.HOURLY).value)


async def balance_origin(db: AsyncSession, balance: PaymentBalance) -> BalanceOrigin:
    payment = (
        await db.get(StudentPayment, balance.payment_id)
        if balance.payment_id is not None
        else None
    )
    fee = (
        await db.get(MembershipFee, balance.fee_id)
        if balance.fee_id is not None
        else None
    )

    return origin_of(
        balance,
        {payment.id: payment} if payment is not None else {},
        {fee.id: fee} if fee is not None else {},
    )


# Paid in part, the rest still owed: hours and month fees.
@dataclass(frozen=True)
class PartPaid:
    # The bands of the last day a part payment of hours reached: the money paid
    # the days in order and stopped in that one.
    bands: frozenset[tuple[date, str]] = frozenset()
    # First days of the months whose fee was paid in part.
    months: frozenset[date] = frozenset()
    # Every payment a balance is still owed of: packages and hours ahead too.
    payments: frozenset[int] = frozenset()


def owed_payment_ids(
    balances: Sequence[PaymentBalance],
    day: date | None = None,
) -> set[int]:
    """Payments a balance is still owed of: at the end of [day], else now."""
    return {
        balance.payment_id
        for balance in balances
        if balance.payment_id is not None
        and (day is None or balance.recorded_on <= day)
        and (balance.paid_on is None or (day is not None and balance.paid_on > day))
    }


async def part_paid(
    db: AsyncSession,
    payments: Sequence[StudentPayment],
    balances: Sequence[PaymentBalance],
    day: date | None = None,
) -> PartPaid:
    owed = owed_payment_ids(balances, day)
    hours = [
        payment.id
        for payment in payments
        if payment.id in owed and payment.kind == StudentPaymentKindEnum.HOURS
    ]
    months = frozenset(
        payment.month
        for payment in payments
        if payment.id in owed
        and payment.kind == StudentPaymentKindEnum.MONTH
        and payment.month is not None
    )

    if not hours:
        return PartPaid(months=months, payments=frozenset(owed))

    units: dict[int, list[tuple[date, str]]] = defaultdict(list)

    for payment_id, unit_day, band in (
        await db.execute(
            select(
                StudentPaymentBand.payment_id,
                StudentPaymentBand.date,
                StudentPaymentBand.band,
            ).where(StudentPaymentBand.payment_id.in_(hours)),
        )
    ).tuples():
        units[payment_id].append((unit_day, band))

    bands: set[tuple[date, str]] = set()

    for found in units.values():
        last = max(unit_day for unit_day, _ in found)
        bands.update(unit for unit in found if unit[0] == last)

    return PartPaid(frozenset(bands), months, frozenset(owed))


async def part_paid_months(
    db: AsyncSession,
    balances: Sequence[PaymentBalance],
) -> frozenset[date]:
    """First days of the months whose fee is paid in part, the rest owed now."""
    owed = owed_payment_ids(balances)

    if not owed:
        return frozenset()

    months = await db.scalars(
        select(StudentPayment.month).where(
            StudentPayment.id.in_(owed),
            StudentPayment.kind == StudentPaymentKindEnum.MONTH,
            StudentPayment.month.is_not(None),
        ),
    )

    return frozenset(month for month in months if month is not None)


async def member_balances(db: AsyncSession, tax_code: str) -> list[PaymentBalance]:
    rows = await db.scalars(
        select(PaymentBalance)
        .where(PaymentBalance.member_tax_code == tax_code)
        .order_by(PaymentBalance.recorded_on, PaymentBalance.id),
    )

    return list(rows)


# Fees and balances still to pay, outside the hours.
def owed_cents(
    fees: Sequence[MembershipFee],
    balances: Sequence[PaymentBalance],
) -> int:
    return sum(fee.amount_cents for fee in fees if fee.paid_on is None) + sum(
        balance.amount_cents for balance in balances if balance.paid_on is None
    )


def leave_balance(
    tax_code: str,
    whole_cents: int,
    paid_cents: int,
    day: date,
    *,
    payment_id: int | None = None,
    fee_id: int | None = None,
    parent: PaymentBalance | None = None,
) -> PaymentBalance:
    """What a part payment leaves: a balance of the same item."""
    return PaymentBalance(
        member_tax_code=tax_code,
        amount_cents=whole_cents - paid_cents,
        recorded_on=day,
        payment_id=parent.payment_id if parent is not None else payment_id,
        fee_id=parent.fee_id if parent is not None else fee_id,
        parent_id=parent.id if parent is not None else None,
    )


# What a part payment pays of a price: all of it, or what is left of the money.
def part_of(price: int, at_most: int | None) -> int:
    return price if at_most is None or at_most >= price else at_most


async def member_balance(
    db: AsyncSession,
    tax_code: str,
    balance_id: int,
) -> PaymentBalance:
    balance = await db.get(PaymentBalance, balance_id)

    if balance is None or balance.member_tax_code != tax_code:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=_BALANCE_NOT_FOUND_ERROR.for_request(),
        )

    return balance


async def settle_balance(
    db: AsyncSession,
    tax_code: str,
    balance_id: int,
    data: PaymentData,
    today: date,
    *,
    at_most: int | None = None,
) -> PaymentBalance:
    """A balance paid, whole or in part: the rest is a balance of its own."""
    balance = await member_balance(db, tax_code, balance_id)

    if balance.paid_on is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=_BALANCE_PAID_ERROR.for_request(),
        )

    if data.paid_on > today:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=_PAID_IN_FUTURE_ERROR.for_request(),
        )

    # Paid before the part payment that left it: a balance that did not exist.
    if data.paid_on < balance.recorded_on:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=_BEFORE_BALANCE_ERROR.for_request(),
        )

    paid = part_of(balance.amount_cents, at_most)
    balance.paid_on = data.paid_on
    balance.payment_method = data.payment_method
    balance.payment_method_other = (
        data.payment_method_other
        if data.payment_method == PaymentMethodEnum.OTHER
        else None
    )

    if paid < balance.amount_cents:
        balance.paid_cents = paid
        db.add(
            leave_balance(
                tax_code,
                balance.amount_cents,
                paid,
                data.paid_on,
                parent=balance,
            ),
        )

    await db.flush()

    return balance


def chain_from(
    balances: Sequence[PaymentBalance],
    first: PaymentBalance | None,
) -> list[PaymentBalance]:
    """A balance and those left from it in turn, in order."""
    children = {
        balance.parent_id: balance
        for balance in balances
        if balance.parent_id is not None
    }
    chain: list[PaymentBalance] = []

    while first is not None:
        chain.append(first)
        first = children.get(first.id)

    return chain


def chain_of(
    balances: Sequence[PaymentBalance],
    *,
    payment_id: int | None = None,
    fee_id: int | None = None,
) -> list[PaymentBalance]:
    """The balances a part-paid item left, in turn."""
    first = next(
        (
            balance
            for balance in balances
            if balance.parent_id is None
            and (
                (payment_id is not None and balance.payment_id == payment_id)
                or (fee_id is not None and balance.fee_id == fee_id)
            )
        ),
        None,
    )

    return chain_from(balances, first)


async def balances_after(
    db: AsyncSession,
    *,
    payment_id: int | None = None,
    fee_id: int | None = None,
    balance: PaymentBalance | None = None,
) -> list[PaymentBalance]:
    """What revoking a payment takes with it: the balances left after it."""
    if balance is not None:
        payment_id, fee_id = balance.payment_id, balance.fee_id

    if payment_id is not None:
        where = PaymentBalance.payment_id == payment_id
    else:
        where = PaymentBalance.fee_id == fee_id

    found = list(await db.scalars(select(PaymentBalance).where(where)))

    if balance is None:
        return chain_of(found, payment_id=payment_id, fee_id=fee_id)

    child = next((row for row in found if row.parent_id == balance.id), None)

    return chain_from(found, child)


async def drop_balances(db: AsyncSession, balances: Sequence[PaymentBalance]) -> None:
    if not balances:
        return

    await db.execute(
        delete(PaymentBalance).where(
            PaymentBalance.id.in_([balance.id for balance in balances]),
        ),
    )
    await db.flush()


async def paid_balance(
    db: AsyncSession,
    tax_code: str,
    balance_id: int,
) -> PaymentBalance:
    """The balance to revoke, refused when not paid."""
    balance = await member_balance(db, tax_code, balance_id)

    if balance.paid_on is None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=_BALANCE_NOT_PAID_ERROR.for_request(),
        )

    return balance


async def cancel_balance_payment(
    db: AsyncSession,
    tax_code: str,
    balance_id: int,
) -> PaymentBalance:
    """A balance's payment revoked: owed again, whole, the balances after it gone."""
    balance = await paid_balance(db, tax_code, balance_id)
    await drop_balances(db, await balances_after(db, balance=balance))

    balance.paid_on = None
    balance.payment_method = None
    balance.payment_method_other = None
    balance.paid_cents = None
    balance.online_payment_id = None
    await db.flush()

    return balance


# A line's days in order: each must get some of the money, or the payment is refused.
def refuse_uncovered(prices: Sequence[int], at_most: int | None) -> None:
    if at_most is None:
        return

    money = at_most

    for price in prices:
        if money <= 0:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=_NOT_COVERED_ERROR.for_request(),
            )

        money -= price


# The money of a part payment: each ticked item takes what is left, in order.
class Budget:
    def __init__(self, cents: int | None) -> None:
        self.left = cents

    # What the next item may take: refused when nothing is left for it.
    def next(self) -> int | None:
        if self.left is not None and self.left <= 0:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=_NOT_COVERED_ERROR.for_request(),
            )

        return self.left

    def spend(self, cents: int) -> None:
        if self.left is not None:
            self.left -= cents

    # A fee is paid whole: refused when the money left does not reach it.
    def take_whole(self, cents: int) -> None:
        if self.left is not None and self.left < cents:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=_FEES_WHOLE_ERROR.for_request(),
            )

        self.spend(cents)

    # Money left over once every item is paid: more than the total.
    def close(self) -> None:
        if self.left is not None and self.left > 0:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=_OVER_TOTAL_ERROR.for_request(),
            )


async def pay_in_part(
    db: AsyncSession,
    payment: StudentPayment,
    budget: Budget,
) -> None:
    """A purchase recorded whole takes what the money leaves for it."""
    whole = payment.amount_cents
    paid = part_of(whole, budget.next())
    budget.spend(paid)

    if paid >= whole:
        return

    assert payment.paid_on is not None
    payment.whole_cents = whole
    payment.amount_cents = paid
    await db.flush()
    db.add(
        leave_balance(
            payment.student_tax_code,
            whole,
            paid,
            payment.paid_on,
            payment_id=payment.id,
        ),
    )
    await db.flush()


# Checked before anything is written: more money than the price, or than
# nothing bought.
def refuse_over_price(price: int | None, paid_cents: int | None) -> None:
    if paid_cents is not None and (price is None or paid_cents > price):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=_OVER_TOTAL_ERROR.for_request(),
        )


# One purchase paid in part: the money is at most its price.
async def paid_in_part(
    db: AsyncSession,
    payment: StudentPayment,
    paid_cents: int | None,
) -> None:
    if paid_cents is None:
        return

    budget = Budget(paid_cents)
    await pay_in_part(db, payment, budget)
    budget.close()


async def pay_enrolment(
    db: AsyncSession,
    fees: Sequence[MembershipFee],
    first: StudentPayment | None,
    paid_cents: int | None,
) -> None:
    """Paid with the enrolment: the fees paid now whole, the package or fee in
    part."""
    budget = Budget(paid_cents)

    for fee in fees:
        if fee.paid_on is not None:
            budget.take_whole(fee.amount_cents)

    if first is not None:
        await pay_in_part(db, first, budget)

    budget.close()
