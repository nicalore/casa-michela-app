import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/week_range.dart';
import '../../association/models/ministry_subject_item.dart';
import '../models/lesson_item.dart';
import '../utils/calendar_search.dart';
import 'calendar_lesson_block.dart';
import 'calendar_search_fade.dart';

const double kCaptionLineHeight = 20;

const double kCaptionGap = 4;

// Between two captions sharing a line.
const double _captionSpacing = 14;

const double _iconSize = 13;
const double _iconGap = 5;

const double _wordsSize = 11.5;

const double _personIconSize = 12;

const double _padLeft = 4;
const double _padRight = 7;

const EdgeInsets _padding = EdgeInsets.fromLTRB(_padLeft, 0, _padRight, 0);

const double _border = 1.5;

// The box around the words: padding, border, the mode icon and its gap.
const double _chrome = _padLeft + _padRight + 2 * _border + _iconSize + _iconGap + 1;

// Narrowest a caption wraps to before it leans back from the right edge.
const double _narrowestCaption = 160;

// [width] null: one line as long as the words; otherwise they wrap on [lines] lines.
typedef CaptionSpot = ({double left, int line, int lines, double? width});

// What a row adds under its blocks for [lines] lines of captions.
double captionsExtent(int lines) => lines == 0 ? 0 : kCaptionGap + lines * kCaptionLineHeight;

int captionLinesOf(Map<int, CaptionSpot>? spots)
{
  return spots == null || spots.isEmpty ? 0 : spots.values.map((spot) => spot.line + spot.lines).reduce(math.max);
}

TextStyle get _base => GoogleFonts.plusJakartaSans(fontSize: _wordsSize, fontWeight: FontWeight.w600, height: 1.2);

// The icon is a widget, not a glyph: the icon font sits on the baseline, above the middle of the words.
TextSpan _personWords(LessonItem lesson)
{
  return TextSpan(
    style: _base.copyWith(color: AppTheme.trialInk),
    children: [
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Icon(
          Icons.person_outline_rounded,
          size: _personIconSize,
          color: AppTheme.trialMutedText.withValues(alpha: 0.6),
        ),
      ),
      TextSpan(text: '\u00A0${lessonTitle(lesson)}'),
    ],
  );
}

const List<PlaceholderDimensions> _personIcon = [
  PlaceholderDimensions(size: Size.square(_personIconSize), alignment: PlaceholderAlignment.middle),
];

TextSpan _captionSpan(LessonItem lesson, List<MinistrySubjectItem> ministrySubjects)
{
  final accent = lessonAccent(lesson.mode);
  final topic = lessonTopic(lesson, ministrySubjects);

  final base = _base;
  final quiet = base.copyWith(color: AppTheme.trialMutedText);

  return TextSpan(
    style: base,
    children: [
      TextSpan(
        text: formatTimeRange(lesson.startTime, lesson.endTime),
        style: base.copyWith(fontWeight: FontWeight.w800, letterSpacing: 0.2, color: accent),
      ),
      const TextSpan(text: '  '),
      TextSpan(text: topic.discipline, style: base.copyWith(fontWeight: FontWeight.w700, color: AppTheme.trialOceanText)),
      if (topic.subject case final subject?) TextSpan(text: ' ($subject)', style: quiet.copyWith(fontSize: 11)),
      const TextSpan(text: '  '),
      // One piece, so wrapping never parts the icon from the name. Unscaled: the caption scales its widgets.
      WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: Text.rich(_personWords(lesson), textScaler: TextScaler.noScaling, maxLines: 1, softWrap: false),
      ),
    ],
  );
}

// Text.rich scales its widgets like the words around them.
double _widgetScale(BuildContext context) => MediaQuery.textScalerOf(context).scale(_wordsSize) / _wordsSize;

// The person piece, unscaled.
TextPainter _personPainter(LessonItem lesson)
{
  return TextPainter(
    text: _personWords(lesson),
    maxLines: 1,
    textDirection: TextDirection.ltr,
  )
    ..setPlaceholderDimensions(_personIcon)
    ..layout();
}

