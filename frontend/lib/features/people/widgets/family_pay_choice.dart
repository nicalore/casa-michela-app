import '../../../core/utils/json_parsing.dart' show formatDateOnly;
import '../models/annual_renewal_item.dart';
import '../models/student_payments_item.dart';
import '../utils/payments_strings.dart';
import 'payment_dialog_parts.dart' show paymentToday;
import 'settle_items.dart';

// The tariff bought again as it stands: what, how much, from when; and the hours it takes over at once.
class FamilyRenewal
{
  final String title;
  final String detail;
  // When a package starts; a month's fee says its month in the detail already.
  final String? when;
  final String? note;
  // Starting when the running package or the paid month ends.
  final bool later;
  final int cents;
  // The month a fee is for; none for a package.
  final DateTime? month;

  // The hours done before it, which it takes.
  final String? coverNote;

  const FamilyRenewal({
    required this.title,
    required this.detail,
    this.when,
    this.note,
    required this.later,
    required this.cents,
    this.month,
    this.coverNote,
  });
}

// As the admin's renewal: a package or a month, never while the set-up waits or another is queued.
FamilyRenewal? familyRenewalOf(StudentPaymentsItem payments)
{
  final StudentTariffItem? tariff = payments.tariff;

  if (tariff == null ||
      tariff.isHourly ||
      payments.readOnly ||
      payments.tariffToAgree ||
      payments.openingPending ||
      payments.queued != null)
  {
    return null;
  }

  final DateTime today = paymentToday();

  if (tariff.isPackage)
  {
    final PackageStatusItem? package = payments.package;

    if (package != null && package.running)
    {
      return FamilyRenewal(
        title: kRenewPackageTitle,
        detail: hoursCount(tariff.packageHours ?? 0),
        when: kAtPackageEnd,
        note: stillLeft(package.leftMinutes),
        later: true,
        cents: tariff.amountCents,
      );
    }

    final List<LessonPartItem> over = [
      for (final LessonPartItem part in payments.line('OVER_PACKAGE')?.parts ?? const <LessonPartItem>[])
        if (part.current) part,
    ];

    return FamilyRenewal(
      title: packageTitle(tariff.packageHours ?? 0),
      detail: '',
      when: startsFromDay(over.isEmpty ? today : over.first.day),
      later: false,
      cents: tariff.amountCents,
      coverNote: over.isEmpty ? null : overPackageTakenAtOnce(over.fold(0, (sum, part) => sum + part.minutes)),
    );
  }

  final DateTime month = DateTime(today.year, today.month);
  final bool paid = payments.monthPaid(today);
  final DateTime bought = paid ? DateTime(month.year, month.month + 1) : month;

  // The next month waits for those gone by.
  if (paid && pastFeesOf(payments).isNotEmpty)
  {
    return null;
  }

  // This month bought now: its hours over the fee are paid by it.
  final List<LessonPartItem> over = paid
      ? const []
      : [
          for (final LessonPartItem part in payments.line('OVER_FEE')?.parts ?? const <LessonPartItem>[])
            if (part.current && part.day.year == today.year && part.day.month == today.month) part,
        ];
  final int covered = over.fold(0, (sum, part) => sum + part.minutes);

  return FamilyRenewal(
    title: paid ? kRenewMonthTitle : feeTitle(bought),
    detail: paid ? monthTitle(bought) : '',
    later: paid,
    cents: tariff.amountCents,
    month: bought,
    coverNote: covered > 0 ? doneIncluded(covered) : null,
  );
}

// Months gone by with lessons and no fee, each to be bought.
List<FamilyRenewal> pastFeesOf(StudentPaymentsItem payments)
{
  final DateTime today = paymentToday();

  if (payments.tariff?.isMonthly != true || payments.readOnly || payments.openingPending || payments.queued != null)
  {
    return const [];
  }

  return [
    for (final DateTime month in monthsWithoutFee(payments))
      if (month.isBefore(DateTime(today.year, today.month)))
        FamilyRenewal(
          title: feeTitle(month),
          detail: '',
          later: false,
          cents: payments.tariff!.amountCents,
          month: month,
          coverNote: doneIncluded(
            payments.line('OVER_FEE')!.minutesWhere((part) => part.day.year == month.year && part.day.month == month.month),
          ),
        ),
  ];
}

// Hours paid ahead: an hourly tariff, nothing waiting.
bool familyPaysAhead(StudentPaymentsItem payments)
{
  final StudentTariffItem? tariff = payments.tariff;

  return tariff != null &&
      tariff.isHourly &&
      !payments.readOnly &&
      !payments.tariffToAgree &&
      !payments.openingPending &&
      payments.queued == null;
}

