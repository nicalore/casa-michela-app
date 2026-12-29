import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/unfolding_parts.dart';
import '../../../shared/widgets/whole_words.dart';
import '../utils/lesson_lengths.dart';

// Over the lessons of a band whose hours change. As tall for everything it may come to say, so that
// picking a length moves nothing under it.
class LessonLengthsNotice extends StatelessWidget
{
  final LessonLengths lengths;
  final bool animated;

  // How a sentence breaks into lines.
  final String Function(String text)? breaks;

  const LessonLengthsNotice({super.key, required this.lengths, this.animated = true, this.breaks});

  static Color _inkOf(LengthsCall call)
  {
    return call == LengthsCall.shorten ? AppTheme.trialDangerText : AppTheme.trialTealDeepText;
  }

  Widget _buildWords(LengthsWords words)
  {
    final Color ink = _inkOf(words.call);

    return Row(
      key: ValueKey(words.call),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          switch (words.call)
          {
            LengthsCall.shorten => Icons.error_outline_rounded,
            LengthsCall.lengthen => Icons.more_time_rounded,
            LengthsCall.fit => Icons.check_circle_outline_rounded,
          },
          size: 22,
          color: ink,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: WholeWords(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  breaks?.call(words.title) ?? words.title,
                  style: GoogleFonts.plusJakartaSans(fontSize: 14.5, fontWeight: FontWeight.w700, height: 1.3, color: ink),
                ),
                const SizedBox(height: 2),
                Text(
                  breaks?.call(words.text) ?? words.text,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    height: 1.35,
                    color: AppTheme.trialInk,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final LengthsWords words = lengths.words;

    return AnimatedContainer(
      duration: animated ? const Duration(milliseconds: 240) : Duration.zero,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: words.call == LengthsCall.shorten ? AppTheme.closedOverrideSurface : AppTheme.paidSurface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: SteadySwitcher(
        animated: animated,
        alignment: AlignmentDirectional.centerStart,
        sizes: [for (final words in lengths.everyWords) _buildWords(words)],
        child: _buildWords(words),
      ),
    );
  }
}
