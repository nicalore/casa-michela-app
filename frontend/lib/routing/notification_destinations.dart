import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/utils/time_bucket.dart';
import '../features/auth/models/me_response.dart';
import '../features/lessons/utils/calendar_jump.dart';
import '../features/lessons/utils/calendar_route.dart';
import '../features/notifications/notice_jump.dart';
import '../features/people/person_jump.dart';
import '../features/people/utils/payments_strings.dart';
import '../features/settings/settings_jump.dart';
import '../features/notifications/week_jump.dart';
import '../features/notifications/notification_item.dart';
import '../features/notifications/notification_roles.dart';
import '../features/reports/widgets/report_dialog.dart';
import 'app_router.dart';

const String _adminRole = 'ADMIN';
const String _parentRole = 'PARENT';
const String _studentRole = 'STUDENT';
const String _teacherRole = 'TEACHER';
const String _adminAssociationRoute = '/association';
const String _peopleRoute = '/people';

const String _availabilitySlug = 'availability';
const String _bookingsSlug = 'bookings';
const String _compensationSlug = 'compensation';
const String _paymentsSlug = 'payments';
const String _childrenSlug = 'children';

// Where a notification leads on the desktop; kinds with nowhere to go stay put.
void followNotification(NotificationItem item)
{
  switch (item.kind)
  {
    case NotificationKind.bookingsClosed:
      unawaited(_openCalendar(item.calendarDate, item.calendarBand));
    case NotificationKind.calendarPublished:
    case NotificationKind.convocation:
      unawaited(_openRoleCalendar(item));
    case NotificationKind.availabilityOpened:
    case NotificationKind.availabilityReminder:
      unawaited(_openWeek(item, WeekJumps.availability, _availabilitySlug));
    case NotificationKind.bookingsOpened:
    case NotificationKind.bookingReminder:
      unawaited(_openWeek(item, WeekJumps.bookings, _bookingsSlug));
    case NotificationKind.openingHoursChanged:
      unawaited(_openHours(item));
    case NotificationKind.noticeReceived:
      unawaited(_openNotice(item));
    case NotificationKind.bookingAdded:
    case NotificationKind.bookingCancelled:
    case NotificationKind.bookingChanged:
      unawaited(_openPupilBookings(item));
    case NotificationKind.availabilityAdded:
    case NotificationKind.availabilityChanged:
    case NotificationKind.availabilityCancelled:
      unawaited(_openOwnAvailability(item));
    case NotificationKind.newDevice:
      _openDevices();
    case NotificationKind.reportReceived:
      _openReport(item);
    case NotificationKind.ratingReminder:
      unawaited(_openRating(item));
    case NotificationKind.teacherNoteAdded:
      unawaited(_openObservations(item));
    case NotificationKind.administratorNoteAdded:
      _openOwnObservations();
    // One's own Compensi on the month it tells of.
    case NotificationKind.volunteeringChanged:
    case NotificationKind.payChanged:
    case NotificationKind.paymentReceiptAvailable:
      unawaited(_openAs(
        const [_teacherRole],
        jump: (_) => _jumpToPayMonth(item),
        route: (role) => '${homeForRole(role)}/$_compensationSlug',
      ));
    case NotificationKind.bookingsBlocked:
      unawaited(_openBlocked(item));
    case NotificationKind.bookingsUnblocked:
      unawaited(_openPupilBookings(item));
    case NotificationKind.bookingsReopened:
      unawaited(_openPupilPayments(item));
    // The annual fees are on «Iscrizioni», whatever else on «Pagamenti».
    case NotificationKind.paymentRecorded:
    case NotificationKind.paymentRevoked:
      unawaited(item.aboutFees ? openRenewalMemberships(child: item.pupilTaxCode) : _openFamilyPayments(item));
    case NotificationKind.renewalReminder:
    case NotificationKind.paymentReminder:
    case NotificationKind.tariffChanged:
      unawaited(_openFamilyPayments(item));
    case NotificationKind.annualRenewal:
      unawaited(openRenewalMemberships(child: item.pupilTaxCode));
    case NotificationKind.inAppPayment:
      unawaited(_openMemberPayments(item));
    case NotificationKind.test:
    case NotificationKind.arrivalReminder:
    case NotificationKind.unknown:
      break;
  }
}

