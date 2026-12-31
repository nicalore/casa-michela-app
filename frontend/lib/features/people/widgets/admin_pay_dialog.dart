import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_colours.dart';
import '../../../core/utils/error_message.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/week_range.dart';
import '../../../services/api_service.dart';
import '../../../shared/widgets/app_check_mark.dart';
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../association/tabs/tariffs/tariffs_strings.dart' show kInsuranceFee, kMembershipFee;
import '../edit/homework_tariffs.dart';
import '../models/annual_renewal_item.dart';
import '../models/person_item.dart';
import '../models/student_payments_item.dart';
import '../utils/payments_strings.dart';
import '../utils/renewal_strings.dart';
import 'family_pay_choice.dart';
import 'payment_dialog_parts.dart';
import 'settle_items.dart';

const double _width = kPaymentDialogWidth + 40;
const double _tickInset = 4;
const double _tickGap = 14;
const double _wordsInset = _tickInset + AppCheckMark.size + _tickGap;

// Everything an administrator can be paid, in one window and one payment: the tariff to renew, what is owed,
// and what is paid ahead. The family's blocks, with the amounts, the day and the method to write.
// With the hours still to confirm, when there are any.
Future<StudentPaymentsItem?> showAdminPayDialog({
  required BuildContext context,
  required PersonItem person,
  required StudentPaymentsItem payments,
})
{
  return showBlurredDialog<StudentPaymentsItem>(
    context: context,
    barrierLabel: 'Payment',
    builder: (_) => _AdminPayDialog(person: person, payments: payments.payable),
  );
}

String _amountText(int? cents) => cents == null ? '' : formatAmount(cents).replaceFirst('€', '').trim();

class _AdminPayDialog extends StatefulWidget
{
  final PersonItem person;
  final StudentPaymentsItem payments;

  const _AdminPayDialog({required this.person, required this.payments});

  @override
  State<_AdminPayDialog> createState() => _AdminPayDialogState();
}

class _AdminPayDialogState extends State<_AdminPayDialog>
{
  late final FamilyPayChoice _choice = FamilyPayChoice(widget.payments, owedFees: true);
  late final StudentTariffItem? _tariff = widget.payments.tariff;

  // The tariff bought again, as it stands unless changed.
  late final TariffConditions _conditions = TariffConditions(
    hours: _tariff?.packageHours?.toString() ?? '',
    amount: _tariff == null ? '' : formatAmount(_tariff.amountCents),
  );

  // January's two fees.
  late final TextEditingController _membership = TextEditingController(
    text: _amountText(_choice.enrolment?.membershipCents),
  );
  late final TextEditingController _insurance = TextEditingController(
    text: _amountText(_choice.enrolment?.insuranceCents),
  );
  String? _membershipError;
  String? _insuranceError;

  // The hours owed by the hour: left as it is, every line keeps its own rate.
  late final int _editable = _choice.items.indexWhere((item) => item.rateEditable);
  late final int? _shownRate = _editable < 0 ? null : _choice.items[_editable].line!.centsPerHour;
  late final TextEditingController _rate = TextEditingController(
    text: _shownRate == null ? '' : formatAmount(_shownRate),
  );
  String? _rateError;

  // Hours ahead, by the hour and online at the weekend.
  final TextEditingController _hours = TextEditingController();
  int _minutes = 0;
  late final TextEditingController _aheadRate = TextEditingController(
    text: _tariff?.isHourly == true ? formatAmount(_tariff!.amountCents) : '',
  );
  String? _aheadRateError;
  final TextEditingController _weekendHours = TextEditingController();
  int _weekendMinutes = 0;

  late final PaymentInput _payment = PaymentInput(
    method: widget.payments.paymentMethod,
    otherMethod: widget.payments.paymentMethodOther,
  );

  // The money received pays the fees first, then what is owed, then the renewal; the rest is a balance.
  final PartialPayment _partial = PartialPayment();

  bool _saving = false;

  @override
  void dispose()
  {
    _conditions.dispose();
    _membership.dispose();
    _insurance.dispose();
    _rate.dispose();
    _hours.dispose();
    _aheadRate.dispose();
    _weekendHours.dispose();
    _payment.dispose();
    _partial.dispose();
    super.dispose();
  }

  bool get _due => widget.payments.state == PaymentState.renew;

  int get _price => parseAmountCents(_conditions.amount.text) ?? 0;

  int get _packageHours => int.tryParse(_conditions.hours.text.trim()) ?? 0;

