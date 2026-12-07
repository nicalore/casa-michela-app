import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_theme.dart';
import '../../../features/people/models/annual_renewal_item.dart';
import '../../../features/people/models/student_payments_item.dart';
import '../../../features/people/utils/payments_strings.dart' show kPayLabel;
import '../../../features/people/utils/renewal_strings.dart';
import '../../../shared/widgets/whole_words.dart';
import '../../shared/mobile_line_breaks.dart';
import '../../shared/mobile_palette.dart';
import '../../shared/widgets/mobile_glass_panel.dart';
import '../../shared/widgets/mobile_gold_button.dart';
import '../../shared/widgets/mobile_nav_sheet.dart';
import 'mobile_family_pay_sheet.dart';

// January's renewal of the enrolment, on the phone's «Pagamenti».
class MobileRenewalCard extends StatelessWidget
{
  final AnnualRenewalItem renewal;
  final bool tablet;

  const MobileRenewalCard({super.key, required this.renewal, required this.tablet});

  Widget _line(String text)
  {
    return WholeWords(
      child: Text(
        withoutOrphans(text),
        style: GoogleFonts.plusJakartaSans(
          fontSize: tablet ? 15 : 14,
          fontWeight: FontWeight.w600,
          color: MobilePalette.mutedText,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final double badge = tablet ? 50 : 44;

    return MobileGlassPanel(
      padding: tablet ? const EdgeInsets.fromLTRB(24, 18, 24, 20) : const EdgeInsets.fromLTRB(18, 16, 18, 16),
      borderRadius: const BorderRadius.all(Radius.circular(22)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: badge,
                height: badge,
                decoration: BoxDecoration(shape: BoxShape.circle, gradient: AppTheme.goldGradient),
                child: Icon(Icons.autorenew_rounded, size: badge * 0.54, color: Colors.white),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: WholeWords(
                  child: Text(
                    withoutOrphans(renewalCardTitle(renewal.year)),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: tablet ? 24 : 21,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.modifiedAccent,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Container(
            margin: const EdgeInsets.symmetric(vertical: 14),
            height: 1,
            color: AppTheme.trialInk.withValues(alpha: 0.09),
          ),
          _line(renewalCardLine(renewal.membershipCents, renewal.insuranceCents)),
        ],
      ),
    );
  }
}

// A member's own fees: the card with «PAGA» under it, on the sea, Stripe's sheet with the year's fees ticked.
class MobileRenewalBlock extends StatelessWidget
{
  final StudentPaymentsItem payments;
  final String taxCode;

  // Whose payments: the pay sheet's title.
  final String name;
  final bool tablet;

  const MobileRenewalBlock({
    super.key,
    required this.payments,
    required this.taxCode,
    required this.name,
    required this.tablet,
  });

  @override
  Widget build(BuildContext context)
  {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MobileRenewalCard(renewal: payments.renewal!, tablet: tablet),
        const SizedBox(height: 16),
        Center(
          child: SizedBox(
            width: tablet ? MobileNavSheet.tabletWidth : double.infinity,
            child: MobileGoldButton(
              label: kPayLabel,
              icon: Icons.payments_outlined,
              onPressed: () => showMobileFamilyPaySheet(
                context: context,
                taxCode: taxCode,
                payments: payments,
                name: name,
                renewing: true,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
