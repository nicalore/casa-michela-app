// Contabilità › «Rinnovi»: who was enrolled the year before, renewed or not, as GET /accounting/renewals/ sends it.

import '../../../core/utils/json_parsing.dart';

// The first year renewed in the app.
const int kFirstRenewalsYear = 2027;

class RenewalRow
{
  final String taxCode;
  final String firstName;
  final String lastName;

  // For the filter.
  final List<String> roles;

  final bool renewed;

  // Renewed: what was paid; else what renewing that year costs.
  final int membershipCents;
  final int insuranceCents;

  // Both fees are paid together: one day, one method.
  final DateTime? paidOn;
  final String? method;
  final String? methodOther;

  // Not renewed, enrolled anew later that year.
  final DateTime? enrolledAgainOn;

  const RenewalRow({
    required this.taxCode,
    required this.firstName,
    required this.lastName,
    required this.roles,
    required this.renewed,
    required this.membershipCents,
    required this.insuranceCents,
    this.paidOn,
    this.method,
    this.methodOther,
    this.enrolledAgainOn,
  });

  String get fullName => '$firstName $lastName';

  int get totalCents => membershipCents + insuranceCents;

  factory RenewalRow.fromJson(Map<String, dynamic> json)
  {
    return RenewalRow(
      taxCode: json['tax_code'] as String,
      firstName: json['first_name'] as String,
      lastName: json['last_name'] as String,
      roles: [for (final role in json['roles'] as List<dynamic>) role as String],
      renewed: json['renewed'] as bool,
      membershipCents: json['membership_cents'] as int,
      insuranceCents: json['insurance_cents'] as int,
      paidOn: parseDate(json['paid_on']),
      method: json['payment_method'] as String?,
      methodOther: json['payment_method_other'] as String?,
      enrolledAgainOn: parseDate(json['enrolled_again_on']),
    );
  }
}

class Renewals
{
  final int year;

  // Until its last day a year can be renewed; then it is only read.
  final bool open;
  final DateTime until;
  final List<RenewalRow> rows;

  const Renewals({required this.year, required this.open, required this.until, required this.rows});

  factory Renewals.fromJson(Map<String, dynamic> json)
  {
    return Renewals(
      year: json['year'] as int,
      open: json['open'] as bool,
      until: parseDate(json['until'])!,
      rows: [for (final row in json['rows'] as List<dynamic>) RenewalRow.fromJson(row as Map<String, dynamic>)],
    );
  }
}
