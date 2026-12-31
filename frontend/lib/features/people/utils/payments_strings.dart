import '../../../core/language/app_language.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/rome_clock.dart';
import '../../../core/utils/week_range.dart';
import '../../association/tabs/tariffs/tariffs_strings.dart' show kInsuranceFee, kMembershipFee;
import '../models/student_payments_item.dart';
import 'renewal_strings.dart' show renewalItemTitle;

String get kPaymentsSection => tr('Pagamenti', 'Payments');

String get kTariffFigure => tr('Tariffa', 'Rate');
String get kCostFigure => tr('Costo', 'Cost');
String get kPaymentMethodFigure => tr('Modalità di pagamento', 'Payment method');

String get kInOrder => tr('In regola', 'Up to date');

String toPay(int cents) => tr('Da pagare ${formatAmount(cents)}', 'Due ${formatAmount(cents)}');

// "venerdì 6 novembre", inside a sentence.
String dayInSentence(DateTime day)
{
  final String label = formatWeekdayColumnLabel(day);

  // English weekdays keep their capital.
  return isEnglish ? label : '${label[0].toLowerCase()}${label.substring(1)}';
}

String packageEnded(DateTime day) =>
    tr('Pacchetto terminato ${dayInSentence(day)}', 'Package ended on ${dayInSentence(day)}');

String feeNotRenewed(DateTime month) =>
    tr('Quota di ${formatMonthName(month)} non ancora rinnovata', '${formatMonthName(month)} fee not renewed yet');

Map<String, String> get kTariffKindLabels => {
  'HOURLY': tr('A ore', 'Hourly'),
  'PACKAGE': tr('Pacchetto', 'Hours package'),
  'MONTHLY': tr('Quota mensile', 'Monthly fee'),
};

String tariffCost(String kind, int cents, int? packageHours)
{
  final String amount = formatAmount(cents);

  return switch (kind)
  {
    'HOURLY' => tr('$amount l’ora', '$amount an hour'),
    'PACKAGE' => packageHours == 1
        ? tr('$amount per 1 ora', '$amount for 1 hour')
        : tr('$amount per $packageHours ore', '$amount for $packageHours hours'),
    _ => tr('$amount al mese', '$amount a month'),
  };
}

Map<String, String> get kPaymentMethodLabels => {
  'CASH': tr('Contanti', 'Cash'),
  'BANK_TRANSFER': tr('Bonifico bancario', 'Bank transfer'),
  'IN_APP': tr('In App', 'In-app'),
};

bool _endsInMinutes(int minutes) => minutes % 60 != 0;

// Agrees with the last unit: "1h rimasta", "7h rimaste", "7h 30m rimasti".
String _agreeing(int minutes, String one, String many, String masculine)
{
  if (_endsInMinutes(minutes))
  {
    return masculine;
  }

  return _one(minutes) ? one : many;
}

// «0h», never «0m».
String hoursText(int minutes) => minutes == 0 ? '0h' : formatMinutes(minutes);

String usedLabel(int minutes) =>
    '${hoursText(minutes)} ${tr(_agreeing(minutes, 'usata', 'usate', 'usati'), 'used')}';

String leftLabel(int minutes) =>
    '${hoursText(minutes)} ${leftWord(minutes)}';

// The word after the hours alone, for figures setting the hours larger.
String leftWord(int minutes) => tr(_agreeing(minutes, 'rimasta', 'rimaste', 'rimasti'), 'left');

String paidWord(int minutes) => tr(_agreeing(minutes, 'pagata', 'pagate', 'pagati'), 'paid');

String get kToPayUnit => tr('da pagare', 'due');

// The home's payments figure: "Pacchetto da 20 ore"; packages hold whole hours.
String packageOfHours(int minutes)
{
  final int hours = minutes ~/ 60;

  return hours == 1
      ? tr('Pacchetto da 1 ora', '1-hour package')
      : tr('Pacchetto da $hours ore', '$hours-hour package');
}

String get kFeeNotPaid => tr('Non pagata', 'Not paid');
String get kPackageUsedUp => tr('Esaurito', 'Used up');

// Paid in part, the rest still owed: the month's fee, the hours by the hour.
String get kFeePartPaid => tr('Pagata parzialmente', 'Partly paid');
String get kHoursPartPaid => tr('Pagate parzialmente', 'Partly paid');
String get kPackagePartPaid => tr('Pagato parzialmente', 'Partly paid');
// Bought «Non pagato»: running, owed whole.
String get kPackageNotPaid => tr('Non pagato', 'Not paid');

// The children's table, where no label says what the value is about; the status card says the last too.
String get kFeePaidCell => tr('Quota pagata', 'Fee paid');
String get kFeePartPaidCell => tr('Quota pagata parzialmente', 'Fee partly paid');
String get kPackagePartPaidCell => tr('Pacchetto pagato parzialmente', 'Package partly paid');
String get kPackageNotPaidCell => tr('Pacchetto non pagato', 'Package not paid');
String get kAheadPartPaidCell => tr('Anticipo pagato parzialmente', 'Advance partly paid');
String get kFeeNotPaidCell => tr('Quota non pagata', 'Fee not paid');

// The online hours at the weekend paid ahead in part: their card's title.
String get kWeekendAheadPartPaid => tr('Anticipo weekend pagato parzialmente', 'Weekend advance partly paid');

String get kNoActivePackage => tr('Nessuna tariffa attiva', 'No active fare');

// After the hours of each line to settle.
String hoursLineUnit(String kind, int minutes)
{
  return switch (kind)
  {
    'HOURLY' => tr(_agreeing(minutes, 'svolta', 'svolte', 'svolti'), 'done'),
    'OVER_PACKAGE' => tr('oltre il pacchetto', 'over the package'),
    'OVER_FEE' => tr('oltre la quota', 'over the fee'),
    _ => tr('online nel weekend da pagare', 'online at the weekend due'),
  };
}

String get kMonthPaid => tr('Pagata', 'Paid');

// The buttons between the summary and the status.
String get kChangeTariffLabel => tr('CAMBIA TARIFFA', 'CHANGE RATE');
String get kGiveTariffLabel => tr('ASSEGNA TARIFFA', 'ASSIGN RATE');
String get kChangeRateLabel => tr('CAMBIA COSTO ORARIO', 'CHANGE HOURLY COST');
String get kSettleLabel => tr('SALDA', 'SETTLE');
String get kCancelPaymentLabel => tr('REVOCA PAGAMENTO', 'REVOKE PAYMENT');
// A package or a month bought and not paid: nothing paid to revoke, the purchase goes.
String get kCancelPackageLabel => tr('REVOCA PACCHETTO', 'REVOKE PACKAGE');
String get kCancelFeeLabel => tr('REVOCA QUOTA', 'REVOKE FEE');
String get kConfirmCancelLabel => tr('REVOCA', 'REVOKE');

// The confirm button of the change windows; the renewal's is «RINNOVA».
String get kChangeLabel => tr('CAMBIA', 'CHANGE');
String get kGiveLabel => tr('ASSEGNA', 'ASSIGN');
String get kPayLabel => tr('PAGA', 'PAY');

String get kPackageQueuedReason => tr(
  'Già rinnovato: il prossimo pacchetto parte alla fine di questo.',
  'Already renewed: the next package starts when this one ends.',
);
String get kMonthQueuedReason => tr('Prossimo mese già pagato.', 'Next month already paid.');
String get kMonthQueuedPartReason => tr('Prossimo mese già pagato parzialmente.', 'Next month already partly paid.');
String get kMonthQueuedUnpaidReason => tr('Prossimo mese già preso, ancora da pagare.', 'Next month already taken, still due.');

