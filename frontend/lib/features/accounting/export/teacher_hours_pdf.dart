import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;

import '../../../core/utils/money.dart';
import '../../../core/utils/rome_clock.dart';
import '../../../core/utils/time_bucket.dart';
import '../../../core/utils/week_range.dart';
import '../models/teacher_hours_items.dart';
import '../utils/accounting_strings.dart';
import 'accounting_pdf_look.dart';

typedef TeacherHoursPdfBand = ({TimeBucket band, TeacherHoursBand data});

List<AccountingGroup> get _groups => [
  AccountingGroup(parts: [(label: kTeacherColumn, width: 0)], flexible: true, leading: true),
  AccountingGroup(
    title: kWorkGroup,
    parts: [(label: kStartColumn, width: 48), (label: kEndColumn, width: 48), (label: kHoursColumn, width: 48)],
  ),
  AccountingGroup(
    title: kVolunteerGroup,
    parts: [(label: kStartColumn, width: 46), (label: kEndColumn, width: 46), (label: kHoursColumn, width: 46)],
  ),
  AccountingGroup(title: kPayGroup, parts: [(label: kGrossColumn, width: 63), (label: kNetColumn, width: 63)]),
];

// The whole day, each band with somebody present on a page of its own: the absent stay out.
Future<Uint8List> buildTeacherHoursPdf(DateTime day, List<TeacherHoursPdfBand> bands) async
{
  final AccountingPdfStyles styles = await accountingPdfStyles();
  final pw.Document document = accountingPdfDocument(styles, dailyPdfTab(day));
  final String exported = exportedAt(romeNow());

  pw.Widget header() => accountingPdfHeader(
        styles,
        title: dailyPdfTitle(day),
        pills: [accountingPill(styles, kDailySummaryGroup), accountingPill(styles, kTeachersEntry)],
        meta: [exported],
      );

  pw.MultiPage page(List<pw.Widget> body) => pw.MultiPage(
        pageFormat: kAccountingPortrait,
        maxPages: 20,
        footer: (context) => accountingFooter(context, styles, dailyPdfFooter(day)),
        build: (context) => [header(), pw.SizedBox(height: 14), ...body],
      );

  var pages = 0;

  for (final band in bands)
  {
    final List<TeacherHoursRow> rows = [for (final row in band.data.rows) if (!row.absent) row];

    if (rows.isEmpty)
    {
      continue;
    }

    pages++;
    document.addPage(
      page([
        _bandBar(styles, band.band, rows.length),
        pw.SizedBox(height: 6),
        accountingTable(_groups, [
          accountingHeadRow(styles, _groups),
          for (final row in rows) _row(styles, row),
          _totals(styles, rows),
        ], format: kAccountingPortrait),
      ]),
    );
  }

  // Everybody absent: the day still has its page, saying so.
  if (pages == 0)
  {
    document.addPage(page([accountingNobody(styles, kNoTeacherPresent)]));
  }

  return document.save();
}

// No state: a band's page says only its name and how many teachers came.
pw.Widget _bandBar(AccountingPdfStyles styles, TimeBucket band, int count)
{
  // One line of text: name and count sit on the same baseline. No mode legend: online is said by the name.
  return pw.RichText(
    text: pw.TextSpan(
      children: [
        pw.TextSpan(text: '${bandLabel(band)}  ', style: styles.bandName),
        pw.TextSpan(text: teachersCount(count), style: styles.bandCount),
      ],
    ),
  );
}

List<String> _ends(List<HoursSpan> spans, {required bool end})
{
  return [for (final span in spans) clockOf(end ? span.end : span.start)];
}

// The name, with «Online» under it for who was online.
pw.Widget _name(AccountingPdfStyles styles, String name, {required bool online})
{
  return pw.Column(
    mainAxisSize: pw.MainAxisSize.min,
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(name, style: styles.name),
      if (online) ...[pw.SizedBox(height: 1.5), accountingTag(styles, kOnlineBadge, online: true)],
    ],
  );
}

pw.TableRow _row(AccountingPdfStyles styles, TeacherHoursRow row)
{
  final List<HoursSpan> work = row.work;
  final String? hours = work.isEmpty ? null : formatMinutes(row.workedMinutes);

  // A volunteer's hours are all volunteering: they stand under it, nothing under work.
  final List<pw.Widget> worked = [
    accountingTimes(styles, _ends(work, end: false)),
    accountingTimes(styles, _ends(work, end: true)),
    accountingText(styles, hours, strong: true),
  ];

  final HoursSpan? volunteer = row.volunteer;
  final List<HoursSpan> given = volunteer == null ? const [] : [volunteer];

  final List<pw.Widget> volunteering = row.isVolunteer
      ? worked
      : [
          accountingTimes(styles, _ends(given, end: false)),
          accountingTimes(styles, _ends(given, end: true)),
          accountingText(styles, row.volunteerMinutes == 0 ? null : formatMinutes(row.volunteerMinutes), strong: true),
        ];

  final int? gross = row.gross;
  final int? net = row.net;

  return accountingRow(_groups, [
    [_name(styles, row.fullName, online: row.isOnline)],
    row.isVolunteer ? [for (var i = 0; i < 3; i++) accountingDash(styles)] : worked,
    volunteering,
    [
      accountingText(styles, gross == null ? null : formatAmount(gross)),
      accountingText(styles, net == null ? null : formatAmount(net)),
    ],
  ]);
}

// Summed as on the page: a volunteer's hours count as volunteering.
pw.TableRow _totals(AccountingPdfStyles styles, List<TeacherHoursRow> rows)
{
  var worked = 0;
  var given = 0;
  var gross = 0;
  var net = 0;

  for (final row in rows)
  {
    if (row.isVolunteer)
    {
      given += row.workedMinutes;
    }
    else
    {
      worked += row.workedMinutes;
      given += row.volunteerMinutes;
    }

    gross += row.gross ?? 0;
    net += row.net ?? 0;
  }

  return accountingRow(
    _groups,
    [
      [accountingTotalLabel(styles)],
      [pw.SizedBox(), pw.SizedBox(), accountingText(styles, worked == 0 ? null : formatMinutes(worked), strong: true)],
      [pw.SizedBox(), pw.SizedBox(), accountingText(styles, given == 0 ? null : formatMinutes(given), strong: true)],
      [
        accountingText(styles, formatAmount(gross), strong: true),
        accountingText(styles, formatAmount(net), strong: true),
      ],
    ],
    rule: AccountingRule.total,
  );
}
