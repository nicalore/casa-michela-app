import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/layout/app_breakpoints.dart';
import '../../../core/layout/dense_text_scale.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_colours.dart';
import '../../../core/utils/week_range.dart';
import '../../../core/utils/word_lists.dart';
import '../../../shared/widgets/app_text_link.dart';
import '../../../shared/widgets/app_tooltip.dart';
import '../../../shared/widgets/descender_room.dart';
import '../../../shared/widgets/whole_words.dart';
import '../../association/models/ministry_subject_item.dart';
import '../models/activity_item.dart';
import '../models/calendar_day.dart';
import '../models/lesson_item.dart';
import '../models/person_option_item.dart';
import '../models/room_day_plan.dart';
import '../utils/calendar_search.dart';
import '../utils/lesson_placement.dart';
import '../utils/online_only.dart';
import '../utils/opening_window.dart';
import '../utils/timeline_geometry.dart';
import 'calendar_activity_block.dart';
import 'calendar_lesson_block.dart';
import 'calendar_request_details.dart';
import 'calendar_search_fade.dart';
import 'lesson_captions.dart';
import 'person_avatar.dart';
import 'teacher_exclusion_overlay.dart';

// The faces keep their size; the names wrap on two lines beside them.
const double _laneTextMinWidth = 108;

const double kTimelineLeadingWidth = 2 * _headerGap + _MarkedAvatar._size + 6 + _laneTextMinWidth;
const double _denseLeadingWidth = 2 * _denseHeaderGap + _MarkedAvatar._denseSize + 6 + _laneTextMinWidth;

// Widened so the widest offer fits whole under the ambient style and text scale.
double timelineLeadingWidth(BuildContext context)
{
  final bool dense = AppBreakpoints.of(context).isDense;
  final double base = dense ? _denseLeadingWidth : kTimelineLeadingWidth;

  return math.max(base, _laneChromeWidth(dense) + _laneOfferIndent + _widestOfferWidth(context));
}

const double kTimelineAxisHeight = 34;

const double kMinPixelsPerMinute = 1.1;

// Narrowest a quarter hour gets on an elastic axis: the hour labels still fit.
const double kMinQuarterWidth = 16;

// Under the last row, for the sideways scrollbar.
const double _scrollbarRoom = 14;

const double _autoScrollMargin = 56;
const double _autoScrollStep = 8;

class _GhostPreview
{
  final LessonPlacement placement;

  final bool isSaving;

  const _GhostPreview(this.placement, {this.isSaving = false});
}

class _TimelineAutoScroller
{
  final ScrollController controller;
  final void Function() onTick;

  Timer? _timer;
  double _direction = 0;

  _TimelineAutoScroller({required this.controller, required this.onTick});

  void update({required double distanceToTop, required double distanceToBottom})
  {
    final direction = switch ((distanceToTop < _autoScrollMargin, distanceToBottom < _autoScrollMargin))
    {
      (true, false) => -1.0,
      (false, true) => 1.0,
      _ => 0.0,
    };

    if (direction == _direction)
    {
      return;
    }

    _direction = direction;
    _timer?.cancel();

    if (direction == 0)
    {
      _timer = null;

      return;
    }

    _timer = Timer.periodic(const Duration(milliseconds: 16), (_) => _step());
  }

  void _step()
  {
    if (!controller.hasClients)
    {
      return;
    }

    final position = controller.position;
    final target = (position.pixels + _direction * _autoScrollStep)
        .clamp(position.minScrollExtent, position.maxScrollExtent);

    if (target == position.pixels)
    {
      stop();

      return;
    }

    position.jumpTo(target);
    onTick();
  }

  void stop()
  {
    _timer?.cancel();
    _timer = null;
    _direction = 0;
  }
}

const double _axisLabelWidth = 48;
const double _halfLabelRoom = 44;

class _AxisLabel extends StatelessWidget
{
  final TimelineMetrics metrics;
  final int minute;
  final bool isHour;

  // At the track's edges the first and last labels would be cut.
  final bool keepsInside;

  const _AxisLabel({required this.metrics, required this.minute, required this.isHour, this.keepsInside = false});

  @override
  Widget build(BuildContext context)
  {
    final centred = metrics.xOf(minute) - 24;

    return Positioned(
      left: keepsInside ? centred.clamp(0.0, math.max(0.0, metrics.trackWidth - 48)) : centred,
      width: 48,
      bottom: 6,
      child: Center(
        child: Text(
          formatTimeOfDayShort(timeOfDayFromMinutes(minute)),
          textScaler: drawnTextScaler(context),
          style: GoogleFonts.plusJakartaSans(
            fontSize: isHour ? 11 : 9.5,
            fontWeight: isHour ? FontWeight.w700 : FontWeight.w600,
            letterSpacing: 0.4,
            color: isHour ? AppTheme.trialMutedText : AppTheme.trialMutedText.withValues(alpha: 0.6),
          ),
        ),
      ),
    );
  }
}

class _TimelineDivisionsPainter extends CustomPainter
{
  final TimelineMetrics metrics;

  const _TimelineDivisionsPainter({required this.metrics});

  @override
  void paint(Canvas canvas, Size size)
  {
    final hour = Paint()
      ..color = AppTheme.trialTealDeepText.withValues(alpha: 0.22)
      ..strokeWidth = 1;

    final half = Paint()
      ..color = AppTheme.trialTealDeepText.withValues(alpha: 0.14)
      ..strokeWidth = 1;

    for (final minute in metrics.hourTicks())
    {
      final x = metrics.xOf(minute);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), hour);
    }

    for (final minute in metrics.halfTicks())
    {
      final x = metrics.xOf(minute);

      for (var y = 0.0; y < size.height; y += 8)
      {
        canvas.drawLine(Offset(x, y), Offset(x, math.min(y + 4, size.height)), half);
      }
    }
  }

  @override
  bool shouldRepaint(_TimelineDivisionsPainter oldDelegate)
  {
    return !oldDelegate.metrics.sameAxis(metrics) || oldDelegate.metrics.trackHeight != metrics.trackHeight;
  }
}

// Over the blocks' faces only, stepping across their side gaps: never between two lessons.
double nowLineX(TimelineMetrics metrics, int minutes)
{
  final last = metrics.windowEndMinutes - kQuarterHour;
  final quarter = math.min(last, minutes ~/ kQuarterHour * kQuarterHour);
  final left = metrics.xOf(quarter) + kBlockSideGap;
  final right = metrics.xOf(quarter + kQuarterHour) - kBlockSideGap;

  return left + (minutes - quarter).clamp(0, kQuarterHour) / kQuarterHour * math.max(0.0, right - left);
}

class CalendarNowLine extends StatelessWidget
{
  final TimelineMetrics metrics;

  final int minutes;

  // Off where the hours above carry the head: rows cut at their top would halve it.
  final bool withHead;

  const CalendarNowLine({super.key, required this.metrics, required this.minutes, this.withHead = true});

  @override
  Widget build(BuildContext context)
  {
    return Positioned.fill(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: NowGlide(
            minutes: minutes,
            target: nowLineX(metrics, minutes),
            builder: (context, x) => CustomPaint(painter: _NowLinePainter(x: x, withHead: withHead)),
          ),
        ),
      ),
    );
  }
}

// The line's head, whole at the foot of the hours, where it stays while the rows scroll under them.
class CalendarNowHead extends StatelessWidget
{
  final TimelineMetrics metrics;

  final int minutes;

  const CalendarNowHead({super.key, required this.metrics, required this.minutes});

  @override
  Widget build(BuildContext context)
  {
    return Positioned.fill(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: NowGlide(
            minutes: minutes,
            target: nowLineX(metrics, minutes),
            builder: (context, x) => CustomPaint(painter: _NowHeadPainter(x: x)),
          ),
        ),
      ),
    );
  }
}

const double _nowHeadRadius = 4;

const double _nowStroke = 1.5;

class _NowLinePainter extends CustomPainter
{
  final double x;

  final bool withHead;

  const _NowLinePainter({required this.x, this.withHead = true});

  @override
  void paint(Canvas canvas, Size size)
  {
    final stroke = Paint()
      ..color = AppTheme.trialDangerText
      ..strokeWidth = _nowStroke;

    canvas.drawLine(Offset(x, 0), Offset(x, size.height), stroke);

    if (withHead)
    {
      canvas.drawCircle(
        Offset(x, 0),
        _nowHeadRadius,
        Paint()..color = AppTheme.trialDanger,
      );
    }
  }

  @override
  bool shouldRepaint(_NowLinePainter oldDelegate) => oldDelegate.x != x || oldDelegate.withHead != withHead;
}

class _NowHeadPainter extends CustomPainter
{
  final double x;

  const _NowHeadPainter({required this.x});

  @override
  void paint(Canvas canvas, Size size)
  {
    final centre = Offset(x, size.height - _nowHeadRadius);

    canvas.drawLine(
      centre,
      Offset(x, size.height),
      Paint()
        ..color = AppTheme.trialDangerText
        ..strokeWidth = _nowStroke,
    );
    canvas.drawCircle(centre, _nowHeadRadius, Paint()..color = AppTheme.trialDanger);
  }

  @override
  bool shouldRepaint(_NowHeadPainter oldDelegate) => oldDelegate.x != x;
}

class _TimelineGridPainter extends CustomPainter
{
  final TimelineMetrics metrics;

  const _TimelineGridPainter({required this.metrics});

  @override
  void paint(Canvas canvas, Size size)
  {
    final hour = Paint()
      ..color = AppTheme.trialLine
      ..strokeWidth = 1;

    final quarter = Paint()
      ..color = AppTheme.trialLine.withValues(alpha: 0.45)
      ..strokeWidth = 1;

    for (final minute in metrics.quarterTicks())
    {
      final x = metrics.xOf(minute);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), quarter);
    }

    for (final minute in metrics.hourTicks())
    {
      final x = metrics.xOf(minute);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), hour);
    }
  }

  @override
  bool shouldRepaint(_TimelineGridPainter oldDelegate) => !oldDelegate.metrics.sameAxis(metrics);
}

