import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../../../core/language/app_language.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/error_message.dart';
import '../../../../core/utils/money.dart';
import '../../../../features/people/edit/homework_tariffs.dart' show insuranceFeeLabel, membershipFeeLabel;
import '../../../../features/people/in_app_payments.dart';
import '../../../../features/people/models/annual_renewal_item.dart';
import '../../../../features/people/models/membership_item.dart';
import '../../../../features/people/models/membership_year_fees.dart';
import '../../../../features/people/models/person_item.dart';
import '../../../../features/people/models/student_payments_item.dart';
import '../../../../features/people/tabs/person_memberships_tab.dart'
    show kNoMembershipsMessage, membershipStatusLabel, revokedMembershipLabel;
import '../../../../features/people/utils/payments_strings.dart' show kPayLabel, kPaymentsLoadFailed, kToPayLabel;
import '../../../../features/people/utils/renewal_strings.dart';
import '../../../../services/api_service.dart';
import '../../../../shared/widgets/whole_words.dart';
import '../../../shared/mobile_line_breaks.dart';
import '../../../shared/mobile_palette.dart';
import '../../../shared/widgets/mobile_current_card.dart';
import '../../../shared/widgets/mobile_glass_panel.dart';
import '../../../shared/widgets/mobile_gold_button.dart';
import '../../../shared/widgets/mobile_load_failed.dart';
import '../../../shared/widgets/mobile_load_switcher.dart';
import '../../../shared/widgets/mobile_nav_sheet.dart';
import '../../../shared/widgets/mobile_notice.dart';
import '../../../shared/widgets/mobile_tour.dart';
import '../../payments/mobile_fees_source.dart';
import '../../home/widgets/mobile_link.dart';
import '../../payments/mobile_family_pay_sheet.dart';
import '../mobile_memberships_tour.dart';
import 'mobile_detail_card.dart';
import 'mobile_membership_year_sheet.dart';

final DateFormat _dateFormat = DateFormat('dd/MM/yyyy');

const double _cardRadius = 22;
const double _gap = 12;

// Tour holes: the part's corner plus what they grow by.
const EdgeInsets _tourCardInflate = EdgeInsets.all(6);
const double _tourCardRadius = _cardRadius + 6;
const EdgeInsets _tourYearInflate = EdgeInsets.all(4);
const double _tourYearRadius = _cardRadius + 4;
const EdgeInsets _tourButtonInflate = EdgeInsets.all(4);
const double _tourButtonRadius = 18 + 4;

// Newest first; only the most recent membership can be the running one.
({List<MembershipItem> years, MembershipItem? current}) _membershipsOf(PersonItem person)
{
  final List<MembershipItem> years = [...?person.memberships]
    ..sort((a, b) => b.year.compareTo(a.year));

  return (years: years, current: person.isEnrolled && years.isNotEmpty ? years.first : null);
}

TextStyle _titleStyle({double size = 16.5, Color? colour}) =>
    GoogleFonts.plusJakartaSans(fontSize: size, fontWeight: FontWeight.w800, color: colour ?? AppTheme.trialInk);