// A month of the strip paid in part: the word under it, where words fit.
String get kMonthPartShort => tr('Parziale', 'Partial');
// Bought and not paid: running, owed whole.
String get kMonthUnpaidShort => tr('Da pagare', 'Due');

// [startsOn] null: the new one waits for the package, or the hours paid ahead, to end.
String changeQueuedReason(DateTime? startsOn, {bool ahead = false})
{
  final String end = ahead
      ? tr('alla fine delle ore in anticipo', 'when the hours paid in advance run out')
      : tr('alla fine di questo pacchetto', 'when this package ends');
  final String when = startsOn == null ? end : _from(startsOn);

  return tr('Tariffa già cambiata: parte $when.', 'Rate already changed: it starts $when.');
}

// "da dicembre" on the 1st, "da lunedì 15 giugno" otherwise.
String _from(DateTime day)
{
  return day.day == 1
      ? tr('da ${formatMonthName(day)}', 'from ${formatMonthName(day)}')
      : tr('da ${dayInSentence(day)}', 'from ${dayInSentence(day)}');
}

// Dialogs.
String get kTariffEyebrow => tr('Tariffa', 'Rate');
String get kPaymentEyebrow => tr('Pagamento', 'Payment');

String get kRenewPackageTitle => tr('Rinnova pacchetto', 'Renew package');
String get kRenewMonthTitle => tr('Rinnova quota', 'Renew fee');
String get kChangeTariffTitle => tr('Cambia tariffa', 'Change rate');
String get kGiveTariffTitle => tr('Assegna tariffa', 'Assign rate');
String get kChangeRateTitle => tr('Cambia costo orario', 'Change hourly cost');
// The settle window: what is owed, ticked item by item and day by day.
String get kToSettleBlock => tr('Da pagare', 'Due');
String get kSettleTotal => tr('Totale', 'Total');
String get kNothingChosen => tr('Scegli almeno una voce da pagare.', 'Choose at least one item to settle.');
String get kPayAheadTitle => tr('Paga in anticipo', 'Pay in advance');

String get kAheadHoursLabel => tr('Ore', 'Hours');
String get kAheadHoursHint => tr('Es. 10', 'E.g. 10');

// Hours ahead's price, a dash until hours are written.
String amountOrDash(int cents) => cents > 0 ? formatAmount(cents) : '—';
String get kAheadHoursMissing =>
    tr('Indica quante ore vuoi pagare in anticipo.', 'Enter how many hours you want to pay in advance.');
String get kAheadMinutesLabel => tr('Minuti', 'Minutes');

// The minutes beside the hours: a lesson is booked by the quarter hour.
const List<int> kAheadMinuteChoices = [0, 15, 30, 45];

String get kCurrentTariffLabel => tr('Tariffa attuale', 'Current rate');

String currentTariff(String kind, int cents, int? packageHours)
{
  return '${kTariffKindLabels[kind] ?? ''} – ${tariffCost(kind, cents, packageHours)}';
}

String get kNewTariffLabel => tr('Nuova tariffa', 'New rate');
String get kFromDayLabel => tr('Dal giorno', 'From day');
String get kFromWhenLabel => tr('Da quando', 'Starting from');

String fromMonth(DateTime month) => tr('Da ${formatMonthName(month)}', 'From ${formatMonthName(month)}');

String get kPaymentBlock => tr('Pagamento', 'Payment');
String get kPackagePaymentBlock => tr('Pagamento del pacchetto', 'Package payment');
String get kFirstFeePaymentBlock => tr('Pagamento della prima quota', 'First fee payment');

String feePaymentBlock(DateTime month) =>
    tr('Pagamento della quota di ${formatMonthName(month)}', '${formatMonthName(month)} fee payment');

String get kPaidOnLabel => tr('Data del pagamento', 'Payment date');
String get kDateHint => tr('gg/mm/aaaa', 'dd/mm/yyyy');
String get kPaymentMethodLabel => tr('Modalità di pagamento', 'Payment method');
String get kCashChoice => tr('Contanti', 'Cash');
String get kBankTransferChoice => tr('Bonifico bancario', 'Bank transfer');
String get kOtherChoice => tr('Altro', 'Other');
List<String> get kPaymentMethodChoices => [kCashChoice, kBankTransferChoice, kOtherChoice];
String get kOtherMethodLabel => tr('Altra modalità', 'Other method');
String get kOtherMethodHint => tr('Es. Carta di credito', 'E.g. Credit card');

String get kAmountLabel => tr('Importo', 'Amount');

// When the renewal or the change starts.
String get kAtPackageEnd => tr('Parte alla fine di questo pacchetto', 'Starts when this package ends');
String get kAtAheadEnd => tr('Parte alla fine delle ore in anticipo', 'Starts when the hours paid in advance run out');

String startsFromMonth(DateTime month) =>
    tr('Parte da ${formatMonthName(month)}', 'Starts in ${formatMonthName(month)}');

String startsFromDay(DateTime day) => tr('Parte da ${dayInSentence(day)}', 'Starts on ${dayInSentence(day)}');

// One hour, minutes or not: "Resta ancora 1h 30m", "La 1h svolta".
bool _one(int minutes) => minutes ~/ 60 == 1;

// Hours and minutes together go in brackets after "Le ore" (his sentences).
bool _hoursAndMinutes(int minutes) => minutes > 60 && _endsInMinutes(minutes);

String stillLeft(int minutes)
{
  final String hours = hoursText(minutes);

  return _one(minutes)
      ? tr('Resta ancora $hours', 'Still $hours left')
      : tr('Restano ancora $hours', 'Still $hours left');
}

String doneBeforeToSettle(int minutes)
{
  final String hours = formatMinutes(minutes);

  if (_hoursAndMinutes(minutes))
  {
    return tr(
      'Le ore svolte prima ($hours) devono essere saldate come pagamento a ore.',
      'The $hours done before must be settled as an hourly payment.',
    );
  }

  if (_endsInMinutes(minutes))
  {
    return tr(
      'I $hours svolti prima devono essere saldati come pagamento a ore.',
      'The $hours done before must be settled as an hourly payment.',
    );
  }

  return _one(minutes)
      ? tr(
          'La $hours svolta prima deve essere saldata come pagamento a ore.',
          'The $hours done before must be settled as an hourly payment.',
        )
      : tr(
          'Le $hours svolte prima devono essere saldate come pagamento a ore.',
          'The $hours done before must be settled as an hourly payment.',
        );
}

String doneInMonthToSettle(int minutes, DateTime month)
{
  final String hours = formatMinutes(minutes);
  final String name = formatMonthName(month);

  if (_hoursAndMinutes(minutes))
  {
    return tr(
      'Le ore svolte a $name ($hours) devono essere saldate come pagamento a ore.',
      'The $hours done in $name must be settled as an hourly payment.',
    );
  }

  if (_endsInMinutes(minutes))
  {
    return tr(
      'I $hours svolti a $name devono essere saldati come pagamento a ore.',
      'The $hours done in $name must be settled as an hourly payment.',
    );
  }

  return _one(minutes)
      ? tr(
          'La $hours svolta a $name deve essere saldata come pagamento a ore.',
          'The $hours done in $name must be settled as an hourly payment.',
        )
      : tr(
          'Le $hours svolte a $name devono essere saldate come pagamento a ore.',
          'The $hours done in $name must be settled as an hourly payment.',
        );
}

