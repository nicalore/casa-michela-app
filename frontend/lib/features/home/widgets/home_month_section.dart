import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/layout/app_breakpoints.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/week_range.dart' show formatMinutes, formatMonthYear;
import '../../../shared/widgets/scroll_edge_fade.dart';
import '../../../shared/widgets/whole_words.dart';
import '../../dashboard/widgets/dashboard_section_card.dart';
import '../../people/utils/payments_strings.dart';
import '../home_link.dart';
import '../models/month_summary_items.dart';
import 'home_link_frame.dart';

enum HomeFigureTone { plain, pending, absent, owed }

class HomeDelta
{
  final String text;

  // 1 up, -1 down, 0 still.
  final int direction;

  const HomeDelta({required this.text, required this.direction});

  static HomeDelta get still => HomeDelta(text: tr('Stabile', 'Steady'), direction: 0);
}

class HomeFigure
{
  final String label;
  final String value;

  final String unit;

  final String? warning;
  final HomeDelta? delta;

  final HomeFigureTone tone;

  // A length of time: value reads "4h 45m" and holds its units itself.
  final bool isTime;

  // The page that details it; none while that page is yet to come.
  final HomeLink? link;

  // The children's table heads the column with it rather than the label, and shows the cell's own words.
  final String? column;
  final String? cell;

  const HomeFigure({
    required this.label,
    required this.value,
    this.unit = '',
    this.warning,
    this.delta,
    this.tone = HomeFigureTone.plain,
    this.link,
    this.column,
    this.cell,
    this.isTime = false,
  });

  HomeFigure.time({required this.label, required int minutes, this.delta, this.link})
      : value = formatMinutes(minutes),
        unit = '',
        warning = null,
        tone = HomeFigureTone.plain,
        column = null,
        cell = null,
        isTime = true;

  bool get hasAside => warning != null || delta != null;

  bool get pending => tone == HomeFigureTone.pending;

  bool get isWord => !isTime && value.contains(RegExp(r'[a-zA-Z]'));

  String get text => unit.isEmpty ? value : '$value $unit';

  // Numbers in the value's style, units in the smaller one, spaces included.
  List<({String text, bool isUnit})> get parts
  {
    if (!isTime)
    {
      return [
        (text: value, isUnit: false),
        if (unit.isNotEmpty) (text: ' $unit', isUnit: true),
      ];
    }

    final matches = RegExp(r'(\d+)([a-z]+)').allMatches(value).toList();

    return [
      for (var index = 0; index < matches.length; index++) ...[
        (text: '${index == 0 ? '' : ' '}${matches[index][1]}', isUnit: false),
        (text: matches[index][2]!, isUnit: true),
      ],
      if (unit.isNotEmpty) (text: ' $unit', isUnit: true),
    ];
  }
}

class HomeFigureGroup
{
  final String name;
  final List<HomeFigure> figures;

  const HomeFigureGroup({required this.name, required this.figures});
}

String _days(num count) => count == 1 ? tr('giorno', 'day') : tr('giorni', 'days');

// The minus is the typographic one (U+2212).
HomeDelta _delta(
  num change,
  String Function(num) write, {
  String Function(num)? unit,
})
{
  if (change == 0)
  {
    return HomeDelta.still;
  }

  final num amount = change.abs();
  final String sign = change > 0 ? '+' : '−';
  final String text = '$sign${write(amount)}';

  return HomeDelta(
    text: unit == null ? text : '$text ${unit(amount)}',
    direction: change > 0 ? 1 : -1,
  );
}

// The week under way first: it can still be made good, the ones behind cannot.
// Non-breaking spaces keep "1 su 2" and "di due" whole on a narrow tile.
String? _weeklyWarning(TeacherMonthSummaryItem month)
{
  final TeacherWeekItem? current = month.currentWeek;

  if (current != null && current.isShort)
  {
    return tr('${current.given}\u00a0su\u00a0${current.needed}', '${current.given}\u00a0of\u00a0${current.needed}');
  }

  final int short = month.shortWeekCount;

  if (short == 0)
  {
    return null;
  }

  return short == 1
      ? tr('$short settimana con meno di\u00a0due', '$short week with fewer than\u00a0two')
      : tr('$short settimane con meno di\u00a0due', '$short weeks with fewer than\u00a0two');
}

