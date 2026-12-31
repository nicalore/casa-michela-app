from datetime import date, datetime
from typing import Annotated, Final, Literal, Self

from pydantic import AfterValidator, BaseModel, Field, model_validator

from app.core.i18n import tr
from app.models.member import PaymentMethodEnum
from app.models.student_payment import HoursKindEnum
from app.models.student_tariff import TariffKindEnum
from app.models.study_program import EducationLevelEnum

_PACKAGE_HOURS_ERROR: Final[tuple[str, str]] = (
    "Le ore si indicano solo per il pacchetto.",
    "Hours apply only to the hours package.",
)

_OTHER_METHOD_ERROR: Final[tuple[str, str]] = (
    "La modalità si scrive solo per «Altro».",
    "The method is written only for “Other”.",
)

_HOURLY_PAID_ERROR: Final[tuple[str, str]] = (
    "La tariffa a ore non si paga all’iscrizione.",
    "The hourly rate isn't paid at enrolment.",
)

_MAX_AMOUNT_CENTS: Final[int] = 10_000_000

_MAX_PACKAGE_HOURS: Final[int] = 1000

_MAX_METHOD_LENGTH: Final[int] = 255

_QUARTER_HOUR: Final[int] = 15

_PAID_TOO_EARLY_ERROR: Final[tuple[str, str]] = (
    "La data del pagamento non è valida.",
    "The payment date is not valid.",
)

# Lessons of one line a window may choose; fees of one member.
_MAX_DAYS: Final[int] = 400

_MAX_FEES: Final[int] = 50

_NOTHING_CHOSEN_ERROR: Final[tuple[str, str]] = (
    "Scegli almeno una voce da pagare.",
    "Choose at least one item to settle.",
)

_KEEP_OR_TARIFF_ERROR: Final[tuple[str, str]] = (
    "Scegli se tenere la tariffa in corso o indicarne una.",
    "Choose whether to keep the running rate or give one.",
)

_CHOSEN_TWICE_ERROR: Final[tuple[str, str]] = (
    "Una voce è stata scelta due volte.",
    "An item was chosen twice.",
)

# The association's first day, as services.worked_hours.BEGINNING: no payment is
# older, and a mistyped year lands before it.
_FIRST_DAY: Final[date] = date(2023, 1, 1)


# First days of the months whose fee is bought.
_MAX_MONTHS: Final[int] = 36

_MONTH_ERROR: Final[tuple[str, str]] = (
    "Il mese non è valido.",
    "The month is not valid.",
)


def _first_days_once(months: list[date]) -> list[date]:
    if any(month.day != 1 for month in months):
        raise ValueError(tr(*_MONTH_ERROR))

    if len(set(months)) != len(months):
        raise ValueError(tr(*_CHOSEN_TWICE_ERROR))

    return months


Months = Annotated[
    list[date],
    Field(max_length=_MAX_MONTHS),
    AfterValidator(_first_days_once),
]


class StudentTariffData(BaseModel):
    kind: TariffKindEnum
    amount_cents: int = Field(..., gt=0, le=_MAX_AMOUNT_CENTS)
    package_hours: int | None = Field(None, gt=0, le=_MAX_PACKAGE_HOURS)

    @model_validator(mode="after")
    def _hours_only_for_packages(self) -> Self:
        if (self.kind == TariffKindEnum.PACKAGE) != (self.package_hours is not None):
            raise ValueError(tr(*_PACKAGE_HOURS_ERROR))

        return self


# The creation wizard's: a package or the month's fee may be paid there and then.
class WizardTariffData(StudentTariffData):
    paid: bool = False

    @model_validator(mode="after")
    def _hourly_never_paid(self) -> Self:
        if self.paid and self.kind == TariffKindEnum.HOURLY:
            raise ValueError(tr(*_HOURLY_PAID_ERROR))

        return self