// Online at the weekend paid ahead: any tariff, at its own rate, whatever waits.
bool familyPaysWeekendAhead(StudentPaymentsItem payments)
{
  return payments.tariff != null &&
      payments.weekendOnlineCents != null &&
      !payments.readOnly &&
      !payments.tariffToAgree &&
      !payments.openingPending;
}

// «PAGA», for a family and for an administrator: anything owed, the year or the tariff to renew, or hours to pay ahead.
bool familyCanPay(StudentPaymentsItem payments)
{
  return payments.renewal != null ||
      hasSomethingToSettle(payments) ||
      familyRenewalOf(payments) != null ||
      pastFeesOf(payments).isNotEmpty ||
      familyPaysAhead(payments) ||
      familyPaysWeekendAhead(payments);
}

// What a family ticks before Stripe: owed items day by day, the renewal, hours ahead; the total as the server
// would price it. Hours ahead ticked take the hours they pay for out of what is owed.
class FamilyPayChoice
{
  final StudentPaymentsItem payments;

  final List<SettleItem> items;

  // For each item the indices of its ticked days; a fee has one.
  final List<Set<int>> ticked;

  final FamilyRenewal? renewal;
  bool renewalTicked;

  // January: both fees of the new year, one choice, ticked from the start.
  final AnnualRenewalItem? enrolment;
  bool enrolmentTicked;

  late final List<FamilyRenewal> pastFees = pastFeesOf(payments);
  late final Set<int> pastTicked = {for (var i = 0; i < pastFees.length; i++) i};

  // Back to this page from Stripe, when it is not the payments page.
  final String? returnPath;

  final bool ahead;
  bool aheadTicked = false;
  int aheadMinutes = 0;

  final bool weekendAhead;
  bool weekendAheadTicked = false;
  int weekendAheadMinutes = 0;

  // The oldest owed days the minutes bought pay for whole: the server takes them in order.
  Set<DateTime> _paidAhead(String kind, int minutes)
  {
    final List<SettleDay> days = items.where((item) => item.line?.kind == kind).firstOrNull?.days ?? const [];
    final Set<DateTime> paid = {};
    var left = minutes;

    for (final SettleDay day in days)
    {
      if (day.minutes > left)
      {
        break;
      }

      left -= day.minutes;
      paid.add(day.day);
    }

    return paid;
  }

  bool _owes(String kind) => items.any((item) => item.line?.kind == kind);

  // What is owed starts ticked, the renewals too when due; from the year's card its fees alone, the rest there to
  // add. A member's own fees, not a pupil's: the year's renewal alone is paid here. [owedFees]: «Iscrizioni» read by
  // the family, who pay fees owed too.
  FamilyPayChoice(this.payments, {this.returnPath, bool renewing = false, bool owedFees = false})
      : items = payments.student || owedFees ? settleItemsOf(payments) : const [],
        ticked = [
          if (payments.student || owedFees)
            for (final SettleItem item in settleItemsOf(payments))
              {if (!renewing) for (var i = 0; i < item.count; i++) i},
        ],
        enrolment = payments.renewal,
        enrolmentTicked = payments.renewal != null,
        renewal = familyRenewalOf(payments),
        renewalTicked = !renewing && payments.state == PaymentState.renew && familyRenewalOf(payments) != null,
        ahead = familyPaysAhead(payments),
        weekendAhead = familyPaysWeekendAhead(payments);

  bool get anything => enrolment != null || items.isNotEmpty || renewal != null || ahead || weekendAhead;

  // Paid by the hours ahead ticked: not ticked, not counted, not touchable.
  bool covered(int item, int day)
  {
    final SettleItem settle = items[item];
    final HoursLineItem? line = settle.line;

    if (line == null)
    {
      return false;
    }

    final DateTime date = settle.days[day].day;

    if (weekendAheadTicked && line.kind == 'WEEKEND_ONLINE' && _paidAhead(line.kind, weekendAheadMinutes).contains(date))
    {
      return true;
    }

    return aheadTicked && line.kind == 'HOURLY' && _paidAhead(line.kind, aheadMinutes).contains(date);
  }

  bool wholeCovered(int item) => [for (var i = 0; i < items[item].count; i++) covered(item, i)].every((each) => each);

  // The ticked days left once the covered ones are out.
  Set<int> chosen(int item) => {for (final i in ticked[item]) if (!covered(item, i)) i};

  int cents(int item)
  {
    final SettleItem settle = items[item];
    final Set<int> days = chosen(item);

    final PaymentHistoryRow? whole = settle.whole;

    if (whole != null)
    {
      return days.isEmpty ? 0 : whole.amountCents;
    }

    return [for (final i in days) settle.days[i].cents].fold(0, (a, b) => a + b);
  }

