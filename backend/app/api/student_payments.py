from collections import defaultdict
from datetime import UTC, date, datetime
from typing import Annotated, Final, Literal
from zoneinfo import ZoneInfo

from fastapi import (
    APIRouter,
    BackgroundTasks,
    Depends,
    HTTPException,
    Path,
    Query,
    status,
)
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.api.dependencies import DbSession
from app.api.rbac import IdentityContext, require_role
from app.core.booking_window import now_in_rome
from app.core.i18n import tr
from app.models.member import Member
from app.models.membership_fee import MembershipFee, MembershipFeeKindEnum
from app.models.payment_balance import PaymentBalance
from app.models.person import GenderEnum, Person
from app.models.student import Student
from app.models.student_payment import StudentPayment
from app.repositories.person_repository import PersonRepository
from app.schemas.student_payments import (
    AheadData,
    AheadStatusResponse,
    AnnualRenewalData,
    AnnualRenewalResponse,
    BalanceStepResponse,
    BookingsBlockPreview,
    CheckoutData,
    CheckoutResponse,
    HistoryLessonResponse,
    HistoryRowResponse,
    HoursLineResponse,
    LessonPartResponse,
    MonthStateResponse,
    PackageStatusResponse,
    PaymentData,
    RenewalData,
    ReturnTariffData,
    SettlementData,
    SettlementsData,
    StudentPaymentsResponse,
    StudentTariffResponse,
    TariffChangeData,
)
from app.services import (
    annual_renewal,
    annual_renewal_notices,
    bookings_block,
    online_payments,
    payment_notices,
    push,
    renewal_reminders,
)
from app.services import student_payments as payments_service
from app.services.accounting_lock import lock_account
from app.services.membership_fees import (
    member_fees,
    owed_with,
    refuse_apart,
    settle_fee,
)
from app.services.opening_state import agree_from, refuse_pending_pupil
from app.services.payment_balances import (
    Budget,
    balances_after,
    cancel_balance_payment,
    chain_from,
    chain_of,
    drop_balances,
    member_balance,
    member_balances,
    origin_of,
    owed_cents,
    paid_balance,
    part_paid_months,
    pay_in_part,
    settle_balance,
)
from app.services.push import joined
from app.services.role_service import RoleService
from app.services.student_hours import hours_to_confirm
from app.services.student_payments import (
    HistoryRow,
    ToConfirm,
    days_interleaved,
    shown_state,
    student_payment_status,
)

router = APIRouter(prefix="/people", tags=["student-payments"])

Admin = Annotated[IdentityContext, Depends(require_role("ADMIN"))]
Reader = Annotated[
    IdentityContext,
    Depends(
        require_role(
            "ADMIN",
            "TEACHER",
            "PARENT",
            "STUDENT",
            "PSYCHOLOGIST",
            "COURSE_PARTICIPANT",
        ),
    ),
]

# A database integer: anything larger would fail in the driver, not as a 404.
RowId = Annotated[int, Path(ge=1, le=2**31 - 1)]

_STUDENT_NOT_FOUND_ERROR: Final[tuple[str, str]] = (
    "Studente non trovato",
    "Student not found",
)

_MEMBER_NOT_FOUND_ERROR: Final[tuple[str, str]] = (
    "Socio non trovato",
    "Member not found",
)

_FORBIDDEN_ERROR: Final[tuple[str, str]] = (
    "Non hai i permessi per accedere a questa risorsa",
    "You don't have permission to access this resource",
)

_READ_ONLY_ERRORS: Final[dict[GenderEnum, tuple[str, str]]] = {
    GenderEnum.M: (
        "Non è iscritto quest’anno: si può solo saldare quello che resta da pagare.",
        "He isn't enrolled this year: only what is still owed can be paid.",
    ),
    GenderEnum.F: (
        "Non è iscritta quest’anno: si può solo saldare quello che resta da pagare.",
        "She isn't enrolled this year: only what is still owed can be paid.",
    ),
}

_NOT_COLLABORATING_ERRORS: Final[dict[GenderEnum, tuple[str, str]]] = {
    GenderEnum.M: (
        "Non è un collaboratore attivo: si può solo saldare quello che resta da "
        "pagare.",
        "He isn't an active collaborator: only what is still owed can be paid.",
    ),
    GenderEnum.F: (
        "Non è una collaboratrice attiva: si può solo saldare quello che resta da "
        "pagare.",
        "She isn't an active collaborator: only what is still owed can be paid.",
    ),
}

_ALREADY_BACK_ERRORS: Final[dict[GenderEnum, tuple[str, str]]] = {
    GenderEnum.M: (
        "È già un collaboratore attivo.",
        "He is already an active collaborator.",
    ),
    GenderEnum.F: (
        "È già una collaboratrice attiva.",
        "She is already an active collaborator.",
    ),
}

_TO_AGREE_ERROR: Final[tuple[str, str]] = (
    "La tariffa è ancora da concordare.",
    "The rate is still to be agreed.",
)

_ALREADY_SET_ERROR: Final[tuple[str, str]] = (
    "La tariffa è già stata impostata.",
    "The rate has already been set.",
)

FeeRowKind = Literal["MEMBERSHIP_FEE", "INSURANCE_FEE"]

_FEE_KINDS: Final[dict[MembershipFeeKindEnum, FeeRowKind]] = {
    MembershipFeeKindEnum.MEMBERSHIP: "MEMBERSHIP_FEE",
    MembershipFeeKindEnum.INSURANCE: "INSURANCE_FEE",
}