class PaymentData(BaseModel):
    paid_on: date
    payment_method: PaymentMethodEnum
    payment_method_other: str | None = Field(
        None,
        min_length=1,
        max_length=_MAX_METHOD_LENGTH,
    )

    @model_validator(mode="after")
    def _other_only_for_other(self) -> Self:
        other = self.payment_method == PaymentMethodEnum.OTHER

        if other != (self.payment_method_other is not None):
            raise ValueError(tr(*_OTHER_METHOD_ERROR))

        return self

    @model_validator(mode="after")
    def _not_before_the_association(self) -> Self:
        if self.paid_on < _FIRST_DAY:
            raise ValueError(tr(*_PAID_TOO_EARLY_ERROR))

        return self


# A package or a month's fee bought again; the kind is the one running.
class RenewalData(BaseModel):
    amount_cents: int = Field(..., gt=0, le=_MAX_AMOUNT_CENTS)
    package_hours: int | None = Field(None, gt=0, le=_MAX_PACKAGE_HOURS)
    payment: PaymentData
    # An administrator's part payment: the money received; the rest is a balance.
    paid_cents: int | None = Field(None, gt=0, le=_MAX_AMOUNT_CENTS)


class TariffChangeData(StudentTariffData):
    # The day, for an hourly rate or a package after hours.
    starts_on: date | None = None
    # From next month rather than this one, where months decide.
    next_month: bool = False
    # A package that ended, towards a fee: the months paid by it, among those with
    # lessons since then and this one. Empty: the fee starts next month.
    months: Months | None = None
    # A package or a monthly fee paid now; null: bought all the same, its price owed.
    payment: PaymentData | None = None
    # The package or fee paid in part: the money received.
    paid_cents: int | None = Field(None, gt=0, le=_MAX_AMOUNT_CENTS)


# A pupil back among the collaborators: what still runs is kept, or a tariff
# starts on the return day, its package or fee paid now or owed; or, from
# Iscrizioni, the rate is left to agree until it is set.
class ReturnTariffData(BaseModel):
    keep: bool = False
    tariff: StudentTariffData | None = None
    to_agree: bool = False
    # A monthly fee from next month rather than this one.
    next_month: bool = False
    payment: PaymentData | None = None
    paid_cents: int | None = Field(None, gt=0, le=_MAX_AMOUNT_CENTS)
    # From Iscrizioni: the collaboration goes back on with it.
    activate: bool = False

    @model_validator(mode="after")
    def _keep_or_tariff(self) -> Self:
        chosen = [self.keep, self.tariff is not None, self.to_agree]

        if chosen.count(True) != 1 or (self.to_agree and not self.activate):
            raise ValueError(tr(*_KEEP_OR_TARIFF_ERROR))

        return self


# Hours paid before they are done, by the quarter hour, as lessons are booked.
class AheadData(BaseModel):
    minutes: int = Field(
        ...,
        gt=0,
        le=_MAX_PACKAGE_HOURS * 60,
        multiple_of=_QUARTER_HOUR,
    )
    # Ignored online at the weekend, which has its own.
    cents_per_hour: int = Field(..., gt=0, le=_MAX_AMOUNT_CENTS)
    # Online hours at the weekend rather than lessons by the hour.
    weekend_online: bool = False
    payment: PaymentData
    # Paid in part: the money received; the rest is a balance.
    paid_cents: int | None = Field(None, gt=0, le=_MAX_AMOUNT_CENTS)


# A line of hours, or the days of it that were chosen, paid by the hour.
class HoursChoice(BaseModel):
    hours_kind: HoursKindEnum
    # Ignored online at the weekend, which has its own.
    cents_per_hour: int = Field(..., gt=0, le=_MAX_AMOUNT_CENTS)
    # The lessons' days to settle; the whole line when missing.
    days: list[date] | None = Field(None, min_length=1, max_length=_MAX_DAYS)
    # The minutes the window showed: another band confirmed meanwhile adds to the
    # line, and what is settled must be what was read.
    expected_minutes: int | None = Field(None, ge=0)


