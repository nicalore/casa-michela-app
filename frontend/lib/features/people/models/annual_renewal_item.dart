import '../../../core/utils/rome_clock.dart';
import 'person_item.dart';

// January's renewal of a member: the new year's two fees, open until the 31st. Sent by the payments read.
class AnnualRenewalItem
{
  final int year;
  final int membershipCents;
  final int insuranceCents;
  final DateTime until;

  const AnnualRenewalItem({
    required this.year,
    required this.membershipCents,
    required this.insuranceCents,
    required this.until,
  });

  int get cents => membershipCents + insuranceCents;

  factory AnnualRenewalItem.fromJson(Map<String, dynamic> json)
  {
    return AnnualRenewalItem(
      year: json['year'] as int,
      membershipCents: json['membership_cents'] as int,
      insuranceCents: json['insurance_cents'] as int,
      until: DateTime.parse(json['until'] as String),
    );
  }
}

// In January, enrolled in the year before and not yet in this one: the year still to renew.
int? renewalYearOf(PersonItem person)
{
  final DateTime now = romeNow();
  final memberships = person.memberships ?? const [];

  if (now.month != 1 || !person.isEnrolled || memberships.any((membership) => membership.year >= now.year))
  {
    return null;
  }

  final bool last = memberships.any((membership) => membership.year == now.year - 1 && !membership.isRevoked);

  return last ? now.year : null;
}