List<HomeFigure> teacherFigures(TeacherMonthSummaryItem month)
{
  final TeacherMonthFiguresItem last = month.lastMonth;

  final String? rate = month.grossCompensation;
  final int? cents = rate == null ? null : parseAmountCents(rate);
  final int? lastCents = last.grossCompensation == null
      ? null
      : parseAmountCents(last.grossCompensation!);

  final int weeklyTenths =
      (month.weeklyAvailabilities * 10).round() - (last.weeklyAvailabilities * 10).round();

  return [
    HomeFigure(
      label: tr('Disponibilità in presenza', 'In-person availability'),
      value: '${month.totalAvailabilities}',
      unit: _days(month.totalAvailabilities),
      warning: month.isBelowMonthlyThreshold ? tr('Meno di 9', 'Fewer than 9') : null,
      delta: _delta(
        month.totalAvailabilities - last.totalAvailabilities,
        (change) => '$change',
        unit: _days,
      ),
      link: const HomeStatsLink(),
    ),
    HomeFigure(
      label: tr('A settimana in presenza', 'In person per week'),
      value: month.weeklyAvailabilities.toStringAsFixed(1),
      unit: _days(month.weeklyAvailabilities),
      warning: _weeklyWarning(month),
      delta: _delta(
        weeklyTenths,
        (change) => (change / 10).toStringAsFixed(1),
        unit: (change) => _days(change / 10),
      ),
      // Its warning is put right on the week, not read about.
      link: const HomeWeekLink(),
    ),
    HomeFigure.time(
      label: tr('Lezioni totali', 'Total lessons'),
      minutes: month.workedMinutes,
      delta: _delta(
        month.workedMinutes - last.workedMinutes,
        (change) => formatMinutes(change.toInt()),
      ),
      link: const HomeStatsLink(),
    ),
    // Last month up to the same day and hour, as the server reads it.
    if (cents != null)
      HomeFigure(
        label: tr('Compenso', 'Pay'),
        value: formatAmount(cents),
        delta: _delta(cents - (lastCents ?? 0), (change) => formatAmount(change.toInt())),
        link: const HomePayLink(),
      ),
  ];
}

// Two lines like the others: what matters in large, in gold when owed; the label is the tariff's, always the same.
HomeFigure _paymentFigure(PupilPaymentFiguresItem pay, HomeLink link)
{
  final String kind = kTariffKindLabels[pay.kind] ?? '';

  // [cell]: the table's words, where the value alone would not say what it is about.
  HomeFigure figure(
    String label,
    String value, {
    String unit = '',
    bool time = false,
    bool owed = false,
    bool absent = false,
    String? cell,
  })
  {
    return HomeFigure(
      label: label,
      column: kPaymentsSection,
      cell: cell,
      value: value,
      unit: unit,
      isTime: time,
      tone: owed ? HomeFigureTone.owed : (absent ? HomeFigureTone.absent : HomeFigureTone.plain),
      link: link,
    );
  }

  final int due = pay.dueMinutes;

  // Lessons not covered come first: by the hour, past the package, or in a month without its fee.
  HomeFigure owing(String label) => figure(label, hoursText(due), unit: kToPayUnit, time: true, owed: true);

  if (pay.isMonthly)
  {
    if (pay.monthPaid)
    {
      if (pay.monthNotPaid)
      {
        return figure(kind, kFeeNotPaid, owed: true, cell: kFeeNotPaidCell);
      }

      return pay.monthPartPaid
          ? figure(kind, kFeePartPaid, owed: true, cell: kFeePartPaidCell)
          : figure(kind, kMonthPaid, cell: kFeePaidCell);
    }

    return due > 0 ? owing(kind) : figure(kind, kFeeNotPaid, owed: pay.monthDue, cell: kFeeNotPaidCell);
  }

  if (pay.isPackage)
  {
    final int? total = pay.packageMinutes;
    final String label = total == null ? kind : packageOfHours(total);
    final int? left = pay.leftMinutes;

    if (left != null && left > 0)
    {
      if (pay.packageNotPaid)
      {
        return figure(label, kPackageNotPaid, owed: true, cell: kPackageNotPaidCell);
      }

      return pay.packagePartPaid
          ? figure(label, kPackagePartPaid, owed: true, cell: kPackagePartPaidCell)
          : figure(label, hoursText(left), unit: leftWord(left), time: true);
    }

    if (due > 0)
    {
      return owing(label);
    }

    // Used up, or none bought yet.
    return left == null
        ? figure(label, '—', absent: true)
        : figure(label, kPackageUsedUp, owed: true, cell: kExhaustedBadge);
  }

  final int paid = pay.paidMinutes;

  if (due > 0)
  {
    return owing(kind);
  }

  return pay.hoursPartPaid
      ? figure(kind, kHoursPartPaid, owed: true)
      : figure(kind, hoursText(paid), unit: paidWord(paid), time: true);
}

