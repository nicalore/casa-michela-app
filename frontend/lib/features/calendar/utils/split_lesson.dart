import 'package:flutter/material.dart';

import '../../../core/language/app_language.dart';
import '../../../core/utils/week_range.dart';
import '../../lessons/models/lesson_item.dart';
import '../../lessons/utils/opening_window.dart';

const IconData kHandoverIcon = Icons.swap_horiz_rounded;

String get kSplitLessonLabel => tr('Lezione spezzata', 'Split lesson');

LessonPartItem? _nextPart(LessonItem lesson)
{
  return lesson.parts.where((part) => part.startMinutes >= lesson.endMinutes).firstOrNull;
}

LessonPartItem? _previousPart(LessonItem lesson)
{
  return lesson.parts.where((part) => part.endMinutes <= lesson.startMinutes).lastOrNull;
}

LessonPartItem? _firstPart(LessonItem lesson)
{
  return lesson.parts.where((part) => part.endMinutes <= lesson.startMinutes).firstOrNull;
}

String _who(LessonItem lesson, LessonPartItem part)
{
  return part.teacher.taxCode == lesson.teacherTaxCode ? tr('te', 'you') : part.teacher.fullName;
}

String _where(LessonPartItem part)
{
  if (part.mode == kOnlineMode)
  {
    return tr(', online', ', online');
  }

  // A room's name wraps whole.
  final String? room = part.room?.name.replaceAll(' ', ' ');

  return room == null ? '' : tr(', in $room', ', in $room');
}

// On the card: who has the pupil next, else who had them before.
String? lessonHandover(LessonItem lesson)
{
  if (_nextPart(lesson) case final next?)
  {
    final String who = _who(lesson, next);

    return tr('Poi con $who', 'Then with $who');
  }

  if (_previousPart(lesson) case final previous?)
  {
    final String who = _who(lesson, previous);

    return tr('Prima con $who', 'Before, with $who');
  }

  return null;
}

// In the lesson's details: where the booking starts and where it goes on, one line each.
String? lessonSplitSentence(LessonItem lesson)
{
  final List<String> lines = [];

  if (_firstPart(lesson) case final first?)
  {
    final String who = _who(lesson, first);
    final String from = formatTimeOfDayShort(first.startTime);
    final String to = formatTimeOfDayShort(first.endTime);

    lines.add(tr('Comincia con $who dalle $from alle $to', 'Starts with $who from $from to $to') + _where(first));
  }

  if (_nextPart(lesson) case final next?)
  {
    final String who = _who(lesson, next);
    final String from = formatTimeOfDayShort(next.startTime);
    final String to = formatTimeOfDayShort(next.endTime);

    lines.add(tr('Prosegue con $who dalle $from alle $to', 'Continues with $who from $from to $to') + _where(next));
  }

  return lines.isEmpty ? null : lines.join('\n');
}