TextStyle _amountStyle({double size = 17, Color? colour}) => GoogleFonts.plusJakartaSans(
      fontSize: size,
      fontWeight: FontWeight.w800,
      color: colour ?? AppTheme.trialTealDeepText,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

Widget _rule() => Divider(height: 1, thickness: 1, color: AppTheme.trialInk.withValues(alpha: 0.09));

class MobileMembershipStatusCard extends StatelessWidget
{
  final PersonItem person;

  const MobileMembershipStatusCard({super.key, required this.person});

  @override
  Widget build(BuildContext context)
  {
    final bool enrolled = person.isEnrolled;
    final bool female = person.gender == 'F';

    return MobileGlassPanel(
      padding: const EdgeInsets.all(18),
      borderRadius: const BorderRadius.all(Radius.circular(22)),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MobileCardBadge(
              icon: enrolled ? Icons.check_circle_rounded : Icons.cancel_rounded,
              tint: enrolled ? AppTheme.trialSeaGreen : AppTheme.trialDangerText,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                membershipStatusLabel(isEnrolled: enrolled, isFemale: female),
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.trialInk,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// «Iscrizioni» on the phone and tablet as its member or their family reads it: the state; January's renewal, or fees
// the secretary left to pay, with «PAGA» on the sea; then a card per year with its fees, which opens the year.
class MobileMembershipYears extends StatelessWidget
{
  final PersonItem person;

  // The reader's own record, or a child's on «Figli».
  final bool own;

  final bool tablet;

  // The fees alone, loaded with the page; null for a pupil the family answers for, who reads the years alone.
  final MobileFeesSource? fees;

  // A payment ended over the app: the record is read again, a renewal adds its year.
  final VoidCallback? onPaid;

  const MobileMembershipYears({
    super.key,
    required this.person,
    required this.own,
    required this.tablet,
    required this.fees,
    this.onPaid,
  });

  @override
  Widget build(BuildContext context)
  {
    final MobileFeesSource? fees = this.fees;

    if (fees == null)
    {
      return _content(context, null);
    }

    return _PaidListener(
      source: fees,
      person: person,
      onPaid: onPaid,
      child: ListenableBuilder(
        listenable: fees,
        builder: (context, _) => MobileLoadSwitcher(child: _body(context, fees)),
      ),
    );
  }

  Widget _body(BuildContext context, MobileFeesSource fees)
  {
    final StudentPaymentsItem? payments = fees.payments;

    if (fees.loading)
    {
      return const MobileWaiting();
    }

    if (payments == null)
    {
      final Object? failure = fees.failure;

      return MobileLoadFailed(
        error: failure,
        message: failure == null ? kPaymentsLoadFailed : readableApiError(failure),
        onRetry: fees.load,
        tablet: tablet,
      );
    }

    return _content(context, payments);
  }

  Widget _content(BuildContext context, StudentPaymentsItem? payments)
  {
    final (:years, :current) = _membershipsOf(person);
    final int? renewing = renewalYearOf(person);
    final Map<int, MembershipYearFees>? feesByYear = payments == null ? null : membershipFeesByYear(payments);
    final bool family = membershipFeesFamily(own: own);
    final bool pays = payments != null && membershipFeesPayable(payments, family: family);
    final Widget? box = years.isEmpty ? null : _box(payments, feesByYear, renewing);

    // The tour tells January's «PAGA» with its box, then opens the newest year with its fees.
    final bool toldRenewal = pays && renewing != null && payments.renewal != null;
    final MembershipItem? toured = feesByYear == null
        ? null
        : years.where((membership) => feesByYear[membership.year] != null).firstOrNull;

    String? tourId(String part, {bool when = true}) => when ? membershipsTourTarget(part, own: own) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MobileMembershipStatusCard(person: person),
        const SizedBox(height: 14),
        if (box != null) ...[
          MobileTourTarget(
            id: tourId(kMembershipsTourRenewal, when: toldRenewal),
            inflate: _tourCardInflate,
            radius: _tourCardRadius,
            child: box,
          ),
          if (pays) ...[
            const SizedBox(height: 16),
            Center(
              child: SizedBox(
                width: tablet ? MobileNavSheet.tabletWidth : double.infinity,
                child: MobileTourTarget(
                  id: tourId(kMembershipsTourPay, when: toldRenewal),
                  inflate: _tourButtonInflate,
                  radius: _tourButtonRadius,
                  child: _PayButton(person: person, family: family),
                ),
              ),
            ),
            const SizedBox(height: 26),
          ]
          else
            const SizedBox(height: 14),
        ],
        if (years.isEmpty)
          const MobileGlassPanel(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 12),
            borderRadius: BorderRadius.all(Radius.circular(_cardRadius)),
            child: _NoMemberships(),
          )
        else
          MobileTourTarget(
            id: tourId(kMembershipsTourYears),
            inflate: _tourCardInflate,
            radius: _tourCardRadius,
            clipped: true,
            child: _years([
              for (final membership in years)
                MobileTourTarget(
                  id: tourId(kMembershipsTourYear, when: identical(membership, toured)),
                  inflate: _tourYearInflate,
                  radius: _tourYearRadius,
                  child: _YearCard(
                    membership: membership,
                    running: membership == current,
                    renewing: renewing != null,
                    fees: feesByYear,
                  ),
                ),
            ]),
          ),
      ],
    );
  }

  // January's renewal, or the newest year still owed; none otherwise.
  Widget? _box(StudentPaymentsItem? payments, Map<int, MembershipYearFees>? feesByYear, int? renewing)
  {
    if (renewing != null)
    {
      final AnnualRenewalItem? renewal = payments?.renewal;

      return _FeesCard(
        title: renewalNotice(
          renewing,
          person.latestMembership!.renewalDeadline,
          own ? RenewalReader.own : RenewalReader.child,
          name: person.firstName,
        ),
        fees: renewal == null
            ? null
            : [
                (membershipFeeLabel(renewal.year), renewal.membershipCents),
                (insuranceFeeLabel(renewal.year), renewal.insuranceCents),
              ],
      );
    }

    final MembershipYearFees? owed = feesByYear == null ? null : owedMembershipYear(feesByYear);

    if (owed == null)
    {
      return null;
    }

    return _FeesCard(
      title: feesToPayTitle(owed.year),
      fees: [
        (membershipFeeLabel(owed.year), owed.membershipCents),
        (insuranceFeeLabel(owed.year), owed.insuranceCents),
      ],
    );
  }

  // Tablets: the years two by two, as tall as each other; an odd last one keeps its half.
  Widget _years(List<Widget> cards)
  {
    if (!tablet)
    {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, card) in cards.indexed) ...[
            if (i > 0) const SizedBox(height: 14),
            card,
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < cards.length; i += 2) ...[
          if (i > 0) const SizedBox(height: _gap),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: cards[i]),
                const SizedBox(width: _gap),
                Expanded(child: i + 1 < cards.length ? cards[i + 1] : const SizedBox()),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// The year to renew, or still to pay, and its two fees when known.
class _FeesCard extends StatelessWidget
{
  final String title;
  final List<(String, int)>? fees;

  const _FeesCard({required this.title, required this.fees});

  Widget _fee(String name, int cents)
  {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(name, style: _titleStyle(size: 15).copyWith(fontWeight: FontWeight.w700))),
          Text(formatAmount(cents), style: _amountStyle(size: 15.5, colour: AppTheme.modifiedAccent)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final List<(String, int)>? fees = this.fees;

    return MobileGlassPanel(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      borderRadius: const BorderRadius.all(Radius.circular(_cardRadius)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(shape: BoxShape.circle, gradient: AppTheme.goldGradient),
                child: const Icon(Icons.autorenew_rounded, size: 24, color: Colors.white),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: WholeWords(
                  child: Text(
                    withoutOrphans(title),
                    style: _titleStyle(size: 16, colour: AppTheme.modifiedAccent).copyWith(height: 1.35),
                  ),
                ),
              ),
            ],
          ),
          if (fees != null) ...[
            Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: _rule()),
            for (final (name, cents) in fees) _fee(name, cents),
          ],
        ],
      ),
    );
  }
}

