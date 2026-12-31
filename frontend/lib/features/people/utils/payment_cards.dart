import '../../../core/utils/rome_clock.dart';
import '../models/student_payments_item.dart';
import '../widgets/settle_items.dart';
import 'payments_strings.dart';
import 'renewal_strings.dart';

// One thing paid or to pay, a card of its own: a package, the monthly fees, hours ahead, hours done, a balance.
class PaymentCardItem
{
  // What it is and how it stands: «Pacchetto pagato parzialmente».
  final String title;

  // Under the title, what explains it: the amount to pay, the day it ended, the months.
  final String? line;

  final bool inOrder;

  // Under the rule, over the bar or the months: whose hours they are.
  final String? hoursLine;

  // A package's hours, or those paid ahead.
  final ({int used, int total})? hours;
  final bool ahead;

  final List<MonthStateItem>? months;

  // The enrolment and the insurance of a year.
  final bool annual;

  const PaymentCardItem({
    required this.title,
    this.line,
    required this.inOrder,
    this.hoursLine,
    this.hours,
    this.ahead = false,
    this.months,
    this.annual = false,
  });

  bool get hasDetails => hoursLine != null || hours != null || months != null;
}

// The annual fees owed, the package or the fee, the hours ahead, then what else is owed; never empty.
List<PaymentCardItem> paymentCardsOf(StudentPaymentsItem payments)
{
  final List<PaymentHistoryRow> tariffOwed = tariffOwedRows(payments);
  final List<PaymentHistoryRow> aheadOwed = _aheadOwedRows(payments, 'AHEAD');
  final List<PaymentHistoryRow> weekendOwed = _aheadOwedRows(payments, 'WEEKEND_AHEAD');
  final AheadStatusItem? ahead = payments.tariff?.isHourly == true ? payments.ahead : null;
  final AheadStatusItem? weekend = payments.weekendAhead;

  final List<PaymentHistoryRow> told = [
    ...tariffOwed,
    if (ahead != null) ...aheadOwed,
    if (weekend != null) ...weekendOwed,
  ];
  final List<SettleItem> apart = [
    for (final item in settleItemsOf(payments))
      if (!item.isFee && !told.contains(item.whole)) item,
  ];

  // Whoever left: only what is still owed.
  final List<PaymentCardItem> fees = annualFeesCardsOf(payments);
  bool shown(List<PaymentHistoryRow> owed) =>
      !payments.readOnly || owed.isNotEmpty || (apart.isEmpty && fees.isEmpty);

  final List<PaymentCardItem> cards = [
    ...fees,
    if (byPackageOrMonth(payments) && shown(tariffOwed)) _tariffCard(payments, tariffOwed),
    if (ahead != null && shown(aheadOwed)) _aheadCard(ahead, aheadOwed, weekend: false),
    if (weekend != null && shown(weekendOwed)) _aheadCard(weekend, weekendOwed, weekend: true),
    for (final item in apart)
      PaymentCardItem(title: itemToPay(item.name), line: itemAmount(item.cents, item.line?.minutes), inOrder: false),
  ];

  return cards.isEmpty ? [PaymentCardItem(title: kInOrder, inOrder: true)] : cards;
}

PaymentCardItem _tariffCard(StudentPaymentsItem payments, List<PaymentHistoryRow> owed)
{
  final DateTime today = romeNow();
  final bool monthly = payments.tariff!.isMonthly;
  final bool renew = payments.state == PaymentState.renew;
  final PackageStatusItem? package = monthly ? null : payments.package;

  return PaymentCardItem(
    title: paymentStateTitle(payments),
    line: switch (renew)
    {
      true when monthly => monthsInWords(feesToPay(payments, today)),
      true => renewalLine(payments, today),
      false => owed.isEmpty ? null : toPay(_centsOf(owed)),
    },
    inOrder: tariffInOrder(payments),
    hoursLine: renew ? overHoursLine(payments) : null,
    hours: package == null ? null : (used: package.usedMinutes, total: package.totalMinutes),
    months: payments.months,
  );
}

PaymentCardItem _aheadCard(AheadStatusItem ahead, List<PaymentHistoryRow> owed, {required bool weekend})
{
  final int minutes = ahead.totalMinutes;
  final bool inOrder = owed.isEmpty;

  return PaymentCardItem(
    title: inOrder
        ? (weekend ? weekendAheadPaidLine(minutes) : aheadPaidLine(minutes))
        : (weekend ? kWeekendAheadPartPaid : kAheadPartPaidCell),
    line: inOrder ? null : toPay(_centsOf(owed)),
    inOrder: inOrder,
    // In order the title names them already.
    hoursLine: inOrder ? null : (weekend ? weekendAheadHours(minutes) : aheadHours(minutes)),
    hours: (used: ahead.usedMinutes, total: minutes),
    ahead: true,
  );
}

// The enrolment with its insurance; one of them alone, or a balance of theirs, by its own name.
List<PaymentCardItem> annualFeesCardsOf(StudentPaymentsItem payments)
{
  return [
    for (final item in owedFeesOf(payments))
      if (item.fee case final fee? when fee.withInsurance)
        PaymentCardItem(title: feesToPayTitle(fee.year!), line: item.period, inOrder: false, annual: true)
      else
        PaymentCardItem(title: itemToPay(item.name), line: itemAmount(item.cents, null), inOrder: false, annual: true),
  ];
}

int _centsOf(List<PaymentHistoryRow> rows) => rows.fold(0, (sum, row) => sum + row.amountCents);

// What part payments left of the hours ahead not used up yet: it stays with their bar.
List<PaymentHistoryRow> _aheadOwedRows(StudentPaymentsItem payments, String kind)
{
  final Iterable<PaymentHistoryRow> open = payments.history.where(
    (row) => row.kind == kind && row.isPartial && row.state != PaymentHistoryState.ended,
  );

  return [
    for (final row in payments.history)
      if (row.isBalance && !row.isPaid && row.balanceOf == kind &&
          open.any((ahead) => ahead.paidOn == row.leftByPaidOn && ahead.wholeCents == row.leftByWholeCents))
        row,
  ];
}