// Parts two rows from the name to the end of the hours, so a block, stacked or captioned, is seen to
// be its row's. Travels with its row, as the grid cannot.
const double _rowRuleWidth = 1.5;

class _RowRule extends StatelessWidget
{
  const _RowRule();

  @override
  Widget build(BuildContext context)
  {
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          key: const ValueKey('row-rule'),
          height: _rowRuleWidth,
          width: double.infinity,
          child: ColoredBox(color: AppTheme.trialMutedText.withValues(alpha: 0.5)),
        ),
      ),
    );
  }
}

class _TimelineAxis extends StatelessWidget
{
  final TimelineMetrics metrics;

  final bool keepsInside;

  const _TimelineAxis({required this.metrics, this.keepsInside = false});

  double _centreOf(int minute)
  {
    final double centre = metrics.xOf(minute);

    return keepsInside ? centre.clamp(_axisLabelWidth / 2, math.max(_axisLabelWidth / 2, metrics.trackWidth - _axisLabelWidth / 2)) : centre;
  }

  // An hour at the track's edge is pushed inside, over the half hour next to it.
  bool _clearOfHours(int minute)
  {
    return metrics.hourTicks().every((hour) => (_centreOf(hour) - _centreOf(minute)).abs() >= _halfLabelRoom);
  }

  @override
  Widget build(BuildContext context)
  {
    return SizedBox(
      height: kTimelineAxisHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final minute in metrics.halfTicks())
            if (metrics.roomAround(minute, 30) >= _halfLabelRoom && _clearOfHours(minute))
              _AxisLabel(
                metrics: metrics,
                minute: minute,
                isHour: false,
                keepsInside: keepsInside,
              ),
          for (final minute in metrics.hourTicks())
            _AxisLabel(metrics: metrics, minute: minute, isHour: true, keepsInside: keepsInside),
        ],
      ),
    );
  }
}

typedef _DragOutline = ({
  List<(int, int)> windows,
  bool dims,
  String mode,
  Set<String> preferred,
  Set<String> avoided,
  int shortest,
});

// In the dark a stretch is a sharp outline over a clear veil of its ink: filled, its green and ochre turned muddy.
Color _darkStretchInk(String mode) => mode == kOnlineMode ? const Color(0xFFF2B458) : const Color(0xFF4FCAA8);

enum StretchReach
{
  idle,

  open,

  closed,
}

class CalendarAvailabilityStretch extends StatelessWidget
{
  final String mode;
  final StretchReach reach;

  const CalendarAvailabilityStretch({
    super.key,
    required this.mode,
    this.reach = StretchReach.idle,
  });

  @override
  Widget build(BuildContext context)
  {
    final accent = lessonAccent(mode);

    if (ThemeColours.isDark)
    {
      final Color ink = _darkStretchInk(mode);
      final double dim = reach == StretchReach.closed ? 0.35 : 1;
      final bool open = reach == StretchReach.open;

      return AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: ink.withValues(alpha: (open ? 0.26 : 0.16) * dim),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: ink.withValues(alpha: 0.95 * dim), width: open ? 2.5 : 1.5),
          boxShadow: open ? [BoxShadow(color: ink.withValues(alpha: 0.3), blurRadius: 12)] : null,
        ),
      );
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: switch (reach)
        {
          StretchReach.idle => lessonSurface(mode),
          StretchReach.open => Color.alphaBlend(accent.withValues(alpha: 0.22), lessonSurface(mode)),
          StretchReach.closed => lessonSurface(mode).withValues(alpha: 0.35),
        },
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: switch (reach)
          {
            StretchReach.idle => accent.withValues(alpha: 0.28),
            StretchReach.open => accent,
            StretchReach.closed => accent.withValues(alpha: 0.1),
          },
          width: reach == StretchReach.open ? 2 : 1,
        ),
        boxShadow: reach == StretchReach.open
            ? [BoxShadow(color: accent.withValues(alpha: 0.3), blurRadius: 12)]
            : null,
      ),
    );
  }
}

// A landing comes on as the stretch under it dims.
class _Lit extends StatelessWidget
{
  final Widget child;

  const _Lit({required this.child});

  @override
  Widget build(BuildContext context)
  {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
      child: child,
    );
  }
}

class _OnlineAlsoHatch extends StatelessWidget
{
  final StretchReach reach;

  const _OnlineAlsoHatch({this.reach = StretchReach.idle});

  @override
  Widget build(BuildContext context)
  {
    return ClipRRect(
      key: const ValueKey('online-also'),
      borderRadius: BorderRadius.circular(8),
      child: CustomPaint(
        painter: _OnlineAlsoHatchPainter(
          alpha: switch (reach)
          {
            StretchReach.idle => 0.45,
            StretchReach.open => 0.7,
            StretchReach.closed => 0.15,
          },
        ),
      ),
    );
  }
}

class _OnlineAlsoHatchPainter extends CustomPainter
{
  final double alpha;

  const _OnlineAlsoHatchPainter({required this.alpha});

  static const double _spacing = 9;
  static const double _darkSpacing = 7;

  @override
  void paint(Canvas canvas, Size size)
  {
    final bool dark = ThemeColours.isDark;
    final paint = Paint()
      ..color = dark
          ? _darkStretchInk(kOnlineMode).withValues(alpha: (alpha * 0.55 / 0.45).clamp(0.0, 1.0))
          : lessonAccent(kOnlineMode).withValues(alpha: alpha)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    final double spacing = dark ? _darkSpacing : _spacing;

    for (var x = -size.height; x < size.width; x += spacing)
    {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), paint);
    }
  }

  @override
  bool shouldRepaint(_OnlineAlsoHatchPainter oldDelegate) => oldDelegate.alpha != alpha;
}

class _MarkedAvatar extends StatelessWidget
{
  final PersonOptionItem person;
  final ({bool preferred, bool avoided}) standing;

  final bool feminine;
  final bool femalePupil;

  final bool isExcluded;

  final VoidCallback? onToggleExcluded;

  // Whoever is found by name wears the gold ring, unless a carried request marks them.
  final ValueListenable<CalendarSearch?>? search;

  const _MarkedAvatar({
    required this.person,
    required this.standing,
    this.feminine = false,
    this.femalePupil = false,
    this.isExcluded = false,
    this.onToggleExcluded,
    this.size = _size,
    this.search,
  });

  final double size;

  static const double _size = 62;
  static const double _denseSize = 48;

  ({Color accent, IconData icon, String message})? get _mark
  {
    if (standing.preferred)
    {
      return (
        accent: kPreferredTeacherColor,
        icon: Icons.star_rounded,
        message: tr(
          'Docente ${feminine ? 'richiesta' : 'richiesto'} ${femalePupil ? "dall'alunna" : "dall'alunno"}',
          'Teacher requested by the pupil',
        ),
      );
    }

    if (standing.avoided)
    {
      return (
        accent: kAvoidedTeacherColor,
        icon: Icons.do_not_disturb_on_rounded,
        message: tr(
          'Docente che ${femalePupil ? "l'alunna" : "l'alunno"} preferirebbe evitare',
          'Teacher the pupil would rather avoid',
        ),
      );
    }

    return null;
  }