void _jumpToPayMonth(NotificationItem item)
{
  CompensationJumps.request(item.calendarDate);
}

// The person's own calendar on the band it is about, switching to the role it concerns.
Future<void> _openRoleCalendar(NotificationItem item) async
{
  final DateTime? day = item.calendarDate;
  final TimeBucket? band = item.calendarBand;

  if (day == null || band == null)
  {
    return;
  }

  await _openAs(
    kCalendarRoles[item.kind] ?? const [],
    jump: (role) => CalendarJumps.role.request(day, band, role: role),
    route: (role) => '${homeForRole(role)}/calendar',
  );
}

// The Lezioni calendar on the band it is about, as administrator even from another role.
Future<void> _openCalendar(DateTime? day, TimeBucket? band) async
{
  if (day == null || band == null)
  {
    return;
  }

  await _openAs(
    const [_adminRole],
    jump: (_) {},
    route: (_) => lessonsCalendarLocation(day, band, fresh: true),
  );
}

// Disponibilità or Prenotazioni on the week of the day it is about, the one it expires on.
Future<void> _openWeek(NotificationItem item, WeekJumpChannel jumps, String slug)
{
  final DateTime day = item.expiresAt ?? DateTime.now();

  return _openAs(
    kWeekRoles[item.kind] ?? const [],
    jump: (role) => jumps.request(day, role: role),
    route: (role) => '${homeForRole(role)}/$slug',
  );
}

// The Associazione's Orari on the week of the first day changed.
Future<void> _openHours(NotificationItem item)
{
  final DateTime day = item.calendarDate ?? DateTime.now();

  return _openAs(
    kHoursRoles,
    jump: (role) => WeekJumps.hours.request(day, role: role),
    route: (role) => role == _adminRole ? _adminAssociationRoute : '${homeForRole(role)}/association',
  );
}

// Prenotazioni on the week of the first lesson booked, changed or cancelled, as pupil or parent.
Future<void> _openPupilBookings(NotificationItem item) async
{
  final DateTime? day = item.calendarDate ?? (item.kind == NotificationKind.bookingsUnblocked ? DateTime.now() : null);
  final String? pupil = item.pupilTaxCode;
  final MeResponse? me = apiService.identity.value;

  if (day == null || pupil == null || me == null)
  {
    return;
  }

  await _openAs(
    [pupil == me.taxCode ? _studentRole : _parentRole],
    jump: (role) => WeekJumps.bookings.request(day, role: role, pupil: pupil),
    route: (role) => '${homeForRole(role)}/$_bookingsSlug',
  );
}

// Blocked bookings: who pays opens Pagamenti, a pupil someone answers for Prenotazioni.
Future<void> _openBlocked(NotificationItem item) async
{
  final String? pupil = item.pupilTaxCode;
  final MeResponse? me = apiService.identity.value;

  if (pupil == null || me == null)
  {
    return;
  }

  final bool own = pupil == me.taxCode;

  if (own && me.hasParentalResponsibility)
  {
    await _openPupilBookings(item);

    return;
  }

  await _openFamilyPayments(item);
}

// Pagamenti of the family: the child it is about for a parent, one's own for a pupil.
Future<void> _openFamilyPayments(NotificationItem item) => _openFamilyPaymentsOf(item.pupilTaxCode);

Future<void> _openFamilyPaymentsOf(String? pupil) async
{
  final MeResponse? me = apiService.identity.value;

  if (pupil == null || me == null)
  {
    return;
  }

  final bool own = pupil == me.taxCode;

  await _openAs(
    [own ? _studentRole : _parentRole],
    jump: (_)
    {
      if (!own)
      {
        ChildPaymentsJumps.request(pupil);
      }
    },
    route: (role) => '${homeForRole(role)}/$_paymentsSlug',
  );
}

// «Iscrizioni», where the annual fees are paid and listed (January's renewal, a payment of the fees alone): a child's on
// «Figli», anyone's own on their own page, in the role worn.
Future<void> openRenewalMemberships({String? child}) async
{
  final MeResponse? me = apiService.identity.value;

  if (me == null)
  {
    return;
  }

  if (child != null && child != me.taxCode)
  {
    await _openAs(
      const [_parentRole],
      jump: (_) => ChildMembershipsJumps.request(child),
      route: (role) => '${homeForRole(role)}/$_childrenSlug',
    );

    return;
  }

  OwnPageJumps.requestMemberships();
  appRouter.go(ownPageForRole(me.activeRole));
}

