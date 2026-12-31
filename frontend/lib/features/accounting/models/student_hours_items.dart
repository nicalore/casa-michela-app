import '../../people/models/person_face.dart';
import '../../people/utils/payments_strings.dart'
    show
        feeTitle,
        hoursLineUnit,
        hoursText,
        kAheadPartPaidCell,
        kExhaustedBadge,
        kFeeNotPaid,
        kPackageNotPaidCell,
        kPackagePartPaidCell,
        leftLabel;
import '../utils/accounting_strings.dart';
import '../utils/opening_strings.dart' show kOpeningPending;
import 'student_month_items.dart' show StandingWords;
import 'teacher_hours_items.dart';

enum StudentSituationKind
{
  none,
  packageLeft,
  packageEnded,
  monthPaid,
  monthPartPaid,
  // Bought and not paid; monthUnpaid: not bought.
  monthNotPaid,
  monthUnpaid,
  settle,
  paid,
  partPaid,
  aheadLeft,
  aheadEnded,
  pending,
  toAgree,
}

StudentSituationKind _situationKind(String text)
{
  return switch (text)
  {
    'PACKAGE_LEFT' => StudentSituationKind.packageLeft,
    'PACKAGE_ENDED' => StudentSituationKind.packageEnded,
    'MONTH_PAID' => StudentSituationKind.monthPaid,
    'MONTH_PART_PAID' => StudentSituationKind.monthPartPaid,
    'MONTH_NOT_PAID' => StudentSituationKind.monthNotPaid,
    'MONTH_UNPAID' => StudentSituationKind.monthUnpaid,
    'SETTLE' => StudentSituationKind.settle,
    'PAID' => StudentSituationKind.paid,
    'PART_PAID' => StudentSituationKind.partPaid,
    'AHEAD_LEFT' => StudentSituationKind.aheadLeft,
    'AHEAD_ENDED' => StudentSituationKind.aheadEnded,
    'PENDING' => StudentSituationKind.pending,
    'TO_AGREE' => StudentSituationKind.toAgree,
    _ => StudentSituationKind.none,
  };
}

// Where a pupil stands right after the band, with its hours.
class StudentSituation
{
  final StudentSituationKind kind;

  // HOURLY, PACKAGE or MONTHLY; null without a tariff.
  final String? tariffKind;

  // By the hour, the package or the month, as the tariff is paid.
  final int? tariffCents;
  final int? packageHours;

  // Left of the package or of the hours paid ahead; of a band to settle, those past the hours paid.
  final int minutes;

  // The package running from this band is a renewal, already paid.
  final bool renewed;

  // What the band's hours add to what is left to settle.
  final int costCents;

  // The package or the hours ahead it draws on were paid in part, the rest owed.
  final bool partPaid;

  // The package it draws on was bought and not paid, owed whole.
  final bool unpaid;

  // Paid for this band and not done, still to confirm: they stay as hours ahead.
  final int leftMinutes;

  const StudentSituation({
    required this.kind,
    required this.tariffKind,
    required this.tariffCents,
    required this.packageHours,
    required this.minutes,
    required this.renewed,
    required this.costCents,
    this.partPaid = false,
    this.unpaid = false,
    this.leftMinutes = 0,
  });

  factory StudentSituation.fromJson(Map<String, dynamic> json)
  {
    return StudentSituation(
      kind: _situationKind(json['kind'] as String),
      tariffKind: json['tariff_kind'] as String?,
      tariffCents: json['tariff_cents'] as int?,
      packageHours: json['package_hours'] as int?,
      minutes: json['minutes'] as int,
      renewed: json['renewed'] as bool,
      costCents: json['cost_cents'] as int,
      partPaid: json['part_paid'] as bool? ?? false,
      unpaid: json['unpaid'] as bool? ?? false,
      leftMinutes: json['left_minutes'] as int? ?? 0,
    );
  }

  // What the row says, a line for each thing: what is not paid first, then the hours left.
  // [day]: the band's, whose month the fee speaks of.
  List<StandingWords> wordsOn(DateTime day)
  {
    StandingWords one(String text, {String? below, String? badge, bool ahead = false, bool due = false}) =>
        (text: text, below: below, badge: badge, ahead: ahead, due: due);

    return switch (kind)
    {
      StudentSituationKind.none => const [],
      StudentSituationKind.packageLeft => [
          if (partPaid || unpaid) one(partPaid ? kPackagePartPaidCell : kPackageNotPaidCell, due: true),
          one(leftLabel(minutes), badge: renewed ? kRenewalBadge : null),
        ],
      StudentSituationKind.packageEnded => [
          one(
            kExhaustedBadge,
            below: minutes == 0 ? null : '${hoursText(minutes)} ${hoursLineUnit('OVER_PACKAGE', minutes)}',
            due: true,
          ),
        ],
      StudentSituationKind.monthPaid => [one(monthPaidSituation(day))],
      StudentSituationKind.monthPartPaid => [one(kPartPaidSituation, below: feeTitle(day), due: true)],
      StudentSituationKind.monthNotPaid => [one(kFeeNotPaid, below: feeTitle(day), due: true)],
      StudentSituationKind.monthUnpaid => [one(monthUnpaidSituation(day), due: true)],
      StudentSituationKind.settle => [
          one(kToSettleSituation, below: minutes == 0 ? null : overPaidHours(hoursText(minutes)), due: true),
        ],
      StudentSituationKind.paid => [one(kPaidSituation)],
      StudentSituationKind.partPaid => [one(kPartPaidSituation, due: true)],
      StudentSituationKind.aheadLeft => [
          if (partPaid) one(kAheadPartPaidCell, due: true),
          one(leftLabel(minutes), badge: kAheadBadge, ahead: true),
        ],
      // The last of the hours ahead paid for the band.
      StudentSituationKind.aheadEnded => [
          partPaid ? one(kAheadPartPaidCell, due: true) : one(kPaidSituation, badge: kAheadBadge, ahead: true),
        ],
      StudentSituationKind.pending => [one(kOpeningPending)],
      StudentSituationKind.toAgree => [one(kToAgreeSituation, due: true)],
    };
  }
}