  Widget _ringed(Color ring, Widget face)
  {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: ring, width: 2),
      ),
      child: face,
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final mark = _mark;
    final finder = search;

    final none = kAvoidedTeacherColor.withValues(alpha: 0);

    final Widget face = Stack(
      children: [
        AnimatedOpacity(
          duration: kExcludedLaneFade,
          curve: kExcludedLaneCurve,
          opacity: isExcluded ? kExcludedLaneOpacity : 1,
          child: PersonAvatar(person: person, size: size - 8),
        ),
        if (onToggleExcluded != null)
          Positioned.fill(
            child: TeacherExclusionOverlay(
              isExcluded: isExcluded,
              onToggle: onToggleExcluded,
              signSize: size < _size ? 20 : 26,
            ),
          ),
      ],
    );

    return SizedBox(
      width: size + 6,
      height: size + 6,
      child: Stack(
        children: [
          Center(
            child: mark != null || finder == null
                ? _ringed(mark?.accent ?? none, face)
                : ValueListenableBuilder<CalendarSearch?>(
                    valueListenable: finder,
                    child: face,
                    builder: (context, found, face) =>
                        _ringed(found != null && found.findsPerson(person) ? AppTheme.trialGold : none, face!),
                  ),
          ),
          if (mark != null)
            Positioned(
              right: 0,
              bottom: 0,
              child: AppTooltip(
                message: mark.message,
                decoration: AppTheme.tooltipDecoration,
                textStyle: AppTheme.tooltipTextStyle,
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: mark.accent,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppTheme.surfaceEdge, width: 1.5),
                  ),
                  child: Icon(mark.icon, size: 11, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

TextStyle get _laneNameStyle => GoogleFonts.plusJakartaSans(
  fontSize: 15,
  fontWeight: FontWeight.w700,
  height: 1.2,
  color: AppTheme.trialOceanText,
);

final TextStyle _denseLaneNameStyle = _laneNameStyle.copyWith(fontSize: 14);

const double _headerGap = 12;
const double _denseHeaderGap = 10;

TextStyle get _laneRoomStyle => GoogleFonts.plusJakartaSans(
  fontSize: 12,
  fontWeight: FontWeight.w600,
  height: 1.25,
  color: AppTheme.trialTealDeepText,
);

const double _laneRoomIcon = 13;
const double _laneRoomIconGap = 4;
const double _laneHoursGap = 2;

// A single room or the online mode under the name, and «Nessuna disponibilità».
final TextStyle _laneWhereStyle = GoogleFonts.plusJakartaSans(
  fontSize: 12,
  fontWeight: FontWeight.w600,
  height: 1.25,
);

final TextStyle _laneOfferStyle = GoogleFonts.plusJakartaSans(
  fontSize: 12,
  fontWeight: FontWeight.w600,
  height: 1.25,
);

const double _laneOfferIcon = 13;
const double _laneOfferIconGap = 4;

// The badge under a teacher who comes in for online lessons only, and the band beside it.
const double _onlineOnlyGap = 6;
const double _onlineOnlyBadgePadX = 7;
const double _onlineOnlyBadgePadY = 3;
const double _onlineOnlyBadgeBorder = 1.5;
const double _onlineOnlyBand = 4;

TextStyle get _onlineOnlyBadgeStyle => GoogleFonts.plusJakartaSans(
      fontSize: 10.5,
      fontWeight: FontWeight.w800,
      height: 1.25,
    );
const double _laneOfferIndent = _laneOfferIcon + _laneOfferIconGap;

// 4h 30m is the widest figure in this font; the icon says the mode.
final String _widestOffer = formatMinutes(4 * 60 + 30);

double _widestOfferWidth(BuildContext context)
{
  final painter = TextPainter(
    text: TextSpan(text: _widestOffer, style: DefaultTextStyle.of(context).style.merge(_laneOfferStyle)),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  );

  painter.layout();

  final width = painter.width;

  painter.dispose();

  // A few pixels spare: rounding must never cut the last letter.
  return width.ceilToDouble() + 2;
}

// The avatar with its ring, the gaps and the right padding around the header's text column.
double _laneChromeWidth(bool dense)
{
  return dense
      ? 2 * _denseHeaderGap + _MarkedAvatar._denseSize + 6
      : 2 * _headerGap + _MarkedAvatar._size + 6;
}

double _laneTextWidth(BuildContext context, bool dense) => timelineLeadingWidth(context) - _laneChromeWidth(dense);

// Whether the track is wider than the room beside the names, and so scrolls sideways.
bool timelineScrollsSideways(BuildContext context, TimelineMetrics metrics, double width)
{
  return metrics.trackWidth > width - timelineLeadingWidth(context) + 0.5;
}

// Name plus each room, wrapped whole, with its hours: a lane changing room grows to hold them.
// The name written whole, however many lines it takes, and what goes under it; a teacher
// who comes in for online lessons only has the badge under all that too.
double laneHeaderMinHeight(
  BuildContext context,
  CalendarLane lane,
  LaneRoomLabel? room, {
  required int bandStart,
  required int bandEnd,
  CalendarView view = CalendarView.byTeacher,
})
{
  final double plain = _plainLaneHeaderHeight(context, lane, room, bandStart: bandStart, bandEnd: bandEnd);

  if (view != CalendarView.byTeacher || !comesInForOnlineOnly(lane.lessons, lane.activities))
  {
    return plain;
  }

  final bool dense = AppBreakpoints.of(context).isDense;

  // One line, as drawn: when it does not fit it shrinks, which only lowers it.
  final painter = TextPainter(
    text: TextSpan(text: kOnlineOnlyBadge, style: DefaultTextStyle.of(context).style.merge(_onlineOnlyBadgeStyle)),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();

  final double badge = math.max(painter.height, _laneOfferIcon) + 2 * (_onlineOnlyBadgePadY + _onlineOnlyBadgeBorder);

  painter.dispose();

  final double avatar = dense ? _MarkedAvatar._denseSize : _MarkedAvatar._size;
  final double row = math.max(avatar, plain - 2 * kTimelineRowPadding - 4);

  return 2 * kTimelineRowPadding + row + _onlineOnlyGap + badge + 4;
}

double _plainLaneHeaderHeight(
  BuildContext context,
  CalendarLane lane,
  LaneRoomLabel? room, {
  required int bandStart,
  required int bandEnd,
})
{
  final ambient = DefaultTextStyle.of(context).style;
  final scaler = MediaQuery.textScalerOf(context);

  double tall(InlineSpan span, double width)
  {
    final painter = TextPainter(
      text: span,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    );

    painter.layout(maxWidth: width);

    final height = painter.height;

    painter.dispose();

    return height;
  }

  final bool dense = AppBreakpoints.of(context).isDense;
  final textWidth = _laneTextWidth(context, dense);

  var height = tall(
    TextSpan(text: lane.person.fullName, style: ambient.merge(dense ? _denseLaneNameStyle : _laneNameStyle)),
    textWidth,
  ) + 3;

  if (room == null)
  {
    final offered = [
      for (final mode in const [kPresenceMode, kOnlineMode])
        if (lane.spansIn(mode, bandStart, bandEnd).isNotEmpty) mode,
    ];

    if (offered.isEmpty)
    {
      return 2 * kTimelineRowPadding + height + tall(TextSpan(text: '0', style: ambient.merge(_laneWhereStyle)), textWidth) + 4;
    }

    final double offerLine = 2 + tall(TextSpan(text: formatMinutes(0), style: ambient.merge(_laneOfferStyle)), textWidth);

    return 2 * kTimelineRowPadding + height + offered.length * offerLine + 4;
  }

  if (!room.changesRoom)
  {
    final where = TextSpan(text: room.roomName ?? modeLabel(kOnlineMode), style: ambient.merge(_laneWhereStyle));

    return 2 * kTimelineRowPadding + height + tall(where, textWidth - _laneOfferIndent) + 4;
  }

  final indented = textWidth - _laneRoomIcon - _laneRoomIconGap;

  for (final stay in room.roomsInOrder)
  {
    height += tall(TextSpan(text: stay.name, style: ambient.merge(_laneRoomStyle)), indented) + _laneHoursGap;
  }

  // A few pixels spare: rounding must never clip the last line.
  return 2 * kTimelineRowPadding + height + 4;
}

class _LaneHeader extends StatelessWidget
{
  final CalendarLane lane;
  final int bandStart;
  final int bandEnd;

  final CalendarView view;

  final LaneRoomLabel? room;

  final ValueListenable<CarriedRequest?>? carried;

  final bool isExcluded;

  final VoidCallback? onToggleExcluded;

  // Beside the online-only badge while composing; a published band keeps the badge alone.
  final bool showsOnlineOnlyBand;

  final ValueListenable<CalendarSearch?>? search;

  // The name leads to the record; the face keeps the exclusion.
  final VoidCallback? onOpenPerson;

  const _LaneHeader({
    required this.lane,
    required this.bandStart,
    required this.bandEnd,
    this.view = CalendarView.byTeacher,
    this.room,
    this.carried,
    this.isExcluded = false,
    this.onToggleExcluded,
    this.showsOnlineOnlyBand = true,
    this.search,
    this.onOpenPerson,
  });

  ({bool preferred, bool avoided}) _standingFor(CalendarDragPayload? payload)
  {
    if (payload == null)
    {
      return (preferred: false, avoided: false);
    }

    final outline = dragOutline(payload);

    return (
      preferred: outline.preferred.contains(lane.personTaxCode),
      avoided: outline.avoided.contains(lane.personTaxCode),
    );
  }

  List<({String mode, int minutes})> get _offered
  {
    final offered = <({String mode, int minutes})>[];

    for (final mode in const [kPresenceMode, kOnlineMode])
    {
      final spans = lane.spansIn(mode, bandStart, bandEnd);

      if (spans.isEmpty)
      {
        continue;
      }

      offered.add((mode: mode, minutes: spans.fold<int>(0, (total, span) => total + span.$2 - span.$1)));
    }

    return offered;
  }

  bool get _comesForOnlineOnly => view == CalendarView.byTeacher && comesInForOnlineOnly(lane.lessons, lane.activities);

  Widget _buildOnlineOnlyBadge()
  {
    final Color accent = lessonAccent(kOnlineMode);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: _onlineOnlyBadgePadX, vertical: _onlineOnlyBadgePadY),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accent.withValues(alpha: 0.45), width: _onlineOnlyBadgeBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(lessonModeIcon(kOnlineMode), size: _laneOfferIcon, color: accent),
          const SizedBox(width: _laneOfferIconGap),
          // One line always: a narrow names column shrinks the words a little instead.
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(kOnlineOnlyBadge, maxLines: 1, style: _onlineOnlyBadgeStyle.copyWith(color: accent)),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final listenable = carried;

    final bool dense = AppBreakpoints.of(context).isDense;

    if (listenable == null)
    {
      return _buildHeader(const (preferred: false, avoided: false), dense);
    }

    return ValueListenableBuilder<CarriedRequest?>(
      valueListenable: listenable,
      builder: (context, carried, _) => _buildHeader(_standingFor(carried?.payload), dense, carried: carried),
    );
  }

  // Each room written whole, its hours and shield under it; laneHeaderMinHeight measures the same.
  // Every room, written whole, without hours: each lesson already says its own.
  List<Widget> _buildRooms(LaneRoomLabel room)
  {
    return [
      for (final stay in room.roomsInOrder)
        Padding(
          padding: const EdgeInsets.only(bottom: _laneHoursGap),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: stay.supervised
                    ? const _SupervisorShield()
                    : Icon(Icons.meeting_room_outlined, size: _laneRoomIcon, color: AppTheme.trialTealDeepText),
              ),
              const SizedBox(width: _laneRoomIconGap),
              Expanded(child: Text(stay.name, style: _laneRoomStyle)),
            ],
          ),
        ),
    ];
  }

  List<Widget> _buildWhere(LaneRoomLabel room)
  {
    if (room.changesRoom)
    {
      return _buildRooms(room);
    }

    final name = room.roomName;
    final atHome = name == null;

    final accent = atHome ? lessonAccent(kOnlineMode) : AppTheme.presenceAccentText;

    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: !atHome && room.isSupervisor
                ? const _SupervisorShield()
                : Icon(
                    atHome ? lessonModeIcon(kOnlineMode) : Icons.meeting_room_outlined,
                    size: 13,
                    color: accent,
                  ),
          ),
          const SizedBox(width: 4),
          // Written whole, as the name: the row grows to hold it.
          Flexible(
            child: WholeWords(
              child: Text(
                name ?? modeLabel(kOnlineMode),
                style: _laneWhereStyle.copyWith(color: accent),
              ),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _buildName(bool dense)
  {
    final TextStyle style = dense ? _denseLaneNameStyle : _laneNameStyle;
    final String name = lane.person.fullName;
    final VoidCallback? open = onOpenPerson;

    // Right around the Text: the link's boxes in between would hide the paragraph from them.
    Widget write(TextStyle style) => WholeWords(child: DescenderRoom(child: Text(name, style: style)));

    return open == null ? write(style) : AppTextLink(text: name, style: style, onTap: open, write: write);
  }

  Widget _buildHeader(({bool preferred, bool avoided}) standing, bool dense, {CarriedRequest? carried})
  {
    final double gap = dense ? _denseHeaderGap : _headerGap;

    final Widget row = Row(
      children: [
        _MarkedAvatar(
          person: lane.person,
          standing: standing,
          feminine: carried?.femaleTaxCodes.contains(lane.personTaxCode) ?? false,
          femalePupil: carried?.femalePupils ?? false,
          isExcluded: isExcluded,
          onToggleExcluded: onToggleExcluded,
          size: dense ? _MarkedAvatar._denseSize : _MarkedAvatar._size,
          search: search,
        ),
        SizedBox(width: gap),
        Expanded(
          child: AnimatedOpacity(
            duration: kExcludedLaneFade,
            curve: kExcludedLaneCurve,
            opacity: isExcluded ? kExcludedLaneOpacity : 1,
            // Clipped: while its row grows to new content the header briefly keeps the old height.
            child: UnconstrainedBox(
            constrainedAxis: Axis.horizontal,
            alignment: Alignment.centerLeft,
            clipBehavior: Clip.hardEdge,
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildName(dense),
              const SizedBox(height: 3),
              if (room != null)
                ..._buildWhere(room!)
              else if (_offered.isEmpty)
                Text(
                  whenNothingLabel(view),
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                    color: AppTheme.trialMutedText,
                  ),
                )
              else
                for (final offer in _offered)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(
                      children: [
                        Icon(lessonModeIcon(offer.mode), size: _laneOfferIcon, color: lessonAccent(offer.mode)),
                        const SizedBox(width: _laneOfferIconGap),
                        Flexible(
                          child: DescenderRoom(
                            child: Text(
                              formatMinutes(offer.minutes),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: _laneOfferStyle.copyWith(color: lessonAccent(offer.mode)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            ),
          ),
        ),
      ],
    );

    if (!_comesForOnlineOnly)
    {
      return Padding(padding: EdgeInsets.only(right: gap), child: row);
    }

    // laneHeaderMinHeight measures the badge under the row the same way.
    return Stack(
      children: [
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: EdgeInsets.only(right: gap), child: row),
            const SizedBox(height: _onlineOnlyGap),
            Padding(
              padding: const EdgeInsets.only(left: 2 * _onlineOnlyBand, right: _onlineOnlyBand),
              child: _buildOnlineOnlyBadge(),
            ),
          ],
        ),
        if (showsOnlineOnlyBand)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: _onlineOnlyBand,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: lessonAccent(kOnlineMode),
                borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)),
              ),
            ),
          ),
      ],
    );
  }
}

