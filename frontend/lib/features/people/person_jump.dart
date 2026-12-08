import 'package:flutter/foundation.dart';

// A pupil's Osservazioni or a member's Pagamenti asked for: a record not built yet takes it on start, a shown one
// listens.
abstract final class PersonJumps
{
  static String? _observations;
  static String? _payments;

  // Bumped on every request.
  static final ValueNotifier<int> asked = ValueNotifier<int>(0);

  static void requestObservations(String taxCode)
  {
    _observations = taxCode;
    asked.value++;
  }

  // Spent only by the record it is for.
  static bool takeObservations(String taxCode)
  {
    if (_observations != taxCode)
    {
      return false;
    }

    _observations = null;

    return true;
  }

  // By a payment made in the app.
  static void requestPayments(String taxCode)
  {
    _payments = taxCode;
    asked.value++;
  }

  static bool takePayments(String taxCode)
  {
    if (_payments != taxCode)
    {
      return false;
    }

    _payments = null;

    return true;
  }
}

// One's own Osservazioni asked for: a page not built yet takes it on start, a shown one listens.
abstract final class OwnPageJumps
{
  static bool _observations = false;
  static bool _stats = false;

  // Bumped on every request.
  static final ValueNotifier<int> asked = ValueNotifier<int>(0);

  static void requestObservations()
  {
    _observations = true;
    asked.value++;
  }

  static bool takeObservations()
  {
    final bool pending = _observations;
    _observations = false;

    return pending;
  }

  // By a figure of the home.
  static void requestStats()
  {
    _stats = true;
    asked.value++;
  }

  static bool takeStats()
  {
    final bool pending = _stats;
    _stats = false;

    return pending;
  }

  // By the January renewal's notification.
  static bool _memberships = false;

  static void requestMemberships()
  {
    _memberships = true;
    asked.value++;
  }

  static bool takeMemberships()
  {
    final bool pending = _memberships;
    _memberships = false;

    return pending;
  }
}

// A child's statistics asked for by the home: a page not built yet takes them on start, a shown one listens.
abstract final class ChildStatsJumps
{
  static String? _pupil;

  // Bumped on every request.
  static final ValueNotifier<int> asked = ValueNotifier<int>(0);

  static void request(String taxCode)
  {
    _pupil = taxCode;
    asked.value++;
  }

  static String? take()
  {
    final String? pupil = _pupil;
    _pupil = null;

    return pupil;
  }
}

// A child's enrolments asked for by the renewal's notification, or back from paying them: a page not built yet takes
// them on start, a shown one listens.
abstract final class ChildMembershipsJumps
{
  static String? _pupil;

  // Bumped on every request.
  static final ValueNotifier<int> asked = ValueNotifier<int>(0);

  static void request(String taxCode)
  {
    _pupil = taxCode;
    asked.value++;
  }

  static String? take()
  {
    final String? pupil = _pupil;
    _pupil = null;

    return pupil;
  }
}

// A child's payments asked for by the home: a page not built yet takes them on start, a shown one listens.
abstract final class ChildPaymentsJumps
{
  static String? _pupil;

  // Bumped on every request.
  static final ValueNotifier<int> asked = ValueNotifier<int>(0);

  static void request(String taxCode)
  {
    _pupil = taxCode;
    asked.value++;
  }

  static String? take()
  {
    final String? pupil = _pupil;
    _pupil = null;

    return pupil;
  }
}

// One's own Compensi asked for, by a link or a notification, maybe on a month: a page not built yet takes it on
// start, a shown one listens and turns to its Compensi.
abstract final class CompensationJumps
{
  static DateTime? _month;

  // Bumped on every request.
  static final ValueNotifier<int> asked = ValueNotifier<int>(0);

  static void request([DateTime? month])
  {
    _month = month == null ? null : DateTime(month.year, month.month);
    asked.value++;
  }

  static DateTime? take()
  {
    final DateTime? month = _month;
    _month = null;

    return month;
  }
}