class SettlementData(HoursChoice):
    payment: PaymentData


# January's two fees in the payment window.
class AnnualRenewalChoice(BaseModel):
    membership_cents: int = Field(..., gt=0, le=_MAX_AMOUNT_CENTS)
    insurance_cents: int = Field(..., gt=0, le=_MAX_AMOUNT_CENTS)


# The package bought again, or the fees of the months chosen, each at this price.
class RenewalChoice(BaseModel):
    amount_cents: int = Field(..., gt=0, le=_MAX_AMOUNT_CENTS)
    package_hours: int | None = Field(None, gt=0, le=_MAX_PACKAGE_HOURS)
    months: Months = Field(default_factory=list)

    @model_validator(mode="after")
    def _package_or_months(self) -> Self:
        if (self.package_hours is None) != bool(self.months):
            raise ValueError(tr(*_PACKAGE_HOURS_ERROR))

        return self


# Lessons by the hour paid before they are done.
class AheadChoice(BaseModel):
    minutes: int = Field(
        ...,
        gt=0,
        le=_MAX_PACKAGE_HOURS * 60,
        multiple_of=_QUARTER_HOUR,
    )
    cents_per_hour: int = Field(..., gt=0, le=_MAX_AMOUNT_CENTS)


# The payment window: what is owed, to renew or paid ahead, on one day in one way;
# each item becomes a payment of its own.
class SettlementsData(BaseModel):
    hours: list[HoursChoice] = Field(
        default_factory=list,
        max_length=len(HoursKindEnum),
    )
    fee_ids: list[Annotated[int, Field(ge=1, le=2**31 - 1)]] = Field(
        default_factory=list,
        max_length=_MAX_FEES,
    )
    balance_ids: list[Annotated[int, Field(ge=1, le=2**31 - 1)]] = Field(
        default_factory=list,
        max_length=_MAX_FEES,
    )
    # Packages and months bought and not paid.
    purchase_ids: list[Annotated[int, Field(ge=1, le=2**31 - 1)]] = Field(
        default_factory=list,
        max_length=_MAX_FEES,
    )
    # January: the new year's two fees.
    annual_renewal: AnnualRenewalChoice | None = None
    renewal: RenewalChoice | None = None
    ahead: AheadChoice | None = None
    # Online at the weekend, at its own rate.
    weekend_ahead_minutes: int | None = Field(
        None,
        gt=0,
        le=_MAX_PACKAGE_HOURS * 60,
        multiple_of=_QUARTER_HOUR,
    )
    # The window counted the hours still to confirm too.
    to_confirm: bool = False
    payment: PaymentData
    # A part payment: the money received, which pays the items in order (fees
    # whole, then hours, purchases, balances, the renewal and the hours ahead);
    # what it leaves of the last is a balance.
    paid_cents: int | None = Field(None, gt=0, le=_MAX_AMOUNT_CENTS)

    # Something new is bought, besides what is owed.
    @property
    def buys(self) -> bool:
        return bool(self.renewal or self.ahead or self.weekend_ahead_minutes)

    @model_validator(mode="after")
    def _something_once(self) -> Self:
        chosen = (
            self.hours
            or self.fee_ids
            or self.balance_ids
            or self.purchase_ids
            or self.annual_renewal
            or self.buys
        )

        if not chosen:
            raise ValueError(tr(*_NOTHING_CHOSEN_ERROR))

        _refuse_twice(
            [choice.hours_kind for choice in self.hours],
            self.fee_ids,
            self.balance_ids,
            self.purchase_ids,
        )

        return self


def _refuse_twice(
    kinds: list[HoursKindEnum],
    fee_ids: list[int],
    balance_ids: list[int],
    purchase_ids: list[int],
) -> None:
    for chosen in (kinds, fee_ids, balance_ids, purchase_ids):
        if len(set(chosen)) != len(chosen):
            raise ValueError(tr(*_CHOSEN_TWICE_ERROR))