// A room the teacher answers for wears the shield in place of the door.
class _SupervisorShield extends StatelessWidget
{
  const _SupervisorShield();

  @override
  Widget build(BuildContext context)
  {
    return AppTooltip(
      message: kSupervisorLabel,
      decoration: AppTheme.tooltipDecoration,
      textStyle: AppTheme.tooltipTextStyle,
      child: Icon(Icons.shield_rounded, size: _laneRoomIcon, color: kSupervisorColor),
    );
  }
}

typedef Placed<T> = ({T item, double left, double width, double top});

typedef PlacedLesson = Placed<LessonItem>;

typedef PlacedActivity = Placed<ScheduledActivity>;

const Duration _blockArrival = Duration(milliseconds: 220);
const Duration _blockDeparture = Duration(milliseconds: 200);
const Duration _blockTravel = Duration(milliseconds: 200);

class _LaneBlocks<T> extends StatefulWidget
{
  final List<Placed<T>> placed;

  final int Function(T item) idOf;

  final Widget Function(Placed<T> placed) builder;

  final int? thrownAway;

  final double blockHeight;

  const _LaneBlocks({
    super.key,
    required this.placed,
    required this.idOf,
    required this.builder,
    required this.blockHeight,
    this.thrownAway,
  });

  @override
  State<_LaneBlocks<T>> createState() => _LaneBlocksState<T>();
}

class _LaneBlocksState<T> extends State<_LaneBlocks<T>>
{
  final Map<int, ({Placed<T> placed, double from})> _leaving = {};

  final Set<int> _arriving = {};

  @override
  void didUpdateWidget(_LaneBlocks<T> oldWidget)
  {
    super.didUpdateWidget(oldWidget);

    final was = {for (final entry in oldWidget.placed) widget.idOf(entry.item): entry};
    final now = {for (final entry in widget.placed) widget.idOf(entry.item): entry};

    final gone = [for (final id in was.keys) if (!now.containsKey(id)) id];

    for (final id in now.keys)
    {
      _leaving.remove(id);

      if (was.containsKey(id))
      {
        continue;
      }

      final replaced = gone.where((other) => _isSameRectangle(was[other]!, now[id]!)).firstOrNull;

      if (replaced != null)
      {
        gone.remove(replaced);

        continue;
      }

      _arriving.add(id);
    }

    for (final id in gone)
    {
      _leaving[id] = (
        placed: was[id]!,
        from: id == widget.thrownAway ? kLeftBehindOpacity : 1.0,
      );
    }

    _arriving.removeWhere((id) => !now.containsKey(id));
  }

  static bool _isSameRectangle(Placed<Object?> a, Placed<Object?> b)
  {
    return a.left == b.left && a.width == b.width && a.top == b.top;
  }

  Widget _buildStanding(Placed<T> placed)
  {
    final id = widget.idOf(placed.item);

    return AnimatedPositioned(
      key: ValueKey(id),
      duration: _blockTravel,
      curve: Curves.easeOutCubic,
      left: placed.left,
      width: placed.width,
      top: placed.top,
      height: widget.blockHeight,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: _arriving.contains(id) ? 0 : 1, end: 1),
        duration: _blockArrival,
        curve: Curves.easeOut,
        builder: _fade,
        child: widget.builder(placed),
      ),
    );
  }

  Widget _buildLeaving(Placed<T> placed, double from)
  {
    return Positioned(
      key: ValueKey('leaving-${widget.idOf(placed.item)}'),
      left: placed.left,
      width: placed.width,
      top: placed.top,
      height: widget.blockHeight,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: from, end: 0.0),
          duration: _blockDeparture,
          curve: Curves.easeIn,
          onEnd: () => setState(() => _leaving.remove(widget.idOf(placed.item))),
          builder: _fade,
          child: widget.builder(placed),
        ),
      ),
    );
  }

  static Widget _fade(BuildContext context, double value, Widget? child)
  {
    return Opacity(opacity: value, child: child);
  }

  @override
  Widget build(BuildContext context)
  {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final entry in _leaving.values) _buildLeaving(entry.placed, entry.from),
        for (final placed in widget.placed)
          if (_arriving.contains(widget.idOf(placed.item))) _buildStanding(placed),
        for (final placed in widget.placed)
          if (!_arriving.contains(widget.idOf(placed.item))) _buildStanding(placed),
      ],
    );
  }
}

class CalendarTimeline extends StatefulWidget
{
  final List<CalendarLane> lanes;
  final TimelineMetrics metrics;

  final CalendarView view;

  final bool isComposing;

  final List<MinistrySubjectItem> ministrySubjects;
  final int bandStart;
  final int bandEnd;

  final Map<int, int> subLaneOf;

  final Set<int> warnedLessonIds;

  final Set<int> preferredLessonIds;

  final Set<int> pastLessonIds;

  final Map<int, double> elapsedLessons;

  // Published: each row's block height, taller where a long line wraps.
  final List<double>? blockHeights;

  final Map<String, LaneRoomLabel> roomByTeacher;

  final Set<String> excludedTeachers;

  final void Function(CalendarLane lane, {required bool excluded})? onExcludedChanged;

  final int? nowMinutes;

  final void Function(LessonItem lesson)? onLessonTap;

  final void Function(ActivityItem activity)? onActivityTap;

  // [window]: the timeline's ends, which a carried block is squeezed against.
  final LessonPlacement Function(CalendarDragPayload payload, String teacherTaxCode, int startMinutes, (int, int) window)? onPlan;

  final Future<void> Function(CalendarDragPayload payload, LessonPlacement placement)? onDrop;

  final LessonPlacement Function(LessonItem lesson, int startMinutes, int endMinutes)? onPlanResize;

  final LessonPlacement Function(ScheduledActivity scheduled, int startMinutes, int endMinutes)?
      onPlanActivityResize;

  // [insertAnyway] is given when only the teacher's missing competence stands in the way.
  final void Function(String refusal, {VoidCallback? insertAnyway})? onRefused;

  final ValueListenable<CarriedRequest?>? carried;

  final void Function(LessonItem lesson)? onDroppedOutside;

  final void Function(ActivityItem activity)? onActivityDroppedOutside;

  final void Function(CalendarDragPayload? payload)? onDragChanged;

  final ValueNotifier<CarriedPlacement>? carriedAt;

  final ScrollController? scrollController;

  // Given by a host that draws the sideways bar along its own view; the track then draws none.
  final ScrollController? sidewaysController;

  // A lesson held still under the pointer opens these.
  final WidgetBuilder? Function(LessonItem lesson)? lessonDetails;
  final GlobalKey? viewportKey;

  // Composing: where each lesson too narrow for its words writes them, under its row.
  final Map<String, Map<int, CaptionSpot>> captions;

  // What the search finds lights up, the rest steps back.
  final ValueListenable<CalendarSearch?>? search;