async def _member_or_404(
    db: AsyncSession,
    code: str,
    *,
    student: bool = False,
) -> Member:
    query = (
        select(Member)
        .options(selectinload(Member.memberships))
        .where(Member.tax_code == code)
    )

    if student:
        query = query.join(Student, Student.tax_code == Member.tax_code)

    member = await db.scalar(query)

    if member is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=tr(
                *(_STUDENT_NOT_FOUND_ERROR if student else _MEMBER_NOT_FOUND_ERROR)
            ),
        )

    return member


async def _refused(
    db: AsyncSession,
    member: Member,
    errors: dict[GenderEnum, tuple[str, str]],
) -> HTTPException:
    gender = await PersonRepository(db).gender(member.tax_code)

    return HTTPException(
        status_code=status.HTTP_409_CONFLICT,
        detail=tr(*errors[gender]),
    )


async def _to_agree(db: AsyncSession, tax_code: str) -> bool:
    return bool(await agree_from(db, [tax_code]))


# Whoever is not enrolled, or not collaborating, buys nothing new: what is owed
# can still be settled. Nor while the rate is to be agreed.
async def _writable(db: AsyncSession, member: Member) -> None:
    if not RoleService.is_enrolled(member):
        raise await _refused(db, member, _READ_ONLY_ERRORS)

    if not member.collaborating_active:
        raise await _refused(db, member, _NOT_COLLABORATING_ERRORS)

    if await _to_agree(db, member.tax_code):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=tr(*_TO_AGREE_ERROR),
        )


_ROME: Final[ZoneInfo] = ZoneInfo("Europe/Rome")


def _fee_row(fee: MembershipFee, *, revocable: bool = False) -> HistoryRowResponse:
    return HistoryRowResponse(
        kind=_FEE_KINDS[fee.kind],
        paid_on=fee.paid_on,
        payment_method=fee.payment_method,
        payment_method_other=fee.payment_method_other,
        amount_cents=fee.cash_cents if fee.paid_on is not None else fee.amount_cents,
        whole_cents=fee.amount_cents if fee.paid_cents is not None else None,
        minutes=0,
        package_hours=None,
        month=None,
        ahead_minutes=None,
        state=None,
        lessons=[],
        year=fee.year,
        fee_id=fee.id,
        recorded_on=fee.created_at.astimezone(_ROME).date(),
        in_app_refund=fee.paid_on is not None and fee.online_payment_id is not None,
        revocable=revocable,
    )


# A renewal as one row: of a kind the apps already published can draw too.
def _renewal_row(
    membership: MembershipFee,
    insurance: MembershipFee,
) -> HistoryRowResponse:
    return _fee_row(membership).model_copy(
        update={
            "amount_cents": membership.cash_cents + insurance.cash_cents,
            "whole_cents": None,
            "fee_id": None,
            "in_app_refund": False,
            "with_insurance": True,
            "insurance_cents": insurance.cash_cents,
        },
    )


# Every day of each kind of row: a row whose span holds another's lesson names
# its days instead.
def _kind_days(rows: list[HistoryRowResponse]) -> dict[str, set[date]]:
    days: dict[str, set[date]] = defaultdict(set)

    for row in rows:
        days[row.kind].update(lesson.day for lesson in row.lessons)

    return days


def _interleaved(rows: list[HistoryRowResponse]) -> list[HistoryRowResponse]:
    days = _kind_days(rows)

    return [
        row.model_copy(
            update={
                "interleaved": days_interleaved(
                    [lesson.day for lesson in row.lessons],
                    days[row.kind],
                ),
            },
        )
        for row in rows
    ]


# What a part payment left, in turn: the steps shown under its lessons, and what
# of them is paid (revoking the payment revokes it too).
def _after(
    row: HistoryRowResponse,
    chain: list[PaymentBalance],
) -> HistoryRowResponse:
    if not chain:
        return row

    paid = [balance for balance in chain if balance.paid_on is not None]

    return row.model_copy(
        update={
            "balance_steps": [
                BalanceStepResponse(
                    paid_on=balance.paid_on,
                    cents=(
                        balance.cash_cents
                        if balance.paid_on is not None
                        else balance.amount_cents
                    ),
                )
                for balance in chain
            ],
            "later_paid_cents": sum(balance.cash_cents for balance in paid),
            "later_in_app": any(balance.online_payment_id for balance in paid),
        },
    )


# A balance with what it is of and the part payment that left it; its lessons
# stay with that payment.
def _balance_rows(
    balances: list[PaymentBalance],
    payments: dict[int, StudentPayment],
    fees: list[MembershipFee],
) -> list[HistoryRowResponse]:
    by_id = {balance.id: balance for balance in balances}
    fees_by_id = {fee.id: fee for fee in fees}
    rows: list[HistoryRowResponse] = []

    for balance in balances:
        origin = origin_of(balance, payments, fees_by_id)
        parent = by_id.get(balance.parent_id or 0)
        payment = payments.get(balance.payment_id or 0)
        fee = fees_by_id.get(balance.fee_id or 0)
        left_by: tuple[date | None, int | None, int | None] = (None, None, None)
        depth = 1

        if parent is not None:
            left_by = (parent.paid_on, parent.paid_cents, parent.amount_cents)
        elif payment is not None:
            left_by = (payment.paid_on, payment.amount_cents, payment.whole_cents)
        elif fee is not None:
            left_by = (fee.paid_on, fee.paid_cents, fee.amount_cents)

        while parent is not None:
            depth += 1
            parent = by_id.get(parent.parent_id or 0)

        paid = balance.paid_on is not None
        child = next((row for row in balances if row.parent_id == balance.id), None)
        rows.append(
            _after(
                HistoryRowResponse(
                    kind="BALANCE",
                    paid_on=balance.paid_on,
                    payment_method=balance.payment_method,
                    payment_method_other=balance.payment_method_other,
                    amount_cents=balance.cash_cents if paid else balance.amount_cents,
                    minutes=0,
                    package_hours=origin.package_hours,
                    month=origin.month,
                    ahead_minutes=origin.ahead_minutes,
                    state=None,
                    lessons=[],
                    year=origin.year,
                    recorded_on=balance.recorded_on,
                    in_app_refund=paid and balance.online_payment_id is not None,
                    whole_cents=(
                        balance.amount_cents if balance.paid_cents is not None else None
                    ),
                    balance_id=balance.id,
                    balance_of=origin.kind,
                    left_by_paid_on=left_by[0],
                    left_by_paid_cents=left_by[1],
                    left_by_whole_cents=left_by[2],
                    order=depth,
                ),
                chain_from(balances, child),
            ),
        )

    return rows


