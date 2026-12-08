import 'package:flutter/foundation.dart';

import '../../../core/utils/error_message.dart';
import '../../../features/people/models/student_payments_item.dart';
import '../../../services/api_service.dart';

// A person's payments, loaded ahead so the page shows them at once; [feesOnly]: the annual fees alone, on
// «Iscrizioni».
class MobileFeesSource extends ChangeNotifier
{
  final String taxCode;
  final bool feesOnly;

  // The family's «Pagamenti»: the annual fees are on «Iscrizioni».
  final bool withoutFees;

  StudentPaymentsItem? payments;
  Object? failure;
  bool loading = true;

  bool _disposed = false;

  // The latest reading asked: an older answer arriving after it is dropped.
  int _asked = 0;

  MobileFeesSource(this.taxCode, {this.feesOnly = false, this.withoutFees = false});

  // [quiet]: a pull to refresh, which keeps what is shown if it fails.
  Future<void> load({bool quiet = false}) async
  {
    final int asked = ++_asked;

    // «Riprova» after a failure: the wheel again, not the failure still.
    if (!quiet && payments == null && failure != null)
    {
      failure = null;
      loading = true;

      if (!_disposed)
      {
        notifyListeners();
      }
    }

    try
    {
      final StudentPaymentsItem fetched = await ApiService().getStudentPayments(
        taxCode,
        feesOnly: feesOnly,
        withoutFees: withoutFees,
      );

      if (asked != _asked)
      {
        return;
      }

      payments = fetched;
      failure = null;
      loading = false;
    }
    catch (error, stackTrace)
    {
      reportCaughtError(error, stackTrace, during: 'il caricamento dei pagamenti');

      if (asked != _asked || (quiet && payments != null))
      {
        return;
      }

      failure = error;
      loading = false;
    }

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