  // A row's name leads to that person's record.
  final void Function(CalendarLane lane)? onOpenPerson;

  const CalendarTimeline({
    super.key,
    required this.lanes,
    required this.metrics,
    required this.bandStart,
    required this.bandEnd,
    this.view = CalendarView.byTeacher,
    this.isComposing = false,
    this.ministrySubjects = const [],
    this.subLaneOf = const {},
    this.warnedLessonIds = const {},
    this.preferredLessonIds = const {},
    this.pastLessonIds = const {},
    this.elapsedLessons = const {},
    this.blockHeights,
    this.roomByTeacher = const {},
    this.excludedTeachers = const {},
    this.onExcludedChanged,
    this.nowMinutes,
    this.onLessonTap,
    this.onActivityTap,
    this.onPlan,
    this.onPlanResize,
    this.onPlanActivityResize,
    this.onDrop,
    this.onRefused,
    this.carried,
    this.onDroppedOutside,
    this.onActivityDroppedOutside,
    this.onDragChanged,
    this.carriedAt,
    this.scrollController,
    this.sidewaysController,
    this.lessonDetails,
    this.viewportKey,
    this.captions = const {},
    this.search,
    this.onOpenPerson,
  });

  @override
  State<CalendarTimeline> createState() => _CalendarTimelineState();
}

class _CalendarTimelineState extends State<CalendarTimeline>
{
  final GlobalKey _trackKey = GlobalKey();

  final ValueNotifier<_GhostPreview?> _preview = ValueNotifier(null);

  int _ghostEpoch = 0;

  void _setPreview(_GhostPreview? preview)
  {
    if (preview != null && _preview.value == null)
    {
      _ghostEpoch++;
    }

    _preview.value = preview;
  }

  _TimelineAutoScroller? _autoScroller;

  final ValueNotifier<CarriedPlacement> _ownCarriedAt = ValueNotifier(CarriedPlacement.idle);

  ValueNotifier<CarriedPlacement> get _carriedAt => widget.carriedAt ?? _ownCarriedAt;

  CalendarDragPayload? _carried;
  Offset? _lastPointer;

  int? _thrownAway;

  int? _thrownAwayActivity;

  (int, int)? _lastPlanned;

  final ValueNotifier<int?> _litLesson = ValueNotifier(null);

  final ScrollController _sideways = ScrollController();

  @override
  void initState()
  {
    super.initState();
    _attachAutoScroller();
  }