# Part-paid payments and fees with the balances they left.
def _with_balances(
    rows: list[HistoryRowResponse],
    balances: list[PaymentBalance],
) -> list[HistoryRowResponse]:
    return [
        _after(
            row,
            chain_of(balances, payment_id=row.payment_id)
            if row.payment_id is not None
            else chain_of(balances, fee_id=row.fee_id),
        )
        if row.whole_cents is not None
        else row
        for row in rows
    ]


# Balances and fees owed first, then hours to settle, then everything paid, the
# newest first.
def _merged(
    rows: list[HistoryRowResponse],
    fees: list[MembershipFee],
    balances: list[HistoryRowResponse],
    revocable: frozenset[int] = frozenset(),
) -> list[HistoryRowResponse]:
    owed = [row for row in reversed(balances) if row.paid_on is None]
    owed += [_fee_row(fee) for fee in reversed(fees) if fee.paid_on is None]
    due = [row for row in rows if row.paid_on is None]
    paid = [row for row in rows if row.paid_on is not None]
    paid += [
        _fee_row(fee, revocable=fee.id in revocable)
        for fee in fees
        if fee.paid_on is not None
    ]
    paid += [row for row in balances if row.paid_on is not None]
    paid.sort(key=lambda row: (row.paid_on or date.min, row.order), reverse=True)

    return owed + due + paid


def _history_row(row: HistoryRow) -> HistoryRowResponse:
    payment = row.payment

    return HistoryRowResponse(
        kind=row.kind,
        paid_on=payment.paid_on if payment is not None else None,
        payment_method=payment.payment_method if payment is not None else None,
        payment_method_other=(
            payment.payment_method_other if payment is not None else None
        ),
        amount_cents=row.amount_cents,
        minutes=row.minutes,
        package_hours=row.package_hours,
        month=row.month,
        ahead_minutes=row.ahead_minutes,
        state=row.state,
        lessons=[
            HistoryLessonResponse(
                day=lesson.day,
                minutes=lesson.minutes,
                lesson_minutes=lesson.lesson_minutes,
                left_minutes=lesson.left_minutes,
                cents=lesson.cents,
                exhausted=lesson.exhausted,
                before_payment=lesson.before_payment,
                opening=lesson.opening,
            )
            for lesson in row.lessons
        ],
        payment_id=payment.id if payment is not None else None,
        in_app_refund=payment is not None and payment.online_payment_id is not None,
        # Not paid at all: the price is the amount, owed whole.
        whole_cents=(
            payment.whole_cents if payment is not None and not payment.unpaid else None
        ),
        left_day=payment.left_day if payment is not None else None,
    )


# January: the new year's fees, while the year before is enrolled and this one
# is not yet.
async def _annual_renewal(
    db: AsyncSession,
    member: Member,
) -> AnnualRenewalResponse | None:
    due = await annual_renewal.due_renewal(db, member.memberships, now_in_rome().date())

    if due is None:
        return None

    return AnnualRenewalResponse(
        year=due.year,
        membership_cents=due.membership_cents,
        insurance_cents=due.insurance_cents,
        until=due.until,
    )