// [pupil]: the child they are of, on a parent's home.
HomeFigure _tariffFigure(PupilMonthFiguresItem figures, {String? pupil})
{
  final PupilPaymentFiguresItem? pay = figures.payment;

  if (pay != null)
  {
    return _paymentFigure(pay, HomePaymentsLink(pupil: pupil));
  }

  if (figures.tariffToAgree)
  {
    return HomeFigure(
      label: kTariffFigure,
      column: kPaymentsSection,
      cell: kToAgreeTariff,
      value: kToAgreeFlag,
      tone: HomeFigureTone.owed,
      link: HomePaymentsLink(pupil: pupil),
    );
  }

  if (figures.hasPackage)
  {
    return HomeFigure(
      label: tr('Modalità', 'Rate'),
      value: tr('Pacchetto', 'Package'),
      tone: HomeFigureTone.pending,
    );
  }

  if (figures.isHourly)
  {
    return HomeFigure(label: tr('Modalità', 'Rate'), value: tr('A ore', 'Hourly'));
  }

  if (figures.isMonthly)
  {
    return HomeFigure(label: tr('Modalità', 'Rate'), value: tr('Mensile', 'Monthly'));
  }

  return HomeFigure(label: tr('Modalità', 'Rate'), value: '—', tone: HomeFigureTone.absent);
}

// [pupil]: the child they are of, on a parent's home.
List<HomeFigure> pupilFigures(
  PupilMonthFiguresItem figures, {
  required bool withTariff,
  bool withWeekly = false,
  String? pupil,
})
{
  final HomeLink stats = HomeStatsLink(pupil: pupil);

  return [
    HomeFigure(
      label: tr('Presenze', 'Attendance'),
      value: '${figures.totalPresences}',
      unit: _days(figures.totalPresences),
      link: stats,
    ),
    if (withWeekly)
      HomeFigure(
        label: tr('A settimana', 'Per week'),
        value: figures.weeklyPresences.toStringAsFixed(1),
        unit: _days(figures.weeklyPresences),
        link: stats,
      ),
    HomeFigure(
      label: tr('Prenotazioni', 'Bookings'),
      value: '${figures.bookedPresences}',
      unit: _days(figures.bookedPresences),
      link: HomeWeekLink(pupil: pupil),
    ),
    HomeFigure.time(label: tr('Lezioni', 'Lessons'), minutes: figures.lessonMinutes, link: stats),
    if (withTariff) _tariffFigure(figures, pupil: pupil),
  ];
}

class _TileScale
{
  static const double lineHeight = 1.3;
  static const double border = 1.5;

  static const double warningLineHeight = 1.25;

  final double value;
  final double unit;
  final double warning;

  final double padding;
  final double side;
  final double gap;

  final double label;
  final double labelGap;
  final double warningGap;
  final double radius;

  const _TileScale({
    required this.value,
    required this.unit,
    required this.warning,
    required this.padding,
    required this.side,
    required this.gap,
    this.label = 11,
    this.labelGap = 10,
    this.warningGap = 8,
    this.radius = 20,
  });

  static const _TileScale _wide =
      _TileScale(value: 34, unit: 17, warning: 14.5, padding: 18, side: 16, gap: 14);
  static const _TileScale _narrow =
      _TileScale(value: 28, unit: 14.5, warning: 13.5, padding: 14, side: 16, gap: 14);
  static const _TileScale _quad =
      _TileScale(value: 24, unit: 13, warning: 12.5, padding: 10, side: 12, gap: 10);