  // A covered day costs nothing here.
  int dayCents(int item, int day) => covered(item, day) ? 0 : items[item].days[day].cents;

  // The ticked days, or with none ticked what is left to tick.
  int shownCents(int item)
  {
    final SettleItem settle = items[item];

    if (chosen(item).isNotEmpty)
    {
      return cents(item);
    }

    if (settle.line == null || ![for (var i = 0; i < settle.count; i++) covered(item, i)].contains(true))
    {
      return settle.cents;
    }

    return [for (var i = 0; i < settle.count; i++) dayCents(item, i)].fold(0, (a, b) => a + b);
  }

  int get aheadCents =>
      aheadTicked && aheadMinutes > 0 ? settleHourCents(aheadMinutes, payments.tariff!.amountCents) : 0;

  int get weekendAheadCents => weekendAheadTicked && weekendAheadMinutes > 0
      ? settleHourCents(weekendAheadMinutes, payments.weekendOnlineCents ?? 0)
      : 0;

  int get total =>
      [for (var i = 0; i < items.length; i++) cents(i)].fold(0, (a, b) => a + b) +
      [for (final i in pastTicked) pastFees[i].cents].fold<int>(0, (a, b) => a + b) +
      (renewalTicked && renewal != null ? renewal!.cents : 0) +
      (enrolmentTicked && enrolment != null ? enrolment!.cents : 0) +
      aheadCents +
      weekendAheadCents;

  String? get aheadNote => aheadTicked && _owes('HOURLY') ? kUnsettledTakenNow : null;

  String? get weekendAheadNote => weekendAheadTicked && _owes('WEEKEND_ONLINE') ? kUnsettledTakenNow : null;

  // Something with a price: the server refuses an empty choice too.
  bool get chosenAnything => total > 0;

  // Hours ahead ticked with none written.
  bool get aheadWithoutHours => (aheadTicked && aheadMinutes == 0) || (weekendAheadTicked && weekendAheadMinutes == 0);

  // The monthly fees ticked: months gone by, this one or the next.
  List<DateTime> get _feeMonths => [
    for (final i in pastTicked) pastFees[i].month!,
    if (renewalTicked) ?renewal?.month,
  ]..sort();

  // What the server prices and Stripe takes. [app]: back to the phone app's page, not the web app.
  Map<String, dynamic> payload({required bool app})
  {
    final List<Map<String, dynamic>> hours = [];
    final List<int> fees = [];
    final List<int> balances = [];
    final List<int> purchases = [];

    for (var i = 0; i < items.length; i++)
    {
      final SettleItem item = items[i];
      final List<int> days = chosen(i).toList()..sort();
      final HoursLineItem? line = item.line;
      final int? balanceId = item.balance?.balanceId;
      final int? purchaseId = item.purchase?.paymentId;

      if (days.isEmpty)
      {
        continue;
      }

      if (line != null)
      {
        hours.add({
          'hours_kind': line.kind,
          'days': [for (final int day in days) formatDateOnly(item.days[day].day)],
          'expected_minutes': line.minutes,
        });
      }
      else if (item.fee != null)
      {
        fees.addAll(item.feeIds);
      }
      else if (balanceId != null)
      {
        balances.add(balanceId);
      }
      else if (purchaseId != null)
      {
        purchases.add(purchaseId);
      }
    }

    return {
      'hours': hours,
      'fee_ids': fees,
      // Always whole: families never pay in part.
      'balance_ids': balances,
      'purchase_ids': purchases,
      // A fee by its month, a package as it stands.
      'renewal': renewalTicked && renewal != null && renewal!.month == null,
      'renewal_months': [for (final month in _feeMonths) formatDateOnly(month)],
      'annual_renewal': enrolmentTicked && enrolment != null,
      'ahead_minutes': aheadCents > 0 ? aheadMinutes : null,
      'weekend_ahead_minutes': weekendAheadCents > 0 ? weekendAheadMinutes : null,
      'return_to': app ? 'APP' : 'WEB',
      if (returnPath != null) 'return_path': returnPath,
    };
  }

  void toggleItem(int item)
  {
    final List<int> free = [for (var i = 0; i < items[item].count; i++) if (!covered(item, i)) i];
    final bool all = free.every(ticked[item].contains);

    if (all)
    {
      ticked[item].removeAll(free);
    }
    else
    {
      ticked[item].addAll(free);
    }
  }

  void toggleDay(int item, int day)
  {
    if (covered(item, day))
    {
      return;
    }

    if (!ticked[item].remove(day))
    {
      ticked[item].add(day);
    }
  }
}