# Without the fees: the family's «Pagamenti», whose fees are on «Iscrizioni», but for
# January's renewal, paid on either.
async def _response(
    db: AsyncSession,
    member: Member,
    *,
    with_fees: bool = True,
    to_confirm: ToConfirm | None = None,
) -> StudentPaymentsResponse:
    student = await db.get(Student, member.tax_code) is not None
    blocked = await bookings_block.blocked_at(db, member.tax_code) if student else None
    paying = await online_payments.paying(db, member.tax_code, now_in_rome())
    all_fees = await member_fees(db, member.tax_code)
    fees = all_fees if with_fees else []
    balances = [
        balance
        for balance in await member_balances(db, member.tax_code)
        if with_fees or balance.fee_id is None
    ]
    owed = owed_cents(fees, balances)
    part_months = await part_paid_months(db, balances)
    found = (
        await student_payment_status(
            db,
            member.tax_code,
            now_in_rome(),
            to_confirm=to_confirm,
        )
        if student
        else None
    )
    payment = found.status if found is not None else None
    last_payment = found.last_payment if found is not None else None
    last_fee = max(
        (fee for fee in fees if fee.paid_on is not None),
        key=lambda fee: (fee.paid_on, fee.id),
        default=None,
    )
    last: StudentPayment | MembershipFee | None = last_payment

    if last_fee is not None and (
        last_payment is None
        or (
            last_fee.paid_on is not None
            and last_fee.paid_on > (last_payment.paid_on or date.min)
        )
    ):
        last = last_fee

    method = (
        last.payment_method
        if last is not None and last.payment_method is not None
        else member.payment_method
    )
    other = (
        last.payment_method_other
        if last is not None and last.payment_method is not None
        else member.payment_method_other
    )
    rows = [_history_row(row) for row in found.history] if found is not None else []

    if not with_fees:
        rows += [
            _renewal_row(membership, insurance)
            for membership, insurance in annual_renewal.renewals_paid(
                member.memberships,
                all_fees,
            )
        ]

    revocable = annual_renewal.revocable(
        member.memberships,
        all_fees,
        now_in_rome().date(),
    )
    paid_rows = [row for row in found.history if row.payment] if found else []
    history = _interleaved(
        _with_balances(
            _merged(
                rows,
                fees,
                _balance_rows(
                    balances,
                    {row.payment.id: row.payment for row in paid_rows if row.payment},
                    fees,
                ),
                frozenset(fee.id for fee in revocable or ()),
            ),
            balances,
        ),
    )
    kind_days = _kind_days(history)
    read_only = not RoleService.is_enrolled(member) or (
        student and not member.collaborating_active
    )
    agree = found.agree_from if found is not None else None
    level = found.level if found is not None else None
    opening = found.opening if found is not None else None
    opening_day = found.opening_day if found is not None else None
    weekend_rate = found.rates.weekend_online_cents if found is not None else None
    renewal = await _annual_renewal(db, member)
    bookable = bookings_block.lessons_in_order(
        payment,
        balances,
        to_agree=agree is not None,
    )

    if payment is None:
        return StudentPaymentsResponse(
            student=student,
            paying_in_app=paying,
            opening=opening,
            opening_day=opening_day,
            read_only=read_only,
            tariff=None,
            school_level=level,
            payment_method=method,
            payment_method_other=other,
            state=shown_state(None, owed_cents=owed, has_fees=bool(fees)),
            due_cents=owed,
            package=None,
            months=None,
            ahead=None,
            weekend_online_cents=weekend_rate,
            lines=[],
            queued=None,
            queued_starts_on=None,
            history=history,
            bookings_blocked_at=blocked,
            bookings_in_order=bookable,
            tariff_to_agree_since=agree,
            annual_renewal=renewal,
        )

    current_id = payment.tariff.id

    return StudentPaymentsResponse(
        student=student,
        paying_in_app=paying,
        opening=opening,
        opening_day=opening_day,
        read_only=read_only,
        tariff=StudentTariffResponse(
            kind=payment.tariff.kind,
            amount_cents=payment.amount_cents,
            package_hours=payment.package_hours,
            starts_on=payment.started_on,
        ),
        school_level=level,
        payment_method=method,
        payment_method_other=other,
        state=shown_state(payment, owed_cents=owed, has_fees=bool(fees)),
        due_cents=payment.due_cents + owed,
        package=(
            PackageStatusResponse(
                total_minutes=payment.package.hours * 60,
                used_minutes=payment.package.used_minutes,
                ended_on=payment.package.ended_on,
            )
            if payment.package is not None
            else None
        ),
        months=(
            [
                MonthStateResponse(
                    month=month,
                    state=(
                        "PART_PAID"
                        if state == "PAID" and month in part_months
                        else state
                    ),
                )
                for month, state in payment.months
            ]
            if payment.months is not None
            else None
        ),
        ahead=(
            AheadStatusResponse(
                total_minutes=payment.ahead.total_minutes,
                used_minutes=payment.ahead.used_minutes,
            )
            if payment.ahead is not None
            else None
        ),
        weekend_ahead=(
            AheadStatusResponse(
                total_minutes=payment.weekend_ahead.total_minutes,
                used_minutes=payment.weekend_ahead.used_minutes,
            )
            if payment.weekend_ahead is not None
            else None
        ),
        weekend_online_cents=weekend_rate,
        lines=[
            HoursLineResponse(
                kind=line.kind,
                minutes=line.minutes,
                cents=line.cents,
                cents_per_hour=line.cents_per_hour,
                parts=[
                    LessonPartResponse(
                        day=part.day,
                        minutes=part.minutes,
                        current=part.tariff_id == current_id,
                        opening=part.opening,
                        cents=part.cents,
                        to_confirm=part.lesson_id in (to_confirm or {}),
                    )
                    for part in line.parts
                ],
                interleaved=days_interleaved(
                    [part.day for part in line.parts],
                    kind_days[line.kind.value],
                ),
            )
            for line in payment.lines
        ],
        queued=payment.queued,
        queued_starts_on=payment.queued_starts_on,
        queued_tariff=(
            None
            if payment.queued_tariff is None
            else StudentTariffResponse(
                kind=payment.queued_tariff.kind,
                amount_cents=payment.queued_tariff.amount_cents,
                package_hours=payment.queued_tariff.package_hours,
                starts_on=payment.queued_tariff.starts_on,
            )
        ),
        history=history,
        bookings_blocked_at=blocked,
        bookings_in_order=bookable,
        tariff_to_agree_since=agree,
        annual_renewal=renewal,
    )


# As an administrator reads it: beside the account, what the payment window offers
# with the hours still to confirm.
async def _admin_response(
    db: AsyncSession,
    member: Member,
) -> StudentPaymentsResponse:
    response = await _response(db, member)

    if not response.student:
        return response

    pending = await hours_to_confirm(db, member.tax_code, now_in_rome())

    if not pending:
        return response

    to_pay = await _response(db, member, to_confirm=pending)

    return response.model_copy(
        update={
            "to_pay": to_pay.model_copy(
                update={
                    "history": [row for row in to_pay.history if row.paid_on is None],
                },
            ),
        },
    )


