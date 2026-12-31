import 'dart:math';

import '../../../core/language/app_language.dart';
import '../../../core/utils/time_bucket.dart';
import '../../../core/utils/week_range.dart';

String homeLineRange(int startMinutes, int endMinutes)
{
  final String start = formatTimeOfDayShort(timeOfDayFromMinutes(startMinutes));
  final String end = formatTimeOfDayShort(timeOfDayFromMinutes(endMinutes));

  return tr('dalle $start alle $end', 'from $start to $end');
}

// Minutes from midnight, one mode.
class MobileModeSpan
{
  final String mode;
  final int startMinutes;
  final int endMinutes;

  const MobileModeSpan({
    required this.mode,
    required this.startMinutes,
    required this.endMinutes,
  });
}

class MobileLineEntry
{
  final String text;

  // Colours the line; none for a muted one.
  final String? mode;

  final String? detail;

  const MobileLineEntry(this.text, {this.mode, this.detail});
}

class MobileLineBand
{
  final TimeBucket band;
  final bool isPublished;
  final bool showsPublished;
  final List<MobileLineEntry> entries;

  // The Association's hours, one per open mode; never empty.
  final List<MobileModeSpan> openings;

  const MobileLineBand({
    required this.band,
    required this.isPublished,
    required this.showsPublished,
    required this.entries,
    required this.openings,
  });

  // From the first mode to open to the last to close.
  int get opensAt => openings.map((opening) => opening.startMinutes).reduce(min);

  int get closesAt => openings.map((opening) => opening.endMinutes).reduce(max);
}

// Only the bands the Association opens; none at all means a closed day.
class MobileHomeDay
{
  final DateTime day;
  final List<MobileLineBand> bands;

  const MobileHomeDay({required this.day, required this.bands});

  bool get isClosed => bands.isEmpty;

  // A band's stretch of the line runs to the next opening, so the present stays on it in between.
  int stretchEnd(int index) => index + 1 < bands.length ? bands[index + 1].opensAt : bands[index].closesAt;
}
