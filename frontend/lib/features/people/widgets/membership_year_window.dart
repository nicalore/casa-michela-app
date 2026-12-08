import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/week_range.dart' show formatWeekdayColumnLabel;
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/desktop_tour.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/page_heading.dart';
import '../edit/homework_tariffs.dart' show insuranceFeeLabel, membershipFeeLabel;
import '../memberships_tour.dart';
import '../models/membership_item.dart';
import '../models/membership_year_fees.dart';
import '../utils/payments_strings.dart';
import '../utils/renewal_strings.dart';

final DateFormat _date = DateFormat('dd/MM/yyyy');

// The day the fees were paid; the days, shorter, when older records hold two.
String membershipPaidOnText(MembershipYearFees fees)
{
  final List<MembershipFeePayment> payments = fees.payments;

  if (payments.length == 1)
  {
    final DateTime day = payments.single.paidOn;

    return '${formatWeekdayColumnLabel(day)} ${day.year}';
  }

  return [for (final payment in payments) _date.format(payment.paidOn)].join(tr(' e ', ' and '));
}

String membershipPaidByText(MembershipYearFees fees)
{
  return {for (final payment in fees.payments) payment.method}.join(tr(' e ', ' and '));
}

// A year of «Iscrizioni» opened by its reader: its dates, then the two fees, their total and the one payment.
Future<void> showMembershipYearWindow({
  required BuildContext context,
  required MembershipItem membership,
  required MembershipYearFees fees,
  required bool running,
  required bool renewing,
})
{
  return showBlurredDialog<void>(
    context: context,
    barrierLabel: 'MembershipYear',
    builder: (_) => _MembershipYearWindow(membership: membership, fees: fees, running: running, renewing: renewing),
  );
}

class _MembershipYearWindow extends StatefulWidget
{
  final MembershipItem membership;
  final MembershipYearFees fees;
  final bool running;
  final bool renewing;

  const _MembershipYearWindow({
    required this.membership,
    required this.fees,
    required this.running,
    required this.renewing,
  });

  @override
  State<_MembershipYearWindow> createState() => _MembershipYearWindowState();
}

class _MembershipYearWindowState extends State<_MembershipYearWindow>
{
  MembershipItem get membership => widget.membership;
  MembershipYearFees get fees => widget.fees;

  // Told by the page's tour, which waits for it to open and to close.
  @override
  void initState()
  {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_)
    {
      if (mounted)
      {
        membershipYearWindowCloser = _close;
        membershipYearWindow.value = true;
      }
    });
  }

  @override
  void dispose()
  {
    if (membershipYearWindowCloser == _close)
    {
      membershipYearWindowCloser = null;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => membershipYearWindow.value = false);
    super.dispose();
  }

  void _close()
  {
    if (mounted)
    {
      Navigator.of(context).pop();
    }
  }

  Widget _fact(String label, String value, {Color? colour})
  {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label.toUpperCase(),
          textAlign: TextAlign.center,
          style: PageHeading.style().copyWith(fontSize: 11, letterSpacing: 1.6),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          textAlign: TextAlign.center,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: colour ?? AppTheme.trialOceanText,
          ),
        ),
      ],
    );
  }

  // Equal columns, each fact centred in its own: two facts sit centred under three.
  Widget _facts(List<Widget> facts)
  {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, fact) in facts.indexed) ...[
          if (i > 0) const SizedBox(width: 24),
          Expanded(child: fact),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final int year = membership.year;
    final bool paid = !fees.owed && fees.payments.isNotEmpty;

    return AppDialogStack(
      eyebrow: kMembershipYearEyebrow,
      title: '$year',
      maxWidth: 820,
      closeTourId: kTourMembershipYearClose,
      children: [
        DesktopTourTarget(
          id: kTourMembershipYear,
          child: AppDialogPill(
            child: _facts([
              _fact(tr('Data inizio', 'Start date'), _date.format(membership.startDate)),
              _fact(tr('Data fine', 'End date'), _date.format(membership.endDate)),
              if (widget.running)
                _fact(
                  tr('Rinnovo entro', 'Renew by'),
                  _date.format(membership.renewalDeadline),
                  colour: widget.renewing ? AppTheme.modifiedAccent : null,
                ),
            ]),
          ),
        ),
        // The two fees apart, then the one payment that settled both.
        DesktopTourTarget(
          id: kTourMembershipYearPayment,
          child: AppDialogPill(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _facts([
                  _fact(membershipFeeLabel(year), formatAmount(fees.membershipCents)),
                  _fact(insuranceFeeLabel(year), formatAmount(fees.insuranceCents)),
                  _fact(
                    kSettleTotal,
                    paid ? formatAmount(fees.cents) : kToPayLabel,
                    colour: paid ? AppTheme.trialTealDeepText : AppTheme.modifiedAccent,
                  ),
                ]),
                if (paid) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Divider(height: 1, thickness: 1, color: AppTheme.trialInk.withValues(alpha: 0.09)),
                  ),
                  _facts([
                    _fact(kPaidOnLabel, membershipPaidOnText(fees)),
                    _fact(kPaymentMethodLabel, membershipPaidByText(fees)),
                  ]),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