String coveredByFee(int minutes)
{
  final String hours = formatMinutes(minutes);

  if (_hoursAndMinutes(minutes))
  {
    return tr(
      'Le ore ancora da pagare ($hours) verranno coperte dalla quota mensile.',
      'The $hours still due will be covered by the monthly fee.',
    );
  }

  if (_endsInMinutes(minutes))
  {
    return tr(
      'I $hours ancora da pagare verranno coperti dalla quota mensile.',
      'The $hours still due will be covered by the monthly fee.',
    );
  }

  return _one(minutes)
      ? tr(
          'La $hours ancora da pagare verrà coperta dalla quota mensile.',
          'The $hours still due will be covered by the monthly fee.',
        )
      : tr(
          'Le $hours ancora da pagare verranno coperte dalla quota mensile.',
          'The $hours still due will be covered by the monthly fee.',
        );
}

// The question before a payment is revoked: whatever it paid is owed again.
String cancelPaymentMessage(PaymentHistoryRow row)
{
  // The sign never parts from its figure at a line's end.
  String kept(int cents) => formatAmount(cents).replaceAll(' ', '\u00A0');

  // Bought and not paid: nothing to give back, the hours done under it go back to the hour.
  if (row.isUnpaidPurchase)
  {
    return _unpaidPurchaseRevoked(row);
  }

  final String amount = kept(row.amountCents);
  // Paid in part: the balance it left goes with it.
  final String balance = kept(row.leftCents);

  if (row.isUnusedAhead)
  {
    return _unusedAheadRevoked(row, amount, balance, kept(row.laterPaidCents));
  }

  // Its balance already paid, in part or whole: the whole payment is revoked.
  if (row.laterPaidCents > 0)
  {
    final String later = kept(row.laterPaidCents);
    final String whole = kept(row.wholeCents ?? row.amountCents);

    return row.refundsInApp || row.laterInApp
        ? tr(
            'Il pagamento di $amount e il saldo già pagato di $later verranno revocati e rimborsati: '
                'l’intero importo di $whole dovrà essere nuovamente saldato.',
            'The payment of $amount and the balance of $later already paid will be revoked and refunded: '
                'the whole $whole will have to be settled again.',
          )
        : tr(
            'Il pagamento di $amount e il saldo già pagato di $later verranno revocati: '
                'l’intero importo di $whole dovrà essere nuovamente saldato.',
            'The payment of $amount and the balance of $later already paid will be revoked: '
                'the whole $whole will have to be settled again.',
          );
  }

  // Paid in the app: given back on Stripe as it is revoked.
  if (row.refundsInApp)
  {
    return row.isPartial
        ? tr(
            'Il pagamento di $amount verrà revocato e rimborsato, e dovrà essere nuovamente saldato; '
                'il saldo di $balance verrà tolto.',
            'The payment of $amount will be revoked and refunded, and will have to be settled again; '
                'the balance of $balance will be removed.',
          )
        : tr(
            'Il pagamento di $amount verrà revocato e rimborsato, e dovrà essere nuovamente saldato.',
            'The payment of $amount will be revoked and refunded, and will have to be settled again.',
          );
  }

  return row.isPartial
      ? tr(
          'Il pagamento di $amount verrà revocato e dovrà essere nuovamente saldato; il saldo di $balance verrà tolto.',
          'The payment of $amount will be revoked and will have to be settled again; '
              'the balance of $balance will be removed.',
        )
      : tr(
          'Il pagamento di $amount verrà revocato e dovrà essere nuovamente saldato.',
          'The payment of $amount will be revoked and will have to be settled again.',
        );
}

// No lesson has drawn on them: nothing to settle again.
String _unusedAheadRevoked(PaymentHistoryRow row, String amount, String balance, String later)
{
  final bool refunded = row.refundsInApp || row.laterInApp;
  final String revoked = row.laterPaidCents > 0
      ? refunded
          ? tr(
              'Il pagamento di $amount e il saldo già pagato di $later verranno revocati e rimborsati.',
              'The payment of $amount and the balance of $later already paid will be revoked and refunded.',
            )
          : tr(
              'Il pagamento di $amount e il saldo già pagato di $later verranno revocati.',
              'The payment of $amount and the balance of $later already paid will be revoked.',
            )
      : row.isPartial
          ? refunded
              ? tr(
                  'Il pagamento di $amount verrà revocato e rimborsato, e il saldo di $balance verrà tolto.',
                  'The payment of $amount will be revoked and refunded, and the balance of $balance will be removed.',
                )
              : tr(
                  'Il pagamento di $amount verrà revocato e il saldo di $balance verrà tolto.',
                  'The payment of $amount will be revoked and the balance of $balance will be removed.',
                )
          : refunded
              ? tr(
                  'Il pagamento di $amount verrà revocato e rimborsato.',
                  'The payment of $amount will be revoked and refunded.',
                )
              : tr('Il pagamento di $amount verrà revocato.', 'The payment of $amount will be revoked.');

  return '$revoked ${tr(
    'Le ore non sono state svolte: non ci sarà nulla da pagare.',
    'The hours were not done: there will be nothing to pay.',
  )}';
}

String get kUnsettledTakenNow =>
    tr('Le ore non pagate verranno scalate immediatamente.', 'The unpaid hours will be deducted straight away.');

String aheadKeepsItsPrice(int minutes)
{
  final String hours = formatMinutes(minutes);

  if (_hoursAndMinutes(minutes))
  {
    return tr(
      'Le ore pagate in anticipo ($hours) restano al prezzo pagato.',
      'The $hours paid in advance keep the price paid.',
    );
  }

  if (_endsInMinutes(minutes))
  {
    return tr(
      'I $hours pagati in anticipo restano al prezzo pagato.',
      'The $hours paid in advance keep the price paid.',
    );
  }

  return _one(minutes)
      ? tr('La $hours pagata in anticipo resta al prezzo pagato.', 'The $hours paid in advance keep the price paid.')
      : tr('Le $hours pagate in anticipo restano al prezzo pagato.', 'The $hours paid in advance keep the price paid.');
}

String rateFromDayNote(int newCents, int oldCents)
{
  final String newRate = formatAmount(newCents);
  final String oldRate = formatAmount(oldCents);

  return tr(
    'Le lezioni da questo giorno in poi costano $newRate l’ora; quelle prima restano a $oldRate.',
    'Lessons from this day on cost $newRate an hour; earlier ones stay at $oldRate.',
  );
}

// The history under the status card.
String get kHistoryHeading => tr('Storico', 'History');
String get kPaidThisYearLabel => tr('Pagato quest’anno', 'Paid this year');

String historyYearHeading(int year) => '$kHistoryHeading $year';

String paidInYear(int year) => tr('Pagato nel $year', 'Paid in $year');

// By calendar year, the newest first: a payment by the day it was paid, one to pay by its last lesson.
// The enrolment and its insurance, paid and revoked together: one row.
List<PaymentHistoryRow> withFeesTogether(List<PaymentHistoryRow> rows)
{
  PaymentHistoryRow? insuranceOf(PaymentHistoryRow fee) => rows
      .where((row) => row.kind == 'INSURANCE_FEE' && row.year == fee.year && row.paidOn == fee.paidOn)
      .firstOrNull;

  final Set<PaymentHistoryRow> joined = {
    for (final row in rows)
      if (row.kind == 'MEMBERSHIP_FEE' && !row.withInsurance) ?insuranceOf(row),
  };

  return [
    for (final row in rows)
      if (!joined.contains(row))
        row.kind == 'MEMBERSHIP_FEE' && !row.withInsurance && insuranceOf(row) != null
            ? row.joining(insuranceOf(row)!)
            : row,
  ];
}

Map<int, List<PaymentHistoryRow>> paymentsByYear(List<PaymentHistoryRow> given, int thisYear)
{
  final List<PaymentHistoryRow> rows = withFeesTogether(given);
  final Map<int, List<PaymentHistoryRow>> years = {};

  for (final PaymentHistoryRow row in rows)
  {
    final int year = row.paidOn?.year ?? row.lastDay?.year ?? thisYear;

    years.putIfAbsent(year, () => []).add(row);
  }

  final List<int> order = years.keys.toList()..sort((a, b) => b.compareTo(a));

  return {for (final int year in order) year: years[year]!};
}