  @override
  void didUpdateWidget(CalendarTimeline oldWidget)
  {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.scrollController != widget.scrollController ||
        (oldWidget.onPlan == null) != (widget.onPlan == null))
    {
      _autoScroller?.stop();
      _attachAutoScroller();
    }
  }

  bool get _isReadOnly => widget.onPlan == null;

  void _attachAutoScroller()
  {
    final controller = widget.scrollController;

    _autoScroller = controller == null || _isReadOnly
        ? null
        : _TimelineAutoScroller(controller: controller, onTick: _replayLastPointer);
  }

  void _replayLastPointer()
  {
    final payload = _carried;
    final pointer = _lastPointer;

    if (payload == null || pointer == null)
    {
      return;
    }

    _lastPlanned = null;

    _showPlacement(_planAt(payload, pointer));
  }

  void _showPlacement(LessonPlacement? placement)
  {
    if (placement?.signature != _preview.value?.placement.signature)
    {
      _setPreview(placement == null ? null : _GhostPreview(placement));
    }

    final lane = placement == null
        ? null
        : lanes.where((row) => row.personTaxCode == placement.teacherTaxCode).firstOrNull;

    _carriedAt.value = CarriedPlacement(
      span: placement == null ? null : (placement.startMinutes, placement.endMinutes),
      refusal: placement?.refusal,
      alongside: lane != null && placement != null && _wouldRunAlongside(lane, placement),
      kind: placement?.kind,
    );
  }

  void _endDrag()
  {
    _autoScroller?.stop();
    _carried = null;
    _lastPointer = null;
    _lastPlanned = null;
    _setPreview(null);
    _carriedAt.value = CarriedPlacement.idle;
  }

  @override
  void dispose()
  {
    _autoScroller?.stop();
    _preview.dispose();
    _ownCarriedAt.dispose();
    _litLesson.dispose();
    _sideways.dispose();
    super.dispose();
  }

  TimelineMetrics get metrics => widget.metrics;

  List<CalendarLane> get lanes => widget.lanes;

  int get bandStart => widget.bandStart;

  int get bandEnd => widget.bandEnd;

  RenderBox? get _trackBox => _trackKey.currentContext?.findRenderObject() as RenderBox?;

  LessonPlacement? _planAt(CalendarDragPayload payload, Offset globalPosition)
  {
    final plan = widget.onPlan;
    final box = _trackBox;

    if (plan == null || box == null)
    {
      return null;
    }

    final local = box.globalToLocal(globalPosition);
    final row = metrics.rowAt(local.dy);

    if (row == null)
    {
      return null;
    }

    return plan(
      payload,
      lanes[row].personTaxCode,
      _startAt(payload, local.dx),
      (metrics.windowStartMinutes, metrics.windowEndMinutes),
    );
  }

  // A block already on the timeline may be pushed over one of its ends, to be squeezed against it.
  int _startAt(CalendarDragPayload payload, double x)
  {
    final bool placed = payload is LessonDragPayload || (payload is ActivityDragPayload && payload.isAssigned);

    return placed ? metrics.reachedMinutesAt(x) : metrics.snappedMinutesAt(x);
  }

  void _onEdgeDrag(LessonItem lesson, bool isLeftEdge, Offset globalPosition)
  {
    final resize = widget.onPlanResize;
    final box = _trackBox;

    if (resize == null || box == null)
    {
      return;
    }

    final minute = metrics.snappedMinutesAt(box.globalToLocal(globalPosition).dx);

    _showPlacement(isLeftEdge
        ? resize(lesson, minute, lesson.endMinutes)
        : resize(lesson, lesson.startMinutes, minute));
  }

  void _onActivityEdgeDrag(ScheduledActivity scheduled, bool isLeftEdge, Offset globalPosition)
  {
    final resize = widget.onPlanActivityResize;
    final box = _trackBox;

    if (resize == null || box == null)
    {
      return;
    }

    final minute = metrics.snappedMinutesAt(box.globalToLocal(globalPosition).dx);

    _showPlacement(isLeftEdge
        ? resize(scheduled, minute, scheduled.endMinutes)
        : resize(scheduled, scheduled.startMinutes, minute));
  }

  void _onEdgeDragEnd()
  {
    final placement = _preview.value?.placement;
    _setPreview(null);

    if (placement == null)
    {
      _carriedAt.value = CarriedPlacement.idle;

      return;
    }

    final resized = lanes
        .expand((lane) => lane.lessons)
        .where((lesson) => lesson.id == placement.lessonId)
        .firstOrNull;

    if (!placement.isValid)
    {
      widget.onRefused?.call(
        placement.refusal ?? kTooShortRefusal,
        insertAnyway: resized == null ? null : _insertAnyway(LessonDragPayload(lesson: resized), placement),
      );
      _carriedAt.value = CarriedPlacement.idle;

      return;
    }

    _carriedAt.value = CarriedPlacement.idle;

    final activityId = placement.activityId;

    if (activityId != null)
    {
      final scheduled = lanes
          .expand((lane) => lane.activities)
          .where((row) => row.id == activityId)
          .firstOrNull;

      if (scheduled != null)
      {
        widget.onDrop?.call(ActivityDragPayload.of(scheduled.activity), placement);
      }

      return;
    }

    if (resized != null)
    {
      widget.onDrop?.call(LessonDragPayload(lesson: resized), placement);
    }
  }

  VoidCallback? _insertAnyway(CalendarDragPayload payload, LessonPlacement placement)
  {
    final drop = widget.onDrop;

    if (drop == null || !placement.lacksCompetence)
    {
      return null;
    }

    return () => drop(payload, placement.waivingCompetence());
  }

  void _onMove(DragTargetDetails<CalendarDragPayload> details)
  {
    _carried = details.data;
    _lastPointer = details.offset;

    if (_hasMovedToNewSlot(details.data, details.offset))
    {
      _showPlacement(_planAt(details.data, details.offset));
    }

    final viewport = _viewportBox;

    if (viewport != null)
    {
      final local = viewport.globalToLocal(details.offset);

      _autoScroller?.update(
        distanceToTop: local.dy,
        distanceToBottom: viewport.size.height - local.dy,
      );
    }
  }

  RenderBox? get _viewportBox => widget.viewportKey?.currentContext?.findRenderObject() as RenderBox?;

  bool _hasMovedToNewSlot(CalendarDragPayload payload, Offset globalPosition)
  {
    final box = _trackBox;

    if (box == null)
    {
      return true;
    }

    final local = box.globalToLocal(globalPosition);
    final row = metrics.rowAt(local.dy);

    if (row == null)
    {
      _lastPlanned = null;

      return true;
    }

    final slot = (row, _startAt(payload, local.dx));

    if (slot == _lastPlanned)
    {
      return false;
    }

    _lastPlanned = slot;

    return true;
  }

  Future<void> _onAccept(DragTargetDetails<CalendarDragPayload> details) async
  {
    final placement = _planAt(details.data, details.offset) ?? _preview.value?.placement;

    _autoScroller?.stop();
    _carried = null;
    _lastPointer = null;
    _lastPlanned = null;

    if (placement == null)
    {
      _setPreview(null);
      _carriedAt.value = CarriedPlacement.idle;

      return;
    }

    if (!placement.isValid)
    {
      _setPreview(null);
      widget.onRefused?.call(
        placement.refusal ??
            outsideAvailabilityRefusal(
              feminine: widget.carried?.value?.femaleTaxCodes.contains(placement.teacherTaxCode) ?? false,
            ),
        insertAnyway: _insertAnyway(details.data, placement),
      );
      _carriedAt.value = CarriedPlacement.idle;

      return;
    }

    _carriedAt.value = CarriedPlacement.idle;

    final needsGhost = placement.kind == LessonPlacementKind.create;

    _setPreview(needsGhost ? _GhostPreview(placement, isSaving: true) : null);

    await widget.onDrop?.call(details.data, placement);

    if (mounted)
    {
      _setPreview(null);
    }
  }

  List<Widget> _laneBackground(CalendarLane lane, double rowHeight, _DragOutline? outline, Set<String> competent)
  {
    final layers = <Widget>[];

    if (_isReadOnly)
    {
      return layers;
    }

    final presence = lane.spansIn(kPresenceMode, bandStart, bandEnd);
    final online = lane.spansIn(kOnlineMode, bandStart, bandEnd);

    final bool carrying = outline != null && outline.dims;

    // While something is carried every stretch dims, and only where it can land lights up.
    final StretchReach under = carrying ? StretchReach.closed : StretchReach.idle;

    // What the stretch shares with the pupil's hours, long enough for the lesson, under a teacher who can teach it.
    List<(int, int)> landings(String mode, (int, int) span)
    {
      final carried = outline;

      if (carried == null || !competent.contains(lane.personTaxCode))
      {
        return const [];
      }

      if (mode == kOnlineMode && carried.mode != kOnlineMode)
      {
        return const [];
      }

      return [
        for (final shared in intersectWindows([span], carried.windows))
          if (shared.$2 - shared.$1 >= carried.shortest) shared,
      ];
    }

    final inset = kTimelineRowPadding - kStretchBleed;

    Widget placed((int, int) span, Widget child)
    {
      return Positioned(
        left: metrics.xOf(span.$1),
        width: metrics.widthOf(span.$1, span.$2),
        top: inset,
        height: rowHeight - 2 * inset,
        child: child,
      );
    }

    for (final span in presence)
    {
      layers.add(placed(span, CalendarAvailabilityStretch(mode: kPresenceMode, reach: under)));

      for (final landing in landings(kPresenceMode, span))
      {
        layers.add(placed(landing, const _Lit(child: CalendarAvailabilityStretch(mode: kPresenceMode, reach: StretchReach.open))));
      }
    }

    // Online is hatched over the hours the teacher is also in the building, in full where only online.
    void addOnline((int, int) span, Widget Function(bool alsoPresent) stretch)
    {
      final both = intersectWindows([span], presence);

      for (final alone in subtractSpans([span], both))
      {
        layers.add(placed(alone, stretch(false)));
      }

      for (final shared in both)
      {
        layers.add(placed(shared, stretch(true)));
      }
    }

    for (final span in online)
    {
      addOnline(
        span,
        (alsoPresent) => alsoPresent
            ? _OnlineAlsoHatch(reach: under)
            : CalendarAvailabilityStretch(mode: kOnlineMode, reach: under),
      );

      // Landings over the whole stretch first: one across both kinds of hour keeps its length.
      for (final landing in landings(kOnlineMode, span))
      {
        addOnline(
          landing,
          (alsoPresent) => _Lit(
            child: alsoPresent
                ? const _OnlineAlsoHatch(reach: StretchReach.open)
                : const CalendarAvailabilityStretch(mode: kOnlineMode, reach: StretchReach.open),
          ),
        );
      }
    }

    return layers;
  }

  Widget _buildBackgroundLayer()
  {
    final listenable = widget.carried;

    if (listenable == null)
    {
      return _backgroundStack(null, const {});
    }

    return ValueListenableBuilder<CarriedRequest?>(
      valueListenable: listenable,
      builder: (context, carried, _) => _backgroundStack(
        carried == null ? null : _outlineOf(carried),
        carried?.competentTeachers ?? const {},
      ),
    );
  }

  _DragOutline _outlineOf(CarriedRequest carried)
  {
    final outline = dragOutline(carried.payload);

    return (
      windows: carried.windows,
      dims: carried.payload is! ActivityDragPayload,
      mode: outline.mode,
      preferred: outline.preferred,
      avoided: outline.avoided,
      shortest: outline.shortest,
    );
  }

  Widget _backgroundStack(_DragOutline? outline, Set<String> competent)
  {
    return Positioned.fill(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: Stack(
            children: [
              for (var index = 0; index < lanes.length; index++)
                _buildRowLayer(
                  index,
                  key: ValueKey('offered-${lanes[index].personTaxCode}'),
                  child: Stack(
                    children: _laneBackground(lanes[index], _bandHeight(index), outline, competent),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // A row taller than its blocks (a long name, the rooms, the online-only badge) stretches
  // them to fill its band.
  double _blockHeightOf(int row)
  {
    final double usual = widget.blockHeights?[row] ??
        lessonBlockHeight(widget.view, composing: widget.isComposing, dense: AppBreakpoints.of(context).isDense);
    final int used = lanes[row].lessons.fold(1, (most, lesson) => math.max(most, (widget.subLaneOf[lesson.id] ?? 0) + 1));
    final double filling = (_bandHeight(row) - 2 * kTimelineRowPadding - (used - 1) * kTimelineSubLaneGap) / used;

    return math.max(usual, filling);
  }

  double _topOfSubLane(int row, int subLane)
  {
    return kTimelineRowPadding + subLane * (_blockHeightOf(row) + kTimelineSubLaneGap);
  }

  int _captionLines(CalendarLane lane) => captionLinesOf(widget.captions[lane.personTaxCode]);

  // The row without its captions: blocks, stretches and the ghost stay inside it.
  double _bandHeight(int index)
  {
    return metrics.heightOfRow(index) - captionsExtent(_captionLines(lanes[index]));
  }

  bool _hasCaption(LessonItem lesson)
  {
    return widget.captions.values.any((spots) => spots.containsKey(lesson.id));
  }

  void _light(LessonItem lesson, bool isLit)
  {
    if (isLit)
    {
      _litLesson.value = lesson.id;
    }
    else if (_litLesson.value == lesson.id)
    {
      _litLesson.value = null;
    }
  }

  VoidCallback? _tapOf(LessonItem lesson)
  {
    final tap = widget.onLessonTap;

    return tap == null || lesson.isProvisional ? null : () => tap(lesson);
  }

  Widget _buildCaptions(int index)
  {
    final lane = lanes[index];
    final spots = widget.captions[lane.personTaxCode] ?? const {};
    final top = _bandHeight(index) - kTimelineRowPadding + kCaptionGap;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final lesson in lane.lessons)
          if (spots[lesson.id] case final spot?)
            AnimatedPositioned(
              key: ValueKey(lesson.id),
              duration: _blockTravel,
              curve: Curves.easeOutCubic,
              left: spot.left,
              top: top + spot.line * kCaptionLineHeight,
              child: LessonCaption(
                lesson: lesson,
                spot: spot,
                ministrySubjects: widget.ministrySubjects,
                litLesson: _litLesson,
                onHover: (isLit) => _light(lesson, isLit),
                onTap: _tapOf(lesson),
                search: widget.search,
              ),
            ),
      ],
    );
  }

  List<PlacedLesson> _lanePlacements(int row)
  {
    final lane = lanes[row];

    return [
      for (final lesson in lane.lessons)
        (
          item: lesson,
          left: metrics.xOf(lesson.startMinutes),
          width: metrics.widthOf(lesson.startMinutes, lesson.endMinutes),
          top: _topOfSubLane(row, widget.subLaneOf[lesson.id] ?? 0),
        ),
    ];
  }

  // Sub-lane 0 is always free at an activity's hours: nothing can be written over it.
  List<PlacedActivity> _laneActivities(int row)
  {
    final lane = lanes[row];

    return [
      for (final activity in lane.activities)
        (
          item: activity,
          left: metrics.xOf(activity.startMinutes),
          width: metrics.widthOf(activity.startMinutes, activity.endMinutes),
          top: _topOfSubLane(row, 0),
        ),
    ];
  }

  Widget _buildActivityBlock(PlacedActivity placed)
  {
    final scheduled = placed.item;

    return CalendarActivityBlock(
      scheduled: scheduled,
      width: placed.width,
      onTap: widget.onActivityTap == null ? null : () => widget.onActivityTap!(scheduled.activity),
      isMovable: !scheduled.isLocked && widget.onPlan != null,
      carriedAt: _carriedAt,
      onDragChanged: (payload)
      {
        if (payload != null)
        {
          _thrownAwayActivity = null;
        }

        widget.onDragChanged?.call(payload);
      },
      onDroppedOutside: widget.onActivityDroppedOutside == null
          ? null
          : ()
            {
              _carriedAt.value = CarriedPlacement.idle;
              _thrownAwayActivity = scheduled.id;
              widget.onActivityDroppedOutside!(scheduled.activity);
            },
      onEdgeDrag: widget.onPlanActivityResize == null
          ? null
          : (isLeftEdge, position) => _onActivityEdgeDrag(scheduled, isLeftEdge, position),
      onEdgeDragEnd: _onEdgeDragEnd,
      search: widget.search,
    );
  }

  // Where the now line crosses the card, which the scale may not reach evenly.
  double? _elapsedOf(LessonItem lesson)
  {
    final share = widget.elapsedLessons[lesson.id];
    final now = widget.nowMinutes;

    if (share == null || now == null)
    {
      return share;
    }

    return cardShare(
      nowLineX(metrics, now),
      metrics.xOf(lesson.startMinutes) + kBlockSideGap,
      metrics.xOf(lesson.endMinutes) - kBlockSideGap,
    );
  }

  Widget _buildLessonBlock(PlacedLesson placed)
  {
    final lesson = placed.item;
    final WidgetBuilder? details = lesson.isProvisional ? null : widget.lessonDetails?.call(lesson);

    final Widget block = CalendarLessonBlock(
      lesson: lesson,
      width: placed.width,
      hasWarning: widget.warnedLessonIds.contains(lesson.id),
      isPreferred: widget.preferredLessonIds.contains(lesson.id),
      isPast: widget.pastLessonIds.contains(lesson.id),
      elapsed: _elapsedOf(lesson),
      view: widget.view,
      ministrySubjects: widget.ministrySubjects,
      onTap: _tapOf(lesson),
      isMovable: !lesson.isLocked && !lesson.isProvisional && widget.onPlan != null,
      isComposing: widget.isComposing,
      hasCaption: _hasCaption(lesson),
      showsDetails: details != null,
      showsRoom: !widget.isComposing &&
          widget.view == CalendarView.byTeacher &&
          (widget.roomByTeacher[lesson.teacherTaxCode]?.changesRoom ?? false),
      litLesson: _litLesson,
      onHover: (isLit) => _light(lesson, isLit),
      search: widget.search,
      carriedAt: _carriedAt,
      onDragChanged: (payload)
      {
        if (payload != null)
        {
          _thrownAway = null;
        }

        widget.onDragChanged?.call(payload);
      },
      onDroppedOutside: widget.onDroppedOutside == null
          ? null
          : ()
            {
              _carriedAt.value = CarriedPlacement.idle;
              _thrownAway = lesson.id;
              widget.onDroppedOutside!(lesson);
            },
      onEdgeDrag: widget.onPlanResize == null
          ? null
          : (isLeftEdge, position) => _onEdgeDrag(lesson, isLeftEdge, position),
      onEdgeDragEnd: _onEdgeDragEnd,
    );

    return details == null
        ? block
        : CalendarDetailsHover(details: details, child: block);
  }

  int _ghostSubLane(CalendarLane lane, LessonPlacement placement)
  {
    final taken = <int>{};

    // Activities always occupy sub-lane 0.
    for (final activity in lane.activities)
    {
      if (activity.id != placement.activityId &&
          spansOverlap(placement.startMinutes, placement.endMinutes, activity.startMinutes, activity.endMinutes))
      {
        taken.add(0);
      }
    }

    for (final lesson in lane.lessons)
    {
      if (lesson.id == placement.lessonId || lesson.id == placement.deleteLessonId)
      {
        continue;
      }

      if (spansOverlap(placement.startMinutes, placement.endMinutes, lesson.startMinutes, lesson.endMinutes))
      {
        taken.add(widget.subLaneOf[lesson.id] ?? 0);
      }
    }

    var subLane = 0;

    while (taken.contains(subLane))
    {
      subLane++;
    }

    return subLane;
  }

  bool _liesOnAnHour(CalendarLane lane, LessonPlacement placement)
  {
    final carried = _carried;

    final leaving = switch (carried)
    {
      LessonDragPayload(:final lesson) => lesson.id,
      _ => placement.kind == LessonPlacementKind.resize ? placement.lessonId : null,
    };

    for (final lesson in lane.lessons)
    {
      if (lesson.id == leaving)
      {
        continue;
      }

      if (spansOverlap(placement.startMinutes, placement.endMinutes, lesson.startMinutes, lesson.endMinutes))
      {
        return true;
      }
    }

    for (final activity in lane.activities)
    {
      if (activity.id != placement.activityId &&
          spansOverlap(placement.startMinutes, placement.endMinutes, activity.startMinutes, activity.endMinutes))
      {
        return true;
      }
    }

    return false;
  }

  // Lessons only: overlapping an activity is refused elsewhere, not flagged here.
  bool _wouldRunAlongside(CalendarLane lane, LessonPlacement placement)
  {
    for (final lesson in lane.lessons)
    {
      if (lesson.id == placement.lessonId || lesson.id == placement.deleteLessonId)
      {
        continue;
      }

      if (spansOverlap(placement.startMinutes, placement.endMinutes, lesson.startMinutes, lesson.endMinutes))
      {
        return true;
      }
    }

    return false;
  }

  String? _ghostLabel(LessonPlacement placement)
  {
    if (_carried != null)
    {
      return null;
    }

    return '${formatTimeRange(
      timeOfDayFromMinutes(placement.startMinutes),
      timeOfDayFromMinutes(placement.endMinutes),
    )} (${formatMinutes(placement.minutes)})';
  }

  double _ghostTop(int row, int subLane)
  {
    final floor = _bandHeight(row) - kTimelineRowPadding - _blockHeightOf(row);

    return math.min(_topOfSubLane(row, subLane), math.max(kTimelineRowPadding, floor));
  }

  bool _hourIsDrawnFor(LessonPlacement placement)
  {
    for (final lane in lanes)
    {
      if (lane.personTaxCode != placement.teacherTaxCode)
      {
        continue;
      }

      for (final lesson in lane.lessons)
      {
        if (lesson.startMinutes == placement.startMinutes && lesson.endMinutes == placement.endMinutes)
        {
          return true;
        }
      }

      for (final activity in lane.activities)
      {
        if (activity.startMinutes == placement.startMinutes && activity.endMinutes == placement.endMinutes)
        {
          return true;
        }
      }
    }

    return false;
  }

  Widget _buildGhostLayer()
  {
    return Positioned.fill(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: ValueListenableBuilder<_GhostPreview?>(
          valueListenable: _preview,
          builder: (context, preview, _)
          {
            if (preview == null || (preview.isSaving && _hourIsDrawnFor(preview.placement)))
            {
              return const SizedBox.shrink();
            }

            final placement = preview.placement;

            final row = lanes.indexWhere((lane) => lane.personTaxCode == placement.teacherTaxCode);

            if (row < 0)
            {
              return const SizedBox.shrink();
            }

            final covers = _liesOnAnHour(lanes[row], placement);

            return Stack(
              children: [
                AnimatedPositioned(
                  key: ValueKey(_ghostEpoch),
                  duration: kDragAnswerDuration,
                  curve: Curves.easeOutCubic,
                  left: metrics.xOf(placement.startMinutes),
                  width: metrics.widthOf(placement.startMinutes, placement.endMinutes),
                  top: metrics.topOfRow(row) + _ghostTop(row, _ghostSubLane(lanes[row], placement)),
                  height: _blockHeightOf(row),
                  child: CalendarGhostBlock(
                    label: preview.isSaving ? tr('Salvataggio…', 'Saving…') : _ghostLabel(placement),
                    width: metrics.widthOf(placement.startMinutes, placement.endMinutes),
                    isSaving: preview.isSaving,
                    isAlongside: covers,
                    isRefused: placement.refusal != null,
                  ),
                ),
              ],
            );
          },
          ),
        ),
      ),
    );
  }

  bool _isExcluded(CalendarLane lane)
  {
    return widget.excludedTeachers.contains(lane.personTaxCode);
  }

  Widget _buildRowLayer(
    int index, {
    required Key key,
    required Widget child,
    // The name column handles its own fading, so the exclusion control stays legible.
    bool fades = true,
  })
  {
    return AnimatedPositioned(
      key: key,
      duration: kExcludedLaneTravel,
      curve: kExcludedLaneCurve,
      top: metrics.topOfRow(index),
      left: 0,
      right: 0,
      height: metrics.heightOfRow(index),
      child: fades
          ? AnimatedOpacity(
              duration: kExcludedLaneFade,
              curve: kExcludedLaneCurve,
              opacity: _isExcluded(lanes[index]) ? kExcludedLaneOpacity : 1,
              child: child,
            )
          : child,
    );
  }

  // Every row but the first opens with one.
  List<Widget> _buildRowRules(String side)
  {
    return [
      for (var index = 1; index < lanes.length; index++)
        _buildRowLayer(
          index,
          key: ValueKey('rule-$side-${lanes[index].personTaxCode}'),
          fades: false,
          child: const _RowRule(),
        ),
    ];
  }

  VoidCallback? _openPerson(CalendarLane lane)
  {
    final open = widget.onOpenPerson;

    return open == null ? null : () => open(lane);
  }

  VoidCallback? _toggleExcluded(CalendarLane lane)
  {
    final say = widget.onExcludedChanged;

    if (say == null || widget.view != CalendarView.byTeacher)
    {
      return null;
    }

    return () => say(lane, excluded: !_isExcluded(lane));
  }

  Widget _buildTrackStack()
  {
    final now = widget.nowMinutes;

    return Stack(
      key: _trackKey,
      children: [
        Positioned.fill(
          child: CustomPaint(painter: _TimelineGridPainter(metrics: metrics)),
        ),
        _buildBackgroundLayer(),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _TimelineDivisionsPainter(metrics: metrics),
            ),
          ),
        ),
        ..._buildRowRules('hours'),
        for (var index = 0; index < lanes.length; index++)
          _buildRowLayer(
            index,
            key: ValueKey('lessons-${lanes[index].personTaxCode}'),
            child: _LaneBlocks<LessonItem>(
              blockHeight: _blockHeightOf(index),
              key: ValueKey(lanes[index].personTaxCode),
              placed: _lanePlacements(index),
              idOf: (lesson) => lesson.id,
              builder: _buildLessonBlock,
              thrownAway: _thrownAway,
            ),
          ),

        for (var index = 0; index < lanes.length; index++)
          if (lanes[index].activities.isNotEmpty)
            _buildRowLayer(
              index,
              key: ValueKey('activity-row-${lanes[index].personTaxCode}'),
              child: _LaneBlocks<ScheduledActivity>(
                blockHeight: _blockHeightOf(index),
                key: ValueKey('activities-${lanes[index].personTaxCode}'),
                placed: _laneActivities(index),
                idOf: (scheduled) => scheduled.id,
                builder: _buildActivityBlock,
                thrownAway: _thrownAwayActivity,
              ),
            ),

        for (var index = 0; index < lanes.length; index++)
          if (_captionLines(lanes[index]) > 0)
            _buildRowLayer(
              index,
              key: ValueKey('captions-${lanes[index].personTaxCode}'),
              child: _buildCaptions(index),
            ),

        if (now != null) CalendarNowLine(metrics: metrics, minutes: now, withHead: false),

        if (!_isReadOnly) _buildGhostLayer(),
      ],
    );
  }

  Widget _buildNames()
  {
    return SizedBox(
      width: timelineLeadingWidth(context),
      child: Column(
        children: [
          _StickyHead(
            scroller: widget.scrollController,
            travel: metrics.trackHeight,
            child: Column(
              children: [
                SizedBox(height: kTimelineAxisHeight, child: _PupilCorner(carried: widget.carried)),
                Divider(height: 1, thickness: 1, color: AppTheme.trialLine),
              ],
            ),
          ),
          // A Stack, not a Column: names must animate with their rows when reordered.
          _belowHead(SizedBox(
            height: metrics.trackHeight,
            child: Stack(
              children: [
                ..._buildRowRules('names'),
                for (var index = 0; index < lanes.length; index++)
                  _buildRowLayer(
                    index,
                    key: ValueKey('name-${lanes[index].personTaxCode}'),
                    fades: false,
                    child: CalendarSearchTarget(
                      search: widget.search,
                      finds: (found) => found.findsPerson(lanes[index].person),
                      child: _LaneHeader(
                        lane: lanes[index],
                        bandStart: bandStart,
                        bandEnd: bandEnd,
                        view: widget.view,
                        room: widget.roomByTeacher[lanes[index].personTaxCode],
                        carried: widget.carried,
                        isExcluded: _isExcluded(lanes[index]),
                        onToggleExcluded: _toggleExcluded(lanes[index]),
                        showsOnlineOnlyBand: widget.isComposing,
                        search: widget.search,
                        onOpenPerson: _openPerson(lanes[index]),
                      ),
                    ),
                  ),
              ],
            ),
          )),
        ],
      ),
    );
  }

  Widget _buildTrack({required bool scrolls})
  {
    final now = widget.nowMinutes;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The track reaches the page's edge: the first and last labels stay whole there too.
        _StickyHead(
          scroller: widget.scrollController,
          travel: metrics.trackHeight,
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      _TimelineAxis(metrics: metrics, keepsInside: true),
                      Positioned.fill(
                        child: IgnorePointer(child: _PupilHoursBar(metrics: metrics, carried: widget.carried)),
                      ),
                    ],
                  ),
                  Divider(height: 1, thickness: 1, color: AppTheme.trialLine),
                ],
              ),
              if (now != null) CalendarNowHead(metrics: metrics, minutes: now),
            ],
          ),
        ),
        _belowHead(SizedBox(
          height: metrics.trackHeight,
          child: _isReadOnly
              ? _buildTrackStack()
              : DragTarget<CalendarDragPayload>(
                  onWillAcceptWithDetails: (_) => true,
                  onMove: _onMove,
                  onLeave: (_)
                  {
                    _endDrag();
                    _carriedAt.value = CarriedPlacement.away;
                  },
                  onAcceptWithDetails: _onAccept,
                  builder: (context, candidates, rejected) => _buildTrackStack(),
                ),
        )),
      ],
    );
  }

  // Rows scrolled up go out of sight under the hours, which stay.
  Widget _belowHead(Widget rows)
  {
    final ScrollController? scroller = widget.scrollController;

    return scroller == null ? rows : ClipRect(clipper: _BelowHead(scroller), child: rows);
  }

  @override
  Widget build(BuildContext context)
  {
    return SearchReveal(
      search: widget.search,
      head: kTimelineAxisHeight + 1,
      child: _buildBody(),
    );
  }

  Widget _buildBody()
  {
    return LayoutBuilder(
      builder: (context, constraints)
      {
        final scrolls = timelineScrollsSideways(context, metrics, constraints.maxWidth);
        final hosted = widget.sidewaysController;

        final Widget sideways = SingleChildScrollView(
          controller: hosted ?? _sideways,
          scrollDirection: Axis.horizontal,
          child: Padding(
            padding: const EdgeInsets.only(bottom: _scrollbarRoom),
            child: SizedBox(width: metrics.trackWidth, child: _buildTrack(scrolls: true)),
          ),
        );

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildNames(),
            Expanded(
              child: !scrolls
                  ? _buildTrack(scrolls: false)
                  : hosted != null
                      ? sideways
                      : Scrollbar(controller: _sideways, thumbVisibility: true, child: sideways),
            ),
          ],
        );
      },
    );
  }
}