# A member's own, but a family's: their annual fees alone, read only.
async def _fees_response(
    db: AsyncSession,
    member: Member,
) -> StudentPaymentsResponse:
    fees = await member_fees(db, member.tax_code)
    # The fees' own balances: a pupil's lessons stay on «Pagamenti».
    balances = [
        balance
        for balance in await member_balances(db, member.tax_code)
        if balance.fee_id is not None
    ]
    owed = owed_cents(fees, balances)
    last = max(
        (fee for fee in fees if fee.paid_on is not None),
        key=lambda fee: (fee.paid_on, fee.id),
        default=None,
    )
    paid_by = last is not None and last.payment_method is not None

    return StudentPaymentsResponse(
        student=False,
        paying_in_app=await online_payments.paying(db, member.tax_code, now_in_rome()),
        annual_renewal=await _annual_renewal(db, member),
        opening=None,
        opening_day=None,
        read_only=True,
        tariff=None,
        school_level=None,
        payment_method=last.payment_method if paid_by else member.payment_method,
        payment_method_other=(
            last.payment_method_other if paid_by else member.payment_method_other
        ),
        state=("DUE" if owed else "OK") if fees else None,
        due_cents=owed,
        package=None,
        months=None,
        ahead=None,
        lines=[],
        queued=None,
        queued_starts_on=None,
        history=_with_balances(
            _merged([], fees, _balance_rows(balances, {}, fees)),
            balances,
        ),
    )


# A parent reading a child, or a pupil nobody answers for reading their own.
def _family(identity: IdentityContext, tax_code: str) -> bool:
    if "PARENT" in identity.roles and tax_code in identity.child_tax_codes:
        return True

    return (
        tax_code == identity.tax_code
        and "STUDENT" in identity.roles
        and not identity.answered_for
    )


ReaderView = Literal["ALL", "FEES"]


# Under the admin hat, or reading someone else as an admin: everything.
def _view_of(identity: IdentityContext, tax_code: str) -> ReaderView:
    own = tax_code == identity.tax_code

    if identity.reads_everything or (identity.is_admin and not own):
        return "ALL"

    # A family reads what an admin reads: what is owed, renewals, hours ahead.
    if _family(identity, tax_code):
        return "ALL"

    # Any other member's own: their annual fees; a pupil answered for leaves them
    # to the family.
    if _renews_own(identity, tax_code):
        return "FEES"

    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail=tr(*_FORBIDDEN_ERROR),
    )


@router.get("/{tax_code}/payments", response_model=StudentPaymentsResponse)
async def student_payments(
    tax_code: str,
    db: DbSession,
    identity: Reader,
    fees: Annotated[bool, Query()] = False,
    without_fees: Annotated[bool, Query()] = False,
) -> StudentPaymentsResponse:
    code = tax_code.upper()
    view = _view_of(identity, code)
    member = await _member_or_404(db, code)
    family = _family(identity, code) and not identity.reads_everything
    # «Iscrizioni»: the annual fees alone, a member's own or a child's for the
    # family; «Pagamenti»: everything else. An administrator's window keeps both.
    only_fees = fees and (_renews_own(identity, code) or family)

    if view == "FEES" or only_fees:
        response = await _fees_response(db, member)
    elif identity.is_admin and not family and not without_fees:
        response = await _admin_response(db, member)
    else:
        response = await _response(db, member, with_fees=not without_fees)

    # Their own January renewal anyone pays in the app, administrators too.
    renews = _renews_own(identity, code) and response.annual_renewal is not None

    return response.model_copy(
        update={"pays_in_app": (family or renews) and online_payments.available()},
    )


# A member's own January renewal, paid in the app; a pupil answered for leaves it
# to the family.
def _renews_own(identity: IdentityContext, tax_code: str) -> bool:
    return tax_code == identity.tax_code and not (
        "STUDENT" in identity.roles and identity.answered_for
    )


# A write that puts a blocked pupil back in order unblocks the bookings before the
# commit, so the answer shows it; the pushes go once committed.
async def _saved(
    db: AsyncSession,
    member: Member,
    identity: IdentityContext,
    background: BackgroundTasks,
    before: dict[payment_notices.Item, int] | None = None,
) -> StudentPaymentsResponse:
    if before is not None:
        await payment_notices.payment_recorded(
            db,
            member.tax_code,
            before,
            by=identity.tax_code,
        )

    told = await bookings_block.reopen_if_in_order(
        db,
        member.tax_code,
        now_in_rome(),
        by=identity.tax_code,
    )
    await renewal_reminders.after_payment(db, member.tax_code, now_in_rome())
    await annual_renewal_notices.after_renewal(db, member.tax_code, now_in_rome())
    await db.commit()
    background.add_task(
        push.deliver,
        joined([push.queued(db), *([told] if told is not None else [])]),
    )

    return await _admin_response(db, member)


async def _pupil_or_404(db: AsyncSession, tax_code: str) -> Member:
    return await _member_or_404(db, tax_code.upper(), student=True)


# What blocking would do: who books for the pupil, and the lessons that would go.
@router.get(
    "/{tax_code}/payments/bookings-block",
    response_model=BookingsBlockPreview,
)
async def bookings_block_preview(
    tax_code: str,
    db: DbSession,
    _: Admin,
) -> BookingsBlockPreview:
    member = await _pupil_or_404(db, tax_code)

    return BookingsBlockPreview(
        booker=await bookings_block.booker_of(db, member.tax_code),
        lessons_to_cancel=await bookings_block.lessons_to_cancel(db, member.tax_code),
    )