String get kPaymentColumn => tr('Pagamento', 'Payment');
String get kHoursColumn => tr('Ore', 'Hours');
String get kAmountColumn => tr('Importo', 'Amount');
String get kPaidOnColumn => tr('Pagato il', 'Paid on');

// "in contanti", "con bonifico bancario"; null when not known.
String? paymentMethodPhrase(String? method, String? other)
{
  final String? typed = other?.trim();

  return switch (method)
  {
    null => null,
    'CASH' => tr('in contanti', 'in cash'),
    'BANK_TRANSFER' => tr('con bonifico bancario', 'by bank transfer'),
    'IN_APP' => tr('in App', 'in the app'),
    _ => typed == null || typed.isEmpty ? null : tr('con $typed', 'by $typed'),
  };
}

// Minimal windows: "Pagato lunedì 2 novembre in contanti" under the payment.
String paidOnLine(String day, String? method)
{
  final String when = tr('Pagato ${day[0].toLowerCase()}${day.substring(1)}', 'Paid on $day');

  return method == null ? when : '$when $method';
}
String get kMethodColumn => tr('Modalità', 'Method');
String get kDayColumn => tr('Giorno', 'Day');
String get kLeftColumn => tr('Rimaste', 'Left');
String get kCostColumn => tr('Costo', 'Cost');

String packageTitle(int hours)
{
  return hours == 1
      ? tr('Pacchetto di 1 ora', 'Package of 1 hour')
      : tr('Pacchetto di $hours ore', 'Package of $hours hours');
}

// «10 ore» when whole, «7h 30m» otherwise.
String aheadHours(int minutes)
{
  if (minutes % 60 != 0)
  {
    return hoursText(minutes);
  }

  return minutes == 60 ? tr('1 ora', '1 hour') : tr('${minutes ~/ 60} ore', '${minutes ~/ 60} hours');
}

String aheadTitle(int minutes) => tr('Anticipo di ${aheadHours(minutes)}', 'Advance of ${aheadHours(minutes)}');

// The card of the hours paid ahead; the PDF's line.
String aheadPaidLine(int minutes)
{
  final String said = aheadHours(minutes);

  if (_endsInMinutes(minutes))
  {
    return tr('$said pagati in anticipo', '$said paid in advance');
  }

  return minutes ~/ 60 == 1
      ? tr('$said pagata in anticipo', '$said paid in advance')
      : tr('$said pagate in anticipo', '$said paid in advance');
}

String weekendAheadTitle(int minutes) => tr(
  'Anticipo di ${aheadHours(minutes)} online nel weekend',
  'Advance of ${aheadHours(minutes)} online at the weekend',
);

// Over the bar of a weekend advance paid in part.
String weekendAheadHours(int minutes) => tr(
  '${aheadHours(minutes)} online nel weekend',
  '${aheadHours(minutes)} online at the weekend',
);

// The card of the online hours at the weekend paid ahead.
String weekendAheadPaidLine(int minutes)
{
  final String said = aheadHours(minutes);

  if (_endsInMinutes(minutes))
  {
    return tr('$said online nel weekend pagati in anticipo', '$said online at the weekend paid in advance');
  }

  return minutes ~/ 60 == 1
      ? tr('$said online nel weekend pagata in anticipo', '$said online at the weekend paid in advance')
      : tr('$said online nel weekend pagate in anticipo', '$said online at the weekend paid in advance');
}

// A family's «Altri pagamenti»: online at the weekend beside hours by the hour.
String get kPayWeekendAheadTitle =>
    tr('Paga in anticipo le ore online nel weekend', 'Pay online hours at the weekend in advance');

String feeTitle(DateTime month) => tr('Quota di ${formatMonthName(month)}', '${formatMonthName(month)} fee');

// A fee that waits for a package to end, its month not known yet.
String get kWaitingFeeTitle => tr('Quota mensile', 'Monthly fee');

Map<String, String> get kHoursTitles => {
  'HOURLY': tr('Ore svolte', 'Hours done'),
  'OVER_PACKAGE': tr('Ore oltre il pacchetto', 'Hours over the package'),
  'OVER_FEE': tr('Ore oltre la quota', 'Hours over the fee'),
  'WEEKEND_ONLINE': tr('Ore online nel weekend', 'Online hours at the weekend'),
  'TO_AGREE': tr('Ore con tariffa da concordare', 'Hours at a rate to be agreed'),
};

// Where the day paid goes, for hours with no price yet.
String get kToAgreeFlag => tr('Da concordare', 'To be agreed');
String get kToAgreeTariff => tr('Tariffa da concordare', 'Rate to be agreed');

String runningSince(DateTime day) =>
    tr('In corso ${fromDayInSentence(day)}', 'Running since ${formatDayMonthFull(day)}');

// The first and the last lesson's days; one lesson alone says its weekday.
String lessonsSpan(DateTime first, DateTime last)
{
  final bool sameDay = first.year == last.year && first.month == last.month && first.day == last.day;

  return sameDay ? formatWeekdayColumnLabel(first) : formatDateSpan(first, last);
}

// A span while no lesson of another row of its kind falls inside it, else the days themselves:
// «16 e 20 novembre», «30 ottobre, 3 e 5 novembre», «16, 18, 19, 20 novembre e altri 2 giorni».
const int _namedDays = 4;

String lessonDaysText(List<DateTime> days, {required bool interleaved})
{
  final List<DateTime> sorted = [...{for (final day in days) DateTime(day.year, day.month, day.day)}]..sort();

  if (sorted.length == 1 || !interleaved)
  {
    return lessonsSpan(sorted.first, sorted.last);
  }

  final List<DateTime> named = sorted.take(_namedDays).toList();
  final int rest = sorted.length - named.length;

  // The month once per run of its days, held to its day.
  final List<String> words = [
    for (final (index, day) in named.indexed)
      index == named.length - 1 || named[index + 1].month != day.month
          ? formatDayMonthFull(day).replaceAll(' ', '\u00A0')
          : '${day.day}',
  ];

  if (rest > 0)
  {
    final String more = rest == 1
        ? tr('e un altro giorno', 'and 1 more day')
        : tr('e altri $rest giorni', 'and $rest more days');

    return '${words.join(', ')} ${more.replaceAll(' ', '\u00A0')}';
  }

  return '${words.sublist(0, words.length - 1).join(', ')} ${tr('e', 'and')} ${words.last}';
}

// The year's enrolment and insurance, revoked together and to renew again; paid in the app, refunded too.
String cancelRenewalMessage(PaymentHistoryRow row)
{
  final String amount = formatAmount(row.amountCents).replaceAll(' ', '\u00A0');
  final int year = row.year!;
  final String revoked = row.refundsInApp
      ? tr('Il pagamento di $amount verrà revocato e rimborsato', 'The payment of $amount will be revoked and refunded')
      : tr('Il pagamento di $amount verrà revocato', 'The payment of $amount will be revoked');

  return tr(
    '$revoked. Iscrizione e assicurazione $year torneranno da rinnovare entro il 30 gennaio.',
    '$revoked. The $year enrolment and insurance will have to be renewed again by 30 January.',
  );
}

// An annual fee owed: since the day it was recorded.
String feeDueSince(DateTime day) => tr('Dovuta ${fromDayInSentence(day)}', 'Due since ${formatDayMonthFull(day)}');