# A family's line of hours: the days ticked, at the line's own rate.
class FamilyHoursChoice(BaseModel):
    hours_kind: HoursKindEnum
    days: list[date] = Field(..., min_length=1, max_length=_MAX_DAYS)
    # The line's minutes the window showed, as HoursChoice.
    expected_minutes: int | None = Field(None, ge=0)


# What a family pays on Stripe; the server prices it.
class CheckoutData(BaseModel):
    hours: list[FamilyHoursChoice] = Field(
        default_factory=list,
        max_length=len(HoursKindEnum),
    )
    fee_ids: list[Annotated[int, Field(ge=1, le=2**31 - 1)]] = Field(
        default_factory=list,
        max_length=_MAX_FEES,
    )
    # Balances paid whole: families never pay in part.
    balance_ids: list[Annotated[int, Field(ge=1, le=2**31 - 1)]] = Field(
        default_factory=list,
        max_length=_MAX_FEES,
    )
    # Packages and months bought and not paid, paid whole.
    purchase_ids: list[Annotated[int, Field(ge=1, le=2**31 - 1)]] = Field(
        default_factory=list,
        max_length=_MAX_FEES,
    )
    # The package or month running, bought again as it stands.
    renewal: bool = False
    # Or the monthly fees of these months: those gone by still to pay, this one, or
    # the next.
    renewal_months: Months = Field(default_factory=list)
    ahead_minutes: int | None = Field(
        None,
        gt=0,
        le=_MAX_PACKAGE_HOURS * 60,
        multiple_of=_QUARTER_HOUR,
    )
    weekend_ahead_minutes: int | None = Field(
        None,
        gt=0,
        le=_MAX_PACKAGE_HOURS * 60,
        multiple_of=_QUARTER_HOUR,
    )
    # January: both fees of the new year, at the amounts of Associazione › Tariffe.
    annual_renewal: bool = False
    # Where Stripe sends the payer back: the web app, or the page the phone app
    # closes.
    return_to: Literal["WEB", "APP"] = "WEB"
    # The web app's page to come back to, when not the family's «Pagamenti».
    return_path: str | None = Field(
        None,
        max_length=40,
        pattern=r"^(/[a-z]+){1,2}$",
    )

    # Something new is bought, besides what is owed.
    @property
    def buys(self) -> bool:
        return bool(
            self.renewal
            or self.renewal_months
            or self.ahead_minutes
            or self.weekend_ahead_minutes
        )

    @model_validator(mode="after")
    def _something_once(self) -> Self:
        chosen = (
            self.hours
            or self.fee_ids
            or self.balance_ids
            or self.purchase_ids
            or self.annual_renewal
            or self.buys
        )

        if not chosen:
            raise ValueError(tr(*_NOTHING_CHOSEN_ERROR))

        _refuse_twice(
            [choice.hours_kind for choice in self.hours],
            self.fee_ids,
            self.balance_ids,
            self.purchase_ids,
        )

        return self


# January's renewal by an administrator: the amounts proposed are Associazione ›
# Tariffe's, and may be changed; both paid whole, the same day and the same way.
class AnnualRenewalData(BaseModel):
    membership_cents: int = Field(..., gt=0, le=_MAX_AMOUNT_CENTS)
    insurance_cents: int = Field(..., gt=0, le=_MAX_AMOUNT_CENTS)
    payment: PaymentData


class CheckoutResponse(BaseModel):
    id: int
    # Stripe's page, where the payer goes.
    url: str


class OnlinePaymentResponse(BaseModel):
    id: int
    state: Literal["OPEN", "PROCESSING", "PAID", "EXPIRED", "FAILED", "REFUNDED"]
    # Whose payments it was for.
    tax_code: str
    # Recording it put the pupil back in order and unblocked their bookings.
    unblocked_bookings: bool = False
    # Paid with January's fees: the year it renewed the enrolment for.
    renewed_year: int | None = None