// The hours and the line under them, held at the top of the scrolled view until the last row has gone by.
class _StickyHead extends StatelessWidget
{
  final ScrollController? scroller;

  // Its farthest way down: the rows' height.
  final double travel;

  final Widget child;

  const _StickyHead({required this.scroller, required this.travel, required this.child});

  @override
  Widget build(BuildContext context)
  {
    final ScrollController? scroller = this.scroller;

    if (scroller == null)
    {
      return child;
    }

    return AnimatedBuilder(
      animation: scroller,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, _scrolled(scroller, travel)),
        child: child,
      ),
      child: child,
    );
  }
}

double _scrolled(ScrollController scroller, double most)
{
  if (!scroller.hasClients || scroller.positions.length != 1)
  {
    return 0;
  }

  return scroller.offset.clamp(0, math.max(0, most)).toDouble();
}

// Room around the rows for what they draw past their edges: borders, shadows, captions.
const double _rowsBleed = 48;

class _BelowHead extends CustomClipper<Rect>
{
  final ScrollController scroller;

  _BelowHead(this.scroller) : super(reclip: scroller);

  @override
  Rect getClip(Size size)
  {
    return Rect.fromLTRB(-_rowsBleed, _scrolled(scroller, size.height), size.width + _rowsBleed, size.height + _rowsBleed);
  }