// An annual fee and its membership year, as the creation wizard names it.
String annualFeeTitle(PaymentHistoryRow row)
{
  if (row.year case final int year when row.withInsurance)
  {
    return renewalItemTitle(year);
  }

  final String name = row.kind == 'MEMBERSHIP_FEE' ? kMembershipFee : kInsuranceFee;

  return '$name ${row.year ?? ''}'.trim();
}

// What a balance is of, inside a sentence: «delle ore svolte», «dell’iscrizione 2026», «del pacchetto di 18 ore».
String balanceOfWords(String? kind, int? year, {int? packageHours, DateTime? month, int? aheadMinutes})
{
  final String ahead = aheadHours(aheadMinutes ?? 0);

  return switch (kind)
  {
    'PACKAGE' => packageHours == 1
        ? tr('del pacchetto di 1 ora', 'of the package of 1 hour')
        : tr('del pacchetto di $packageHours ore', 'of the package of $packageHours hours'),
    'MONTH' => month == null
        ? tr('della quota mensile', 'of the monthly fee')
        : tr('della quota di ${formatMonthName(month)}', 'of the ${formatMonthName(month)} fee'),
    'AHEAD' => tr('dell’anticipo di $ahead', 'of the advance of $ahead'),
    'WEEKEND_AHEAD' => tr('dell’anticipo di $ahead online nel weekend', 'of the advance of $ahead online at the weekend'),
    'MEMBERSHIP_FEE' => tr('dell’iscrizione $year', 'of membership $year'),
    'INSURANCE_FEE' => tr('dell’assicurazione $year', 'of insurance $year'),
    'OVER_PACKAGE' => tr('delle ore oltre il pacchetto', 'of the hours over the package'),
    'OVER_FEE' => tr('delle ore oltre la quota', 'of the hours over the fee'),
    'WEEKEND_ONLINE' => tr('delle ore online nel weekend', 'of the online hours at the weekend'),
    _ => tr('delle ore svolte', 'of the hours done'),
  };
}

// What a part payment left: «Saldo delle ore svolte», «Saldo dell’iscrizione 2026».
String balanceTitleOf(String? kind, int? year, {int? packageHours, DateTime? month, int? aheadMinutes})
{
  final String words = balanceOfWords(
    kind,
    year,
    packageHours: packageHours,
    month: month,
    aheadMinutes: aheadMinutes,
  );

  return tr('Saldo $words', 'Balance $words');
}

String _balanceOfRow(PaymentHistoryRow row) => balanceOfWords(
  row.balanceOf,
  row.year,
  packageHours: row.packageHours,
  month: row.month,
  aheadMinutes: row.aheadMinutes,
);

String balanceTitle(PaymentHistoryRow row) => tr('Saldo ${_balanceOfRow(row)}', 'Balance ${_balanceOfRow(row)}');

// A balance of a fee, since the day of the part payment that left it.
String balanceDueSince(DateTime day) => tr('Dovuto ${fromDayInSentence(day)}', 'Due since ${formatDayMonthFull(day)}');

// Under a balance's title: «Del pagamento di giovedì 26 novembre».
String balanceOfPayment(DateTime day) => tr(
  'Del pagamento di ${formatWeekdayColumnLabel(day).toLowerCase()}',
  'Of the payment of ${formatWeekdayColumnLabel(day)}',
);

// Under a part payment's lessons: what it paid, then each balance it left.
String paidOnWords(DateTime day) =>
    tr('Pagato ${formatWeekdayColumnLabel(day).toLowerCase()}', 'Paid ${formatWeekdayColumnLabel(day)}');
String balancePaidOnWords(DateTime day) =>
    tr('(pagato ${formatWeekdayColumnLabel(day).toLowerCase()})', '(paid ${formatWeekdayColumnLabel(day)})');

// Under the amount of a payment made in part: «di € 91,00».
String ofWholeAmount(int cents) => tr('di ${formatAmount(cents)}', 'of ${formatAmount(cents)}');

// Under a balance's facts: the part payment that left it.
String? balanceLeftByLine(PaymentHistoryRow row)
{
  final DateTime? day = row.leftByPaidOn;
  final int? paid = row.leftByPaidCents;
  final int? whole = row.leftByWholeCents;

  if (day == null || paid == null || whole == null)
  {
    return null;
  }

  return tr(
    'Saldo del pagamento parziale di ${formatWeekdayColumnLabel(day).toLowerCase()} '
        '(${formatAmount(paid)} su ${formatAmount(whole)}).',
    'Balance of the part payment of ${formatWeekdayColumnLabel(day)} (${formatAmount(paid)} of ${formatAmount(whole)}).',
  );
}

// An item of the settle window with its article: «le ore svolte», «l’assicurazione 2026».
String settleItemWords({String? hoursKind, PaymentHistoryRow? row})
{
  if (row != null && row.isBalance)
  {
    return tr('il saldo ${_balanceOfRow(row)}', 'the balance ${_balanceOfRow(row)}');
  }

  return switch (row?.kind ?? hoursKind)
  {
    'MEMBERSHIP_FEE' || 'INSURANCE_FEE' => feeItemWords(row!.kind, row.year),
    'PACKAGE' => (row!.packageHours ?? 0) == 1
        ? tr('il pacchetto di 1 ora', 'the package of 1 hour')
        : tr('il pacchetto di ${row.packageHours} ore', 'the package of ${row.packageHours} hours'),
    'MONTH' => row!.month == null
        ? tr('la quota mensile', 'the monthly fee')
        : tr('la quota di ${formatMonthName(row.month!)}', 'the ${formatMonthName(row.month!)} fee'),
    'OVER_PACKAGE' => tr('le ore oltre il pacchetto', 'the hours over the package'),
    'OVER_FEE' => tr('le ore oltre la quota', 'the hours over the fee'),
    'WEEKEND_ONLINE' => tr('le ore online nel weekend', 'the online hours at the weekend'),
    _ => tr('le ore svolte', 'the hours done'),
  };
}

// «Il pacchetto di 18 ore non pagato verrà revocato: le 3h 30m già svolte dovranno essere saldate come pagamento a ore.»
String _unpaidPurchaseRevoked(PaymentHistoryRow row)
{
  final int hours = row.packageHours ?? 0;
  final DateTime? month = row.month;
  final int done = row.lessons.fold(0, (sum, lesson) => sum + lesson.minutes);
  final String doneText = hoursText(done).replaceAll(' ', '\u00A0');

  final String what = row.isPackage
      ? tr(
          hours == 1 ? 'Il pacchetto di 1 ora non pagato verrà revocato' : 'Il pacchetto di $hours ore non pagato verrà revocato',
          hours == 1 ? 'The unpaid 1-hour package will be revoked' : 'The unpaid $hours-hour package will be revoked',
        )
      : month == null
          ? tr('La quota mensile non pagata verrà revocata', 'The unpaid monthly fee will be revoked')
          : tr(
              'La quota di ${formatMonthName(month)} non pagata verrà revocata',
              'The unpaid ${formatMonthName(month)} fee will be revoked',
            );

  if (done == 0)
  {
    return '$what.';
  }

  final String english = '$what: the $doneText already done will have to be settled by the hour.';

  if (_hoursAndMinutes(done))
  {
    return tr('$what: le ore già svolte ($doneText) dovranno essere saldate a ore.', english);
  }

  if (_endsInMinutes(done))
  {
    return tr('$what: i $doneText già svolti dovranno essere saldati a ore.', english);
  }

  return _one(done)
      ? tr('$what: la $doneText già svolta dovrà essere saldata a ore.', english)
      : tr('$what: le $doneText già svolte dovranno essere saldate a ore.', english);
}

// An annual fee with its article, inside a refusal: «l’iscrizione 2026», «l’assicurazione 2026».
String feeItemWords(String kind, int? year) => kind == 'MEMBERSHIP_FEE'
    ? tr('l’iscrizione $year', 'membership $year')
    : tr('l’assicurazione $year', 'insurance $year');