// Measures the caption as Text.rich lays it out.
TextPainter _captionPainter(BuildContext context, LessonItem lesson, List<MinistrySubjectItem> ministrySubjects, {int? maxLines})
{
  final scaler = MediaQuery.textScalerOf(context);
  final scale = _widgetScale(context);

  final person = _personPainter(lesson);

  final dimensions = PlaceholderDimensions(
    size: person.size * scale,
    alignment: PlaceholderAlignment.baseline,
    baseline: TextBaseline.alphabetic,
    baselineOffset: person.computeDistanceToActualBaseline(TextBaseline.alphabetic) * scale,
  );

  person.dispose();

  return TextPainter(
    text: _captionSpan(lesson, ministrySubjects),
    maxLines: maxLines,
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..setPlaceholderDimensions([dimensions]);
}

// As drawn inside [BlockTexts], at the text scale of [context].
double lessonCaptionWidth(BuildContext context, LessonItem lesson, List<MinistrySubjectItem> ministrySubjects)
{
  final painter = _captionPainter(context, lesson, ministrySubjects, maxLines: 1)..layout();

  final width = painter.width;

  painter.dispose();

  return _chrome + width;
}

// Never so narrow that the name, which does not break, is cut.
double lessonCaptionNarrowest(BuildContext context, LessonItem lesson)
{
  final person = _personPainter(lesson);
  final width = _chrome + person.width * _widgetScale(context);

  person.dispose();

  return math.max(_narrowestCaption, width);
}

// The lines the words take in a caption [width] wide.
int lessonCaptionLines(BuildContext context, LessonItem lesson, List<MinistrySubjectItem> ministrySubjects, double width)
{
  final painter = _captionPainter(context, lesson, ministrySubjects)..layout(maxWidth: math.max(1, width - _chrome));

  final lines = painter.computeLineMetrics().length;

  painter.dispose();

  return math.max(1, lines);
}

// Each caption under its block, wrapped short of the right edge, on the first free lines.
Map<int, CaptionSpot> placeLessonCaptions(
  List<LessonItem> lessons, {
  required double Function(int minutes) xOf,
  required double trackWidth,
  required double Function(LessonItem lesson) widthOf,
  required double Function(LessonItem lesson) narrowestOf,
  required int Function(LessonItem lesson, double width) linesOf,
})
{
  final ordered = [...lessons]..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
  final ends = <double>[];
  final placed = <int, CaptionSpot>{};

  bool isFree(int line, int lines, double left)
  {
    for (var at = line; at < line + lines && at < ends.length; at++)
    {
      if (ends[at] + _captionSpacing > left)
      {
        return false;
      }
    }

    return true;
  }

  for (final lesson in ordered)
  {
    final natural = widthOf(lesson);
    final narrowest = math.min(natural, narrowestOf(lesson));
    final left = math.max(0.0, math.min(xOf(lesson.startMinutes) + kBlockSideGap, trackWidth - narrowest));
    final width = math.min(natural, trackWidth - left);
    final wraps = width < natural;
    final lines = wraps ? linesOf(lesson, width) : 1;

    var line = 0;

    while (!isFree(line, lines, left))
    {
      line++;
    }

    for (var at = line; at < line + lines; at++)
    {
      if (at == ends.length)
      {
        ends.add(0);
      }

      ends[at] = left + width;
    }

    placed[lesson.id] = (left: left, line: line, lines: lines, width: wraps ? width : null);
  }

  return placed;
}

class LessonCaption extends StatelessWidget
{
  final LessonItem lesson;

  final List<MinistrySubjectItem> ministrySubjects;

  final ValueListenable<int?> litLesson;

  final ValueChanged<bool> onHover;

  final VoidCallback? onTap;

  final CaptionSpot spot;

  // Found or missed along with its block.
  final ValueListenable<CalendarSearch?>? search;

  const LessonCaption({
    super.key,
    required this.lesson,
    required this.ministrySubjects,
    required this.litLesson,
    required this.onHover,
    required this.spot,
    this.onTap,
    this.search,
  });

  @override
  Widget build(BuildContext context)
  {
    final accent = lessonAccent(lesson.mode);

    return MouseRegion(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      child: GestureDetector(
        onTap: onTap,
        child: ListenableBuilder(
          listenable: Listenable.merge([litLesson, ?search]),
          builder: (context, child)
          {
            final found = search?.value;
            final isLit = litLesson.value == lesson.id || (found != null && found.findsLesson(lesson));

            // The page colour under the words keeps the half-hour lines from crossing them.
            // Sized outside the animation: the width follows the track and must never animate.
            return searchFaded((found: isLit, missed: found != null && !isLit), SizedBox(
              width: spot.width,
              height: spot.lines * kCaptionLineHeight - 1,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                padding: _padding,
                decoration: BoxDecoration(
                  color: isLit ? AppTheme.trialGoldSurface : AppTheme.trialPaper,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: isLit ? AppTheme.trialGold : AppTheme.trialPaper, width: _border),
                ),
                child: child,
              ),
            ));
          },
          child: BlockTexts(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(lessonModeIcon(lesson.mode), size: _iconSize, color: accent),
                const SizedBox(width: _iconGap),
                if (spot.width == null)
                  Text.rich(_captionSpan(lesson, ministrySubjects), maxLines: 1, softWrap: false)
                else
                  Expanded(child: Text.rich(_captionSpan(lesson, ministrySubjects), maxLines: spot.lines)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