# While the payments are not in order the families stop booking for the pupil, and
# the lessons not begun yet are cancelled. Declared before the revocations, whose
# path would take it for a payment's id.
@router.post(
    "/{tax_code}/payments/bookings-block",
    response_model=StudentPaymentsResponse,
)
async def block_bookings(
    tax_code: str,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _pupil_or_404(db, tax_code)
    told = await bookings_block.block(
        db,
        member.tax_code,
        by=identity.tax_code,
        now=now_in_rome(),
    )
    await db.commit()
    background.add_task(push.deliver, told)

    return await _admin_response(db, member)


@router.delete(
    "/{tax_code}/payments/bookings-block",
    response_model=StudentPaymentsResponse,
)
async def unblock_bookings(
    tax_code: str,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _pupil_or_404(db, tax_code)
    told = await bookings_block.unblock(db, member.tax_code, by=identity.tax_code)
    await db.commit()
    background.add_task(push.deliver, told)

    return await _admin_response(db, member)


# A family's choice, priced here and paid on Stripe's page.
@router.post(
    "/{tax_code}/payments/checkout",
    response_model=CheckoutResponse,
)
async def checkout(
    tax_code: str,
    payload: CheckoutData,
    db: DbSession,
    identity: Reader,
    background: BackgroundTasks,
) -> CheckoutResponse:
    code = tax_code.upper()
    family = _family(identity, code)
    renewal_alone = payload.annual_renewal and not (
        payload.hours
        or payload.fee_ids
        or payload.balance_ids
        or payload.purchase_ids
        or payload.buys
    )

    # Families pay anything; any other member only their own January renewal.
    if not family and not (renewal_alone and _renews_own(identity, code)):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(*_FORBIDDEN_ERROR),
        )

    await lock_account(db, code)
    member = await _member_or_404(
        db,
        code,
        student=bool(payload.hours or payload.purchase_ids) or payload.buys,
    )

    # As an administrator's: nothing new for whoever is not enrolled, and only
    # fees while the set-up waits.
    if payload.buys:
        await _writable(db, member)

    if payload.hours or payload.buys:
        await refuse_pending_pupil(db, code)

    payer = await db.get(Person, identity.tax_code)
    pupil = await db.get(Person, code)
    # A child's, or the parent's own fees: the family's «Pagamenti».
    parent = "PARENT" in identity.roles and (
        code in identity.child_tax_codes or not _family(identity, code)
    )
    # A member's own page, or the family's «Pagamenti».
    home = (
        payload.return_path
        if payload.return_path is not None
        else f"{'/parent' if parent else '/student'}/payments"
    )
    row, url = await online_payments.start_checkout(
        db,
        tax_code=code,
        payer_tax_code=identity.tax_code,
        payer_email=payer.email if payer is not None else None,
        pupil_name=f"{pupil.first_name} {pupil.last_name}" if pupil else "",
        home=home,
        choice=payload,
        now=now_in_rome(),
    )
    await db.commit()
    # A page found paid on the way in may have unblocked the bookings.
    background.add_task(push.deliver, push.queued(db))

    return CheckoutResponse(id=row.id, url=url)


# January: the new year from 1 January, both its fees paid whole.
@router.post(
    "/{tax_code}/payments/annual-renewal",
    response_model=StudentPaymentsResponse,
)
async def renew_year(
    tax_code: str,
    payload: AnnualRenewalData,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _member_or_404(db, tax_code.upper())
    await online_payments.close_open(db, member.tax_code, now_in_rome())
    before = await payment_notices.paid_items(db, member.tax_code)
    await annual_renewal.renew_year(
        db,
        member.tax_code,
        membership_cents=payload.membership_cents,
        insurance_cents=payload.insurance_cents,
        payment=payload.payment,
        now=now_in_rome(),
    )
    await db.refresh(member, ["memberships"])

    return await _saved(db, member, identity, background, before)


# Renewing is paying: the package or month bought starts when the running one ends.
@router.post(
    "/{tax_code}/payments/renewal",
    response_model=StudentPaymentsResponse,
)
async def renew(
    tax_code: str,
    payload: RenewalData,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _member_or_404(db, tax_code.upper(), student=True)
    await online_payments.close_open(db, member.tax_code, now_in_rome())
    await _writable(db, member)
    await refuse_pending_pupil(db, member.tax_code)
    before = await payment_notices.paid_items(db, member.tax_code)
    await payments_service.renew(db, member.tax_code, payload, now_in_rome())
    return await _saved(db, member, identity, background, before)


@router.post(
    "/{tax_code}/payments/tariff",
    response_model=StudentPaymentsResponse,
)
async def change_tariff(
    tax_code: str,
    payload: TariffChangeData,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _member_or_404(db, tax_code.upper(), student=True)
    await online_payments.close_open(db, member.tax_code, now_in_rome())
    await _writable(db, member)
    await refuse_pending_pupil(db, member.tax_code)
    before = await payment_notices.paid_items(db, member.tax_code)
    first = not await payment_notices.has_tariff(db, member.tax_code)
    now = now_in_rome()
    tariff = await payments_service.change_tariff(db, member.tax_code, payload, now)
    await payment_notices.tariff_changed(
        db,
        member.tax_code,
        tariff,
        now,
        first=first,
        by=identity.tax_code,
    )
    return await _saved(db, member, identity, background, before)


# A pupil back among the collaborators: from Iscrizioni, the collaboration goes
# back on with the tariff, or with the rate to agree; from Pagamenti, the rate to
# agree is set. Either way the hours done since the return day count under it.
@router.post(
    "/{tax_code}/payments/return",
    response_model=StudentPaymentsResponse,
)
async def return_tariff(
    tax_code: str,
    payload: ReturnTariffData,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _member_or_404(db, tax_code.upper(), student=True)
    now = now_in_rome()
    await online_payments.close_open(db, member.tax_code, now)

    if not RoleService.is_enrolled(member):
        raise await _refused(db, member, _READ_ONLY_ERRORS)

    if payload.activate and member.collaborating_active:
        raise await _refused(db, member, _ALREADY_BACK_ERRORS)

    if not payload.activate and not await _to_agree(db, member.tax_code):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=tr(*_ALREADY_SET_ERROR),
        )

    before = await payment_notices.paid_items(db, member.tax_code)
    found = await payments_service.return_tariff(db, member.tax_code, payload, now)

    if found.tariff is not None:
        await payment_notices.tariff_changed(
            db,
            member.tax_code,
            found.tariff,
            now,
            first=found.first,
            by=identity.tax_code,
        )

    if payload.activate:
        member.collaborating_active = True
        member.updated_at = datetime.now(UTC)

    return await _saved(db, member, identity, background, before)


# Hours paid before they are done: lessons by the hour, or online at the weekend,
# draw on them first.
@router.post(
    "/{tax_code}/payments/ahead",
    response_model=StudentPaymentsResponse,
)
async def pay_ahead(
    tax_code: str,
    payload: AheadData,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _member_or_404(db, tax_code.upper(), student=True)
    await online_payments.close_open(db, member.tax_code, now_in_rome())
    await _writable(db, member)
    await refuse_pending_pupil(db, member.tax_code)
    before = await payment_notices.paid_items(db, member.tax_code)
    await payments_service.pay_ahead(db, member.tax_code, payload, now_in_rome())
    return await _saved(db, member, identity, background, before)


@router.post(
    "/{tax_code}/payments/settlement",
    response_model=StudentPaymentsResponse,
)
async def settle(
    tax_code: str,
    payload: SettlementData,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _member_or_404(db, tax_code.upper(), student=True)
    await online_payments.close_open(db, member.tax_code, now_in_rome())
    await refuse_pending_pupil(db, member.tax_code)
    before = await payment_notices.paid_items(db, member.tax_code)
    await payments_service.settle(db, member.tax_code, payload, now_in_rome())
    return await _saved(db, member, identity, background, before)


# The payment window: what is owed, to renew or paid ahead, one day and one way.
@router.post(
    "/{tax_code}/payments/settlements",
    response_model=StudentPaymentsResponse,
)
async def settle_items(
    tax_code: str,
    payload: SettlementsData,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _member_or_404(
        db,
        tax_code.upper(),
        student=bool(payload.hours or payload.purchase_ids) or payload.buys,
    )
    now = now_in_rome()
    await online_payments.close_open(db, member.tax_code, now)
    before = await payment_notices.paid_items(db, member.tax_code)
    pending = (
        await hours_to_confirm(db, member.tax_code, now) if payload.to_confirm else None
    )

    if payload.buys:
        await _writable(db, member)

    # Fees are paid whatever the initial set-up; hours wait for it.
    if payload.hours or payload.buys:
        await refuse_pending_pupil(db, member.tax_code)

    await refuse_apart(db, member.tax_code, payload.fee_ids)

    # A part payment pays the items in the window's order: the fees first and
    # whole, then hours, purchases not paid, balances, the renewal and the hours
    # ahead; what it leaves of the last is a balance, and an item it does not reach
    # is refused.
    budget = Budget(payload.paid_cents)

    if payload.annual_renewal is not None:
        for fee in await annual_renewal.renew_year(
            db,
            member.tax_code,
            membership_cents=payload.annual_renewal.membership_cents,
            insurance_cents=payload.annual_renewal.insurance_cents,
            payment=payload.payment,
            now=now,
        ):
            budget.take_whole(fee.amount_cents)

        await db.refresh(member, ["memberships"])

    for fee_id in payload.fee_ids:
        fee = await settle_fee(
            db,
            member.tax_code,
            fee_id,
            payload.payment,
            now.date(),
        )
        budget.take_whole(fee.amount_cents)

    balances = [
        await member_balance(db, member.tax_code, balance_id)
        for balance_id in payload.balance_ids
    ]

    # Balances of fees, left before fees were always paid whole: whole too.
    for balance in balances:
        if balance.fee_id is not None:
            await settle_balance(
                db,
                member.tax_code,
                balance.id,
                payload.payment,
                now.date(),
            )
            budget.take_whole(balance.amount_cents)

    for choice in payload.hours:
        payment = await payments_service.settle(
            db,
            member.tax_code,
            SettlementData(**choice.model_dump(), payment=payload.payment),
            now,
            at_most=budget.next(),
            to_confirm=pending,
        )
        budget.spend(payment.amount_cents)

    for payment_id in payload.purchase_ids:
        bought = await payments_service.unpaid_purchase(db, member.tax_code, payment_id)
        budget.spend(
            await payments_service.pay_purchase(
                db,
                bought,
                payload.payment,
                now.date(),
                at_most=budget.next(),
            ),
        )

    for balance in balances:
        if balance.fee_id is None:
            settled = await settle_balance(
                db,
                member.tax_code,
                balance.id,
                payload.payment,
                now.date(),
                at_most=budget.next(),
            )
            budget.spend(settled.cash_cents)

    await _buy(db, member.tax_code, payload, now, budget, pending)
    budget.close()
    return await _saved(db, member, identity, background, before)


# What the payment window buys besides what is owed: the money comes to it last.
async def _buy(
    db: AsyncSession,
    tax_code: str,
    payload: SettlementsData,
    now: datetime,
    budget: Budget,
    to_confirm: ToConfirm | None,
) -> None:
    renewal, ahead = payload.renewal, payload.ahead

    if renewal is not None and renewal.months:
        await payments_service.buy_months(
            db,
            tax_code,
            renewal.months,
            renewal.amount_cents,
            payload.payment,
            now,
            budget,
            to_confirm,
        )

    bought: list[StudentPayment] = []

    if renewal is not None and not renewal.months:
        bought.append(
            await payments_service.renew(
                db,
                tax_code,
                RenewalData(
                    amount_cents=renewal.amount_cents,
                    package_hours=renewal.package_hours,
                    payment=payload.payment,
                ),
                now,
                to_confirm=to_confirm,
            ),
        )

    if ahead is not None:
        bought.append(
            await payments_service.pay_ahead(
                db,
                tax_code,
                AheadData(
                    minutes=ahead.minutes,
                    cents_per_hour=ahead.cents_per_hour,
                    payment=payload.payment,
                ),
                now,
            ),
        )

    if payload.weekend_ahead_minutes is not None:
        bought.append(
            await payments_service.pay_ahead(
                db,
                tax_code,
                AheadData(
                    minutes=payload.weekend_ahead_minutes,
                    # Its own rate, whatever is written here.
                    cents_per_hour=1,
                    weekend_online=True,
                    payment=payload.payment,
                ),
                now,
            ),
        )

    for payment in bought:
        await pay_in_part(db, payment, budget)


# An annual fee owed, paid now with the other of its year.
@router.post(
    "/{tax_code}/payments/fees/{fee_id}/settlement",
    response_model=StudentPaymentsResponse,
)
async def settle_membership_fee(
    tax_code: str,
    fee_id: RowId,
    payload: PaymentData,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _member_or_404(db, tax_code.upper())
    await online_payments.close_open(db, member.tax_code, now_in_rome())
    before = await payment_notices.paid_items(db, member.tax_code)

    for owed_id in await owed_with(db, member.tax_code, [fee_id]):
        await settle_fee(db, member.tax_code, owed_id, payload, now_in_rome().date())

    return await _saved(db, member, identity, background, before)


# Revoking what was paid in the app gives it back on Stripe first: refused, nothing
# is revoked. Only a paid item of the member's is linked, so revoking it passes.
async def _refund(
    db: AsyncSession,
    paid_in_app: tuple[int | None, int],
    item: str,
) -> None:
    link, cents = paid_in_app

    if link is not None:
        await online_payments.refund_part(db, link, cents, f"revoke-{link}-{item}")


# Balances a revoked payment takes with it: those paid in the app given back first.
async def _take_back(db: AsyncSession, balances: list[PaymentBalance]) -> None:
    for balance in balances:
        if balance.paid_on is not None:
            await _refund(
                db,
                (balance.online_payment_id, balance.cash_cents),
                f"balance-{balance.id}",
            )

    await drop_balances(db, balances)


# A payment taken back: the hours it covered or settled are to settle again.
@router.delete(
    "/{tax_code}/payments/{payment_id}",
    response_model=StudentPaymentsResponse,
)
async def cancel_payment(
    tax_code: str,
    payment_id: RowId,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _member_or_404(db, tax_code.upper(), student=True)
    await refuse_pending_pupil(db, member.tax_code)
    payment = await db.get(StudentPayment, payment_id)
    paid_in_app: tuple[int | None, int] = (None, 0)
    revoked: payment_notices.Revoked | None = None

    # Bought and not paid: nothing to give back, nobody to tell.
    if (
        payment is not None
        and payment.student_tax_code == member.tax_code
        and not payment.unpaid
    ):
        paid_in_app = (payment.online_payment_id, payment.amount_cents)
        # Paid in part: the whole goes, its balances' payments too.
        taken = await balances_after(db, payment_id=payment.id)
        revoked = payment_notices.revoked_payment(
            payment,
            taken,
            owed_again=not await payments_service.unused_ahead(
                db,
                payment,
                now_in_rome(),
            ),
        )
        await _take_back(db, taken)

    await _refund(db, paid_in_app, f"payment-{payment_id}")
    await payments_service.cancel_payment(db, member.tax_code, payment_id)

    return await _revoked(db, member, revoked, identity, background)


# January's renewal taken back, by either of its two fees: both go, with the year
# they enrolled, which is to renew again until the renewal closes.
@router.delete(
    "/{tax_code}/payments/fees/{fee_id}/settlement",
    response_model=StudentPaymentsResponse,
)
async def cancel_membership_fee_payment(
    tax_code: str,
    fee_id: RowId,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _member_or_404(db, tax_code.upper())
    # Refused before anything goes back on Stripe.
    pair = annual_renewal.renewal_to_revoke(
        member,
        await member_fees(db, member.tax_code),
        fee_id,
        now_in_rome().date(),
    )
    enrolment = pair[0]
    revoked = payment_notices.revoked_fees(pair)

    for fee in pair:
        await _take_back(db, await balances_after(db, fee_id=fee.id))

    # Paid with one payment: one refund of both.
    await _refund(
        db,
        (enrolment.online_payment_id, sum(fee.cash_cents for fee in pair)),
        f"renewal-{enrolment.id}",
    )
    await annual_renewal.revoke_renewal(db, member, pair, now_in_rome())

    return await _revoked(db, member, revoked, identity, background)


# A balance's payment taken back: owed again, its own balance gone.
@router.delete(
    "/{tax_code}/payments/balances/{balance_id}/settlement",
    response_model=StudentPaymentsResponse,
)
async def cancel_balance_settlement(
    tax_code: str,
    balance_id: RowId,
    db: DbSession,
    identity: Admin,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    await lock_account(db, tax_code.upper())
    member = await _member_or_404(db, tax_code.upper())
    balance = await paid_balance(db, member.tax_code, balance_id)
    taken = await balances_after(db, balance=balance)
    revoked = payment_notices.revoked_balance(balance, taken)
    await _take_back(db, taken)
    await _refund(
        db,
        (balance.online_payment_id, balance.cash_cents),
        f"balance-{balance_id}",
    )
    await cancel_balance_payment(db, member.tax_code, balance_id)

    return await _revoked(db, member, revoked, identity, background)


# A revocation committed: the family hears of it once the pushes can go.
async def _revoked(
    db: AsyncSession,
    member: Member,
    revoked: payment_notices.Revoked | None,
    identity: IdentityContext,
    background: BackgroundTasks,
) -> StudentPaymentsResponse:
    if revoked is not None:
        await payment_notices.payment_revoked(
            db,
            member.tax_code,
            revoked,
            by=identity.tax_code,
        )

    await db.commit()
    background.add_task(push.deliver, push.queued(db))

    return await _admin_response(db, member)