// «PAGA» from «Iscrizioni»: read again first, paid meanwhile elsewhere there is nothing left to pay.
class _PayButton extends StatefulWidget
{
  final PersonItem person;
  final bool family;

  const _PayButton({required this.person, required this.family});

  @override
  State<_PayButton> createState() => _PayButtonState();
}

class _PayButtonState extends State<_PayButton>
{
  bool _busy = false;

  Future<void> _pay() async
  {
    if (_busy)
    {
      return;
    }

    setState(() => _busy = true);

    final PersonItem person = widget.person;

    try
    {
      final StudentPaymentsItem fresh = await ApiService().getStudentPayments(person.fiscalCode, feesOnly: true);

      if (!mounted)
      {
        return;
      }

      setState(() => _busy = false);

      // Another child shown meanwhile: nothing opens over them.
      if (widget.person.fiscalCode != person.fiscalCode || !membershipFeesPayable(fresh, family: widget.family))
      {
        return;
      }

      await showMobileFamilyPaySheet(
        context: context,
        taxCode: person.fiscalCode,
        payments: fresh,
        name: '${person.firstName} ${person.lastName}',
        renewing: fresh.renewal != null,
        owedFees: widget.family,
        fromMemberships: true,
      );
    }
    catch (error)
    {
      if (mounted)
      {
        setState(() => _busy = false);
        MobileNotice.show(context, readableApiError(error), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context)
  {
    return MobileGoldButton(label: kPayLabel, icon: Icons.payments_outlined, busy: _busy, onPressed: _pay);
  }
}

// A year: its dates in a row, then the fees' total; a card with fees opens its year's sheet.
class _YearCard extends StatelessWidget
{
  final MembershipItem membership;
  final bool running;
  final bool renewing;

  // Every year's on record; null without the fees.
  final Map<int, MembershipYearFees>? fees;

  const _YearCard({required this.membership, required this.running, required this.renewing, required this.fees});

  Widget _fact(String label, String value, {Color? colour, bool centred = false})
  {
    return Expanded(
      child: Column(
        crossAxisAlignment: centred ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          Text(label, style: mobileFactLabelStyle()),
          const SizedBox(height: 3),
          // A date shrinks rather than wraps when larger text leaves its column narrow.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: centred ? Alignment.center : Alignment.centerLeft,
            child: Text(
              value,
              style: mobileFactValueStyle().copyWith(
                fontSize: 15,
                color: colour,
                fontWeight: colour == null ? null : FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill()
  {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: AppTheme.trialSeaGreen.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        kMembershipRunning,
        style: GoogleFonts.plusJakartaSans(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.trialTealDeepText),
      ),
    );
  }

  // Paid in teal, owed in gold, a dash for a year without them on record.
  Widget _total(MembershipYearFees? year)
  {
    if (year == null)
    {
      return Text('—', style: _amountStyle(size: 16, colour: MobilePalette.mutedText).copyWith(fontWeight: FontWeight.w700));
    }

    if (year.owed)
    {
      return Text(kToPayLabel, style: _amountStyle(size: 16, colour: AppTheme.modifiedAccent));
    }

    return Text(formatAmount(year.cents), style: _amountStyle(size: 16));
  }

  @override
  Widget build(BuildContext context)
  {
    final Map<int, MembershipYearFees>? fees = this.fees;
    final MembershipYearFees? year = fees?[membership.year];
    final bool opens = year != null;

    // Past years have no renewal: the two dates centred, each in its half.
    final Widget dates = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fact(tr('Data inizio', 'Start date'), _dateFormat.format(membership.startDate), centred: !running),
        const SizedBox(width: 10),
        _fact(tr('Data fine', 'End date'), _dateFormat.format(membership.endDate), centred: !running),
        if (running) ...[
          const SizedBox(width: 10),
          _fact(
            tr('Rinnovo entro', 'Renew by'),
            _dateFormat.format(membership.renewalDeadline),
            colour: renewing ? AppTheme.modifiedAccent : null,
          ),
        ],
      ],
    );

    final Widget card = MobileGlassPanel(
      padding: EdgeInsets.fromLTRB(18, 14, opens ? 10 : 18, 14),
      borderRadius: const BorderRadius.all(Radius.circular(_cardRadius)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('${membership.year}', style: _titleStyle(size: 21)),
              if (running) ...[
                const SizedBox(width: 10),
                _pill(),
              ],
              const Spacer(),
              if (opens) Icon(Icons.chevron_right_rounded, size: 24, color: MobilePalette.mutedText),
            ],
          ),
          const SizedBox(height: 12),
          Padding(padding: EdgeInsets.only(right: opens ? 8 : 0), child: dates),
          if (membership.isRevoked) ...[
            const SizedBox(height: 10),
            _Revoked(text: revokedMembershipLabel(membership)),
          ],
          if (fees != null) ...[
            Padding(padding: EdgeInsets.only(top: 14, bottom: 12, right: opens ? 8 : 0), child: _rule()),
            Padding(
              padding: EdgeInsets.only(right: opens ? 8 : 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(kMembershipFeesColumn, style: _titleStyle(size: 15).copyWith(fontWeight: FontWeight.w700)),
                  ),
                  _total(year),
                ],
              ),
            ),
          ],
        ],
      ),
    );

