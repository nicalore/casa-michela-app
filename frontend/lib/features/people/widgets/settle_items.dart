import '../models/student_payments_item.dart';
import '../utils/payments_strings.dart';
import '../utils/renewal_strings.dart';

// Half a cent goes up, as the server works it out.
int settleHourCents(int minutes, int centsPerHour) => (minutes * centsPerHour * 2 + 60) ~/ 120;

// One day of a line of hours: its lessons together.
class SettleDay
{
  final DateTime day;
  final int minutes;
  // At the line's own rate.
  final int cents;
  final bool opening;
  // Under the tariff in force: what a renewal or hours ahead may take.
  final bool current;
  // Not confirmed yet: its hours may still change.
  final bool toConfirm;

  const SettleDay({
    required this.day,
    required this.minutes,
    required this.cents,
    required this.opening,
    required this.current,
    this.toConfirm = false,
  });
}

// A line of hours with its days, or an annual fee owed.
class SettleItem
{
  // «Ore online nel weekend», «Assicurazione 2026».
  final String name;
  // The name with the hours: «Ore online nel weekend: 3h».
  final String title;
  final String? period;
  final HoursLineItem? line;
  final List<SettleDay> days;
  // The enrolment with its insurance.
  final PaymentHistoryRow? fee;
  // What a part payment left: whole, like a fee.
  final PaymentHistoryRow? balance;
  // A package or a month bought and not paid: whole too.
  final PaymentHistoryRow? purchase;

  const SettleItem({
    required this.name,
    required this.title,
    this.period,
    this.line,
    this.days = const [],
    this.fee,
    this.balance,
    this.purchase,
  });

  // Online at the weekend keeps its own rate.
  bool get rateEditable => line != null && !line!.isWeekendOnline;

  int get count => line == null ? 1 : days.length;

  // A fee, a balance or a purchase: one amount, no days.
  PaymentHistoryRow? get whole => fee ?? balance ?? purchase;

  // Membership and insurance, or a balance left of them: a part payment pays them first and whole.
  bool get isFee => fee != null || const {'MEMBERSHIP_FEE', 'INSURANCE_FEE'}.contains(balance?.balanceOf);

  int get cents => line?.cents ?? whole!.amountCents;

  // The two fees of the row, as the server knows them.
  List<int> get feeIds => [?fee?.feeId, ?fee?.insuranceFeeId];
}

List<SettleItem> settleItemsOf(StudentPaymentsItem payments)
{
  return [
    // Hours wait for the initial set-up; fees are paid whatever it says.
    if (!payments.openingPending)
      for (final HoursLineItem line in payments.lines)
        if (!line.isOver && line.cents > 0 && line.parts.isNotEmpty)
          SettleItem(
            name: kHoursTitles[line.kind] ?? '',
            title: '${kHoursTitles[line.kind] ?? ''}: ${hoursText(line.minutes).replaceAll(' ', ' ')}',
            period: lessonDaysText([for (final part in line.parts) part.day], interleaved: line.interleaved),
            line: line,
            days: _daysOf(line),
          ),
    for (final PaymentHistoryRow row in payments.history)
      if (row.isUnpaidPurchase)
        SettleItem(name: historyTitle(row), title: historyTitle(row), period: historyLine(row), purchase: row),
    for (final PaymentHistoryRow row in payments.history)
      if (row.isBalance && !row.isPaid && row.balanceId != null)
        SettleItem(name: balanceTitle(row), title: balanceTitle(row), period: historyLine(row), balance: row),
    for (final PaymentHistoryRow row in withFeesTogether(payments.history))
      if (row.isFee && !row.isPaid && row.feeId != null)
        SettleItem(
          name: annualFeeTitle(row),
          title: annualFeeTitle(row),
          period: row.insuranceCents != null
              ? renewalAmounts(row.amountCents - row.insuranceCents!, row.insuranceCents!)
              : (row.recordedOn == null ? null : feeDueSince(row.recordedOn!)),
          fee: row,
        ),
  ];
}

// The enrolment and the insurance, always owed together: a card of their own.
List<SettleItem> owedFeesOf(StudentPaymentsItem payments) =>
    settleItemsOf(payments).where((item) => item.isFee).toList();

// The administrator's window: the fees on top, as the money pays them first.
List<SettleItem> feesFirst(List<SettleItem> items) => [
  ...items.where((item) => item.isFee),
  ...items.where((item) => !item.isFee),
];

List<SettleDay> _daysOf(HoursLineItem line)
{
  final Map<DateTime, List<LessonPartItem>> byDay = {};

  for (final LessonPartItem part in line.parts)
  {
    byDay.putIfAbsent(DateTime(part.day.year, part.day.month, part.day.day), () => []).add(part);
  }

  final List<DateTime> days = byDay.keys.toList()..sort();

  return [
    for (final DateTime day in days)
      SettleDay(
        day: day,
        minutes: byDay[day]!.fold(0, (sum, part) => sum + part.minutes),
        cents: byDay[day]!.fold(0, (sum, part) => sum + part.cents),
        opening: byDay[day]!.every((part) => part.opening),
        current: byDay[day]!.every((part) => part.current),
        toConfirm: byDay[day]!.any((part) => part.toConfirm),
      ),
  ];
}

// Something to settle: «PAGA» shows only then.
bool hasSomethingToSettle(StudentPaymentsItem payments) => settleItemsOf(payments).isNotEmpty;
