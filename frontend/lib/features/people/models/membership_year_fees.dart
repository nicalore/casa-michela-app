import '../../../services/api_service.dart';
import '../utils/payments_strings.dart';
import 'student_payments_item.dart';

const Set<String> _feeKinds = {'MEMBERSHIP_FEE', 'INSURANCE_FEE'};

// How one fee was paid: its day and its method's words.
class MembershipFeePayment
{
  final DateTime paidOn;
  final String method;

  const MembershipFeePayment(this.paidOn, this.method);

  @override
  bool operator ==(Object other) => other is MembershipFeePayment && other.paidOn == paidOn && other.method == method;

  @override
  int get hashCode => Object.hash(paidOn, method);
}

// One year's annual fees as «Iscrizioni» shows them: the two amounts apart, and the payment that settled them,
// once, since they are paid together (older records may hold two).
class MembershipYearFees
{
  final int year;
  final int membershipCents;
  final int insuranceCents;
  final List<MembershipFeePayment> payments;

  // Something of the year still to pay, a fee or what a part payment left.
  final bool owed;

  const MembershipYearFees({
    required this.year,
    required this.membershipCents,
    required this.insuranceCents,
    required this.payments,
    required this.owed,
  });

  int get cents => membershipCents + insuranceCents;
}

String _methodOf(PaymentHistoryRow row)
{
  final String? method = row.paymentMethod;

  if (method == null)
  {
    return '—';
  }

  return kPaymentMethodLabels[method] ?? row.paymentMethodOther ?? '—';
}

// The fees of each year on record, from the fees alone as «Iscrizioni» reads them.
Map<int, MembershipYearFees> membershipFeesByYear(StudentPaymentsItem fees)
{
  final Map<int, List<PaymentHistoryRow>> rows = {};

  for (final PaymentHistoryRow row in fees.history)
  {
    final int? year = row.year;
    final bool fee = _feeKinds.contains(row.kind) || (row.isBalance && _feeKinds.contains(row.balanceOf));

    if (fee && year != null)
    {
      (rows[year] ??= []).add(row);
    }
  }

  return {
    for (final MapEntry(key: year, value: list) in rows.entries)
      year: _yearOf(year, list),
  };
}

MembershipYearFees _yearOf(int year, List<PaymentHistoryRow> rows)
{
  int whole(String kind) => rows
      .where((row) => row.kind == kind)
      .fold(0, (sum, row) => sum + (row.wholeCents ?? row.amountCents));

  final List<MembershipFeePayment> payments = [];

  // Oldest first: a fee, then what settled its part payment.
  for (final PaymentHistoryRow row in rows.reversed)
  {
    final DateTime? paidOn = row.paidOn;
    final MembershipFeePayment? payment = paidOn == null ? null : MembershipFeePayment(paidOn, _methodOf(row));

    if (payment != null && !payments.contains(payment))
    {
      payments.add(payment);
    }
  }

  return MembershipYearFees(
    year: year,
    membershipCents: whole('MEMBERSHIP_FEE'),
    insuranceCents: whole('INSURANCE_FEE'),
    payments: payments,
    owed: rows.any((row) => !row.isPaid),
  );
}

// The newest year with something still to pay.
MembershipYearFees? owedMembershipYear(Map<int, MembershipYearFees> years)
{
  final List<MembershipYearFees> owed = [for (final year in years.values) if (year.owed) year]
    ..sort((a, b) => b.year.compareTo(a.year));

  return owed.firstOrNull;
}

// A child's family, or a pupil nobody answers for: they pay fees owed too; anyone else only January's renewal.
bool membershipFeesFamily({required bool own})
{
  return !own || (ApiService().lastKnownIdentity?.availableRoles.contains('STUDENT') ?? false);
}

// «PAGA» on «Iscrizioni»: January's renewal, for the family fees owed too; only where it is paid in the app.
bool membershipFeesPayable(StudentPaymentsItem fees, {required bool family})
{
  return fees.paysInApp &&
      (fees.renewal != null || (family && membershipFeesByYear(fees).values.any((year) => year.owed)));
}
