import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/week_range.dart';
import '../../../../features/association/models/ministry_subject_item.dart';
import '../../../../features/lessons/models/subject_request.dart';
import '../../../../features/lessons/utils/booking_wizard_strings.dart';
import '../../../../features/lessons/utils/lesson_lengths.dart';
import '../../../../features/lessons/widgets/lesson_lengths_notice.dart';
import '../../../../shared/widgets/equal_columns.dart';
import '../../../../shared/widgets/unfolding_parts.dart';
import '../../../../shared/widgets/whole_words.dart';
import '../../../shared/mobile_line_breaks.dart';
import '../../../shared/mobile_palette.dart';
import '../../../shared/widgets/mobile_notice.dart';
import '../../../shared/widgets/mobile_select_parts.dart';

const double _radius = 20;

const List<BoxShadow> _cardShadow = [
  BoxShadow(color: Color(0x14122438), offset: Offset(0, 6), blurRadius: 18),
];

// Tighter than a free chip's, so four lengths share a 360 dp row.
const double _chipPadding = 8;

// Mirrors the desktop's LessonLengthsField.
class MobileLessonLengths extends StatelessWidget
{
  // How far its shadow falls outside it.
  static const EdgeInsets shadowRoom = EdgeInsets.fromLTRB(18, 0, 18, 24);

  final LessonLengths lengths;
  final List<MinistrySubjectItem> ministrySubjects;

  // Why a length too long for the hours is struck.
  final String overStay;

  final void Function(SubjectRequestDraft lesson, int minutes) onPicked;

  const MobileLessonLengths({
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
              fontWeight: FontWeight.w800,
              letterSpacing: 1,
              color: MobilePalette.mutedText,
            ),
          ),
        ),
        Text(
          askedOfTotal(lengths.asked, lengths.total),
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: lengths.isOver ? AppTheme.trialDangerText : AppTheme.trialTealDeepText,
          ),
        ),
      ],
    );
  }

  Widget _buildChip(BuildContext context, SubjectRequestDraft lesson, int minutes)
  {
    final bool struck = !lengths.fits(lesson, minutes);

    return MobileSelectChip(
      label: formatMinutes(minutes),
      selected: lesson.duration == minutes,
      struck: struck,
      padding: _chipPadding,
      onTap: ()
      {
        if (struck)
        {
          MobileNotice.show(context, overStay, error: true);

          return;
        }

        onPicked(lesson, minutes);
      },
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
              .map((minutes) => MobileSelectChip.widthOf(context, formatMinutes(minutes), padding: _chipPadding))
              .fold(0, math.max);
          final double four = (constraints.maxWidth - 3 * kMobileChipGap) / 4;

          return EqualColumns(
            columns: widest <= four ? 4 : 2,
            gap: kMobileChipGap,
            children: [for (final minutes in options) _buildChip(context, lesson, minutes)],
          );
        },
      ),
    );
  }

  Widget _buildLesson(SubjectRequestDraft lesson)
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
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: WholeWords(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      named.heading,
                      style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.trialInk),
                    ),
                    if (named.subject case final String subject)
                      Text(
                        subject,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: MobilePalette.mutedText,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  formatMinutes(lesson.duration ?? 0),
                  style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.trialInk),
                ),
                UnfoldingPart(
                  lengthens: named.subject == null,
                  child: SteadySwitcher(
                    alignment: AlignmentDirectional.topEnd,
                    sizes: [before],
                    child: lengths.isChanged(lesson) ? before : null,
                  ),
                ),
              ],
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
    return UnfoldingGroup(
      open: lengths.canChange,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 12, 6),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(_radius),
          border: Border.all(color: AppTheme.trialInk.withValues(alpha: 0.06)),
          boxShadow: _cardShadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHead(),
            UnfoldingPart(
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: LessonLengthsNotice(lengths: lengths, breaks: withoutOrphans),
              ),
            ),
            const SizedBox(height: 4),
            for (final (index, lesson) in lengths.lessons.indexed)
              Container(
                key: ObjectKey(lesson),
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  border: index == 0 ? null : Border(top: BorderSide(color: AppTheme.trialInk.withValues(alpha: 0.08))),
                ),
                child: _buildLesson(lesson),
              ),
          ],
        ),
      ),
    );
  }
}

// In a booked lesson's own window, where its lengths stop at the hours: the way to change these.
class MobileLongerLessonRow extends StatelessWidget
{
  final VoidCallback onTap;

  const MobileLongerLessonRow({super.key, required this.onTap});

  @override
  Widget build(BuildContext context)
  {
    final Color teal = AppTheme.trialTealDeepText;

    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppTheme.trialInk.withValues(alpha: 0.06)),
          ),
          child: Row(
            children: [
              Icon(Icons.schedule_rounded, size: 22, color: teal),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      withoutOrphans(kLongerLessonQuestion),
                      style: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w500, color: AppTheme.trialInk),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      kEditHoursLabel,
                      style: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w700, color: teal),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 22, color: teal),
            ],
          ),
        ),
      ),
    );
  }
}