  @override
  bool shouldReclip(_BelowHead oldClipper) => oldClipper.scroller != scroller;
}

// Who is carried and when they are in, above the names while a lesson or request is dragged.
class _PupilCorner extends StatelessWidget
{
  final ValueListenable<CarriedRequest?>? carried;

  const _PupilCorner({required this.carried});

  @override
  Widget build(BuildContext context)
  {
    final listenable = carried;

    if (listenable == null)
    {
      return const SizedBox.shrink();
    }

    return ValueListenableBuilder<CarriedRequest?>(
      valueListenable: listenable,
      builder: (context, carried, _)
      {
        if (carried == null || carried.stretches.isEmpty)
        {
          return const SizedBox.shrink();
        }

        final hours = joinWithAnd([for (final span in carried.stretches) formatMinutesRange(span.$1, span.$2)]);

        return _Lit(
          child: Padding(
            padding: const EdgeInsets.only(left: 22, right: 6),
            child: Row(
              children: [
                ShaderMask(
                  blendMode: BlendMode.srcIn,
                  shaderCallback: AppTheme.pupilHoursGradient.createShader,
                  child: const Icon(Icons.person_rounded, size: 20, color: Colors.white),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        carried.pupilNames,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _pupilCornerStyle(13, AppTheme.trialOceanText),
                      ),
                      Text(
                        hours,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _pupilCornerStyle(12, AppTheme.trialTealDeepText),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

TextStyle _pupilCornerStyle(double size, Color colour) =>
    GoogleFonts.plusJakartaSans(fontSize: size, fontWeight: FontWeight.w800, height: 1.15, color: colour);

// The carried pupil's hours, a bar under the hour labels.
class _PupilHoursBar extends StatelessWidget
{
  final TimelineMetrics metrics;

  final ValueListenable<CarriedRequest?>? carried;

  const _PupilHoursBar({required this.metrics, required this.carried});

  @override
  Widget build(BuildContext context)
  {
    final listenable = carried;

    if (listenable == null)
    {
      return const SizedBox.shrink();
    }

    return ValueListenableBuilder<CarriedRequest?>(
      valueListenable: listenable,
      builder: (context, carried, _) => carried == null || carried.stretches.isEmpty
          ? const SizedBox.shrink()
          : _Lit(
              child: CustomPaint(
                painter: _PupilHoursPainter(
                  metrics: metrics,
                  stretches: carried.stretches,
                  free: carried.windows,
                  gradient: AppTheme.pupilHoursGradient,
                ),
              ),
            ),
    );
  }
}

class _PupilHoursPainter extends CustomPainter
{
  static const double _height = 7;

  final TimelineMetrics metrics;

  final List<(int, int)> stretches;

  // The stretches less the hours the pupil is already in another lesson.
  final List<(int, int)> free;

  final LinearGradient gradient;

  _PupilHoursPainter({required this.metrics, required this.stretches, required this.free, required this.gradient});

  Rect _span((int, int) span, double top) => Rect.fromLTRB(metrics.xOf(span.$1), top, metrics.xOf(span.$2), top + _height);

  // The gradient across the whole stretch, faded to [alpha].
  Paint _shade(Rect stretch, double alpha)
  {
    final faded = LinearGradient(
      colors: [for (final colour in gradient.colors) colour.withValues(alpha: colour.a * alpha)],
      stops: gradient.stops,
    );

    return Paint()..shader = faded.createShader(stretch);
  }

  @override
  void paint(Canvas canvas, Size size)
  {
    final double top = size.height - _height - 1;

    // Solid where the pupil is free, hatched where already in a lesson.
    for (final stretch in stretches)
    {
      final rect = _span(stretch, top);
      final rim = RRect.fromRectAndRadius(rect, const Radius.circular(_height / 2));
      final hatch = _shade(rect, 0.8)..strokeWidth = 1.2;

      canvas.save();
      canvas.clipRRect(rim);
      canvas.drawRect(rect, _shade(rect, 0.16));

      for (final window in free)
      {
        canvas.drawRect(_span(window, top), _shade(rect, 1));
      }

      for (final taken in subtractSpans([stretch], free))
      {
        final hole = _span(taken, top);

        for (var x = hole.left - _height; x < hole.right; x += 7)
        {
          canvas.drawLine(Offset(x, hole.bottom), Offset(x + _height, hole.top), hatch);
        }
      }

      canvas.restore();
      canvas.drawRRect(
        rim,
        _shade(rect, 1)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PupilHoursPainter old)
  {
    return old.metrics != metrics || old.stretches != stretches || old.free != free || old.gradient != gradient;
  }
}