// The pupil's record on Pagamenti, as administrator even from another role.
Future<void> _openPupilPayments(NotificationItem item) async
{
  final String? pupil = item.pupilTaxCode;

  if (pupil == null)
  {
    return;
  }

  await _openAs(
    const [_adminRole],
    jump: (_) {},
    route: (_) => Uri(path: '$_peopleRoute/$pupil', queryParameters: {'section': kPaymentsSection}).toString(),
  );
}

// The record of whoever paid in the app on Pagamenti, read again if shown already, as administrator even from another
// role.
Future<void> _openMemberPayments(NotificationItem item) async
{
  final String? member = item.pupilTaxCode;

  if (member == null)
  {
    return;
  }

  await _openAs(
    const [_adminRole],
    jump: (_) => PersonJumps.requestPayments(member),
    route: (_) => Uri(path: '$_peopleRoute/$member', queryParameters: {'section': kPaymentsSection}).toString(),
  );
}

// Disponibilità on the week of the first one someone else wrote.
Future<void> _openOwnAvailability(NotificationItem item) async
{
  final DateTime? day = item.calendarDate;

  if (day == null)
  {
    return;
  }

  await _openAs(
    const [_teacherRole],
    jump: (role) => WeekJumps.availability.request(day, role: role),
    route: (role) => '${homeForRole(role)}/$_availabilitySlug',
  );
}

// The report over the page in use, whatever the role worn.
void _openReport(NotificationItem item)
{
  final int? id = item.reportId;
  final BuildContext? context = rootNavigatorContext;

  if (id != null && context != null)
  {
    unawaited(openReport(context, id));
  }
}

// The pupil's record on Osservazioni, as administrator even from another role.
Future<void> _openObservations(NotificationItem item) async
{
  final String? pupil = item.pupilTaxCode;

  if (pupil == null)
  {
    return;
  }

  await _openAs(
    const [_adminRole],
    jump: (_) => PersonJumps.requestObservations(pupil),
    route: (_) => '$_peopleRoute/$pupil',
  );
}

// The teacher's Osservazioni, where their evaluation is; from another role, as admin over Anagrafiche.
Future<void> _openRating(NotificationItem item) async
{
  final String? teacher = item.teacherTaxCode;

  if (teacher == null)
  {
    return;
  }

  await _openAs(
    const [_adminRole],
    jump: (_) => PersonJumps.requestObservations(teacher),
    route: (_) => '$_peopleRoute/$teacher',
  );
}

// Impostazioni on Dispositivi, where a session not one's own is ended.
void _openDevices()
{
  final MeResponse? me = apiService.identity.value;

  if (me == null)
  {
    return;
  }

  SettingsJumps.requestDevices();
  appRouter.go(settingsPageForRole(me.activeRole));
}

// One's own page on the Osservazioni, in the role worn: every role has the page.
void _openOwnObservations()
{
  final MeResponse? me = apiService.identity.value;

  if (me == null)
  {
    return;
  }

  OwnPageJumps.requestObservations();
  appRouter.go(ownPageForRole(me.activeRole));
}

// Comunicazioni e avvisi with the notice open, in a role it reached; admins list every notice.
Future<void> _openNotice(NotificationItem item) async
{
  final int? id = item.noticeId;

  if (id == null)
  {
    return;
  }

  await _openAs(
    [for (final role in kNoticeRoles) if (role == _adminRole || item.noticeRoles.contains(role)) role],
    jump: (role) => NoticeJumps.reading.request(id, role: role),
    route: (role) => role == _adminRole ? _adminAssociationRoute : '${homeForRole(role)}/association',
  );
}

Future<void> _openAs(
  List<String> roles, {
  required void Function(String role) jump,
  required String Function(String role) route,
}) async
{
  final MeResponse? me = apiService.identity.value;
  final String? role = me == null ? null : calendarRoleFor(me, roles);

  if (me == null || role == null)
  {
    return;
  }

  if (me.activeRole != role)
  {
    try
    {
      await apiService.setActiveRole(role);
    }
    catch (_)
    {
      return;
    }
  }

  jump(role);
  appRouter.go(route(role));
}