  int get _enrolmentCents => (parseAmountCents(_membership.text) ?? 0) + (parseAmountCents(_insurance.text) ?? 0);

  bool get _renewing => _choice.renewalTicked || _choice.pastTicked.isNotEmpty;

  int _rateOf(SettleItem item)
  {
    final int? written = parseAmountCents(_rate.text);

    return !item.rateEditable || written == null || written <= 0 || written == _shownRate
        ? item.line!.centsPerHour
        : written;
  }

  int _dayCents(SettleItem item, SettleDay day) =>
      _rateOf(item) == item.line!.centsPerHour ? day.cents : settleHourCents(day.minutes, _rateOf(item));

  // As the server prices it: the days' own sums at the line's rate, else the minutes at the one written.
  int _itemCents(SettleItem item, Iterable<int> days)
  {
    if (item.line == null)
    {
      return days.isEmpty ? 0 : item.cents;
    }

    return _rateOf(item) == item.line!.centsPerHour
        ? days.fold(0, (sum, i) => sum + item.days[i].cents)
        : settleHourCents(days.fold(0, (sum, i) => sum + item.days[i].minutes), _rateOf(item));
  }

  int get _aheadCents => _choice.aheadMinutes > 0
      ? settleHourCents(_choice.aheadMinutes, parseAmountCents(_aheadRate.text) ?? 0)
      : 0;

  int get _weekendCents => _choice.weekendAheadMinutes > 0
      ? settleHourCents(_choice.weekendAheadMinutes, widget.payments.weekendOnlineCents ?? 0)
      : 0;

  // What is ticked, in the order the money pays it.
  List<({String words, int cents, bool fee})> get _bought
  {
    final List<SettleItem> items = _choice.items;
    final List<int> order = [
      for (var i = 0; i < items.length; i++) if (items[i].isFee) i,
      for (var i = 0; i < items.length; i++) if (!items[i].isFee) i,
    ];

    return [
      if (_choice.enrolment != null && _choice.enrolmentTicked)
        (words: renewalItemTitle(_choice.enrolment!.year), cents: _enrolmentCents, fee: true),
      for (final int i in order)
        if (_choice.chosen(i).isNotEmpty)
          if (items[i].days.length > 1)
            for (final int day in _choice.chosen(i).toList()..sort())
              (
                words: settleDayWords(items[i].days[day].day, opening: items[i].days[day].opening),
                cents: _dayCents(items[i], items[i].days[day]),
                fee: false,
              )
          else
            (
              words: settleItemWords(hoursKind: items[i].line?.kind, row: items[i].whole),
              cents: _itemCents(items[i], _choice.chosen(i)),
              fee: items[i].isFee,
            ),
      for (final int i in _choice.pastTicked.toList()..sort())
        (words: firstPaymentWords(package: false, month: _choice.pastFees[i].month!), cents: _price, fee: false),
      if (_choice.renewalTicked)
        (
          words: firstPaymentWords(package: _tariff!.isPackage, month: _choice.renewal!.month ?? DateTime(0)),
          cents: _price,
          fee: false,
        ),
      if (_choice.aheadTicked) (words: kAheadWords, cents: _aheadCents, fee: false),
      if (_choice.weekendAheadTicked) (words: kAheadWords, cents: _weekendCents, fee: false),
    ];
  }

  // Lines at another rate are rounded whole, not day by day.
  int get _total
  {
    final List<SettleItem> items = _choice.items;

    return [
      if (_choice.enrolment != null && _choice.enrolmentTicked) _enrolmentCents,
      for (var i = 0; i < items.length; i++) _itemCents(items[i], _choice.chosen(i)),
      _price * (_choice.pastTicked.length + (_choice.renewalTicked ? 1 : 0)),
      if (_choice.aheadTicked) _aheadCents,
      if (_choice.weekendAheadTicked) _weekendCents,
    ].fold(0, (sum, cents) => sum + cents);
  }

  // Null with a snackbar when the money received does not reach something ticked.
  ({int? cents})? _paidCents()
  {
    final ({int? cents})? paid = _partial.read(context, _total);
    final int? cents = paid?.cents;

    if (cents == null)
    {
      return paid;
    }

    final bought = _bought;

    if (cents < bought.where((each) => each.fee).fold(0, (sum, each) => sum + each.cents))
    {
      CustomSnackBar.show(context: context, message: kFeesFirstMessage, isError: true);

      return null;
    }

    final List<String> left = [];
    int money = cents;

    for (final each in bought)
    {
      if (money <= 0)
      {
        left.add(each.words);
      }

      money -= each.cents;
    }

    if (left.isNotEmpty)
    {
      CustomSnackBar.show(context: context, message: notCoveredMessage(left), isError: true);

      return null;
    }

    return paid;
  }

