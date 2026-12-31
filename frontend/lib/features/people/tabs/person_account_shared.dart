import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_message.dart';
import '../../../services/api_service.dart';
import '../../../shared/widgets/app_dialog_footer.dart';
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/app_load_failed.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../association/tabs/opening_hours/lost_calendars.dart';
import '../../settings/utils/settings_strings.dart';
import '../models/person_account_item.dart';
import '../models/person_item.dart';
import '../widgets/person_detail_widgets.dart';

const double _confirmWidth = 480;

class PersonAccountController extends ChangeNotifier
{
  final String fiscalCode;

  // Null until the first answer.
  PersonAccountItem? account;
  bool failed = false;
  Object? failure;

  Future<void>? _loading;
  bool _disposed = false;

  PersonAccountController(this.fiscalCode);

  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> retry() => _loading = _load();

  Future<void> _load() async
  {
    try
    {
      account = await ApiService().getPersonAccount(fiscalCode);
      failed = false;
    }
    catch (e)
    {
      failed = true;
      failure = e;
    }

    _notify();
  }

  Future<void> reload() async
  {
    account = await ApiService().getPersonAccount(fiscalCode);
    failed = false;

    _notify();
  }

  void _notify()
  {
    if (!_disposed)
    {
      notifyListeners();
    }
  }

  @override
  void dispose()
  {
    _disposed = true;
    super.dispose();
  }
}

enum PersonAccountAction
{
  forceChange,
  recoveryEmail,
  unlock,
  revokeAll,
  autonomousBookings,
  suspension,
}

// Null once the account is there.
Widget? accountPlaceholder(PersonAccountController controller)
{
  if (controller.failed)
  {
    return AppLoadFailedRoom(error: controller.failure, message: kAccountLoadFailed, onRetry: controller.retry);
  }

  if (controller.account == null)
  {
    return Center(child: CircularProgressIndicator(color: AppTheme.trialTurquoise));
  }

  return null;
}

mixin PersonAccountActions<T extends StatefulWidget> on State<T>
{
  PersonAccountAction? busyAction;

  PersonItem get accountPerson;

  PersonAccountController get accountController;

  String get personFullName => '${accountPerson.firstName} ${accountPerson.lastName}';

  void showOutcome(String message, {required bool isError})
  {
    if (mounted)
    {
      CustomSnackBar.show(context: context, message: message, isError: isError);
    }
  }

  // [doneAs] words the outcome from the account as read again, where that decides it.
  Future<void> runAccountAction(
    PersonAccountAction action,
    Future<void> Function() call,
    String done, {
    String Function(PersonAccountItem account)? doneAs,
  }) async
  {
    if (busyAction != null)
    {
      return;
    }

    setState(() => busyAction = action);

    try
    {
      await call();
      await accountController.reload();

      final PersonAccountItem? account = accountController.account;

      showOutcome(account == null || doneAs == null ? done : doneAs(account), isError: false);
    }
    catch (e)
    {
      showOutcome(readableApiError(e), isError: true);
    }
    finally
    {
      if (mounted)
      {
        setState(() => busyAction = null);
      }
    }
  }

  TextSpan boldSpan(String text)
  {
    return TextSpan(
      text: text,
      style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
    );
  }

  Future<bool> askAccountConfirmation({
    required String eyebrow,
    required List<InlineSpan> message,
    required String confirmLabel,
    required IconData confirmIcon,
    required bool danger,
  })
  {
    return askPersonConfirmation(
      context,
      eyebrow: eyebrow,
      message: message,
      confirmLabel: confirmLabel,
      confirmIcon: confirmIcon,
      danger: danger,
    );
  }
}

// "Confermi?" with "ANNULLA" and the given action; true only when confirmed.
Future<bool> askPersonConfirmation(
  BuildContext context, {
  required String eyebrow,
  required List<InlineSpan> message,
  required String confirmLabel,
  required IconData confirmIcon,
  required bool danger,
}) async
{
  final confirmed = await showBlurredDialog<bool>(
    context: context,
    barrierLabel: 'ConfirmPersonAction',
    builder: (dialogContext) => AppDialogStack(
      eyebrow: eyebrow,
      title: tr('Confermi?', 'Are you sure?'),
      showClose: false,
      maxWidth: _confirmWidth,
      footer: AppDialogFooter(
        secondary: AppGradientButton(
          label: tr('ANNULLA', 'CANCEL'),
          icon: Icons.close_rounded,
          gradient: AppTheme.dismissGradient,
          accent: AppTheme.dismissAccent,
          height: kPersonDialogButtonHeight,
          fontSize: kPersonDialogButtonFontSize,
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        primary: AppGradientButton(
          label: confirmLabel,
          icon: confirmIcon,
          gradient: danger ? AppTheme.dangerGradient : AppTheme.brandGradient,
          accent: danger ? AppTheme.trialDangerText : AppTheme.trialTealDeepText,
          height: kPersonDialogButtonHeight,
          fontSize: kPersonDialogButtonFontSize,
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ),
      children: [
        AppDialogPill(
          child: Text.rich(
            TextSpan(children: message),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              height: 1.45,
              color: AppTheme.trialInk,
            ),
          ),
        ),
      ],
    ),
  );

  return confirmed == true;
}

// The server's word on what a save of the record would also delete.
Future<bool> confirmPersonLosses(
  BuildContext context,
  WriteWouldTakeAway refusal, {
  required String eyebrow,
})
{
  return askPersonConfirmation(
    context,
    eyebrow: eyebrow,
    message: [TextSpan(text: refusal.message)],
    confirmLabel: tr('SALVA', 'SAVE'),
    confirmIcon: Icons.check_rounded,
    danger: true,
  );
}