class StudentTariffResponse(BaseModel):
    kind: TariffKindEnum
    # What the next package or month costs: the last bought, else the agreed one.
    amount_cents: int
    package_hours: int | None
    # When it began to count, which a package before it may have delayed.
    starts_on: date


class LessonPartResponse(BaseModel):
    day: date
    minutes: int
    # Under the tariff running now.
    current: bool
    # Owed before money_from, as the initial set-up says.
    opening: bool = False
    # At the line's own rate, which settling keeps unless another is asked; past a
    # package or without a fee, what it costs once due by the hour.
    cents: int = 0
    # Its band is still to confirm: in the administrator's payment window alone.
    to_confirm: bool = False


class HoursLineResponse(BaseModel):
    kind: HoursKindEnum
    minutes: int
    # What is owed: nothing past a package or without a fee, which a renewal takes.
    cents: int
    cents_per_hour: int
    parts: list[LessonPartResponse]
    # A lesson of another row of its kind falls between its first and last day.
    interleaved: bool = False


class PackageStatusResponse(BaseModel):
    total_minutes: int
    used_minutes: int
    # The day of the lesson that used the last minute.
    ended_on: date | None


# The hours paid ahead not used up yet, however many payments.
class AheadStatusResponse(BaseModel):
    total_minutes: int
    used_minutes: int


class MonthStateResponse(BaseModel):
    month: date
    # PART_PAID: paid in part, the rest still owed; UNPAID: bought and not paid.
    state: Literal["PAID", "PART_PAID", "UNPAID", "DUE", "NONE"]


class HistoryLessonResponse(BaseModel):
    day: date
    minutes: int
    # The whole lesson's, more than `minutes` when another payment has the rest.
    lesson_minutes: int
    # Packages: what is left after it.
    left_minutes: int | None
    # Hours paid by the hour: what it costs.
    cents: int | None
    # The lesson that used a package's last minute.
    exhausted: bool
    # Before it was paid: taken at the package's renewal or with the hours paid ahead.
    before_payment: bool
    # Taken or owed before money_from, as the initial set-up says.
    opening: bool = False


# A step of what a part payment left: a balance paid (in part or whole), or owed.
class BalanceStepResponse(BaseModel):
    paid_on: date | None
    cents: int


class HistoryRowResponse(BaseModel):
    kind: Literal[
        "PACKAGE",
        "MONTH",
        "AHEAD",
        "WEEKEND_AHEAD",
        "HOURLY",
        "OVER_PACKAGE",
        "OVER_FEE",
        "WEEKEND_ONLINE",
        "TO_AGREE",
        "MEMBERSHIP_FEE",
        "INSURANCE_FEE",
        "BALANCE",
    ]
    # Null while still to pay.
    paid_on: date | None
    payment_method: str | None
    payment_method_other: str | None
    amount_cents: int
    minutes: int
    package_hours: int | None
    # A month's fee; null while it waits for a package to end.
    month: date | None
    ahead_minutes: int | None
    # Packages and hours paid ahead; WAITING also for a fee after a package.
    state: Literal["RUNNING", "ENDED", "WAITING", "UNUSED"] | None
    # The newest first.
    lessons: list[HistoryLessonResponse]
    # Annual fees: the membership year and the row to settle.
    year: int | None = None
    fee_id: int | None = None
    # A payment made, which can be cancelled.
    payment_id: int | None = None
    # A lesson of another row of its kind falls between its first and last day.
    interleaved: bool = False
    # Annual fees: the day the fee was recorded.
    recorded_on: date | None = None
    # January's renewal in the family's history: the enrolment with its insurance,
    # and the insurance's part of the amount.
    with_insurance: bool = False
    insurance_cents: int | None = None
    # Annual fees of this January's renewal: revoked together, until it closes.
    revocable: bool = False
    # Paid in the app: revoking it refunds it on Stripe.
    in_app_refund: bool = False
    # Paid in part: what the item cost; amount_cents is what was paid.
    whole_cents: int | None = None
    # Balances: the row to settle, what it is of (the hours' line or the fee,
    # year in year), and the part payment that left it.
    balance_id: int | None = None
    balance_of: str | None = None
    left_by_paid_on: date | None = None
    left_by_paid_cents: int | None = None
    left_by_whole_cents: int | None = None
    # Hours ahead nobody bought as such: the day they were paid for and not done.
    left_day: date | None = None
    # Paid in part: the balances it left in turn, and what of them is already paid
    # (revoking it revokes those too).
    balance_steps: list[BalanceStepResponse] = []
    later_paid_cents: int = 0
    later_in_app: bool = False
    # Newer on the same day: a balance's payment above the payment it is left of.
    order: int = Field(0, exclude=True)