  // Every count of columns below the wide window.
  static const _TileScale _dense = _TileScale(
    value: 20,
    unit: 12,
    warning: 11.5,
    padding: 7,
    side: 11,
    gap: 8,
    label: 9.5,
    labelGap: 6,
    warningGap: 5,
    radius: 14,
  );

  static _TileScale of(int columns, {required bool dense})
  {
    if (dense)
    {
      return _dense;
    }

    if (columns >= 4)
    {
      return _quad;
    }

    return columns <= 2 ? _wide : _narrow;
  }

  // Ignores the warning line: only teacher cards warn, and those never scroll.
  double get tileHeight => 2 * (padding + border) + label * lineHeight + labelGap + value;
}

class HomeMonthSection extends StatelessWidget
{
  // 4 quad-scale tiles need 125 each for an unshrunk 187,50 euro amount; half a page gives 553.
  static const double _fourInARowFrom = 530;
  static const double _fiveInARowFrom = 660;
  static const double _threeInARowFrom = 380;

  static const double _tableNameWidth = 96;
  static const double _tableRowHeight = 42;

  static const double _denseTableRowHeight = 34;

  // Below the wide window the name column is as wide as the longest name; without room it goes over the figures.
  static const double _denseNameGap = 12;
  static const double _denseColumnGap = 10;
  static const double _denseStackedPadding = 8;
  static const double _denseStackedGap = 4;
  static const double _denseLineGap = 6;

  // The scrollbar's lane beside rows that scroll.
  static const double _scrollRoom = 14;

  // Past two people the card scrolls, the third's name peeking under the fold.
  static const int _scrollPast = 2;
  static const double _peek = 26;

  // Four figures go two by two rather than three and one.
  static int columnsFor({required double width, required List<HomeFigureGroup> groups})
  {
    final int most = width >= _fiveInARowFrom
        ? 5
        : width >= _fourInARowFrom
        ? 4
        : width >= _threeInARowFrom
            ? 3
            : 2;

    if (groups.isEmpty)
    {
      return 2;
    }

    final int figures = groups.map((group) => group.figures.length).reduce(math.max);

    if (figures == 4 && most == 3)
    {
      return 2;
    }

    return math.min(figures, most);
  }

  // Null when the month could not be read; empty when there is nobody to sum up.
  final List<HomeFigureGroup>? groups;

  final bool isLoading;

  final String title;

  final DateTime month;

  // Set by the page: a LayoutBuilder cannot report a height inside a row of equal-height cards.
  final int columns;

  // Null: the figures lead nowhere.
  final ValueChanged<HomeLink>? onLink;

  const HomeMonthSection({
    super.key,
    required this.groups,
    required this.title,
    required this.month,
    this.isLoading = false,
    this.columns = 2,
    this.onLink,
  });

  @override
  Widget build(BuildContext context)
  {
    return DashboardSectionCard(
      icon: Icons.insights_rounded,
      title: title,
      action: DashboardCardNote(formatMonthYear(month)),
      child: _buildBody(dense: AppBreakpoints.of(context).isDense),
    );
  }