  static String? _amountError(TextEditingController amount)
  {
    final int? cents = parseAmountCents(amount.text);

    return amount.text.trim().isEmpty ? kRequiredField : (cents == null || cents <= 0 ? kInvalidAmountMessage : null);
  }

  // The fields of what is ticked, the others left alone.
  bool _valid()
  {
    final bool enrolling = _choice.enrolment != null && _choice.enrolmentTicked;

    _membershipError = enrolling ? _amountError(_membership) : null;
    _insuranceError = enrolling ? _amountError(_insurance) : null;
    _rateError = _editable >= 0 && _choice.chosen(_editable).isNotEmpty ? _amountError(_rate) : null;
    _aheadRateError = _choice.aheadTicked ? _amountError(_aheadRate) : null;

    final bool renewal = !_renewing || _conditions.read(package: _tariff?.isPackage == true) != null;

    return renewal &&
        _membershipError == null &&
        _insuranceError == null &&
        _rateError == null &&
        _aheadRateError == null;
  }

  Future<void> _save() async
  {
    if (_choice.aheadWithoutHours)
    {
      CustomSnackBar.show(context: context, message: kAheadHoursMissing, isError: true);

      return;
    }

    if (_bought.isEmpty)
    {
      CustomSnackBar.show(context: context, message: kNothingChosen, isError: true);

      return;
    }

    final bool valid = _valid();
    final Map<String, dynamic>? payment = _payment.read();

    setState(() {});

    if (!valid || payment == null)
    {
      showFirstFieldError(context);

      return;
    }

    final ({int? cents})? paid = _paidCents();

    if (paid == null)
    {
      return;
    }

    final List<SettleItem> items = _choice.items;
    final List<int> ticked = [for (var i = 0; i < items.length; i++) if (_choice.chosen(i).isNotEmpty) i];

    // A balance is paid on its part payment's day or later.
    final DateTime paidOn = DateTime.parse(payment['paid_on'] as String);

    if (ticked.map((i) => items[i].balance?.recordedOn).any((day) => day != null && paidOn.isBefore(day)))
    {
      CustomSnackBar.show(context: context, message: kBeforeBalanceMessage, isError: true);

      return;
    }

    setState(() => _saving = true);

    StudentPaymentsItem? saved;

    try
    {
      saved = await ApiService().settleStudentItems(
        taxCode: widget.person.fiscalCode,
        toConfirm: true,
        hours: [
          for (final int i in ticked)
            if (items[i].line case final HoursLineItem line)
              (
                kind: line.kind,
                centsPerHour: _rateOf(items[i]),
                // Every day ticked: the whole line, whatever was confirmed since is refused by the minutes.
                days: _choice.chosen(i).length == items[i].count
                    ? null
                    : [for (final day in _choice.chosen(i).toList()..sort()) items[i].days[day].day],
                expectedMinutes: line.minutes,
              ),
        ],
        feeIds: [for (final int i in ticked) ...items[i].feeIds],
        balanceIds: [for (final int i in ticked) ?items[i].balance?.balanceId],
        purchaseIds: [for (final int i in ticked) ?items[i].purchase?.paymentId],
        annualRenewal: _choice.enrolment != null && _choice.enrolmentTicked
            ? (
                membershipCents: parseAmountCents(_membership.text)!,
                insuranceCents: parseAmountCents(_insurance.text)!,
              )
            : null,
        renewal: _renewing
            ? (
                amountCents: _price,
                packageHours: _tariff!.isPackage ? _packageHours : null,
                months: [
                  for (final int i in _choice.pastTicked.toList()..sort()) _choice.pastFees[i].month!,
                  if (_choice.renewalTicked) ?_choice.renewal!.month,
                ],
              )
            : null,
        ahead: _choice.aheadTicked
            ? (minutes: _choice.aheadMinutes, centsPerHour: parseAmountCents(_aheadRate.text)!)
            : null,
        weekendAheadMinutes: _choice.weekendAheadTicked ? _choice.weekendAheadMinutes : null,
        payment: payment,
        paidCents: paid.cents,
      );
    }
    catch (error)
    {
      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(error), isError: true);
      }
    }

    if (!mounted)
    {
      return;
    }

    if (saved == null)
    {
      setState(() => _saving = false);

      return;
    }

    Navigator.of(context).pop(saved);
  }

  TextStyle _text(double size, FontWeight weight, Color color)
  {
    return GoogleFonts.plusJakartaSans(
      fontSize: size,
      fontWeight: weight,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  Widget _tap({required VoidCallback? onTap, required Widget child})
  {
    return MouseRegion(
      cursor: onTap == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: child),
    );
  }

  Widget _line(String text, {Color? color})
  {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(text, style: _text(13.5, FontWeight.w600, color ?? AppTheme.trialMutedText)),
    );
  }

  // One choice: its mark, name, lines and amount; its fields under it while it is ticked.
  Widget _choiceRow({
    required String title,
    required bool ticked,
    bool partial = false,
    bool muted = false,
    required VoidCallback? onTap,
    List<Widget> lines = const [],
    required String amount,
    Widget? fields,
  })
  {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tap(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: _tickInset),
            child: Row(
              crossAxisAlignment: lines.isEmpty ? CrossAxisAlignment.center : CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: lines.isEmpty ? 0 : 2),
                  child: AppCheckMark(selected: ticked, partial: partial, muted: muted),
                ),
                const SizedBox(width: _tickGap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: _text(15.5, FontWeight.w700, AppTheme.trialOceanText)),
                      ...lines,
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  amount,
                  style: _text(
                    15.5,
                    FontWeight.w800,
                    (ticked || partial) && !muted ? AppTheme.modifiedAccent : AppTheme.trialMutedText,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (fields != null && (ticked || partial) && !muted) _under(fields),
      ],
    );
  }

  Widget _under(Widget fields) =>
      Padding(padding: const EdgeInsets.fromLTRB(_wordsInset, 4, _tickInset, 8), child: fields);

  Widget _pair(Widget first, Widget second)
  {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [Expanded(child: first), const SizedBox(width: kPaymentFieldGap), Expanded(child: second)],
    );
  }

  Widget _amountField(TextEditingController amount, String label, String? error, ValueChanged<String?> onError)
  {
    return AppTextField(
      controller: amount,
      label: label,
      hintText: tr('Es. 15,00', 'E.g. 15.00'),
      keyboardType: TextInputType.number,
      errorText: error,
      onChanged: (_) => setState(() => onError(null)),
    );
  }

  Widget _conditionFields() => TariffConditionFields(
        conditions: _conditions,
        kind: _tariff!.kind,
        onChanged: () => setState(() {}),
      );

  Widget _renewalRow(FamilyRenewal renewal, {required bool ticked, required VoidCallback onTap, bool fields = false})
  {
    final bool package = _tariff!.isPackage;
    final String? note = renewal.note;
    final String? when = renewal.when;
    final String? cover = renewal.coverNote;
    final int hours = ticked ? _packageHours : _tariff.packageHours ?? 0;

    return _choiceRow(
      title: package && !renewal.later ? packageTitle(hours) : renewal.title,
      ticked: ticked,
      onTap: onTap,
      lines: [
        if (renewal.detail.isNotEmpty) _line(package ? hoursCount(hours) : renewal.detail),
        if (when != null)
          _line(
            note == null ? when : '$when (${note[0].toLowerCase()}${note.substring(1)})',
            color: renewal.later ? AppTheme.laterBlueText : AppTheme.trialTealDeepText,
          ),
        if (ticked && cover != null) PaymentCoverNote(cover, margin: const EdgeInsets.only(top: 8)),
      ],
      amount: formatAmount(ticked ? _price : renewal.cents),
      fields: fields ? _conditionFields() : null,
    );
  }

  Widget _tariffRow(FamilyRenewal renewal, {required bool fields}) => _renewalRow(
        renewal,
        ticked: _choice.renewalTicked,
        onTap: () => setState(() => _choice.renewalTicked = !_choice.renewalTicked),
        fields: fields,
      );

  Widget _enrolmentRow(AnnualRenewalItem enrolment)
  {
    return _choiceRow(
      title: renewalItemTitle(enrolment.year),
      ticked: _choice.enrolmentTicked,
      onTap: () => setState(() => _choice.enrolmentTicked = !_choice.enrolmentTicked),
      lines: [_line(renewalValidLine(enrolment.year))],
      amount: formatAmount(_enrolmentCents),
      fields: _pair(
        _amountField(_membership, kMembershipFee, _membershipError, (error) => _membershipError = error),
        _amountField(_insurance, kInsuranceFee, _insuranceError, (error) => _insuranceError = error),
      ),
    );
  }

  Widget _itemRow(int index)
  {
    final SettleItem item = _choice.items[index];
    final Set<int> chosen = _choice.chosen(index);
    final List<int> free = [for (var i = 0; i < item.count; i++) if (!_choice.covered(index, i)) i];
    final bool whole = free.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _choiceRow(
          title: item.title,
          ticked: whole || chosen.length == free.length,
          partial: chosen.isNotEmpty && chosen.length < free.length,
          muted: whole,
          onTap: whole ? null : () => setState(() => _choice.toggleItem(index)),
          lines: [
            if (item.period case final String period)
              _line(item.days.length == 1 && item.days.single.toConfirm ? '$period $kToConfirmDay' : period),
          ],
          amount: formatAmount(_itemCents(item, chosen.isEmpty ? free : chosen)),
          fields: index != _editable
              ? null
              : _amountField(_rate, kHourlyCostLabel, _rateError, (error) => _rateError = error),
        ),
        // One day alone is the item itself.
        if (item.days.length > 1)
          for (final (i, day) in item.days.indexed) _dayRow(index, i, day),
      ],
    );
  }

  Widget _dayRow(int index, int i, SettleDay day)
  {
    final bool covered = _choice.covered(index, i);
    final bool ticked = _choice.chosen(index).contains(i);

    return _tap(
      onTap: covered ? null : () => setState(() => _choice.toggleDay(index, i)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(_wordsInset, 6, _tickInset, 6),
        child: Row(
          children: [
            AppCheckMark(selected: ticked || covered, muted: covered),
            const SizedBox(width: 12),
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: day.opening ? atOpeningDay(day.day) : formatWeekdayColumnLabel(day.day),
                  children: [
                    if (day.toConfirm)
                      TextSpan(text: ' $kToConfirmDay', style: TextStyle(color: AppTheme.trialMutedText)),
                  ],
                ),
                style: _text(14.5, FontWeight.w500, covered ? AppTheme.trialMutedText : AppTheme.trialOceanText),
              ),
            ),
            SizedBox(
              width: 70,
              child: Text(
                formatMinutes(day.minutes),
                textAlign: TextAlign.right,
                style: _text(14, FontWeight.w500, AppTheme.trialMutedText),
              ),
            ),
            SizedBox(
              width: 96,
              child: Text(
                formatAmount(covered ? 0 : _dayCents(_choice.items[index], day)),
                textAlign: TextAlign.right,
                style: _text(14.5, FontWeight.w600, ticked ? AppTheme.trialOceanText : AppTheme.trialMutedText),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static int _minutesOf(TextEditingController hours, int minutes) =>
      (int.tryParse(hours.text.trim()) ?? 0) * 60 + minutes;

  Widget _hoursPair(TextEditingController hours, int minutes, ValueChanged<int> onMinutes, VoidCallback read)
  {
    return _pair(
      AppTextField(
        controller: hours,
        label: kAheadHoursLabel,
        hintText: kAheadHoursHint,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        maxLength: kPackageHoursDigits,
        onChanged: (_) => setState(read),
      ),
      QuarterMinutesField(
        value: minutes,
        onChanged: (value) => setState(()
        {
          onMinutes(value);
          read();
        }),
      ),
    );
  }

  // Added to those still left: when the new ones start.
  List<Widget> _aheadLines(AheadStatusItem? running, String cost, String? note)
  {
    return [
      _line(cost),
      if (running != null)
        _line(
          '$kAtAheadEnd (${stillLeft(running.leftMinutes)[0].toLowerCase()}'
          '${stillLeft(running.leftMinutes).substring(1)})',
          color: AppTheme.laterBlueText,
        ),
      if (note != null) PaymentCoverNote(note, margin: const EdgeInsets.only(top: 8)),
    ];
  }

  Widget _aheadRow()
  {
    void read() => _choice.aheadMinutes = _minutesOf(_hours, _minutes);

    return _choiceRow(
      title: kPayAheadTitle,
      ticked: _choice.aheadTicked,
      onTap: () => setState(() => _choice.aheadTicked = !_choice.aheadTicked),
      lines: _aheadLines(
        widget.payments.ahead,
        tariffCost('HOURLY', _tariff!.amountCents, null),
        _choice.aheadNote,
      ),
      amount: amountOrDash(_aheadCents),
      fields: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _hoursPair(_hours, _minutes, (value) => _minutes = value, read),
          _amountField(_aheadRate, kHourlyCostLabel, _aheadRateError, (error) => _aheadRateError = error),
        ],
      ),
    );
  }

  // Online at the weekend keeps its own rate.
  Widget _weekendRow()
  {
    void read() => _choice.weekendAheadMinutes = _minutesOf(_weekendHours, _weekendMinutes);

    return _choiceRow(
      title: kPayWeekendAheadTitle,
      ticked: _choice.weekendAheadTicked,
      onTap: () => setState(() => _choice.weekendAheadTicked = !_choice.weekendAheadTicked),
      lines: _aheadLines(
        widget.payments.weekendAhead,
        tariffCost('HOURLY', widget.payments.weekendOnlineCents ?? 0, null),
        _choice.weekendAheadNote,
      ),
      amount: amountOrDash(_weekendCents),
      fields: _hoursPair(_weekendHours, _weekendMinutes, (value) => _weekendMinutes = value, read),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final TextStyle eyebrow = GoogleFonts.plusJakartaSans(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.6,
      color: AppTheme.trialMutedText,
    );
    final Color rule = ThemeColours.of(0xFFEDF2F1);
    final FamilyRenewal? renewal = _choice.renewal;
    final List<SettleItem> items = _choice.items;
    // Several months share one price, written once under them.
    final bool shared = _due && _choice.pastFees.isNotEmpty;

    // The fees on top, as the money pays them first.
    final List<Widget> owed = [
      if (_choice.enrolment case final AnnualRenewalItem enrolment) _enrolmentRow(enrolment),
      for (var i = 0; i < items.length; i++) if (items[i].isFee) _itemRow(i),
      for (var i = 0; i < items.length; i++) if (!items[i].isFee) _itemRow(i),
    ];

    final List<(String, List<Widget>)> blocks = [
      (
        kRenewalDueBlock,
        [
          if (_due)
            for (final (i, fee) in _choice.pastFees.indexed)
              _renewalRow(
                fee,
                ticked: _choice.pastTicked.contains(i),
                onTap: () => setState(() => _choice.pastTicked.remove(i) || _choice.pastTicked.add(i)),
              ),
          if (_due && renewal != null) _tariffRow(renewal, fields: !shared),
          if (shared && _renewing) _under(_conditionFields()),
        ],
      ),
      (
        kToSettleBlock,
        [
          for (final (i, row) in owed.indexed) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Divider(height: 1, thickness: 1, color: rule),
              ),
            row,
          ],
        ],
      ),
      (
        kOtherPayments,
        [
          if (!_due && renewal != null) _tariffRow(renewal, fields: true),
          if (_choice.ahead) _aheadRow(),
          if (_choice.weekendAhead) _weekendRow(),
        ],
      ),
    ];

    return AppDialogStack(
      eyebrow: kPaymentEyebrow,
      title: '${widget.person.firstName} ${widget.person.lastName}',
      maxWidth: _width,
      footer: paymentDialogFooter(kPayLabel, Icons.payments_outlined, _saving, _save),
      children: [
        AppDialogPill(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, (title, rows)) in blocks.where((block) => block.$2.isNotEmpty).indexed) ...[
                if (index > 0) const SizedBox(height: 18),
                Text(title.toUpperCase(), style: eyebrow),
                const SizedBox(height: 6),
                ...rows,
                const SizedBox(height: 6),
                Divider(height: 1, thickness: 1.5, color: rule),
              ],
              // The word under the items' titles, the sum under their amounts, on one baseline.
              Padding(
                padding: const EdgeInsets.fromLTRB(_wordsInset, 20, _tickInset, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(child: Text(kSettleTotal, style: _text(16.5, FontWeight.w800, AppTheme.trialOceanText))),
                    Text(formatAmount(_total), style: _text(18, FontWeight.w800, AppTheme.modifiedAccent)),
                  ],
                ),
              ),
              PartialPaymentRows(
                input: _partial,
                total: _total,
                onChanged: () => setState(() {}),
                padding: const EdgeInsets.fromLTRB(_wordsInset, 0, _tickInset, 0),
              ),
              PaymentFields(input: _payment, title: kPaymentBlock, onChanged: () => setState(() {})),
            ],
          ),
        ),
      ],
    );
  }
}
