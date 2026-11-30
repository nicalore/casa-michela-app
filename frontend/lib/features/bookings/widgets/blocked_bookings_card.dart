import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_theme.dart';
import '../../../services/api_service.dart';
import '../../../shared/widgets/tab_layout.dart';
import '../utils/bookings_block_strings.dart';

// Who reads Prenotazioni in [role]: a parent, or a pupil by who books for them.
BlockReader blockReaderOf(String role)
{
  final identity = ApiService().lastKnownIdentity;

  if (role == 'PARENT')
  {
    return BlockReader.parent;
  }

  if (!(identity?.hasParentalResponsibility ?? false))
  {
    return BlockReader.alone;
  }

  return identity!.autonomousBookings ? BlockReader.autonomous : BlockReader.reader;
}

// Only parents and pupils nobody answers for have a Pagamenti page.
bool seesPayments(BlockReader who) => who == BlockReader.parent || who == BlockReader.alone;

// A padlock in a red ring.
class BlockedBadge extends StatelessWidget
{
  final double size;

  const BlockedBadge({super.key, this.size = 54});

  @override
  Widget build(BuildContext context)
  {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTheme.closedOverrideSurface,
        border: Border.all(color: AppTheme.trialDangerText.withValues(alpha: 0.45), width: 1.5),
      ),
      child: Icon(Icons.lock_outline_rounded, size: size * 0.48, color: AppTheme.trialDangerText),
    );
  }
}

// Over the days of Prenotazioni while an administrator blocks a pupil's bookings.
class BlockedBookingsCard extends StatelessWidget
{
  final String title;
  final String line;
  final bool dense;

  // Set for whoever has a Pagamenti page.
  final VoidCallback? onPayments;

  const BlockedBookingsCard({
    super.key,
    required this.title,
    required this.line,
    required this.dense,
    this.onPayments,
  });

  @override
  Widget build(BuildContext context)
  {
    final VoidCallback? onPayments = this.onPayments;

    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 20 : 28, vertical: dense ? 16 : 22),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(dense ? 20 : 28),
        boxShadow: AppTheme.cardShadow,
      ),
      child: Row(
        children: [
          BlockedBadge(size: dense ? 44 : 54),
          SizedBox(width: dense ? 14 : 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: dense ? 16 : 19,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.trialDangerText,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  line,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: dense ? 13.5 : 15,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.trialMutedText,
                  ),
                ),
              ],
            ),
          ),
          if (onPayments != null) ...[
            SizedBox(width: dense ? 12 : 20),
            tabActionButton(label: kToPayments, icon: Icons.payments_outlined, onPressed: onPayments),
          ],
        ],
      ),
    );
  }
}
