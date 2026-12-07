import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/utils/address_bar.dart';
import '../../services/api_service.dart';
import '../bookings/utils/bookings_block_strings.dart';
import 'models/person_item.dart';
import 'utils/payments_strings.dart';
import 'utils/renewal_strings.dart' show inAppRenewed;

// Where an in-app payment ended, whose payments it was for, whether it unblocked their bookings and the year it
// renewed the enrolment for.
typedef InAppOutcome = ({int id, String state, String taxCode, bool unblocked, int? renewed});

// What the family is told once back from Stripe; null while the page is still open.
String? inAppOutcomeMessage(InAppOutcome outcome, {required List<PersonItem> people})
{
  // The child paid for; none when the pupil paid for themself.
  final String? childName = outcome.taxCode == ApiService().lastKnownIdentity?.taxCode
      ? null
      : people.where((person) => person.fiscalCode == outcome.taxCode).firstOrNull?.firstName;

  final int? renewed = outcome.renewed;

  return switch (outcome.state)
  {
    'PAID' when renewed != null && outcome.unblocked =>
      '${inAppRenewed(renewed, childName)} ${bookAgain(childName)}',
    'PAID' when renewed != null => inAppRenewed(renewed, childName),
    'PAID' when outcome.unblocked => '$kInAppPaid ${bookAgain(childName)}',
    'PAID' => kInAppPaid,
    'PROCESSING' => kInAppProcessing,
    'REFUNDED' => kInAppRefunded,
    'EXPIRED' || 'FAILED' => kInAppCancelled,
    _ => null,
  };
}

// Stripe's page for a family's choice. On the web the app leaves for it and is loaded again with ?online=;
// in the phone app it opens over the app, followed until it is paid or closed.
abstract final class InAppPayments
{
  // A followed payment that ended, in the phone app.
  static final ValueNotifier<InAppOutcome?> ended = ValueNotifier<InAppOutcome?>(null);

  static int? _returned = kIsWeb ? int.tryParse(Uri.base.queryParameters['online'] ?? '') : null;

  static _Follow? _following;

  // Loaded again by Stripe, not yet taken: the page it came back to shows the payments.
  static bool get returning => _returned != null;

  static Future<void> pay({
    required String taxCode,
    required Map<String, dynamic> Function({required bool app}) choice,
  }) async
  {
    const bool app = !kIsWeb;
    final ({int id, String url}) started = await ApiService().startInAppPayment(
      taxCode: taxCode,
      choice: choice(app: app),
    );
    final Uri page = Uri.parse(started.url);

    if (!app)
    {
      await launchUrl(page, webOnlyWindowName: '_self');

      return;
    }

    _following?.stop();
    _following = _Follow(started.id);
    await launchUrl(page, mode: LaunchMode.inAppBrowserView);
  }

  // The web app loaded again by Stripe: closed on the server once, so it is recorded or let go.
  static Future<InAppOutcome?> takeReturn() async
  {
    final int? id = _returned;
    _returned = null;

    if (id == null)
    {
      return null;
    }

    dropAddressQuery();

    try
    {
      return await ApiService().followInAppPayment(id, close: true);
    }
    catch (_)
    {
      return null;
    }
  }

  // The window left without paying: Stripe's page is closed, nobody waits on it.
  static void abandon()
  {
    final _Follow? following = _following;
    _following = null;
    following?.close();
  }
}

// iOS: asked every two seconds while Stripe's page is over the app, which then closes it. Android: asked once the
// payer closes the page and the app is back, so the outcome is told where it is seen.
class _Follow
{
  static const Duration _every = Duration(seconds: 2);

  // Stripe's page lasts 31 minutes.
  static const Duration _longest = Duration(minutes: 32);

  final int id;
  final DateTime _until = DateTime.now().add(_longest);
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  bool _done = false;

  _Follow(this.id)
  {
    // On iOS Apple Pay's sheet resumes the app too, while the payment is under way.
    if (defaultTargetPlatform == TargetPlatform.android)
    {
      _lifecycle = AppLifecycleListener(onResume: () => unawaited(_check(close: true)));
    }
    else
    {
      _timer = Timer.periodic(_every, (_) => unawaited(_check(close: DateTime.now().isAfter(_until))));
    }
  }

  Future<void> _check({required bool close}) async
  {
    if (_done)
    {
      return;
    }

    try
    {
      final InAppOutcome outcome = await ApiService().followInAppPayment(id, close: close);

      if (!_done && outcome.state != 'OPEN')
      {
        await _end(outcome);
      }
    }
    catch (_)
    {
      // Asked again at the next tick.
    }
  }

  Future<void> _end(InAppOutcome outcome) async
  {
    stop();

    if (await supportsCloseForLaunchMode(LaunchMode.inAppBrowserView))
    {
      await closeInAppWebView();
    }

    InAppPayments.ended.value = outcome;
  }

  void close()
  {
    if (_done)
    {
      return;
    }

    stop();
    unawaited(
      ApiService().followInAppPayment(id, close: true).then(
        (outcome) => InAppPayments.ended.value = outcome,
        onError: (Object _) => null,
      ),
    );
  }

  void stop()
  {
    _done = true;
    _timer?.cancel();
    _lifecycle?.dispose();
  }
}