// The package or this month's fee paid with the enrolment, inside a refusal: «il pacchetto», «la quota di novembre».
String firstPaymentWords({required bool package, required DateTime month}) => package
    ? tr('il pacchetto', 'the package')
    : tr('la quota di ${formatMonthName(month)}', 'the ${formatMonthName(month)} fee');

String get kAheadWords => tr('le ore in anticipo', 'the hours in advance');

// A day of a line of hours in the settle window, inside the refusal: «le ore di martedì 10 novembre».
String settleDayWords(DateTime day, {bool opening = false})
{
  if (opening)
  {
    return tr('le ore fino al ${formatDayMonthFull(day)}', 'the hours up to ${formatDayMonthFull(day)}');
  }

  final String label = formatWeekdayColumnLabel(day);

  return tr('le ore di ${label.toLowerCase()}', 'the hours of $label');
}

String _joinedItems(List<String> items) => items.length == 1
    ? items.single
    : '${items.sublist(0, items.length - 1).join(', ')} ${tr('e', 'and')} ${items.last}';

// A part payment that leaves ticked items without a cent: refused. [ticked]: the window has ticks to take off.
String notCoveredMessage(List<String> items, {bool ticked = true})
{
  final String joined = _joinedItems(items);

  if (!ticked)
  {
    return tr('L’importo pagato non copre $joined.', 'The amount paid does not cover $joined.');
  }

  return items.length == 1
      ? tr('L’importo pagato non copre $joined: togli la spunta.', 'The amount paid does not cover $joined: untick it.')
      : tr('L’importo pagato non copre $joined: togli le spunte.', 'The amount paid does not cover $joined: untick them.');
}

String get kPaidOverTotal => tr('L’importo pagato supera il totale.', 'The amount paid is more than the total.');

// The fees are paid whole: a part payment must reach them first (enrolling, SALDA). His sentence.
String get kFeesFirstMessage => tr(
  'L’importo pagato deve coprire almeno l’iscrizione e l’assicurazione.',
  'The amount paid must cover at least membership and insurance.',
);
// A balance paid on a day before the part payment that left it.
String get kBeforeBalanceMessage => tr(
  'La data del pagamento non può essere precedente a quella del pagamento parziale.',
  'The payment date cannot be earlier than that of the part payment.',
);
String get kPartialPaymentLabel => tr('Pagamento parziale', 'Part payment');
String get kPaidNowLabel => tr('Importo pagato', 'Amount paid');
String get kStillDueLabel => tr('Resta da pagare', 'Still due');
String get kBalanceFact => tr('Saldo', 'Balance');

String historyTitle(PaymentHistoryRow row)
{
  final DateTime? month = row.month;

  if (row.isBalance)
  {
    return balanceTitle(row);
  }

  if (row.isFee)
  {
    return annualFeeTitle(row);
  }

  if (row.isPackage)
  {
    return packageTitle(row.packageHours ?? 0);
  }

  if (row.isWeekendAhead)
  {
    return weekendAheadTitle(row.aheadMinutes ?? 0);
  }

  if (row.isAhead)
  {
    return aheadTitle(row.aheadMinutes ?? 0);
  }

  if (row.isMonth)
  {
    return month == null ? kWaitingFeeTitle : feeTitle(month);
  }

  // Awaiting the renewal: the state card's words.
  if (row.isOver)
  {
    return row.kind == 'OVER_PACKAGE'
        ? kDonePackageUsedUp
        : doneFeeNotPaid(several: {for (final lesson in row.lessons) (lesson.day.year, lesson.day.month)}.length > 1);
  }

  return kHoursTitles[row.kind] ?? '';
}

// Minutes the initial set-up carries, in place of a lesson's day: «Al 15 novembre».
String atOpeningDay(DateTime day) => tr('Al ${formatDayMonthFull(day)}', 'As of ${formatDayMonthFull(day)}');

// Hours paid with a day's and not done: what the advance they left comes from.
String paidNotDone(DateTime day) => tr(
  'Ore di ${formatWeekdayColumnLabel(day).toLowerCase()} pagate e non svolte',
  'Hours of ${formatWeekdayColumnLabel(day)} paid and not done',
);

// Under the facts: the part payment a balance is of, the day hours ahead were left by.
String? leftByLine(PaymentHistoryRow row)
{
  if (row.isBalance)
  {
    return balanceLeftByLine(row);
  }

  return row.leftDay == null ? null : '${paidNotDone(row.leftDay!)}.';
}

// After a day in the payment window, its band still to confirm.
String get kToConfirmDay => tr('(da confermare)', '(to be confirmed)');

// The days of its lessons: a package running says since when, one paid ahead when it starts.
String? historyLine(PaymentHistoryRow row)
{
  final DateTime? first = row.firstDay;
  final DateTime? last = row.lastDay;

  if (first != null && row.lessons.isNotEmpty && row.lessons.every((lesson) => lesson.opening))
  {
    return atOpeningDay(first);
  }

  if (row.isUnusedAhead && row.leftDay != null)
  {
    return paidNotDone(row.leftDay!);
  }

  if (row.state == PaymentHistoryState.waiting)
  {
    return row.isAhead ? kAtAheadEnd : kAtPackageEnd;
  }

  // A balance: the part payment that left it.
  if (row.isBalance)
  {
    final DateTime? since = row.leftByPaidOn ?? row.recordedOn;

    return since == null ? null : balanceOfPayment(since);
  }

  if (row.isMonth || first == null || last == null)
  {
    return null;
  }

  if (row.state == PaymentHistoryState.running)
  {
    return runningSince(first);
  }

  return lessonDaysText([for (final lesson in row.lessons) lesson.day], interleaved: row.interleaved);
}

// The status card's title and the line under it; the PDF repeats them.
String paymentStateTitle(StudentPaymentsItem payments)
{
  return switch (payments.state)
  {
    PaymentState.renew => renewTitle(payments),
    // What else is owed has its own card: here the package or the fee alone.
    PaymentState.due when byPackageOrMonth(payments) => _tariffTitle(payments),
    PaymentState.ok when _tariffRunning(payments) => _tariffTitle(payments),
    PaymentState.due => toPay(payments.dueCents),
    _ => kInOrder,
  };
}

// A package or a monthly fee: anything else to pay is told apart.
bool byPackageOrMonth(StudentPaymentsItem payments) =>
    payments.tariff?.isPackage == true || payments.tariff?.isMonthly == true;

// The package or the fee running, not paid or paid in part: it stays with the state, not with what else is owed.
List<PaymentHistoryRow> tariffOwedRows(StudentPaymentsItem payments)
{
  if (payments.state != PaymentState.due || !byPackageOrMonth(payments))
  {
    return const [];
  }

  final String kind = payments.tariff!.isMonthly ? 'MONTH' : 'PACKAGE';
  final bool package = kind == 'PACKAGE';
  final Iterable<PaymentHistoryRow> running = payments.history.where(
    (row) => row.kind == kind && (!package || row.state == PaymentHistoryState.running),
  );

  return [
    for (final row in running)
      if (row.isUnpaidPurchase) row,
    for (final row in payments.history)
      if (row.isBalance && !row.isPaid && row.balanceOf == kind &&
          running.any((bought) => bought.wholeCents != null && bought.paidOn == row.leftByPaidOn))
        row,
  ];
}

// The package or the month's fee in force, of whoever is enrolled: by the hour there is none to name.
bool _tariffRunning(StudentPaymentsItem payments) =>
    byPackageOrMonth(payments) &&
    !payments.readOnly &&
    (payments.tariff!.isPackage || payments.monthPaid(romeNow()));

