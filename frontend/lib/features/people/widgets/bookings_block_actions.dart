import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_message.dart';
import '../../../services/api_service.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../bookings/utils/bookings_block_strings.dart';
import '../models/person_item.dart';
import '../models/student_payments_item.dart';
import '../tabs/person_account_shared.dart' show askPersonConfirmation;

// Blocks the pupil's bookings, or lets them go, once confirmed; the tab as it now stands, null if nothing changed.
Future<StudentPaymentsItem?> changeBookingsBlock(
  BuildContext context, {
  required PersonItem person,
  required StudentPaymentsItem payments,
  required bool block,
}) async
{
  final ApiService api = ApiService();
  final ({String booker, int lessons}) preview;

  try
  {
    preview = await api.getBookingsBlock(person.fiscalCode);
  }
  catch (error)
  {
    if (context.mounted)
    {
      CustomSnackBar.show(context: context, message: readableApiError(error), isError: true);
    }

    return null;
  }

  if (!context.mounted)
  {
    return null;
  }

  final BlockBooker booker = blockBookerOf(preview.booker);
  final (String before, String after) = block
      ? blockMessage(booker, gender: person.gender, lessons: preview.lessons)
      : unblockMessage(booker, gender: person.gender, due: payments.state != PaymentState.ok);

  final bool confirmed = await askPersonConfirmation(
    context,
    eyebrow: kBlockEyebrow,
    message: [
      TextSpan(text: before),
      TextSpan(
        text: '${person.firstName} ${person.lastName}',
        style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
      ),
      TextSpan(text: after),
    ],
    confirmLabel: block ? kBlockConfirm : kUnblockConfirm,
    confirmIcon: block ? Icons.lock_rounded : Icons.lock_open_rounded,
    danger: block,
  );

  if (!confirmed || !context.mounted)
  {
    return null;
  }

  try
  {
    final StudentPaymentsItem saved = await api.setBookingsBlocked(person.fiscalCode, blocked: block);

    if (context.mounted)
    {
      CustomSnackBar.show(context: context, message: block ? kBookingsBlocked : kBookingsUnblocked);
    }

    return saved;
  }
  catch (error)
  {
    if (context.mounted)
    {
      CustomSnackBar.show(context: context, message: readableApiError(error), isError: true);
    }

    return null;
  }
}

// The administrator's red line under the payments' state.
class BlockedSinceLine extends StatelessWidget
{
  final DateTime since;
  final double fontSize;

  const BlockedSinceLine({super.key, required this.since, required this.fontSize});

  @override
  Widget build(BuildContext context)
  {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.lock_rounded, size: fontSize + 2, color: AppTheme.trialDangerText),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            blockedSinceLine(since),
            style: GoogleFonts.plusJakartaSans(
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              color: AppTheme.trialDangerText,
            ),
          ),
        ),
      ],
    );
  }
}
