import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;

import '../../../core/utils/alphabetical_order.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/rome_clock.dart';
import '../../association/tabs/tariffs/tariffs_strings.dart' show kInsuranceFee, kMembershipFee;
import '../../people/utils/renewal_strings.dart';
import '../models/renewal_items.dart';
import '../utils/accounting_strings.dart' show exportedAt, kDebtorColumn;
import 'accounting_pdf_look.dart';

// Tall enough to sign on.
const double _rowHeight = 31;

List<AccountingGroup> _groups(DateTime day) => [
  AccountingGroup(parts: [(label: kDebtorColumn, width: 150)], leading: true),
  // Renewed: what was paid; not yet: Associazione › Tariffe's amounts.
  AccountingGroup(parts: [(label: kMembershipFee, width: 70)]),
  AccountingGroup(parts: [(label: kInsuranceFee, width: 80)]),
  AccountingGroup(parts: [(label: renewedOnColumn(day), width: 100)]),
  AccountingGroup(parts: [(label: kRenewalsPdfSignature, width: 0)], flexible: true),
];

// Everyone enrolled last year, by surname, renewed or not on the day of the export.
Future<Uint8List> buildRenewalsPdf(Renewals renewals) async
{
  final DateTime now = romeNow();
  final DateTime day = DateTime(now.year, now.month, now.day);
  final List<AccountingGroup> groups = _groups(day);
  final AccountingPdfStyles styles = await accountingPdfStyles();
  final String title = renewalsPdfTitle(renewals.year);
  final pw.Document document = accountingPdfDocument(styles, title);
  final List<RenewalRow> rows = [...renewals.rows]
    ..sort((a, b) => compareAlphabeticallyInParts([a.lastName, a.firstName], [b.lastName, b.firstName]));

  document.addPage(
    pw.MultiPage(
      pageFormat: kAccountingPortrait,
      maxPages: 60,
      footer: (context) => accountingFooter(context, styles, title),
      build: (context) => [
        accountingPdfHeader(
          styles,
          title: title,
          pills: [accountingPill(styles, renewalItemTitle(renewals.year))],
          meta: [exportedAt(now), renewalsCount(rows.length)],
        ),
        pw.SizedBox(height: 6),
        accountingTable(groups, [
          accountingHeadRow(styles, groups),
          for (final row in rows)
            accountingRow(
              groups,
              [
                [pw.Text(row.fullName, style: styles.name)],
                [pw.Text(formatAmount(row.membershipCents), style: styles.cell)],
                [pw.Text(formatAmount(row.insuranceCents), style: styles.cell)],
                [
                  pw.Text(
                    row.renewed ? kRenewalsPdfYes : kRenewalsPdfNo,
                    style: row.renewed ? styles.hours : styles.cell,
                  ),
                ],
                [accountingSignature(height: _rowHeight)],
              ],
              minHeight: _rowHeight,
            ),
        ], format: kAccountingPortrait),
      ],
    ),
  );

  return document.save();
}