// The state's green check: nothing wrong with the tariff itself.
bool tariffInOrder(StudentPaymentsItem payments) =>
    payments.state == PaymentState.ok ||
    (payments.state == PaymentState.due && byPackageOrMonth(payments) && tariffOwedRows(payments).isEmpty);

String _tariffTitle(StudentPaymentsItem payments)
{
  final List<PaymentHistoryRow> owed = tariffOwedRows(payments);
  final bool unpaid = owed.any((row) => row.isUnpaidPurchase);

  if (payments.tariff!.isMonthly)
  {
    if (owed.isNotEmpty)
    {
      return unpaid ? kFeeNotPaidCell : kFeePartPaidCell;
    }

    final int paid = (payments.months ?? const []).where((month) => month.state == MonthState.paid).length;

    return paid > 1 ? tr('Quote pagate', 'Fees paid') : kFeePaidCell;
  }

  return owed.isEmpty ? tr('Pacchetto in corso', 'Package running') : (unpaid ? kPackageNotPaidCell : kPackagePartPaidCell);
}

// Under the title when renewing is due: when the package ended; the month alone in the PDF.
String? renewalLine(StudentPaymentsItem payments, DateTime today)
{
  if (payments.state != PaymentState.renew)
  {
    return null;
  }

  if (payments.tariff?.isMonthly == true)
  {
    // Several months: the line above names them all.
    final List<DateTime> months = feesToPay(payments, today);

    return months.length == 1 && overHoursLine(payments) == null ? feeNotRenewed(months.single) : null;
  }

  final DateTime? ended = payments.package?.endedOn;

  // Under «Pacchetto esaurito»: the package is said already.
  if (ended != null)
  {
    return tr('Terminato ${dayInSentence(ended)}', 'Ended on ${dayInSentence(ended)}');
  }

  return null;
}

// «Le 2h», «La 1h», «I 30m», «Le ore … (1h 30m)»: [after] follows the hours, then the verb that agrees.
String _overHours(int minutes, String after, String one, String many, String masculine, String rest)
{
  final String hours = formatMinutes(minutes);

  if (_hoursAndMinutes(minutes))
  {
    return 'Le ore $after ($hours) $many $rest';
  }

  if (_endsInMinutes(minutes))
  {
    return 'I $hours $after $masculine $rest';
  }

  return _one(minutes) ? 'La $hours $after $one $rest' : 'Le $hours $after $many $rest';
}

String _doneWhen(int minutes, String when) =>
    '${_hoursAndMinutes(minutes) ? 'svolte' : _agreeing(minutes, 'svolta', 'svolte', 'svolti')} $when';

// The same words in the state card, the history and the notification.
String get kDonePackageUsedUp => tr('Ore svolte con pacchetto esaurito', 'Hours done with the package used up');

String doneFeeNotPaid({required bool several}) => several
    ? tr('Ore svolte con quote non pagate', 'Hours done with fees not paid')
    : tr('Ore svolte con quota non pagata', 'Hours done with the fee not paid');

// The renewed package takes at once the hours done since the last one ended.
String overPackageTakenAtOnce(int minutes)
{
  final String hours = formatMinutes(minutes);
  final String english = 'The $hours done before the renewal will be deducted straight away.';

  if (_hoursAndMinutes(minutes))
  {
    return tr('Le ore svolte prima del rinnovo ($hours) verranno scalate subito.', english);
  }

  if (_endsInMinutes(minutes))
  {
    return tr('I $hours svolti prima del rinnovo verranno scalati subito.', english);
  }

  return _one(minutes)
      ? tr('La $hours svolta prima del rinnovo verrà scalata subito.', english)
      : tr('Le $hours svolte prima del rinnovo verranno scalate subito.', english);
}

// «settembre, ottobre e novembre».
String monthNames(List<DateTime> months)
{
  final List<String> names = [for (final month in months) formatMonthName(month)];

  return names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} ${tr('e', 'and')} ${names.last}';
}

// Under a month's fee being paid, which names the month itself.
String doneIncluded(int minutes)
{
  final String hours = formatMinutes(minutes);
  final String english = 'Includes the $hours done before the renewal.';

  if (_hoursAndMinutes(minutes))
  {
    return tr('Comprende le ore svolte prima del rinnovo ($hours).', english);
  }

  if (_endsInMinutes(minutes))
  {
    return tr('Comprende i $hours svolti prima del rinnovo.', english);
  }

  return _one(minutes)
      ? tr('Comprende la $hours svolta prima del rinnovo.', english)
      : tr('Comprende le $hours svolte prima del rinnovo.', english);
}

// «Novembre», where the fee is said already.
String monthTitle(DateTime month)
{
  final String name = formatMonthName(month);

  return '${name[0].toUpperCase()}${name.substring(1)}';
}

String hoursCount(int hours) => hours == 1 ? tr('1 ora', '1 hour') : tr('$hours ore', '$hours hours');

String get kAwaitingRenewal => tr('In attesa di rinnovo', 'Awaiting renewal');
String get kRenewalDueBlock => tr('Rinnovo', 'Renewal');
String get kWhichFeeLabel => tr('Mesi da pagare', 'Months to pay');

// Under a month to pay: «2h svolte», «1h svolta», «30m svolti».
String doneInMonth(int minutes) => minutes == 0
    ? tr('Nessuna lezione svolta', 'No lessons done')
    : tr(
        '${formatMinutes(minutes)} ${_agreeing(minutes, 'svolta', 'svolte', 'svolti')}',
        '${formatMinutes(minutes)} done',
      );

// When hours past the old tariff were done: those owed before the accounts start name a last day, no month.
({String it, String en}) _overWhen(List<LessonPartItem> parts)
{
  if (parts.every((part) => part.opening))
  {
    final String day = formatDayMonthFull(parts.last.day);

    return (it: 'fino al $day', en: 'up to $day');
  }

  final Set<DateTime> months = {for (final part in parts) DateTime(part.day.year, part.day.month)};
  final String names = monthNames(months.toList()..sort());

  return (it: 'a $names', en: 'in $names');
}

// Hours past the old tariff, the new package takes them all.
String overTakenByPackage(List<LessonPartItem> parts)
{
  final int minutes = parts.fold(0, (sum, part) => sum + part.minutes);
  final ({String it, String en}) when = _overWhen(parts);

  return tr(
    '${_overHours(minutes, _doneWhen(minutes, when.it), 'verrà scalata', 'verranno scalate', 'verranno scalati', 'subito')}.',
    'The ${formatMinutes(minutes)} done ${when.en} will be deducted straight away.',
  );
}

// Hours the new tariff does not reach, or all of them once lessons are paid by the hour.
String overDueByHour(List<LessonPartItem> parts, int? cents)
{
  final int minutes = parts.fold(0, (sum, part) => sum + part.minutes);
  final ({String it, String en}) when = _overWhen(parts);
  final String price = cents == null ? '' : ': ${formatAmount(cents).replaceAll(' ', '\u00A0')}';

  return tr(
    '${_overHours(minutes, _doneWhen(minutes, when.it), 'diventa', 'diventano', 'diventano', 'da pagare a ore')}$price.',
    'The ${formatMinutes(minutes)} done ${when.en} become due by the hour$price.',
  );
}

// The months with lessons and no fee, the oldest first.
List<DateTime> monthsWithoutFee(StudentPaymentsItem payments)
{
  final Set<DateTime> months = {
    for (final part in payments.line('OVER_FEE')?.parts ?? const <LessonPartItem>[]) DateTime(part.day.year, part.day.month),
  };

  return months.toList()..sort();
}