# January, the year before enrolled and this one not yet: the new year's fees.
class AnnualRenewalResponse(BaseModel):
    year: int
    membership_cents: int
    insurance_cents: int
    # The last day to renew: from the next one, a new enrolment.
    until: date


class StudentPaymentsResponse(BaseModel):
    # Members who are not pupils have only their annual fees.
    student: bool
    # Listed in the initial set-up: PENDING blocks every payment but the fees'.
    opening: Literal["PENDING", "DONE"] | None = None
    # The day the set-up describes, while listed.
    opening_day: date | None = None
    # Not enrolled: nothing new to buy, only what is owed to settle.
    read_only: bool
    tariff: StudentTariffResponse | None
    school_level: EducationLevelEnum | None
    # The last payment's, else the one in the record.
    payment_method: str | None
    payment_method_other: str | None
    # Null without a tariff or a fee.
    state: Literal["OK", "DUE", "RENEW"] | None
    # Hours to settle and annual fees owed.
    due_cents: int
    # The package running, or the last one when all are used.
    package: PackageStatusResponse | None
    # The school year's months, only while the fee is monthly.
    months: list[MonthStateResponse] | None
    # Hours paid ahead and not used up, under an hourly tariff.
    ahead: AheadStatusResponse | None
    # Online hours at the weekend paid ahead and not used up, under any tariff.
    weekend_ahead: AheadStatusResponse | None = None
    # What an online hour at the weekend costs at the pupil's level.
    weekend_online_cents: int | None = None
    lines: list[HoursLineResponse]
    # Paid ahead and not started yet: one at a time.
    queued: Literal["PACKAGE", "MONTH", "CHANGE"] | None
    # The day a queued change starts; null: it waits for the package or the hours
    # paid ahead to end.
    queued_starts_on: date | None
    # The tariff a queued change brings in.
    queued_tariff: StudentTariffResponse | None = None
    # Every payment of every year, those still to pay first, then the newest.
    history: list[HistoryRowResponse]
    # The reader is a family that can pay in the app, on Stripe.
    pays_in_app: bool = False
    # A family is on Stripe's page: recording a payment now closes it.
    paying_in_app: bool = False
    # Since when an administrator blocked the pupil's bookings; null while free.
    bookings_blocked_at: datetime | None = None
    # What blocking the bookings looks at: the lessons, the annual fees apart.
    bookings_in_order: bool = True
    # Back by a booking: the rate is to be agreed, and the hours from this day on
    # have no price until an administrator sets it.
    tariff_to_agree_since: date | None = None
    # January's renewal still to pay.
    annual_renewal: AnnualRenewalResponse | None = None
    # For an administrator, while hours are still to confirm: the account with them
    # counted, as the payment window offers it; of the history only what is owed.
    to_pay: "StudentPaymentsResponse | None" = None


# What blocking a pupil's bookings would do, for its confirmation.
class BookingsBlockPreview(BaseModel):
    booker: Literal["PARENTS", "AUTONOMOUS", "ALONE"]
    # The lessons not begun yet that go with the block.
    lessons_to_cancel: int
