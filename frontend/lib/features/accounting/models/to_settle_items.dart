// Contabilità › «Da saldare»: whoever owes something today, as GET /accounting/to-settle/ sends it.

class OwedItem
{
  // HOURLY, OVER_PACKAGE, OVER_FEE, WEEKEND_ONLINE, MEMBERSHIP_FEE, INSURANCE_FEE, BALANCE,
  // or PACKAGE, MONTH: bought and not paid, owed whole.
  final String kind;

  // Null while the pupil's initial set-up is still to do.
  final int? cents;

  // Hours only.
  final int? minutes;

  // Fees only: the membership year.
  final int? year;

  // Hours: the first and last lesson; fees: the day the fee was recorded.
  final DateTime first;
  final DateTime last;

  // Hours: every lesson's day; a settled one of the kind between them makes the row name its days.
  final List<DateTime> days;
  final bool interleaved;

  // Every minute comes from the initial set-up.
  final bool opening;

  // Balances: what it is of (an hours' line, a purchase or a fee), with the purchase's figures; a purchase's own.
  final String? balanceOf;
  final int? packageHours;
  final DateTime? month;
  final int? aheadMinutes;

  const OwedItem({
    required this.kind,
    required this.cents,
    this.minutes,
    this.year,
    required this.first,
    required this.last,
    this.days = const [],
    this.interleaved = false,
    this.opening = false,
    this.balanceOf,
    this.packageHours,
    this.month,
    this.aheadMinutes,
  });

  bool get isFee => kind == 'MEMBERSHIP_FEE' || kind == 'INSURANCE_FEE';
  bool get isBalance => kind == 'BALANCE';
  bool get isPurchase => kind == 'PACKAGE' || kind == 'MONTH';

  factory OwedItem.fromJson(Map<String, dynamic> json)
  {
    return OwedItem(
      kind: json['kind'] as String,
      cents: json['cents'] as int?,
      minutes: json['minutes'] as int?,
      year: json['year'] as int?,
      first: DateTime.parse(json['first_day'] as String),
      last: DateTime.parse(json['last_day'] as String),
      days: [for (final day in json['days'] as List<dynamic>? ?? const []) DateTime.parse(day as String)],
      interleaved: json['interleaved'] as bool? ?? false,
      opening: json['opening'] as bool? ?? false,
      balanceOf: json['balance_of'] as String?,
      packageHours: json['package_hours'] as int?,
      month: json['month'] == null ? null : DateTime.parse(json['month'] as String),
      aheadMinutes: json['ahead_minutes'] as int?,
    );
  }
}

class Debtor
{
  final String taxCode;
  final String firstName;
  final String lastName;
  final bool student;
  final bool enrolled;

  // STUDENTE, DOCENTE, CORSISTA, GENITORE, AMMINISTRATORE, PSICOLOGO: what the filter reads.
  final List<String> roles;

  // The oldest lesson still to settle, or the day an owed fee was recorded.
  final DateTime since;

  final int totalCents;
  final List<OwedItem> items;

  // The pupil's initial set-up is still to do: their hours have no amount yet.
  final bool openingPending;

  const Debtor({
    required this.taxCode,
    required this.firstName,
    required this.lastName,
    required this.student,
    required this.enrolled,
    required this.roles,
    required this.since,
    required this.totalCents,
    required this.items,
    this.openingPending = false,
  });

  String get fullName => '$firstName $lastName';

  factory Debtor.fromJson(Map<String, dynamic> json)
  {
    return Debtor(
      taxCode: json['tax_code'] as String,
      firstName: json['first_name'] as String,
      lastName: json['last_name'] as String,
      student: json['student'] as bool,
      enrolled: json['enrolled'] as bool,
      roles: [for (final role in json['roles'] as List<dynamic>) role as String],
      since: DateTime.parse(json['since'] as String),
      totalCents: json['total_cents'] as int,
      items: [
        for (final item in json['items'] as List<dynamic>) OwedItem.fromJson(item as Map<String, dynamic>),
      ],
      openingPending: json['opening_pending'] as bool? ?? false,
    );
  }
}

class ToSettle
{
  final int totalCents;

  // By surname.
  final List<Debtor> rows;

  const ToSettle({required this.totalCents, required this.rows});

  factory ToSettle.fromJson(Map<String, dynamic> json)
  {
    return ToSettle(
      totalCents: json['total_cents'] as int,
      rows: [
        for (final row in json['rows'] as List<dynamic>) Debtor.fromJson(row as Map<String, dynamic>),
      ],
    );
  }
}