  Widget _buildBody({required bool dense})
  {
    if (isLoading)
    {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 30),
        child: Center(
          child: CircularProgressIndicator(color: AppTheme.trialTurquoise),
        ),
      );
    }

    final List<HomeFigureGroup>? read = groups;

    if (read == null || read.isEmpty)
    {
      return Text(
        read == null
            ? tr('Il riepilogo del mese non è disponibile.', "The month's summary isn't available.")
            : tr('Nessuno studente associato.', 'No linked students.'),
        textAlign: TextAlign.center,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 14.5,
          fontWeight: FontWeight.w500,
          fontStyle: FontStyle.italic,
          color: AppTheme.trialMutedText,
        ),
      );
    }

    return read.length > 1
        ? _table(read, dense: dense)
        : _grid(read.first.figures, _TileScale.of(columns, dense: dense));
  }

  static TextStyle _headStyle({required bool dense})
  {
    return GoogleFonts.plusJakartaSans(
      fontSize: dense ? 9.5 : 11,
      fontWeight: FontWeight.w600,
      letterSpacing: dense ? 0.6 : 1.1,
      height: _TileScale.lineHeight,
      color: AppTheme.trialMutedText,
    );
  }

  static TextStyle _nameStyle({required bool dense})
  {
    return GoogleFonts.plusJakartaSans(
      fontSize: dense ? 13.5 : 15,
      fontWeight: FontWeight.w700,
      color: AppTheme.trialInk,
    );
  }

  static double _textWidth(BuildContext context, InlineSpan span)
  {
    final TextPainter painter = TextPainter(
      text: TextSpan(style: DefaultTextStyle.of(context).style, children: [span]),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();

    final double width = painter.width;
    painter.dispose();

    return width;
  }

  // One person a row, the figures as columns; past two the rows scroll under a fixed head.
  Widget _table(List<HomeFigureGroup> read, {required bool dense})
  {
    if (!dense)
    {
      return _tableOf(read, dense: false, nameWidth: _tableNameWidth, rowHeight: _tableRowHeight);
    }

    return LayoutBuilder(
      builder: (context, constraints)
      {
        final double room = constraints.maxWidth - (read.length > _scrollPast ? _scrollRoom : 0);

        double name = 0;

        for (final group in read)
        {
          name = math.max(name, _textWidth(context, TextSpan(text: group.name, style: _nameStyle(dense: true))));
        }

        // Each column as wide as its widest label or value, the room left shared out in proportion:
        // labels and values never clip, nor shrink while the columns fit.
        final List<double> widths = [];

        for (final (index, figure) in read.first.figures.indexed)
        {
          double column =
              _textWidth(context, TextSpan(text: figure.label.toUpperCase(), style: _headStyle(dense: true))) +
                  _denseColumnGap;

          for (final group in read)
          {
            if (index < group.figures.length)
            {
              final double value = _textWidth(context, _TableValue.spanOf(group.figures[index], dense: true));

              column = math.max(column, value + _TableRow.valueEnd);
            }
          }

          widths.add(column);
        }

        final List<int> flexes = [for (final width in widths) width.round()];
        final double columns = widths.fold(0, (sum, width) => sum + width);

        if (name + _denseNameGap + columns <= room)
        {
          return _tableOf(
            read,
            dense: true,
            nameWidth: name + _denseNameGap,
            rowHeight: _denseTableRowHeight,
            flexes: flexes,
          );
        }

        // The name over its figures; where even those do not fit in a line, two to a line.
        final int perLine = columns <= room ? widths.length : 2;
        final int lines = (widths.length / perLine).ceil();
        final TextScaler scaler = MediaQuery.textScalerOf(context);
        final double stacked = 2 * _denseStackedPadding +
            _denseStackedGap +
            scaler.scale(13.5 * _TileScale.lineHeight) +
            lines * scaler.scale(_TableValue.denseNumberSize) +
            (lines - 1) * _denseLineGap;

        return _tableOf(
          read,
          dense: true,
          nameWidth: null,
          rowHeight: stacked,
          flexes: [
            for (var column = 0; column < perLine; column++)
              [for (var index = column; index < widths.length; index += perLine) widths[index]].reduce(math.max).round(),
          ],
          perLine: perLine,
        );
      },
    );
  }

  // [nameWidth] null: each name over its figures, the figures across the whole width.
  // [flexes]: the columns' shares of the width, equal without; [perLine]: figures to a line, all without.
  Widget _tableOf(
    List<HomeFigureGroup> read, {
    required bool dense,
    required double? nameWidth,
    required double rowHeight,
    List<int>? flexes,
    int? perLine,
  })
  {
    final bool scrolls = read.length > _scrollPast;
    final List<HomeFigure> labels = read.first.figures;
    final int across = perLine ?? labels.length;

    Widget labelLine(int start) => Row(
          children: [
            if (nameWidth != null) SizedBox(width: nameWidth),
            for (var index = start; index < start + across; index++)
              Expanded(
                flex: flexes?[index - start] ?? 1,
                child: index < labels.length
                    ? Text(
                        (labels[index].column ?? labels[index].label).toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _headStyle(dense: dense),
                      )
                    : const SizedBox(),
              ),
          ],
        );

    final Widget head = Padding(
      padding: EdgeInsets.only(right: scrolls ? _scrollRoom : 0, bottom: dense ? 4 : 6),
      child: across >= labels.length
          ? labelLine(0)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (var start = 0; start < labels.length; start += across) labelLine(start)],
            ),
    );

    final Widget rows = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in read)
          _TableRow(
            group: group,
            dense: dense,
            nameWidth: nameWidth,
            height: rowHeight,
            flexes: flexes,
            perLine: perLine,
            onLink: onLink,
          ),
      ],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head,
        if (scrolls)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: _scrollPast * rowHeight + _peek),
            child: _PeopleScroll(child: rows),
          )
        else
          rows,
      ],
    );
  }

  // A partial last row is not stretched; a warned figure makes its whole row keep the aside line,
  // and a label too long for its tile makes the whole row keep two label lines, so values stay level.
  Widget _grid(List<HomeFigure> figures, _TileScale scale)
  {
    return LayoutBuilder(
      builder: (context, constraints)
      {
        final double tile = (constraints.maxWidth - (columns - 1) * scale.gap) / columns;
        final double room = tile - 2 * (scale.side + _TileScale.border);
        final TextStyle labelStyle = _FigureTile.labelStyleOf(scale);

        bool wraps(HomeFigure figure) =>
            _textWidth(context, TextSpan(text: figure.label.toUpperCase(), style: labelStyle)) > room;

        final List<Widget> rows = [];

        for (var start = 0; start < figures.length; start += columns)
        {
          final List<HomeFigure> row = figures.sublist(
            start,
            (start + columns).clamp(0, figures.length),
          );
          final bool aside = row.any((figure) => figure.hasAside);
          final int labelLines = row.any(wraps) ? 2 : 1;

          rows.add(IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < columns; i++) ...[
                  if (i > 0) SizedBox(width: scale.gap),
                  Expanded(
                    child: i < row.length
                        ? _FigureTile(
                            figure: row[i],
                            scale: scale,
                            keepsAsideLine: aside,
                            labelLines: labelLines,
                            onLink: onLink,
                          )
                        : const SizedBox(),
                  ),
                ],
              ],
            ),
          ));
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) SizedBox(height: scale.gap),
              rows[i],
            ],
          ],
        );
      },
    );
  }
}