    final Widget shown = running
        ? DecoratedBox(
            decoration: MobileCurrentCard(const BorderRadius.all(Radius.circular(_cardRadius))),
            child: card,
          )
        : card;

    if (year == null)
    {
      return shown;
    }

    void open()
    {
      // Brought back when the tour steps back to the sheet's ×.
      membershipYearSheet.touched(open);
      unawaited(
        showMobileMembershipYearSheet(
          context: context,
          membership: membership,
          fees: year,
          running: running,
          renewing: renewing,
        ),
      );
    }

    return MobileLink(onTap: open, child: shown);
  }
}

// A payment paid on Stripe's page over the app: the fees and the record read again, and how it went told here.
class _PaidListener extends StatefulWidget
{
  final MobileFeesSource source;
  final PersonItem person;
  final VoidCallback? onPaid;
  final Widget child;

  const _PaidListener({required this.source, required this.person, required this.onPaid, required this.child});

  @override
  State<_PaidListener> createState() => _PaidListenerState();
}

class _PaidListenerState extends State<_PaidListener>
{
  @override
  void initState()
  {
    super.initState();
    InAppPayments.ended.addListener(_onEnded);
  }

  @override
  void dispose()
  {
    InAppPayments.ended.removeListener(_onEnded);
    super.dispose();
  }

  void _onEnded()
  {
    final InAppOutcome? outcome = InAppPayments.ended.value;

    if (outcome == null || outcome.taxCode != widget.source.taxCode || !mounted)
    {
      return;
    }

    widget.onPaid?.call();
    unawaited(widget.source.load(quiet: true));

    final String? message = inAppOutcomeMessage(outcome, people: [widget.person]);

    if (message != null)
    {
      MobileNotice.show(context, message, error: outcome.state == 'REFUNDED');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Revoked extends StatelessWidget
{
  final String text;

  const _Revoked({required this.text});

  @override
  Widget build(BuildContext context)
  {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.gavel_rounded, size: 17, color: AppTheme.trialDangerText),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: AppTheme.trialDangerText,
            ),
          ),
        ),
      ],
    );
  }
}

class _NoMemberships extends StatelessWidget
{
  const _NoMemberships();

  @override
  Widget build(BuildContext context)
  {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        kNoMembershipsMessage,
        textAlign: TextAlign.center,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 14.5,
          fontWeight: FontWeight.w500,
          fontStyle: FontStyle.italic,
          color: MobilePalette.mutedText,
        ),
      ),
    );
  }
}
