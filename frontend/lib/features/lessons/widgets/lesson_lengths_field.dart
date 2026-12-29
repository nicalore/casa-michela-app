import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/platform/visual_effects.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/week_range.dart';
import '../../../shared/widgets/app_selectable_chip.dart';
import '../../../shared/widgets/equal_columns.dart';
import '../../../shared/widgets/unfolding_parts.dart';
import '../../association/models/ministry_subject_item.dart';
import '../models/subject_request.dart';
import '../utils/booking_wizard_strings.dart';
import '../utils/lesson_lengths.dart';
import 'lesson_lengths_notice.dart';

const double _chipGap = 8;

// Under a band's hours: its lessons, with their lengths to pick while the hours change them.
class LessonLengthsField extends StatelessWidget
{
  final LessonLengths lengths;
  final List<MinistrySubjectItem> ministrySubjects;

  // Why a length too long for the hours is off.
  final String overStay;

  final void Function(SubjectRequestDraft lesson, int minutes) onPicked;

  const LessonLengthsField({
    super.key,
    required this.lengths,
    required this.ministrySubjects,
    required this.overStay,
    required this.onPicked,
  });

  Widget _buildHead()
  {
    return Row(
      children: [
        Expanded(
          child: Text(
            lessonsHeading(lengths.lessons.length).toUpperCase(),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1,
              color: AppTheme.trialMutedText,
            ),
          ),
        ),
        Text(
          askedOfTotal(lengths.asked, lengths.total),
          style: GoogleFonts.plusJakartaSans(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: lengths.isOver ? AppTheme.trialDangerText : AppTheme.trialTealDeepText,
          ),
        ),
      ],
    );
  }

  Widget _buildChips(SubjectRequestDraft lesson)
  {
    final List<int> options = lengths.options;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: LayoutBuilder(
        builder: (context, constraints)
        {
          final double widest = options
              .map((minutes) => AppSelectableChip.widthOf(context, formatMinutes(minutes)))
              .fold(0, math.max);

          bool holds(int columns) => widest <= (constraints.maxWidth - (columns - 1) * _chipGap) / columns;

          // Rows end on the hour.
          return EqualColumns(
            columns: [8, 4].where(holds).firstOrNull ?? 2,
            gap: _chipGap,
            children: [
              for (final minutes in options)
                AppSelectableChip(
                  label: formatMinutes(minutes),
                  selected: lesson.duration == minutes,
                  enabled: lengths.fits(lesson, minutes),
                  disabledTooltip: overStay,
                  onSelected: (_) => onPicked(lesson, minutes),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLesson(SubjectRequestDraft lesson, {required bool animated})
  {
    final ({String heading, String? subject}) named = requestHeading(lesson, ministrySubjects);

    final Widget before = Text(
      lengthBefore(lengths.found.of(lesson)),
      key: const ValueKey('before'),
      style: GoogleFonts.plusJakartaSans(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.modifiedAccent),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    named.heading,
                    style: GoogleFonts.plusJakartaSans(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppTheme.trialInk),
                  ),
                  if (named.subject case final String subject)
                    Text(
                      subject,
                      style: GoogleFonts.plusJakartaSans(fontSize: 13, fontWeight: FontWeight.w500, color: AppTheme.trialMutedText),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            UnfoldingPart(
              lengthens: false,
              child: SteadySwitcher(
                animated: animated,
                sizes: [before],
                child: lengths.isChanged(lesson) ? before : null,
              ),
            ),
            const SizedBox(width: 14),
            Text(
              formatMinutes(lesson.duration ?? 0),
              style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.trialInk),
            ),
          ],
        ),
        if (!lengths.isFixed(lesson)) UnfoldingPart(child: _buildChips(lesson)),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final bool animated = VisualEffects.of(context);

    return UnfoldingGroup(
      open: lengths.canChange,
      animated: animated,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHead(),
          UnfoldingPart(
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: LessonLengthsNotice(lengths: lengths, animated: animated),
            ),
          ),
          const SizedBox(height: 4),
          for (final (index, lesson) in lengths.lessons.indexed)
            Container(
              key: ObjectKey(lesson),
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                border: index == 0 ? null : Border(top: BorderSide(color: AppTheme.trialLine)),
              ),
              child: _buildLesson(lesson, animated: animated),
            ),
        ],
      ),
    );
  }
}

// In a booked lesson's own window, where its lengths stop at the hours: the way to change these.
class LongerLessonRow extends StatefulWidget
{
  final String action;
  final VoidCallback onTap;

  const LongerLessonRow({super.key, required this.action, required this.onTap});

  @override
  State<LongerLessonRow> createState() => _LongerLessonRowState();
}

class _LongerLessonRowState extends State<LongerLessonRow>
{
  bool _hover = false;

  @override
  Widget build(BuildContext context)
  {
    final Color teal = AppTheme.trialTealDeepText;

    return Semantics(
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            decoration: BoxDecoration(
              color: AppTheme.quietSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _hover ? AppTheme.trialGold : AppTheme.trialLine, width: 1.5),
            ),
            child: Row(
              children: [
                Icon(Icons.schedule_rounded, size: 22, color: teal),
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    runSpacing: 2,
                    children: [
                      Text(
                        kLongerLessonQuestion,
                        style: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w500, color: AppTheme.trialInk),
                      ),
                      Text(
                        widget.action,
                        style: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w700, color: teal),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 22, color: teal),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
