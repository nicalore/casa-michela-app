import 'dart:math' as math;

import '../../../core/utils/time_bucket.dart';
import '../../association/models/opening_day_item.dart';
import '../models/presence_group.dart';
import '../models/subject_request.dart';
import '../widgets/booking_fields_section.dart' show kLongestBookingMinutes;
import 'booking_wizard_strings.dart';
import 'opening_window.dart';

// Each lesson's length as the hours found it, by identity: a draft saved again starts afresh.
class FoundLengths
{
  final Map<SubjectRequestDraft, int> _found = Map.identity();

  int of(SubjectRequestDraft lesson) => _found.putIfAbsent(lesson, () => lesson.duration ?? 0);
}

// What the hours ask of the lessons: to be shortened, if they like to be lengthened, or nothing more.
enum LengthsCall { shorten, lengthen, fit }

typedef LengthsWords = ({LengthsCall call, String title, String text});

// False where the band's hours already fill its opening.
bool hoursCanGrow(List<OpeningDayItem> openingDays, PresenceGroup group, String mode, TimeBucket? band)
{
  final OpeningWindow? window = band == null ? null : openingWindowFor(openingDays, group.date, mode, band);

  return window != null && window.minutes > group.minutesOfferedIn(mode, band: band);
}

// A band's booked lessons while its hours change: longer hours may lengthen them, shorter ones
// must shorten them once they no longer fit.
class LessonLengths
{
  final List<SubjectRequestDraft> lessons;

  // Begun: counted, never changed.
  final bool Function(SubjectRequestDraft lesson) isFixed;

  final FoundLengths found;

  // The band's minutes now, and as stored.
  final int total;
  final int before;

  LessonLengths({
    required this.lessons,
    required this.isFixed,
    required this.found,
    required this.total,
    required this.before,
  })
  {
    lessons.forEach(found.of);
  }

  List<SubjectRequestDraft> get _open => [for (final lesson in lessons) if (!isFixed(lesson)) lesson];

  int get asked => lessons.fold(0, (sum, lesson) => sum + (lesson.duration ?? 0));

  int get left => total - asked;

  bool get isOver => left < 0;

  // Sentences speak of the lessons that can change.
  bool get isLone => _open.length == 1;

  int get _foundAsked => lessons.fold(0, (sum, lesson) => sum + found.of(lesson));

  bool get canChange => _open.isNotEmpty && (total > before || (total < before && _foundAsked > total));

  // Still offered once the lessons fill the hours.
  bool get mayGrow => canChange && total > before && !isOver;

  bool get mustShrink => canChange && isOver;

  int get _least => _open.fold(asked, (sum, lesson) => sum - (lesson.duration ?? 0) + kQuarterHour);

  // Too many lessons for these hours, however short.
  String? get tooMany => _least > total ? lessonsNeedAtLeast(lessons.length, _least) : null;

  // Why a save is refused; null when the lessons fit or none can change.
  String? get refusal => mustShrink ? tooMany ?? shortenToSave(-left, lone: isLone) : null;

  LengthsWords _shorten(int by)
  {
    return (call: LengthsCall.shorten, title: lessonsOverHours(by, lone: isLone), text: tooMany ?? shortenHint(lone: isLone));
  }

  LengthsWords get _unforced => total > before
      ? (call: LengthsCall.lengthen, title: lengthenQuestion(lone: isLone), text: kOnlyHoursHint)
      : (call: LengthsCall.fit, title: lessonsFitHours(lone: isLone), text: kNowYouCanSave);

  LengthsWords get words => isOver ? _shorten(-left) : _unforced;

  // All it may come to say under these hours.
  List<LengthsWords> get everyWords => [
        if (_foundAsked > total) _shorten(_foundAsked - total),
        _unforced,
        words,
      ];

  List<int> get options => [
        for (var minutes = kQuarterHour; minutes <= math.min(kLongestBookingMinutes, total); minutes += kQuarterHour) minutes,
      ];

  // Shorter is always open, or two lessons could never share a cut.
  bool fits(SubjectRequestDraft lesson, int minutes)
  {
    final int held = lesson.duration ?? 0;

    return minutes <= held || asked - held + minutes <= total;
  }

  bool isChanged(SubjectRequestDraft lesson) => lesson.duration != found.of(lesson);

  // After the hours moved: put back as they were, they take the lengths back too.
  void follow()
  {
    if (total <= 0 || (canChange && (total > before || !isOver)))
    {
      return;
    }

    final bool back = !canChange;

    for (final lesson in _open)
    {
      final int was = found.of(lesson);

      lesson.duration = back ? was : math.min(lesson.duration ?? was, was);
    }
  }
}