// The months to pay, the oldest first: those gone by with lessons, and this one. The next waits for them.
List<DateTime> feesToPay(StudentPaymentsItem payments, DateTime today)
{
  return {
    ...monthsWithoutFee(payments),
    // Months outside the school year have no state of their own.
    if ((payments.monthState(today) ?? MonthState.due) == MonthState.due) DateTime(today.year, today.month),
  }.toList()..sort();
}

// Over the bar or the months when renewing is due: the hours past the package or without a fee, never priced.
String? overHoursLine(StudentPaymentsItem payments)
{
  final HoursLineItem? package = payments.line('OVER_PACKAGE');
  final HoursLineItem? fee = payments.line('OVER_FEE');

  if (payments.state != PaymentState.renew)
  {
    return null;
  }

  if (package != null)
  {
    return '$kDonePackageUsedUp: ${hoursText(package.minutes)}';
  }

  // Singular or plural as the title above it.
  return fee == null
      ? null
      : '${doneFeeNotPaid(several: feesToPay(payments, romeNow()).length > 1)}: ${hoursText(fee.minutes)}';
}

// Under «Quote non pagate»: «Dicembre», «Novembre e dicembre».
String? monthsInWords(List<DateTime> months)
{
  if (months.isEmpty)
  {
    return null;
  }

  final String joined = _joinedItems([for (final month in months) formatMonthName(month)]);

  return joined[0].toUpperCase() + joined.substring(1);
}

// What is owed on a card of its own: «Ore svolte da pagare», «Saldo delle ore svolte da pagare».
String itemToPay(String name) => tr('$name da pagare', '$name to be paid');

// Under it: «€ 28,00 per 2h», the amount alone when no hours are priced.
String itemAmount(int cents, int? minutes)
{
  final String amount = formatAmount(cents);

  return minutes == null ? amount : tr('$amount per ${hoursText(minutes)}', '$amount for ${hoursText(minutes)}');
}

// Nothing renewed: what lapsed, which renewing is not owed for.
String renewTitle(StudentPaymentsItem payments)
{
  if (payments.tariff?.isMonthly == true)
  {
    return feesToPay(payments, romeNow()).length > 1 ? tr('Quote non pagate', 'Fees not paid') : kFeeNotPaidCell;
  }

  return payments.package == null ? kNoActivePackage : kExhaustedBadge;
}

String? paymentStateLine(StudentPaymentsItem payments, DateTime today)
{
  final AheadStatusItem? ahead = payments.ahead;

  if (ahead != null && payments.tariff?.isHourly == true)
  {
    return aheadPaidLine(ahead.totalMinutes);
  }

  return renewalLine(payments, today);
}

String get kToPayFlag => tr('Da pagare', 'Due');
String get kExhaustedBadge => tr('Pacchetto esaurito', 'Package used up');
String get kTakenBadge => tr('Scalate al rinnovo', 'Deducted at renewal');
String get kTakenAtPaymentBadge => tr('Scalate al pagamento', 'Deducted at payment');

String takenBadge(PaymentHistoryRow row) => row.isAhead ? kTakenAtPaymentBadge : kTakenBadge;

// Under the hours of a lesson another payment shares.
String ofLesson(int minutes) => tr('di ${formatMinutes(minutes)}', 'of ${formatMinutes(minutes)}');

String get kNoPayments => tr('Ancora nessun pagamento.', 'No payments yet.');
String get kPaymentsLoadFailed => tr('Non è stato possibile caricare i pagamenti.', "Couldn't load your payments.");

// A family's payments: what is not owed yet, and the way to Stripe.
String get kOtherPayments => tr('Altri pagamenti', 'Other payments');
String get kProceedToPayment => tr('PROCEDI AL PAGAMENTO', 'PROCEED TO PAYMENT');

// Back from Stripe.
String get kInAppPaid => tr('Pagamento ricevuto. Grazie!', 'Payment received. Thank you!');
String get kInAppCancelled => tr('Pagamento annullato.', 'Payment cancelled.');
String get kInAppProcessing => tr('Pagamento in attesa di conferma.', 'Payment awaiting confirmation.');
String get kInAppRefunded => tr(
  'Il pagamento non è stato registrato ed è stato rimborsato.',
  "The payment couldn't be recorded and has been refunded.",
);

// An administrator about to record a payment while a family is on Stripe's page.
String inAppUnderWay(String firstName) => tr(
  'È in corso un pagamento in App per $firstName: se continui, verrà annullato.',
  'An in-app payment for $firstName is under way: if you continue, it will be cancelled.',
);
String get kContinueLabel => tr('CONTINUA', 'CONTINUE');

// A payment's window and sheet: the lessons it covers.
String get kLessonsCard => tr('Lezioni', 'Lessons');

// The PDF.
String get kPaymentsEyebrow => tr('Pagamenti', 'Payments');
String get kExportTitle => tr('Esporta PDF', 'Export PDF');
String get kToDayLabel => tr('Al giorno', 'Up to');
String get kFromStartLabel => tr('Dall’inizio', 'From the start');
String get kExportLabel => tr('ESPORTA', 'EXPORT');

String get kPaidInSpanLabel => tr('Pagato nel periodo', 'Paid in the period');
String get kToPayLabel => tr('Da pagare', 'Due');
String get kPdfPaymentsSection => tr('Pagamenti', 'Payments');
String get kPdfDetailSection => tr('Dettaglio', 'Details');

String paymentsPdfTitle(String name) => tr('Pagamenti di $name', 'Payments for $name');

// "Dall'1 settembre al 12 novembre 2026"; the year on both ends when they differ.
String paymentsSpan(DateTime from, DateTime to)
{
  if (from.year == to.year)
  {
    return '${formatDateSpan(from, to)} ${to.year}';
  }

  if (isEnglish)
  {
    return 'From ${formatDayMonthFull(from)} ${from.year} to ${formatDayMonthFull(to)} ${to.year}';
  }

  final String start = fromDayInSentence(from);

  return '${start[0].toUpperCase()}${start.substring(1)} ${from.year} ${toDayInSentence(to)} ${to.year}';
}

String _inSentence(String said) => '${said[0].toLowerCase()}${said.substring(1)}';

String paymentsPdfFooter(String name, DateTime from, DateTime to) =>
    '${tr('Pagamenti', 'Payments')} – $name – ${_inSentence(paymentsSpan(from, to))}';

String paymentsPdfFile(String name, DateTime from, DateTime to) =>
    '${tr('Pagamenti', 'Payments')} $name ${_inSentence(paymentsSpan(from, to))}.pdf';

// Snackbars.
String get kTariffChanged => tr('Tariffa cambiata.', 'Rate changed.');
String get kTariffGiven => tr('Tariffa assegnata.', 'Rate assigned.');
String get kTariffSet => tr('Tariffa impostata.', 'Rate set.');
String get kRateChanged => tr('Costo orario cambiato.', 'Hourly cost changed.');
String get kSettled => tr('Pagamento registrato.', 'Payment recorded.');
String get kPaymentCancelled => tr('Pagamento revocato.', 'Payment revoked.');

String get kRequiredField => tr('Campo obbligatorio', 'Required field');
String get kInvalidAmountMessage => tr('Importo non valido', 'Invalid amount');
String get kInvalidNumber => tr('Numero non valido', 'Invalid number');
String get kInvalidDate => tr('Data non valida', 'Invalid date');
String get kEndBeforeStart => tr('Prima del giorno di inizio', 'Before the start day');
String get kDayTooEarly =>
    tr('Il giorno è prima dell’inizio della tariffa attuale.', 'The day is before the current rate started.');
String get kDayInFuture => tr('Il giorno è nel futuro.', 'The day is in the future.');
String get kDayTooFar => tr('Il giorno è troppo lontano.', 'The day is too far away.');