class StudentHoursRow implements PersonFace
{
  final String taxCode;

  @override
  final String firstName;

  @override
  final String lastName;

  final String mode;
  final bool absent;
  final bool added;

  // The calendar's hours; null for a row added by hand.
  final List<HoursSpan>? planned;

  final List<HoursSpan> work;
  final int minutes;
  final StudentSituation situation;

  // False for online hours paid apart at their own rate: by default at the weekend.
  final bool inTariff;

  // «PAGA» has something for them.
  final bool payable;

  const StudentHoursRow({
    required this.taxCode,
    required this.firstName,
    required this.lastName,
    required this.mode,
    required this.absent,
    required this.added,
    required this.planned,
    required this.work,
    required this.minutes,
    required this.situation,
    this.inTariff = true,
    this.payable = true,
  });

  factory StudentHoursRow.fromJson(Map<String, dynamic> json)
  {
    final Object? planned = json['planned'];

    return StudentHoursRow(
      taxCode: json['tax_code'] as String,
      firstName: json['first_name'] as String,
      lastName: json['last_name'] as String,
      mode: json['mode'] as String,
      absent: json['absent'] as bool,
      added: json['added'] as bool,
      planned: planned == null ? null : _spans(planned),
      work: _spans(json['work']),
      minutes: json['minutes'] as int,
      situation: StudentSituation.fromJson(json['situation'] as Map<String, dynamic>),
      inTariff: json['in_tariff'] as bool? ?? true,
      payable: json['payable'] as bool? ?? true,
    );
  }

  @override
  String? get profileImageUrl => null;

  String get fullName => '$firstName $lastName';

  bool get isOnline => mode == kOnline;

  // Paid for this band, then taken out of the calendar: here for the hours their payment leaves.
  bool get gone => planned == null && !added;

  // Differs from the calendar's stretch at that place.
  bool changedAt(int index, {required bool end})
  {
    final List<HoursSpan>? planned = this.planned;

    if (planned == null || index >= planned.length || index >= work.length)
    {
      return false;
    }

    return end ? planned[index].end != work[index].end : planned[index].start != work[index].start;
  }

  bool get corrected
  {
    final List<HoursSpan>? planned = this.planned;

    if (absent || planned == null || planned.length != work.length)
    {
      return true;
    }

    for (var index = 0; index < planned.length; index++)
    {
      if (planned[index] != work[index])
      {
        return true;
      }
    }

    return false;
  }
}

List<HoursSpan> _spans(Object? json)
{
  return [for (final span in json as List<dynamic>) HoursSpan.fromJson(span as Map<String, dynamic>)];
}

int? _clock(Object? json) => json == null ? null : minutesOfClock(json as String);

TeacherHoursStatus _status(String text)
{
  return TeacherHoursStatus.values.firstWhere((status) => status.name.toUpperCase() == text);
}

class StudentHoursBand
{
  final DateTime date;
  final TeacherHoursStatus status;
  final List<StudentHoursRow> rows;

  final int? lastEnd;

  // A lesson is over at least.
  final bool lessonsOver;

  // Today only: when the status changes by itself.
  final int? nextChange;

  final bool reopened;

  const StudentHoursBand({
    required this.date,
    required this.status,
    required this.rows,
    required this.lastEnd,
    required this.lessonsOver,
    required this.nextChange,
    required this.reopened,
  });

  factory StudentHoursBand.fromJson(Map<String, dynamic> json)
  {
    return StudentHoursBand(
      date: DateTime.parse(json['date'] as String),
      status: _status(json['status'] as String),
      rows: [
        for (final row in json['rows'] as List<dynamic>) StudentHoursRow.fromJson(row as Map<String, dynamic>),
      ]..sort(compareByName),
      lastEnd: _clock(json['last_end']),
      lessonsOver: json['lessons_over'] as bool,
      nextChange: _clock(json['next_change']),
      reopened: json['reopened'] as bool,
    );
  }

  bool get isConfirmed => status == TeacherHoursStatus.confirmed;
}