class _TableRow extends StatelessWidget
{
  final HomeFigureGroup group;

  final bool dense;

  // Null: the name on a line of its own over the figures.
  final double? nameWidth;
  final double height;

  final List<int>? flexes;
  final int? perLine;

  final ValueChanged<HomeLink>? onLink;

  const _TableRow({
    required this.group,
    required this.dense,
    required this.nameWidth,
    required this.height,
    this.flexes,
    this.perLine,
    this.onLink,
  });

  // The frame stays clear of the row's rules and of the next column, and leaves the figure room on its left.
  static const EdgeInsets _cellOutset = EdgeInsets.fromLTRB(8, -3, -6, -3);
  static const double _cellRadius = 8;

  // Last in its line, nothing beside it: the frame goes past the cell as on the left.
  static const EdgeInsets _lastCellOutset = EdgeInsets.fromLTRB(8, -3, 8, -3);

  // Before a next column, the value keeps as much room from the frame on its right as on its left.
  static const double valueEnd = 14;

  @override
  Widget build(BuildContext context)
  {
    final Widget name = Text(
      group.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: nameWidth == null
          ? HomeMonthSection._nameStyle(dense: dense).copyWith(height: _TileScale.lineHeight)
          : HomeMonthSection._nameStyle(dense: dense),
    );

    final int across = perLine ?? group.figures.length;

    // Scaled down only past the measured room, on the narrowest windows.
    bool lastOfLine(int index) => index % across == across - 1 || index == group.figures.length - 1;

    final List<Widget> figures = [
      for (final (index, figure) in group.figures.indexed)
        Expanded(
          flex: flexes?[index % across] ?? 1,
          child: HomeLinkFrame(
            onTap: _tapOf(figure, onLink),
            radius: _cellRadius,
            outset: lastOfLine(index) ? _lastCellOutset : _cellOutset,
            child: Padding(
              padding: EdgeInsets.only(right: lastOfLine(index) ? 0 : valueEnd),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(fit: BoxFit.scaleDown, child: _TableValue(figure: figure, dense: dense)),
              ),
            ),
          ),
        ),
    ];

    final double? width = nameWidth;

    return Container(
      height: height,
      decoration: BoxDecoration(border: Border(top: BorderSide(color: AppTheme.trialLine))),
      child: width == null
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                name,
                const SizedBox(height: HomeMonthSection._denseStackedGap),
                for (var start = 0; start < figures.length; start += across) ...[
                  if (start > 0) const SizedBox(height: HomeMonthSection._denseLineGap),
                  Row(
                    children: [
                      ...figures.sublist(start, math.min(start + across, figures.length)),
                      // A short last line keeps the columns of the lines above.
                      for (var gap = figures.length; gap < start + across; gap++)
                        Expanded(flex: flexes?[gap % across] ?? 1, child: const SizedBox()),
                    ],
                  ),
                ],
              ],
            )
          : Row(
              children: [
                SizedBox(width: width, child: name),
                ...figures,
              ],
            ),
    );
  }
}

class _TableValue extends StatelessWidget
{
  final HomeFigure figure;

  final bool dense;

  const _TableValue({required this.figure, this.dense = false});

  static const double denseNumberSize = 17;

  // Also measured by the table, to tell whether its columns fit.
  static TextSpan spanOf(HomeFigure figure, {required bool dense})
  {
    final String? cell = figure.cell;
    final bool word = cell != null || figure.isWord;

    final Color color = switch (figure.tone)
    {
      HomeFigureTone.absent => AppTheme.trialMutedText,
      HomeFigureTone.owed => AppTheme.modifiedAccent,
      _ => word ? AppTheme.trialInk : AppTheme.trialOceanText,
    };

    final TextStyle number = GoogleFonts.plusJakartaSans(
      fontSize: dense ? (word ? 14 : denseNumberSize) : (word ? 16 : 20),
      fontWeight: FontWeight.w700,
      height: 1,
      color: color,
    );

    final TextStyle unit = GoogleFonts.plusJakartaSans(
      fontSize: dense ? 11.5 : 12.5,
      fontWeight: FontWeight.w600,
      height: 1,
      color: AppTheme.trialMutedText,
    );

    return TextSpan(
      children: [
        if (cell != null)
          TextSpan(text: cell, style: number)
        else
          for (final part in figure.parts) TextSpan(text: part.text, style: part.isUnit ? unit : number),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    return Text.rich(spanOf(figure, dense: dense), maxLines: 1);
  }
}

// Owns the controller the always-visible scrollbar needs.
class _PeopleScroll extends StatefulWidget
{
  final Widget child;

  const _PeopleScroll({required this.child});

  @override
  State<_PeopleScroll> createState() => _PeopleScrollState();
}

class _PeopleScrollState extends State<_PeopleScroll>
{
  final ScrollController _controller = ScrollController();

  @override
  void dispose()
  {
    _controller.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context)
  {
    return Scrollbar(
      controller: _controller,
      thumbVisibility: true,
      child: ScrollEdgeFade(
        child: SingleChildScrollView(
          controller: _controller,
          padding: const EdgeInsets.only(right: 14),
          child: widget.child,
        ),
      ),
    );
  }
}

class _FigureTile extends StatelessWidget
{
  final HomeFigure figure;
  final _TileScale scale;

  final bool keepsAsideLine;

  // Two when some label of the row does not fit one line: each label then keeps two.
  final int labelLines;

  final ValueChanged<HomeLink>? onLink;

  const _FigureTile({
    required this.figure,
    required this.scale,
    required this.keepsAsideLine,
    this.labelLines = 1,
    this.onLink,
  });

  static TextStyle labelStyleOf(_TileScale scale)
  {
    return GoogleFonts.plusJakartaSans(
      fontSize: scale.label,
      fontWeight: FontWeight.w600,
      letterSpacing: 1.1,
      height: _TileScale.lineHeight,
      color: AppTheme.trialMutedText,
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final String? warning = figure.warning;
    final bool warned = warning != null;

    final Color valueColor = switch (figure.tone)
    {
      HomeFigureTone.absent => AppTheme.trialMutedText,
      HomeFigureTone.owed => AppTheme.modifiedAccent,
      _ => figure.isWord ? AppTheme.trialInk : AppTheme.trialOceanText,
    };

    // Owed or warned: the tile turns gold.
    final bool gold = warned || figure.tone == HomeFigureTone.owed;

    Widget line(Widget text) => Align(
          alignment: Alignment.centerLeft,
          child: FittedBox(fit: BoxFit.scaleDown, child: text),
        );

    final String labelText = figure.label.toUpperCase();
    final TextStyle labelStyle = labelStyleOf(scale);

    // Full size on two lines rather than shrunk on one.
    final Widget label = labelLines == 1
        ? line(Text(labelText, maxLines: 1, style: labelStyle))
        : SizedBox(
            height: (MediaQuery.textScalerOf(context).scale(scale.label) * _TileScale.lineHeight * labelLines)
                .ceilToDouble(),
            child: Align(
              alignment: Alignment.topLeft,
              child: WholeWords(child: Text(labelText, maxLines: labelLines, style: labelStyle)),
            ),
          );

    final TextStyle numberStyle = GoogleFonts.plusJakartaSans(
      fontSize: figure.isWord ? scale.value * 0.7 : scale.value,
      fontWeight: FontWeight.w700,
      height: 1,
      color: valueColor,
    );

    final TextStyle unitStyle = GoogleFonts.plusJakartaSans(
      fontSize: scale.unit,
      fontWeight: FontWeight.w600,
      height: 1,
      color: AppTheme.trialMutedText,
    );

    final Widget value = line(Text.rich(
      TextSpan(
        children: [
          for (final part in figure.parts)
            TextSpan(text: part.text, style: part.isUnit ? unitStyle : numberStyle),
        ],
      ),
      maxLines: 1,
    ));

    // Text height 1 makes its box the type size, so it centres on the icon.
    final HomeDelta? delta = figure.delta;

    final (IconData, Color, String)? aside = delta == null || warned
        ? null
        : (
            delta.direction == 0
                ? Icons.remove_rounded
                : delta.direction > 0
                    ? Icons.trending_up_rounded
                    : Icons.trending_down_rounded,
            delta.direction == 0
                ? AppTheme.trialMutedText
                : delta.direction > 0
                    ? AppTheme.trialSeaGreen
                    : AppTheme.trialDangerText,
            delta.text,
          );

    // Wraps, never shrinks: the icon sits in the text so later lines take the full width.
    final Widget asideLine = warned
        ? Text.rich(
            TextSpan(
              children: [
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 5),
                    child: Icon(
                      Icons.warning_amber_rounded,
                      size: scale.warning + 2,
                      color: AppTheme.modifiedAccent,
                    ),
                  ),
                ),
                TextSpan(text: warning),
              ],
            ),
            style: GoogleFonts.plusJakartaSans(
              fontSize: scale.warning,
              fontWeight: FontWeight.w600,
              height: _TileScale.warningLineHeight,
              color: AppTheme.modifiedAccent,
            ),
          )
        : SizedBox(
            height: scale.warning + 2,
            child: aside == null
                ? null
                : line(Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Icon(aside.$1, size: scale.warning + 2, color: aside.$2),
                      const SizedBox(width: 5),
                      Text(
                        aside.$3,
                        maxLines: 1,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: scale.warning,
                          fontWeight: FontWeight.w600,
                          height: 1,
                          color: aside.$2,
                        ),
                      ),
                    ],
                  )),
          );

    final Widget tile = Container(
      padding: EdgeInsets.symmetric(horizontal: scale.side, vertical: scale.padding),
      decoration: BoxDecoration(
        color: gold ? AppTheme.modifiedAccentSurface : AppTheme.trialPaper,
        borderRadius: BorderRadius.circular(scale.radius),
        border: Border.all(
          color: gold ? AppTheme.modifiedAccent.withValues(alpha: 0.28) : AppTheme.trialLine,
          width: _TileScale.border,
        ),
      ),
      // Top-aligned: beside a wrapped warning, labels and values stay level.
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          label,
          SizedBox(height: scale.labelGap),
          SizedBox(height: scale.value, child: value),
          if (figure.hasAside || keepsAsideLine) ...[
            SizedBox(height: scale.warningGap),
            asideLine,
          ],
        ],
      ),
    );

    return HomeLinkFrame(onTap: _tapOf(figure, onLink), radius: scale.radius, child: tile);
  }
}

VoidCallback? _tapOf(HomeFigure figure, ValueChanged<HomeLink>? onLink)
{
  final HomeLink? link = figure.link;

  return link == null || onLink == null ? null : () => onLink(link);
}
