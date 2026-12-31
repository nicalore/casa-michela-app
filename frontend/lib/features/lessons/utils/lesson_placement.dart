import 'dart:math' as math;

import '../../../core/language/app_language.dart';
import '../../../core/utils/time_bucket.dart';
import '../../../core/utils/week_range.dart';
import '../../../core/utils/word_lists.dart';
import '../../association/models/association_subject_item.dart';
import '../../association/models/study_program_item.dart';
import '../../people/models/person_item.dart';
import '../models/activity_item.dart';
import '../models/availability_item.dart';
import '../models/booking_summary_item.dart';
import '../models/calendar_day.dart';
import '../models/lesson_item.dart';
import '../models/schedulable_booking.dart';
import 'opening_window.dart';
import 'study_program_lookup.dart';
import 'timeline_geometry.dart';

String get kTooShortRefusal => tr("Una lezione dura almeno mezz'ora.", 'A lesson lasts at least half an hour.');
String outsideAvailabilityRefusal({required bool feminine}) => tr(
  feminine ? 'Fuori dalla disponibilità della docente.' : 'Fuori dalla disponibilità del docente.',
  "Outside the teacher's availability.",
);
String get kTeacherAtHomeRefusal => tr(
  'Un docente collegato da casa non può tenere una lezione in presenza.',
  'A teacher connected from home cannot teach an in-person lesson.',
);
String get kMixedModesRefusal => tr(
  'Una lezione si deve svolgere interamente nella stessa modalità.',
  'A lesson must take place entirely in the same mode.',
);
String get kAcrossBandsRefusal => tr(
  'Una lezione non può essere separata in fasce orarie diverse.',
  'A lesson cannot be split across different time slots.',
);
String get kNoBookingRefusal => tr('Una lezione deve avere almeno una prenotazione.', 'A lesson must have at least one booking.');
String get kSettledRefusal => tr(
  'Questo calendario è pubblicato: riportalo in bozza '
      'per modificare le lezioni.',
  'This calendar is published: put it back into draft to change the lessons.',
);
String get kLessonWithoutDisciplineRefusal => tr('Solo i servizi non hanno discipline.', 'Only services have no disciplines.');
String get kDisciplineNotRequestedRefusal => tr(
  'Ogni disciplina della lezione deve essere collegata ad almeno una delle prenotazioni.',
  "Each of the lesson's disciplines must be linked to at least one of the bookings.",
);
String get kBookingNotOnLessonSubjectRefusal => tr(
  'Ogni prenotazione deve avere almeno una disciplina in comune con la lezione.',
  'Each booking must have at least one discipline in common with the lesson.',
);
String get kTooManyPartsRefusal => tr(
  'Una prenotazione può essere divisa in al massimo due lezioni.',
  'A booking can be split into at most two lessons.',
);

String get kFreedMinutesGoBackNotice => tr(
  'Una prenotazione può essere divisa in al massimo due lezioni: la porzione rimossa torna da pianificare.',
  'A booking can be split into at most two lessons: the part removed goes back to be planned.',
);

// Overlapping a certified student is allowed but warned about, not refused.
String get kCertifiedOverlapWarning => tr(
  'Gli studenti con una certificazione non dovrebbero essere sovrapposti.',
  'Students with a certification should not overlap.',
);

const int kMaxConcurrentStudents = 2;

// Pupils at these levels may crowd past the limit, as long as nobody else is there.
const Set<String> kUncappedLevels = {'PRIMARY_SCHOOL', 'MIDDLE_SCHOOL'};

String get kTooManyStudentsRefusal => tr(
  'Non è possibile sovrapporre più di due lezioni con gli studenti delle superiori.',
  'No more than two lessons with upper secondary students can overlap.',
);

String get kOnlineCannotOverlapRefusal => tr(
  "Le lezioni online non possono avere sovrapposizioni.",
  'Online lessons cannot overlap.',
);

String get kOtherPartBandRefusal => tr(
  'Le lezioni di una prenotazione devono stare nella stessa parte della giornata.',
  "A booking's lessons must be in the same part of the day.",
);

const int kDefaultActivityMinutes = 60;

const int kMinimumActivityMinutes = kQuarterHour;

String get kActivityTooShortRefusal => tr("Un'attività dura almeno un quarto d'ora.", 'An activity lasts at least a quarter of an hour.');

String get kActivityAcrossBandsRefusal => tr(
  "Un'attività non può essere separata in fasce orarie diverse.",
  'An activity cannot be split across different time slots.',
);

String get kActivitySettledRefusal => tr(
  'Questo calendario è pubblicato: riportalo in bozza '
      'per modificare le attività.',
  'This calendar is published: put it back into draft to change the activities.',
);

String activityOverActivityRefusal({required bool feminine}) => tr(
  feminine ? "La docente ha un'altra attività a quest'ora." : "Il docente ha un'altra attività a quest'ora.",
  'The teacher has another activity at this time.',
);

String activityFromHomeRefusal({required bool feminine}) => tr(
  feminine ? "A quest'ora la docente non è disponibile in presenza." : "A quest'ora il docente non è disponibile in presenza.",
  'At this time the teacher is not available in person.',
);

String excludedTeacherRefusal({required bool feminine}) => tr(
  feminine ? 'La docente è esclusa dal calendario.' : 'Il docente è escluso dal calendario.',
  'The teacher is excluded from the calendar.',
);

String calledOnlineRefusal({required bool feminine}) => tr(
  feminine
      ? 'La docente è convocata online: ha lezioni che non rientrano nella sua disponibilità in presenza.'
      : 'Il docente è convocato online: ha lezioni che non rientrano nella sua disponibilità in presenza.',
  'The teacher is called in online: they have lessons outside their in-person availability.',
);

String calledInRefusal(String hours, {required bool feminine}) => tr(
  feminine
      ? 'La docente è convocata in presenza ($hours): non può collegarsi da casa.'
      : 'Il docente è convocato in presenza ($hours): non può collegarsi da casa.',
  'The teacher is called in in person ($hours): they cannot connect from home.',
);

String outsidePresenceRefusal(String student, String range) => tr(
  'La lezione non rientra nelle ore di presenza di $student ($range).',
  "The lesson is outside $student's hours of attendance ($range).",
);

String studentOverlapRefusal(String student) => tr("$student ha già un'altra lezione a quest'ora.", '$student already has another lesson at this time.');

String missingCompetenceRefusal(Iterable<String> disciplines, {required bool feminine}) => tr(
  '${feminine ? 'La docente' : 'Il docente'} non ha la competenza per: ${disciplines.join(', ')}.',
  'The teacher is not qualified for: ${disciplines.join(', ')}.',
);

String missingServiceRefusal(Iterable<String> services, {required bool feminine}) => tr(
  '${feminine ? 'La docente' : 'Il docente'} non ha la competenza per: ${services.join(', ')}.',
  'The teacher is not qualified for: ${services.join(', ')}.',
);

String noSharedDisciplineRefusal(String teacher) => tr(
  '$teacher non insegna nessuna delle discipline richieste.',
  '$teacher does not teach any of the disciplines requested.',
);

String remainingMinutesRefusal(int minutes) => tr(
  '${minutes ~/ 60 == 1 ? 'Resta' : 'Restano'} solo ${formatMinutes(minutes)} di questa prenotazione.',
  'Only ${formatMinutes(minutes)} of this booking is left.',
);

String lessonsOverRequestRefusal(int total, int requested)
{
  final String hours = formatMinutes(requested);
  final String of = switch (requested)
  {
    < 60 => 'dei $hours richiesti',
    60 => 'della $hours richiesta',
    _ when requested % 60 != 0 => 'delle ore richieste ($hours)',
    _ => 'delle $hours richieste',
  };

  return tr(
    'Le lezioni coprono ${formatMinutes(total)} $of.',
    'The lessons cover ${formatMinutes(total)} of the $hours requested.',
  );
}

String leaveRoomForTheRestRefusal(int minutes, Iterable<String> disciplines) => tr(
  'Al massimo ${formatMinutes(minutes)}: ${disciplines.join(', ')} resta da pianificare.',
  'At most ${formatMinutes(minutes)}: ${disciplines.join(', ')} is still to be planned.',
);

String notPreferredWarning(String teacher, String student, {required bool feminine}) => tr(
  feminine
      ? 'La docente $teacher è indicata come non preferita da $student.'
      : 'Il docente $teacher è indicato come non preferito da $student.',
  '$student has marked the teacher $teacher as not preferred.',
);

class CalendarDayIndex
{
  final DateTime day;
  final TimeBucket band;

  final List<TeacherLane> lanes;
  final Map<String, TeacherLane> lanesByTeacher;

  final Map<int, SchedulableBooking> bookingsById;

  final Map<String, List<LessonItem>> lessonsByStudent;

  final Map<String, Set<(int, int)>> competencePairsByTeacher;

  final Map<String, Set<int>> competenceIdsByTeacher;

  final Map<String, Set<String>> serviceNamesByTeacher;

  final Map<String, int> studyProgrammeByStudent;

  // Read once from the people list rather than looked up per drop.
  final Set<String> certifiedStudents;

  // By the latest enrollment, as the server reads it; without one a pupil keeps the limit.
  final Set<String> uncappedStudents;

  final Map<int, Set<int>> disciplinesByProgramme;

  final Map<int, String> disciplineNames;

  // Excluded teachers keep their lanes but nothing is offered to or lands on them.
  final Set<String> excludedTeachers;

  // (booking id, teacher) once let through without the competence: no longer asked.
  final Set<(int, String)> competenceWaivers;

  // Teachers and pupils who are women, for the messages naming them.
  final Set<String> femaleTaxCodes;

  const CalendarDayIndex({
    required this.day,
    required this.band,
    required this.lanes,
    required this.lanesByTeacher,
    required this.bookingsById,
    required this.lessonsByStudent,
    required this.competencePairsByTeacher,
    required this.competenceIdsByTeacher,
    required this.serviceNamesByTeacher,
    required this.studyProgrammeByStudent,
    required this.certifiedStudents,
    required this.disciplinesByProgramme,
    required this.disciplineNames,
    this.uncappedStudents = const {},
    this.excludedTeachers = const {},
    this.competenceWaivers = const {},
    this.femaleTaxCodes = const {},
  });

  int get bandStart => bandStartMinutes(band);

  bool isFemale(String taxCode) => femaleTaxCodes.contains(taxCode);

  // Anything proposing, counting or searching teachers reads this, not [lanes].
  List<TeacherLane> get callableLanes
  {
    return excludedTeachers.isEmpty
        ? lanes
        : [for (final lane in lanes) if (!excludedTeachers.contains(lane.teacherTaxCode)) lane];
  }

  int get bandEnd => bandEndMinutes(band);

  bool waivesCompetence(Iterable<int> bookingIds, String teacherTaxCode)
  {
    return bookingIds.isNotEmpty && bookingIds.every((id) => competenceWaivers.contains((id, teacherTaxCode)));
  }

  factory CalendarDayIndex.build({
    required DateTime day,
    required TimeBucket band,
    required List<TeacherLane> lanes,
    required List<PresenceBookingGroup> groups,
    required List<LessonItem> lessons,
    required List<PersonItem> people,
    required List<AssociationSubjectItem> associationSubjects,
    List<StudyProgramItem> studyPrograms = const [],
    Set<String> excludedTeachers = const {},
  })
  {
    final subjectIdByName = <String, int>{
      for (final subject in associationSubjects) subject.name: subject.id,
    };

    final pairs = <String, Set<(int, int)>>{};
    final competences = <String, Set<int>>{};
    final services = <String, Set<String>>{};
    final programmes = <String, int>{};
    final certified = <String>{};
    final uncapped = <String>{};
    final female = <String>{};
    final levelOf = {for (final programme in studyPrograms) programme.id: programme.level};

    for (final person in people)
    {
      pairs[person.fiscalCode] = {
        for (final subject in person.teacherSubjects ?? const [])
          for (final programme in subject.studyProgramIds) (subject.subjectId, programme),
      };

      competences[person.fiscalCode] = {
        for (final name in person.taughtSubjects)
          if (subjectIdByName[name] != null) subjectIdByName[name]!,
      };

      services[person.fiscalCode] = (person.teacherServices ?? const <String>[]).toSet();

      final programme = currentStudyProgramId(person);

      if (programme != null)
      {
        programmes[person.fiscalCode] = programme;

        if (kUncappedLevels.contains(levelOf[programme]))
        {
          uncapped.add(person.fiscalCode);
        }
      }

      if (person.certificationTypes.isNotEmpty)
      {
        certified.add(person.fiscalCode);
      }

      if (person.gender == 'F')
      {
        female.add(person.fiscalCode);
      }
    }

    final bookings = <int, SchedulableBooking>{
      for (final group in groups)
        for (final entry in group.bookings) entry.id: entry,
    };

    final byStudent = <String, List<LessonItem>>{};

    for (final lesson in lessons)
    {
      if (!isSameDate(lesson.date, day))
      {
        continue;
      }

      for (final taxCode in lesson.studentTaxCodes)
      {
        byStudent.putIfAbsent(taxCode, () => []).add(lesson);
      }
    }

    return CalendarDayIndex(
      day: day,
      band: band,
      lanes: lanes,
      lanesByTeacher: {for (final lane in lanes) lane.teacherTaxCode: lane},
      bookingsById: bookings,
      lessonsByStudent: byStudent,
      competencePairsByTeacher: pairs,
      competenceIdsByTeacher: competences,
      serviceNamesByTeacher: services,
      studyProgrammeByStudent: programmes,
      certifiedStudents: certified,
      disciplinesByProgramme: {
        for (final programme in studyPrograms)
          programme.id: {
            for (final subject in programme.ministrySubjects)
              for (final discipline in subject.associationSubjects) discipline.id,
          },
      },
      disciplineNames: {for (final subject in associationSubjects) subject.id: subject.name},
      uncappedStudents: uncapped,
      excludedTeachers: excludedTeachers,
      competenceWaivers: {
        for (final entry in bookings.values)
          for (final waiver in entry.presence.competenceWaivers)
            if (waiver.$1 == entry.id) waiver,
      },
      femaleTaxCodes: female,
    );
  }

  String nameOf(int disciplineId) => disciplineNames[disciplineId] ?? tr('disciplina', 'discipline');

  List<String> namesOf(Iterable<int> disciplineIds)
  {
    return [for (final id in disciplineIds) nameOf(id)];
  }
}

sealed class CalendarDragPayload
{
  const CalendarDragPayload();
}

class BookingDragPayload extends CalendarDragPayload
{
  final SchedulableBooking entry;

  final Set<int> disciplineIds;

  final int minutes;

  final bool isWholeRequest;

  const BookingDragPayload({
    required this.entry,
    required this.disciplineIds,
    required this.minutes,
    this.isWholeRequest = false,
  });

  bool get isSingleDiscipline => disciplineIds.length == 1;
}

class CarriedPlacement
{
  final (int, int)? span;

  final String? refusal;

  final bool isOverTrack;

  final bool alongside;

  final LessonPlacementKind? kind;

  const CarriedPlacement({
    this.span,
    this.refusal,
    this.isOverTrack = true,
    this.alongside = false,
    this.kind,
  });

  static const CarriedPlacement idle = CarriedPlacement();

  static const CarriedPlacement away = CarriedPlacement(isOverTrack: false);

  bool get isRefused => isOverTrack && refusal != null;

  bool get isAlongside => isOverTrack && refusal == null && alongside;
}

class CarriedRequest
{
  final CalendarDragPayload payload;

  final Set<String> competentTeachers;

  // Where the carried hours may land; empty for a pupil with no free hours, and for an activity.
  final List<(int, int)> windows;

  final Set<String> femaleTaxCodes;

  // The pupil's stretches before the hours already taken come off: shown while carrying.
  final List<(int, int)> stretches;

  const CarriedRequest({
    required this.payload,
    this.competentTeachers = const {},
    this.windows = const [],
    this.femaleTaxCodes = const {},
    this.stretches = const [],
  });

  bool get femalePupils
  {
    final pupils = _pupilsOf(payload);

    return pupils.isNotEmpty && femaleTaxCodes.containsAll(pupils);
  }

  // "Anna Rossi", "Anna Rossi e Luca Bianchi"; empty for an activity.
  String get pupilNames
  {
    return switch (payload)
    {
      BookingDragPayload(:final entry) => entry.presence.student.fullName,
      LessonDragPayload(:final lesson) => joinWithAnd([for (final link in lesson.bookings) link.presence.student.fullName]),
      ActivityDragPayload() => '',
    };
  }
}

Set<String> _pupilsOf(CalendarDragPayload payload)
{
  return switch (payload)
  {
    BookingDragPayload(:final entry) => {entry.presence.studentTaxCode},
    LessonDragPayload(:final lesson) => lesson.studentTaxCodes,
    ActivityDragPayload() => const {},
  };
}

// [shortest]: the least time a stretch must share with the pupil's hours to take the lesson.
({String mode, Set<String> preferred, Set<String> avoided, int shortest}) dragOutline(CalendarDragPayload payload)
{
  var mode = kPresenceMode;
  final preferred = <String>{};
  final avoided = <String>{};
  final durations = <int>[];

  void take(BookingSummaryItem booking)
  {
    preferred.addAll(booking.preferredTeacherTaxCodes);
    avoided.addAll(booking.notPreferredTeacherTaxCodes);
    durations.add(booking.duration);
  }

  switch (payload)
  {
    case BookingDragPayload(:final entry):
      mode = entry.presence.mode;
      take(entry.booking);

    case LessonDragPayload(:final lesson):
      mode = lesson.mode;

      for (final link in lesson.bookings)
      {
        take(link.booking);
      }

    case ActivityDragPayload():
      break;
  }

  return (
    mode: mode,
    preferred: preferred,
    avoided: avoided,
    shortest: durations.isEmpty ? kMinimumLessonMinutes : _shortestFor(durations),
  );
}

List<(int, int)> intersectWindows(List<(int, int)> first, List<(int, int)> second)
{
  return [
    for (final a in first)
      for (final b in second) ?intersectSpan(a.$1, a.$2, b.$1, b.$2),
  ];
}

// The pupil's stretches for a booking, the common ones for a multi-pupil lesson; none for an activity.
List<(int, int)> pupilStretches(CalendarDayIndex index, CalendarDragPayload payload)
{
  switch (payload)
  {
    case BookingDragPayload(:final entry):
      return entry.windowsIn(index.bandStart, index.bandEnd);

    case LessonDragPayload(:final lesson):
      List<(int, int)>? common;

      for (final link in lesson.bookings)
      {
        final entry = index.bookingsById[link.id];

        // A lesson planned before its pupil's hours changed keeps the stretch it was typed under.
        final own = entry?.windowsIn(index.bandStart, index.bandEnd) ??
            [?intersectSpan(link.presence.startMinutes, link.presence.endMinutes, index.bandStart, index.bandEnd)];

        common = common == null ? own : intersectWindows(common, own);
      }

      return common ?? const [];

    case ActivityDragPayload():
      return const [];
  }
}

// Drop windows: the pupil's stretches less the hours the pupil is already in a lesson; a carried
// lesson leaves its own free.
List<(int, int)> dragWindows(CalendarDayIndex index, CalendarDragPayload payload)
{
  final int? carriedLesson = payload is LessonDragPayload ? payload.lesson.id : null;

  final taken = [
    for (final student in _pupilsOf(payload))
      for (final lesson in index.lessonsByStudent[student] ?? const <LessonItem>[])
        if (lesson.id != carriedLesson) (lesson.startMinutes, lesson.endMinutes),
  ];

  return [for (final window in pupilStretches(index, payload)) ...subtractSpans([window], taken)];
}

class LessonDragPayload extends CalendarDragPayload
{
  final LessonItem lesson;

  const LessonDragPayload({required this.lesson});
}

class ActivityDragPayload extends CalendarDragPayload
{
  final ActivityItem activity;

  final int minutes;

  const ActivityDragPayload({required this.activity, required this.minutes});

  factory ActivityDragPayload.of(ActivityItem activity)
  {
    return ActivityDragPayload(
      activity: activity,
      minutes: activity.placement?.minutes ?? kDefaultActivityMinutes,
    );
  }

  bool get isAssigned => activity.isAssigned;
}

enum LessonPlacementKind
{
  create,
  move,
  resize,

  join,

  merge,
}

class LessonPlacement
{
  final LessonPlacementKind kind;

  final String teacherTaxCode;
  final int startMinutes;
  final int endMinutes;

  final int? availabilityId;

  final String mode;

  final List<int> bookingIds;
  final List<int> associationSubjectIds;

  final int? lessonId;

  final int? deleteLessonId;

  // Set instead of [lessonId] when placing an activity; never both.
  final int? activityId;

  final String? refusal;
  final List<String> warnings;

  // Refused for the teacher's competence alone, which the admin may waive.
  final bool lacksCompetence;

  // The admin chose to insert it anyway: the server skips its competence check.
  final bool waivesCompetence;

  const LessonPlacement({
    required this.teacherTaxCode,
    required this.startMinutes,
    required this.endMinutes,
    this.kind = LessonPlacementKind.create,
    this.availabilityId,
    this.mode = kPresenceMode,
    this.bookingIds = const [],
    this.associationSubjectIds = const [],
    this.lessonId,
    this.deleteLessonId,
    this.activityId,
    this.refusal,
    this.warnings = const [],
    this.lacksCompetence = false,
    this.waivesCompetence = false,
  });

  bool get isValid => refusal == null && availabilityId != null;

  bool get isValidWaivingCompetence => isValid || lacksCompetence;

  int get minutes => endMinutes - startMinutes;

  ({String teacher, int start, int end, String? refusal}) get signature =>
      (teacher: teacherTaxCode, start: startMinutes, end: endMinutes, refusal: refusal);

  LessonPlacement as(LessonPlacementKind newKind)
  {
    return LessonPlacement(
      teacherTaxCode: teacherTaxCode,
      startMinutes: startMinutes,
      endMinutes: endMinutes,
      kind: newKind,
      availabilityId: availabilityId,
      mode: mode,
      bookingIds: bookingIds,
      associationSubjectIds: associationSubjectIds,
      lessonId: lessonId,
      deleteLessonId: deleteLessonId,
      activityId: activityId,
      refusal: refusal,
      warnings: warnings,
      lacksCompetence: lacksCompetence,
      waivesCompetence: waivesCompetence,
    );
  }

  LessonPlacement waivingCompetence()
  {
    return LessonPlacement(
      teacherTaxCode: teacherTaxCode,
      startMinutes: startMinutes,
      endMinutes: endMinutes,
      kind: kind,
      availabilityId: availabilityId,
      mode: mode,
      bookingIds: bookingIds,
      associationSubjectIds: associationSubjectIds,
      lessonId: lessonId,
      deleteLessonId: deleteLessonId,
      activityId: activityId,
      warnings: warnings,
      waivesCompetence: true,
    );
  }
}

// [inPerson]: the teacher is called in for the band (see [bandModeOf]), so an online lesson
// is given from the association; otherwise it goes on hours offered online, where there are any.
AvailabilityItem? resolveAvailability({
  required List<AvailabilityItem> teacherAvailabilities,
  required String lessonMode,
  required int startMinutes,
  required int endMinutes,
  bool inPerson = true,
})
{
  AvailabilityItem? presence;
  AvailabilityItem? online;

  for (final slot in teacherAvailabilities)
  {
    final holds = minutesOfTimeOfDay(slot.startTime) <= startMinutes &&
        minutesOfTimeOfDay(slot.endTime) >= endMinutes;

    if (!holds)
    {
      continue;
    }

    if (slot.mode == kPresenceMode)
    {
      presence ??= slot;
    }
    else
    {
      online ??= slot;
    }
  }

  if (lessonMode == kPresenceMode)
  {
    return presence;
  }

  return inPerson ? presence ?? online : online ?? presence;
}

// One lesson or activity of a teacher's band, as the band's mode sees it. [inPerson]: a pupil
// in the building, or an activity; only hours offered in presence hold it.
typedef BandHour = ({int start, int end, bool inPerson});

// A teacher is called in or online for a whole band, never both: in as soon as a pupil is in
// the building or an activity is given; else online, on the hours offered online; else in.
// Null: no single mode holds every hour. The server settles the band by the same rule.
String? bandModeOf(List<BandHour> hours, List<AvailabilityItem> offered)
{
  bool holds(String mode)
  {
    return hours.every((hour) =>
        (mode == kPresenceMode || !hour.inPerson) &&
        offered.any((slot) =>
            slot.mode == mode &&
            minutesOfTimeOfDay(slot.startTime) <= hour.start &&
            minutesOfTimeOfDay(slot.endTime) >= hour.end));
  }

  final broughtIn = hours.any((hour) => hour.inPerson);

  for (final mode in broughtIn ? const [kPresenceMode, kOnlineMode] : const [kOnlineMode, kPresenceMode])
  {
    if (holds(mode))
    {
      return mode;
    }
  }

  return null;
}

List<BandHour> _laneHours(TeacherLane lane, {int? lessonId, int? deleteLessonId, int? activityId})
{
  return [
    for (final lesson in lane.lessons)
      if (lesson.id != lessonId && lesson.id != deleteLessonId)
        (start: lesson.startMinutes, end: lesson.endMinutes, inPerson: lesson.mode == kPresenceMode),
    for (final activity in lane.activities)
      if (activity.id != activityId) (start: activity.startMinutes, end: activity.endMinutes, inPerson: true),
  ];
}

// Refuses [hour] when the band keeps one mode without it but not with it; a band already
// mixed, from before the rule, is left as it was.
String? _refuseBandMode(TeacherLane lane, List<BandHour> others, BandHour hour, {required bool feminine})
{
  final before = bandModeOf(others, lane.availabilities);

  if (before == null || bandModeOf([...others, hour], lane.availabilities) != null)
  {
    return null;
  }

  if (before == kOnlineMode)
  {
    return calledOnlineRefusal(feminine: feminine);
  }

  final inBuilding = lane.availabilitiesIn(kPresenceMode)
    ..sort((a, b) => minutesOfTimeOfDay(a.startTime).compareTo(minutesOfTimeOfDay(b.startTime)));

  return calledInRefusal(
    [
      for (final slot in inBuilding) '${formatTimeOfDayShort(slot.startTime)} - ${formatTimeOfDayShort(slot.endTime)}',
    ].join(', '),
    feminine: feminine,
  );
}

// Shortest lesson of these bookings: a quarter hour only for a quarter-hour booking.
int _shortestFor(Iterable<int> bookingMinutes)
{
  return bookingMinutes.fold(kQuarterLessonMinutes, (shortest, minutes) => math.max(shortest, minimumLessonMinutes(minutes)));
}

String? _refuseHours({
  required CalendarDayIndex index,
  required List<SchedulableBooking> bookings,
  required int startMinutes,
  required int endMinutes,
})
{
  if (bookings.isEmpty)
  {
    return kNoBookingRefusal;
  }

  if (endMinutes - startMinutes < _shortestFor(bookings.map((entry) => entry.booking.duration)))
  {
    return kTooShortRefusal;
  }

  if (startMinutes < index.bandStart || endMinutes > index.bandEnd)
  {
    return kAcrossBandsRefusal;
  }

  return null;
}

String? _refusePresences({
  required List<SchedulableBooking> bookings,
  required int startMinutes,
  required int endMinutes,
})
{
  for (final entry in bookings)
  {
    if (!entry.fitsAWindow(startMinutes, endMinutes))
    {
      return outsidePresenceRefusal(entry.presence.student.fullName, entry.hoursLabel);
    }
  }

  return null;
}

String? _refuseOccupancy({
  required TeacherLane lane,
  required String mode,
  required Set<String> students,
  required Set<String> uncapped,
  required int startMinutes,
  required int endMinutes,
  int? lessonId,
  int? deleteLessonId,
})
{
  // Lessons in the building may run alongside an activity; online ones may not.
  final busy = mode == kOnlineMode &&
      lane.activities.any(
        (activity) => spansOverlap(startMinutes, endMinutes, activity.startMinutes, activity.endMinutes),
      );

  if (busy)
  {
    return kOnlineCannotOverlapRefusal;
  }

  final others = [
    for (final lesson in lane.lessons)
      if (lesson.id != lessonId && lesson.id != deleteLessonId) lesson,
  ];

  final overlapping = [
    for (final lesson in others)
      if (spansOverlap(startMinutes, endMinutes, lesson.startMinutes, lesson.endMinutes)) lesson,
  ];

  if (overlapping.isNotEmpty && (mode == kOnlineMode || overlapping.any((lesson) => lesson.mode == kOnlineMode)))
  {
    return kOnlineCannotOverlapRefusal;
  }

  (int, int, int, int) span(int start, int end, Set<String> pupils)
  {
    return (start, end, pupils.length, pupils.where((pupil) => !uncapped.contains(pupil)).length);
  }

  final crowded = overcrowded(
    [
      for (final lesson in others) span(lesson.startMinutes, lesson.endMinutes, lesson.studentTaxCodes),
      span(startMinutes, endMinutes, students),
    ],
    limit: kMaxConcurrentStudents,
  );

  return crowded ? kTooManyStudentsRefusal : null;
}

String? _refuseStudentClash({
  required CalendarDayIndex index,
  required List<SchedulableBooking> bookings,
  required int startMinutes,
  required int endMinutes,
  int? lessonId,
  int? deleteLessonId,
})
{
  for (final entry in bookings)
  {
    final taken = index.lessonsByStudent[entry.presence.studentTaxCode] ?? const <LessonItem>[];

    for (final lesson in taken)
    {
      if (lesson.id == lessonId || lesson.id == deleteLessonId)
      {
        continue;
      }

      if (spansOverlap(startMinutes, endMinutes, lesson.startMinutes, lesson.endMinutes))
      {
        return studentOverlapRefusal(entry.presence.student.fullName);
      }
    }
  }

  return null;
}

String? _refuseDisciplines({
  required List<SchedulableBooking> bookings,
  required Set<int> disciplineIds,
})
{
  final requested = <int>{for (final entry in bookings) ...entry.requestedDisciplineIds};

  if (disciplineIds.difference(requested).isNotEmpty)
  {
    return kDisciplineNotRequestedRefusal;
  }

  if (disciplineIds.isEmpty)
  {
    final anyWithDisciplines = bookings.any((entry) => entry.booking.kind != BookingRequestKind.service);

    return anyWithDisciplines ? kLessonWithoutDisciplineRefusal : null;
  }

  for (final entry in bookings)
  {
    if (entry.booking.kind == BookingRequestKind.service)
    {
      return kLessonWithoutDisciplineRefusal;
    }

    if (entry.requestedDisciplineIds.intersection(disciplineIds).isEmpty)
    {
      return kBookingNotOnLessonSubjectRefusal;
    }
  }

  return null;
}

String? _refuseCompetence({
  required CalendarDayIndex index,
  required String teacherTaxCode,
  required List<SchedulableBooking> bookings,
  required Set<int> disciplineIds,
})
{
  if (index.waivesCompetence([for (final entry in bookings) entry.id], teacherTaxCode))
  {
    return null;
  }

  final missing = missingCompetence(
    index,
    teacherTaxCode: teacherTaxCode,
    disciplineIds: disciplineIds,
    programmes: programmesOf(index, bookings.map((entry) => entry.presence.studentTaxCode)),
  );

  if (missing.isNotEmpty)
  {
    return missingCompetenceRefusal(index.namesOf(missing), feminine: index.isFemale(teacherTaxCode));
  }

  if (disciplineIds.isNotEmpty)
  {
    return null;
  }

  final offered = index.serviceNamesByTeacher[teacherTaxCode] ?? const <String>{};
  final wanted = <String>{
    for (final entry in bookings)
      if (entry.booking.serviceName != null) entry.booking.serviceName!,
  };
  final unserved = wanted.difference(offered);

  return unserved.isEmpty ? null : missingServiceRefusal(unserved, feminine: index.isFemale(teacherTaxCode));
}

String? _refuseBudget({
  required CalendarDayIndex index,
  required List<SchedulableBooking> bookings,
  required Set<int> disciplineIds,
  required int startMinutes,
  required int endMinutes,
  int? lessonId,
  int? deleteLessonId,
})
{
  for (final entry in bookings)
  {
    if (entry.isLocked)
    {
      return kSettledRefusal;
    }

    final otherParts = entry.parts.where((part) => part.id != lessonId && part.id != deleteLessonId).toList();

    if (otherParts.length + 1 > kMaxLessonParts)
    {
      return kTooManyPartsRefusal;
    }

    final spent = otherParts.fold(0, (total, part) => total + part.minutes);
    final available = entry.booking.duration - spent;

    if (endMinutes - startMinutes > available)
    {
      return remainingMinutesRefusal(available);
    }

    final coveredByOthers = <int>{for (final part in otherParts) ...part.disciplineIds};
    final leftOut = entry.requestedDisciplineIds
        .difference(disciplineIds)
        .difference(coveredByOthers);

    if (leftOut.isNotEmpty && otherParts.length + 1 < kMaxLessonParts)
    {
      // Keep room for the disciplines this part leaves out to fit a second part.
      final ceiling = available - kMinimumLessonMinutes;

      if (endMinutes - startMinutes > ceiling)
      {
        return leaveRoomForTheRestRefusal(ceiling, index.namesOf(leftOut));
      }
    }

    for (final part in otherParts)
    {
      if (part.band != index.band)
      {
        return kOtherPartBandRefusal;
      }
    }
  }

  return null;
}

LessonPlacement validatePlacement({
  required CalendarDayIndex index,
  required String teacherTaxCode,
  required int startMinutes,
  required int endMinutes,
  required List<SchedulableBooking> bookings,
  required Set<int> disciplineIds,
  int? lessonId,
  int? deleteLessonId,
})
{
  LessonPlacement placement(
    String? refusal, {
    int? availabilityId,
    String mode = kPresenceMode,
    List<String> warnings = const [],
    bool lacksCompetence = false,
  })
  {
    return LessonPlacement(
      teacherTaxCode: teacherTaxCode,
      startMinutes: startMinutes,
      endMinutes: endMinutes,
      availabilityId: availabilityId,
      mode: mode,
      bookingIds: [for (final entry in bookings) entry.id],
      associationSubjectIds: disciplineIds.toList()..sort(),
      lessonId: lessonId,
      deleteLessonId: deleteLessonId,
      refusal: refusal,
      warnings: warnings,
      lacksCompetence: lacksCompetence,
    );
  }

  final hoursRefusal = _refuseHours(
    index: index,
    bookings: bookings,
    startMinutes: startMinutes,
    endMinutes: endMinutes,
  );

  if (hoursRefusal != null)
  {
    return placement(hoursRefusal);
  }

  final bool feminine = index.isFemale(teacherTaxCode);

  if (index.excludedTeachers.contains(teacherTaxCode))
  {
    return placement(excludedTeacherRefusal(feminine: feminine));
  }

  final lane = index.lanesByTeacher[teacherTaxCode];

  if (lane == null)
  {
    return placement(outsideAvailabilityRefusal(feminine: feminine));
  }

  final modes = bookings.map((entry) => entry.presence.mode).toSet();

  if (modes.length > 1)
  {
    return placement(kMixedModesRefusal);
  }

  final mode = modes.single;

  final BandHour hour = (start: startMinutes, end: endMinutes, inPerson: mode == kPresenceMode);
  final others = _laneHours(lane, lessonId: lessonId, deleteLessonId: deleteLessonId);
  final bandMode = bandModeOf([...others, hour], lane.availabilities);

  final availability = resolveAvailability(
    teacherAvailabilities: lane.availabilities,
    lessonMode: mode,
    startMinutes: startMinutes,
    endMinutes: endMinutes,
    inPerson: bandMode == kPresenceMode || (bandMode == null && others.any((other) => other.inPerson)),
  );

  if (availability == null)
  {
    final onlyOnline = mode == kPresenceMode &&
        lane.availabilitiesIn(kOnlineMode).any((slot) =>
            minutesOfTimeOfDay(slot.startTime) <= startMinutes &&
            minutesOfTimeOfDay(slot.endTime) >= endMinutes);

    return placement(onlyOnline ? kTeacherAtHomeRefusal : outsideAvailabilityRefusal(feminine: feminine));
  }

  final students = <String>{for (final entry in bookings) entry.presence.studentTaxCode};

  final refusal = _refusePresences(
        bookings: bookings,
        startMinutes: startMinutes,
        endMinutes: endMinutes,
      ) ??
      _refuseOccupancy(
        lane: lane,
        mode: mode,
        students: students,
        uncapped: index.uncappedStudents,
        startMinutes: startMinutes,
        endMinutes: endMinutes,
        lessonId: lessonId,
        deleteLessonId: deleteLessonId,
      ) ??
      _refuseStudentClash(
        index: index,
        bookings: bookings,
        startMinutes: startMinutes,
        endMinutes: endMinutes,
        lessonId: lessonId,
        deleteLessonId: deleteLessonId,
      ) ??
      _refuseBandMode(lane, others, hour, feminine: feminine) ??
      _refuseDisciplines(bookings: bookings, disciplineIds: disciplineIds) ??
      _refuseBudget(
        index: index,
        bookings: bookings,
        disciplineIds: disciplineIds,
        startMinutes: startMinutes,
        endMinutes: endMinutes,
        lessonId: lessonId,
        deleteLessonId: deleteLessonId,
      );

  if (refusal != null)
  {
    return placement(refusal);
  }

  final warnings = <String>[
    for (final entry in bookings)
      if (entry.booking.notPreferredTeacherTaxCodes.contains(teacherTaxCode))
        notPreferredWarning(lane.teacher.fullName, entry.presence.student.fullName, feminine: feminine),
  ];

  // Checked last, so that when it refuses it is the only obstacle left to waive.
  final competenceRefusal = _refuseCompetence(
    index: index,
    teacherTaxCode: teacherTaxCode,
    bookings: bookings,
    disciplineIds: disciplineIds,
  );

  return placement(
    competenceRefusal,
    availabilityId: availability.id,
    mode: mode,
    warnings: warnings,
    lacksCompetence: competenceRefusal != null,
  );
}

// Must be asked of the index as it stands before the write.
bool overlapsACertifiedStudent(CalendarDayIndex index, LessonPlacement placement)
{
  if (index.certifiedStudents.isEmpty)
  {
    return false;
  }

  final alongside = [
    for (final lesson in index.lanesByTeacher[placement.teacherTaxCode]?.lessons ?? const <LessonItem>[])
      if (lesson.id != placement.lessonId &&
          lesson.id != placement.deleteLessonId &&
          spansOverlap(placement.startMinutes, placement.endMinutes, lesson.startMinutes, lesson.endMinutes))
        lesson,
  ];

  if (alongside.isEmpty)
  {
    return false;
  }

  final students = <String>{
    for (final id in placement.bookingIds)
      if (index.bookingsById[id] case final entry?) entry.presence.studentTaxCode,
    for (final lesson in alongside) ...lesson.studentTaxCodes,
  };

  return students.any(index.certifiedStudents.contains);
}

String noTeacherReason(CalendarDayIndex index, SchedulableBooking entry, Set<int> disciplineIds)
{
  final noneFree = tr(
    'Nessun docente è libero nelle ore di ${entry.presence.student.fullName} '
        '(${entry.hoursLabel}).',
    "No teacher is free during ${entry.presence.student.fullName}'s hours (${entry.hoursLabel}).",
  );

  final service = entry.booking.serviceName;

  if (service != null)
  {
    final offering = index.callableLanes.where(
      (lane) => (index.serviceNamesByTeacher[lane.teacherTaxCode] ?? const <String>{}).contains(service),
    );

    return offering.isEmpty
        ? tr('Nessun docente disponibile ha la competenza per: $service.', 'No available teacher is qualified for: $service.')
        : noneFree;
  }

  final programmes = programmesOf(index, [entry.presence.studentTaxCode]);

  final competent = index.callableLanes.where((lane) => missingCompetence(
        index,
        teacherTaxCode: lane.teacherTaxCode,
        disciplineIds: disciplineIds,
        programmes: programmes,
      ).isEmpty);

  if (disciplineIds.isNotEmpty && competent.isEmpty)
  {
    return tr(
      'Nessun docente della giornata ha la competenza per: '
          '${index.namesOf(disciplineIds).join(', ')}.',
      "None of the day's teachers is qualified for: ${index.namesOf(disciplineIds).join(', ')}.",
    );
  }

  return noneFree;
}

bool canPlanSomething(CalendarDayIndex index, SchedulableBooking entry)
{
  final stretches = entry.windowsIn(index.bandStart, index.bandEnd);
  final shortest = minimumLessonMinutes(entry.booking.duration);

  final wanted = entry.requestedDisciplineIds.isEmpty
      ? <Set<int>>[const {}]
      : [for (final id in entry.requestedDisciplineIds) {id}];

  for (final lane in index.callableLanes)
  {
    for (final availability in lane.availabilitiesTaking(entry.presence.mode))
    {
      final offered = [
        (minutesOfTimeOfDay(availability.startTime), minutesOfTimeOfDay(availability.endTime)),
      ];

      for (final window in intersectWindows(offered, stretches))
      {
        if (window.$2 - window.$1 < shortest)
        {
          continue;
        }

        for (final disciplineIds in wanted)
        {
          for (var start = snapToQuarter(window.$1); start + shortest <= window.$2; start += kQuarterHour)
          {
            final placement = validatePlacement(
              index: index,
              teacherTaxCode: lane.teacherTaxCode,
              startMinutes: start,
              endMinutes: start + shortest,
              bookings: [entry],
              disciplineIds: disciplineIds,
            );

            if (placement.isValid)
            {
              return true;
            }
          }
        }
      }
    }
  }

  return false;
}

Set<int> programmesOf(CalendarDayIndex index, Iterable<String> studentTaxCodes)
{
  return {
    for (final taxCode in studentTaxCodes)
      if (index.studyProgrammeByStudent[taxCode] != null) index.studyProgrammeByStudent[taxCode]!,
  };
}

Set<int> missingCompetence(
  CalendarDayIndex index, {
  required String teacherTaxCode,
  required Set<int> disciplineIds,
  required Set<int> programmes,
})
{
  final pairs = index.competencePairsByTeacher[teacherTaxCode] ?? const <(int, int)>{};
  final flat = index.competenceIdsByTeacher[teacherTaxCode] ?? const <int>{};

  final missing = <int>{};

  for (final disciplineId in disciplineIds)
  {
    final withinAny = programmes.any(
      (programme) => index.disciplinesByProgramme[programme]?.contains(disciplineId) ?? false,
    );

    if (programmes.isEmpty || !withinAny)
    {
      if (!flat.contains(disciplineId))
      {
        missing.add(disciplineId);
      }

      continue;
    }

    if (programmes.any((programme) => !pairs.contains((disciplineId, programme))))
    {
      missing.add(disciplineId);
    }
  }

  return missing;
}

Set<String> teachersWhoCouldTeach(CalendarDayIndex index, CalendarDragPayload payload)
{
  final (disciplineIds, services, students, bookingIds) = switch (payload)
  {
    BookingDragPayload(:final entry, :final disciplineIds) => (
        disciplineIds,
        {?entry.booking.serviceName},
        {entry.presence.studentTaxCode},
        {entry.id},
      ),
    LessonDragPayload(:final lesson) => (
        lesson.disciplineIds,
        {
          for (final link in lesson.bookings)
            if (link.booking.serviceName != null) link.booking.serviceName!,
        },
        lesson.studentTaxCodes,
        lesson.bookingIds,
      ),
    // Activities require no competence: any teacher qualifies.
    ActivityDragPayload() => (const <int>{}, const <String>{}, const <String>{}, const <int>{}),
  };

  final programmes = programmesOf(index, students);

  bool competent(String teacherTaxCode)
  {
    return missingCompetence(
          index,
          teacherTaxCode: teacherTaxCode,
          disciplineIds: disciplineIds,
          programmes: programmes,
        ).isEmpty &&
        services.difference(index.serviceNamesByTeacher[teacherTaxCode] ?? const <String>{}).isEmpty;
  }

  return {
    for (final lane in index.callableLanes)
      if (index.waivesCompetence(bookingIds, lane.teacherTaxCode) || competent(lane.teacherTaxCode))
        lane.teacherTaxCode,
  };
}

// [within]: as for [planMove]; a request dropped too near the end keeps its shortest, ending there.
LessonPlacement planDrop(
  CalendarDayIndex index,
  BookingDragPayload drag,
  String teacherTaxCode,
  int startMinutes, {
  (int, int)? within,
})
{
  final entry = drag.entry;
  final lane = index.lanesByTeacher[teacherTaxCode];

  if (lane == null)
  {
    return LessonPlacement(
      teacherTaxCode: teacherTaxCode,
      startMinutes: startMinutes,
      endMinutes: startMinutes + drag.minutes,
      refusal: outsideAvailabilityRefusal(feminine: index.isFemale(teacherTaxCode)),
    );
  }

  final host = _hostAt(lane, entry, startMinutes);

  if (host != null)
  {
    final joined = {...host.disciplineIds, ...drag.disciplineIds};
    final grown = _grownEnd(index, lane, entry, host, drag.minutes);

    LessonPlacement join(int endMinutes)
    {
      return validatePlacement(
        index: index,
        teacherTaxCode: teacherTaxCode,
        startMinutes: host.startMinutes,
        endMinutes: endMinutes,
        bookings: [entry],
        disciplineIds: joined,
        lessonId: host.id,
      ).as(LessonPlacementKind.join);
    }

    final placement = join(grown);

    if (placement.isValidWaivingCompetence || grown == host.endMinutes)
    {
      return placement;
    }

    return join(host.endMinutes);
  }

  final last = math.min(within?.$2 ?? index.bandEnd, index.bandEnd);
  final shortest = minimumLessonMinutes(entry.booking.duration);
  final pushed = math.min(startMinutes, last - shortest);
  final (start, end) = _squeezedIntoHours(lane, entry.presence.mode, pushed, pushed + drag.minutes, shortest);
  final ceiling = math.min(_roomAt(index, lane, entry, start), last - start);
  final minutes = snapQuarterDown((end - start).clamp(0, ceiling));

  // Too little room: its whole length, never past the end, so the refusal names what is in the way.
  return validatePlacement(
    index: index,
    teacherTaxCode: teacherTaxCode,
    startMinutes: start,
    endMinutes: minutes < shortest ? math.min(start + drag.minutes, last) : start + minutes,
    bookings: [entry],
    disciplineIds: drag.disciplineIds,
  );
}

LessonItem? _hostAt(TeacherLane lane, SchedulableBooking entry, int startMinutes)
{
  for (final lesson in lane.lessons)
  {
    final carries = lesson.bookings.any((booking) => booking.id == entry.id);

    if (carries && startMinutes >= lesson.startMinutes && startMinutes < lesson.endMinutes)
    {
      return lesson;
    }
  }

  return null;
}

int _grownEnd(CalendarDayIndex index, TeacherLane lane, SchedulableBooking entry, LessonItem host, int minutes)
{
  final ceiling = _roomAt(index, lane, entry, host.startMinutes, ignoring: host.id);
  final grown = snapQuarterDown(math.min(host.minutes + minutes, ceiling));

  return grown > host.minutes ? host.startMinutes + grown : host.endMinutes;
}

// [start, end) pushed over an end of the teacher's hours is squeezed against it, as against the
// band's, never under [shortest]: inside the stretch it overlaps the most. In presence only the
// hours offered in presence hold a lesson, online either kind. Left as it is when it already fits,
// overlaps no stretch, or the stretch is too short for it.
(int, int) _squeezedIntoHours(TeacherLane lane, String mode, int start, int end, int shortest)
{
  final stretches = [
    for (final slot in lane.availabilities)
      if (mode == kOnlineMode || slot.mode == kPresenceMode)
        (minutesOfTimeOfDay(slot.startTime), minutesOfTimeOfDay(slot.endTime)),
  ];

  if (stretches.any((stretch) => stretch.$1 <= start && end <= stretch.$2))
  {
    return (start, end);
  }

  (int, int)? held;
  var most = 0;

  for (final stretch in stretches)
  {
    final int shared = math.min(end, stretch.$2) - math.max(start, stretch.$1);

    if (shared > most)
    {
      most = shared;
      held = stretch;
    }
  }

  if (held == null || held.$2 - held.$1 < shortest)
  {
    return (start, end);
  }

  var (first, last) = (start, end);

  if (last > held.$2)
  {
    last = held.$2;
    first = math.min(first, last - shortest);
  }

  if (first < held.$1)
  {
    first = held.$1;
    last = math.max(last, first + shortest);
  }

  return (first, last);
}

int _roomAt(CalendarDayIndex index, TeacherLane lane, SchedulableBooking entry, int startMinutes, {int? ignoring})
{
  var ceiling = index.bandEnd - startMinutes;

  final presenceEnd = entry.windowAt(startMinutes)?.$2 ?? startMinutes;
  ceiling = ceiling < presenceEnd - startMinutes ? ceiling : presenceEnd - startMinutes;

  final availability = lane.availabilities
      .where((slot) => minutesOfTimeOfDay(slot.startTime) <= startMinutes && minutesOfTimeOfDay(slot.endTime) > startMinutes)
      .fold<int?>(null, (widest, slot)
  {
    final end = minutesOfTimeOfDay(slot.endTime);

    return widest == null || end > widest ? end : widest;
  });

  if (availability != null)
  {
    ceiling = ceiling < availability - startMinutes ? ceiling : availability - startMinutes;
  }

  for (final lesson in lane.lessons)
  {
    if (lesson.id == ignoring)
    {
      continue;
    }

    if (lesson.startMinutes >= startMinutes && lesson.startMinutes - startMinutes < ceiling)
    {
      ceiling = lesson.startMinutes - startMinutes;
    }
  }

  return ceiling < 0 ? 0 : ceiling;
}

int _roomBefore(CalendarDayIndex index, TeacherLane lane, SchedulableBooking entry, int endMinutes)
{
  var ceiling = endMinutes - index.bandStart;

  final presenceStart = entry.windowEndingAfter(endMinutes)?.$1 ?? endMinutes;
  ceiling = math.min(ceiling, endMinutes - presenceStart);

  final availability = lane.availabilities
      .where((slot) => minutesOfTimeOfDay(slot.startTime) < endMinutes && minutesOfTimeOfDay(slot.endTime) >= endMinutes)
      .fold<int?>(null, (earliest, slot)
  {
    final start = minutesOfTimeOfDay(slot.startTime);

    return earliest == null || start < earliest ? start : earliest;
  });

  if (availability != null)
  {
    ceiling = math.min(ceiling, endMinutes - availability);
  }

  for (final lesson in lane.lessons)
  {
    if (lesson.endMinutes <= endMinutes)
    {
      ceiling = math.min(ceiling, endMinutes - lesson.endMinutes);
    }
  }

  return ceiling < 0 ? 0 : ceiling;
}

// [within]: the ends a lesson pushed over is squeezed against, as against another lesson, never
// under its shortest; the band's own by default.
LessonPlacement planMove(
  CalendarDayIndex index,
  LessonItem lesson,
  String teacherTaxCode,
  int startMinutes, {
  (int, int)? within,
})
{
  final bookings = _bookingsOf(index, lesson);
  final (first, last) = within ?? (index.bandStart, index.bandEnd);
  final shortest = _shortestOf(lesson);

  var start = startMinutes;
  var end = startMinutes + lesson.minutes;

  if (end > last)
  {
    end = last;
    start = math.min(start, end - shortest);
  }

  if (start < first)
  {
    start = first;
    end = math.max(end, start + shortest);
  }

  final lane = index.lanesByTeacher[teacherTaxCode];

  if (lane != null)
  {
    (start, end) = _squeezedIntoHours(lane, lesson.mode, start, end, shortest);
  }

  if (lesson.isLocked)
  {
    return LessonPlacement(
      teacherTaxCode: teacherTaxCode,
      startMinutes: start,
      endMinutes: end,
      kind: LessonPlacementKind.move,
      lessonId: lesson.id,
      refusal: kSettledRefusal,
    );
  }

  return validatePlacement(
    index: index,
    teacherTaxCode: teacherTaxCode,
    startMinutes: start,
    endMinutes: end,
    bookings: bookings,
    disciplineIds: lesson.disciplineIds,
    lessonId: lesson.id,
  ).as(LessonPlacementKind.move);
}

LessonPlacement planResize(CalendarDayIndex index, LessonItem lesson, int startMinutes, int endMinutes)
{
  if (lesson.isLocked)
  {
    return LessonPlacement(
      teacherTaxCode: lesson.teacherTaxCode,
      startMinutes: startMinutes,
      endMinutes: endMinutes,
      kind: LessonPlacementKind.resize,
      lessonId: lesson.id,
      refusal: kSettledRefusal,
    );
  }

  return validatePlacement(
    index: index,
    teacherTaxCode: lesson.teacherTaxCode,
    startMinutes: startMinutes,
    endMinutes: endMinutes,
    bookings: _bookingsOf(index, lesson),
    disciplineIds: lesson.disciplineIds,
    lessonId: lesson.id,
  ).as(LessonPlacementKind.resize);
}

int resizeCeiling(CalendarDayIndex index, LessonItem lesson)
{
  var ceiling = -1;

  for (final entry in lesson.bookings)
  {
    final booking = index.bookingsById[entry.id];

    if (booking == null)
    {
      continue;
    }

    var available = booking.remainingExcluding(lesson.id);

    final others = booking.parts.where((part) => part.id != lesson.id).toList();
    final coveredByOthers = <int>{for (final part in others) ...part.disciplineIds};
    final leftOut = booking.requestedDisciplineIds
        .difference(lesson.disciplineIds)
        .difference(coveredByOthers);

    if (leftOut.isNotEmpty && others.length + 1 < kMaxLessonParts)
    {
      available -= kMinimumLessonMinutes;
    }

    if (ceiling < 0 || available < ceiling)
    {
      ceiling = available;
    }
  }

  final shortest = _shortestOf(lesson);

  return ceiling < shortest ? shortest : ceiling;
}

int _shortestOf(LessonItem lesson) => _shortestFor(lesson.bookings.map((entry) => entry.booking.duration));

LessonPlacement planResizeWithin(CalendarDayIndex index, LessonItem lesson, int startMinutes, int endMinutes)
{
  final ceiling = resizeCeiling(index, lesson);
  final shortest = _shortestOf(lesson);

  if (endMinutes == lesson.endMinutes)
  {
    final earliest = endMinutes - ceiling;
    final latest = endMinutes - shortest;

    return planResize(index, lesson, startMinutes.clamp(earliest, latest), endMinutes);
  }

  return planResize(
    index,
    lesson,
    startMinutes,
    endMinutes.clamp(startMinutes + shortest, startMinutes + ceiling),
  );
}

LessonPlacement? planSplitRemainder(
  CalendarDayIndex index,
  LessonItem lesson,
  int startMinutes,
  int endMinutes, {
  (int, int)? reached,
})
{
  if (lesson.isLocked)
  {
    return null;
  }

  final bookings = _bookingsOf(index, lesson);
  final lane = index.lanesByTeacher[lesson.teacherTaxCode];

  if (bookings.isEmpty || lane == null)
  {
    return null;
  }

  if (bookings.any((entry) => entry.parts.length >= kMaxLessonParts))
  {
    return null;
  }

  if (endMinutes - startMinutes >= lesson.minutes)
  {
    return null;
  }

  final fromTheLeft = startMinutes > lesson.startMinutes;

  final was = reached == null
      ? (lesson.startMinutes, lesson.endMinutes)
      : (
          math.min(reached.$1, lesson.startMinutes),
          math.max(reached.$2, lesson.endMinutes),
        );

  var minutes = fromTheLeft ? startMinutes - was.$1 : was.$2 - endMinutes;

  for (final entry in bookings)
  {
    final unspent = entry.remainingExcluding(lesson.id) - (endMinutes - startMinutes);

    final room = fromTheLeft
        ? _roomBefore(index, lane, entry, startMinutes)
        : _roomAt(index, lane, entry, endMinutes);

    minutes = math.min(minutes, math.min(unspent, room));
  }

  if (minutes < kMinimumLessonMinutes)
  {
    return null;
  }

  final (freedStart, freedEnd) = fromTheLeft
      ? (startMinutes - minutes, startMinutes)
      : (endMinutes, endMinutes + minutes);

  final coveredElsewhere = <int>{
    for (final entry in bookings)
      for (final part in entry.parts)
        if (part.id != lesson.id) ...part.disciplineIds,
  };

  final leftOut = <int>{for (final entry in bookings) ...entry.requestedDisciplineIds}
      .difference(lesson.disciplineIds)
      .difference(coveredElsewhere);

  final judged = validatePlacement(
    index: index,
    teacherTaxCode: lesson.teacherTaxCode,
    startMinutes: freedStart,
    endMinutes: freedEnd,
    bookings: bookings,
    disciplineIds: leftOut.isNotEmpty ? leftOut : lesson.disciplineIds,
    lessonId: lesson.id,
  );

  if (!judged.isValid)
  {
    return null;
  }

  return LessonPlacement(
    teacherTaxCode: judged.teacherTaxCode,
    startMinutes: freedStart,
    endMinutes: freedEnd,
    availabilityId: judged.availabilityId,
    mode: judged.mode,
    bookingIds: judged.bookingIds,
    associationSubjectIds: judged.associationSubjectIds,
    warnings: judged.warnings,
  );
}

SchedulableBooking? sharedSplitBooking(CalendarDayIndex index, LessonItem first, LessonItem second)
{
  final shared = first.bookingIds.intersection(second.bookingIds);

  if (shared.length != 1)
  {
    return null;
  }

  final entry = index.bookingsById[shared.single];

  return entry != null && entry.parts.length == 2 ? entry : null;
}

LessonPlacement? planMerge(
  CalendarDayIndex index,
  SchedulableBooking entry, {
  String? keepTeacher,
  int? keepLessonId,
})
{
  if (entry.parts.length < 2)
  {
    return null;
  }

  final ordered = [...entry.parts]..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));

  final survivor = keepLessonId != null
      ? ordered.firstWhere((lesson) => lesson.id == keepLessonId, orElse: () => ordered.first)
      : keepTeacher == null
          ? ordered.first
          : ordered.firstWhere((lesson) => lesson.teacherTaxCode == keepTeacher, orElse: () => ordered.first);

  final dropped = ordered.firstWhere((lesson) => lesson.id != survivor.id);

  final minutes = ordered.fold(0, (total, lesson) => total + lesson.minutes);

  final bookings = <int, SchedulableBooking>{
    for (final lesson in ordered)
      for (final booking in _bookingsOf(index, lesson)) booking.id: booking,
  };

  LessonPlacement grownFrom(int startMinutes)
  {
    return validatePlacement(
      index: index,
      teacherTaxCode: survivor.teacherTaxCode,
      startMinutes: startMinutes,
      endMinutes: startMinutes + minutes,
      bookings: bookings.values.toList(),
      disciplineIds: {for (final lesson in ordered) ...lesson.disciplineIds},
      lessonId: survivor.id,
      deleteLessonId: dropped.id,
    ).as(LessonPlacementKind.merge);
  }

  final rightwards = grownFrom(survivor.startMinutes);
  final leftwards = grownFrom(survivor.endMinutes - minutes);

  if (!rightwards.isValidWaivingCompetence)
  {
    return leftwards.isValidWaivingCompetence ? leftwards : rightwards;
  }

  if (!leftwards.isValidWaivingCompetence)
  {
    return rightwards;
  }

  final lane = index.lanesByTeacher[survivor.teacherTaxCode];

  int disturbance(LessonPlacement placement)
  {
    return lane == null
        ? 0
        : lane.lessons
            .where((lesson) =>
                lesson.id != survivor.id &&
                lesson.id != dropped.id &&
                spansOverlap(placement.startMinutes, placement.endMinutes, lesson.startMinutes, lesson.endMinutes))
            .length;
  }

  return disturbance(leftwards) < disturbance(rightwards) ? leftwards : rightwards;
}

List<SchedulableBooking> _bookingsOf(CalendarDayIndex index, LessonItem lesson)
{
  return [
    for (final entry in lesson.bookings)
      if (index.bookingsById[entry.id] != null) index.bookingsById[entry.id]!,
  ];
}

// Unlike lessons: no competence or pupil checks, only teacher availability.
LessonPlacement validateActivityPlacement({
  required CalendarDayIndex index,
  required ActivityItem activity,
  required String teacherTaxCode,
  required int startMinutes,
  required int endMinutes,
  LessonPlacementKind kind = LessonPlacementKind.create,
})
{
  LessonPlacement placement(String? refusal, {int? availabilityId})
  {
    return LessonPlacement(
      teacherTaxCode: teacherTaxCode,
      startMinutes: startMinutes,
      endMinutes: endMinutes,
      kind: kind,
      availabilityId: availabilityId,
      activityId: activity.id,
      refusal: refusal,
    );
  }

  if (activity.isLocked)
  {
    return placement(kActivitySettledRefusal);
  }

  if (endMinutes - startMinutes < kMinimumActivityMinutes)
  {
    return placement(kActivityTooShortRefusal);
  }

  if (activity.band != index.band || startMinutes < index.bandStart || endMinutes > index.bandEnd)
  {
    return placement(kActivityAcrossBandsRefusal);
  }

  final bool feminine = index.isFemale(teacherTaxCode);

  if (index.excludedTeachers.contains(teacherTaxCode))
  {
    return placement(excludedTeacherRefusal(feminine: feminine));
  }

  final lane = index.lanesByTeacher[teacherTaxCode];

  if (lane == null)
  {
    return placement(outsideAvailabilityRefusal(feminine: feminine));
  }

  // Activities happen at the association: hours offered online never hold one.
  final availability = resolveAvailability(
    teacherAvailabilities: lane.availabilities,
    lessonMode: kPresenceMode,
    startMinutes: startMinutes,
    endMinutes: endMinutes,
  );

  if (availability == null)
  {
    final fromHome = lane.availabilitiesIn(kOnlineMode).any((slot) =>
        minutesOfTimeOfDay(slot.startTime) <= startMinutes && minutesOfTimeOfDay(slot.endTime) >= endMinutes);

    return placement(
      fromHome ? activityFromHomeRefusal(feminine: feminine) : outsideAvailabilityRefusal(feminine: feminine),
    );
  }

  for (final lesson in lane.lessons)
  {
    if (lesson.mode == kOnlineMode && spansOverlap(startMinutes, endMinutes, lesson.startMinutes, lesson.endMinutes))
    {
      return placement(kOnlineCannotOverlapRefusal);
    }
  }

  for (final other in lane.activities)
  {
    if (other.id != activity.id &&
        spansOverlap(startMinutes, endMinutes, other.startMinutes, other.endMinutes))
    {
      return placement(activityOverActivityRefusal(feminine: feminine));
    }
  }

  final modeRefusal = _refuseBandMode(
    lane,
    _laneHours(lane, activityId: activity.id),
    (start: startMinutes, end: endMinutes, inPerson: true),
    feminine: feminine,
  );

  if (modeRefusal != null)
  {
    return placement(modeRefusal);
  }

  return placement(null, availabilityId: availability.id);
}

// Only shortens a new activity: a moved one keeps its length, and a misfit is refused.
int _activityRoomAt(CalendarDayIndex index, TeacherLane lane, int startMinutes, {int? ignoring})
{
  var ceiling = index.bandEnd;

  for (final slot in lane.availabilities)
  {
    final start = minutesOfTimeOfDay(slot.startTime);
    final end = minutesOfTimeOfDay(slot.endTime);

    if (start <= startMinutes && end > startMinutes && end < ceiling)
    {
      ceiling = end;
    }
  }

  for (final lesson in lane.lessons)
  {
    if (lesson.startMinutes >= startMinutes && lesson.startMinutes < ceiling)
    {
      ceiling = lesson.startMinutes;
    }
  }

  for (final activity in lane.activities)
  {
    if (activity.id != ignoring &&
        activity.startMinutes >= startMinutes &&
        activity.startMinutes < ceiling)
    {
      ceiling = activity.startMinutes;
    }
  }

  return ceiling - startMinutes;
}

// [within]: as for [planMove], down to a quarter of an hour; a new activity too near the end keeps
// a quarter of an hour, ending there.
LessonPlacement planActivityDrop(
  CalendarDayIndex index,
  ActivityDragPayload drag,
  String teacherTaxCode,
  int startMinutes, {
  (int, int)? within,
})
{
  final activity = drag.activity;
  final kind = drag.isAssigned ? LessonPlacementKind.move : LessonPlacementKind.create;
  final lane = index.lanesByTeacher[teacherTaxCode];

  if (lane == null)
  {
    return LessonPlacement(
      teacherTaxCode: teacherTaxCode,
      startMinutes: startMinutes,
      endMinutes: startMinutes + drag.minutes,
      kind: kind,
      activityId: activity.id,
      refusal: outsideAvailabilityRefusal(feminine: index.isFemale(teacherTaxCode)),
    );
  }

  final (first, last) = within ?? (index.bandStart, index.bandEnd);

  var start = startMinutes;
  var end = startMinutes + drag.minutes;

  if (drag.isAssigned)
  {
    if (end > last)
    {
      end = last;
      start = math.min(start, end - kMinimumActivityMinutes);
    }

    if (start < first)
    {
      start = first;
      end = math.max(end, start + kMinimumActivityMinutes);
    }
  }
  else
  {
    start = math.min(startMinutes, last - kMinimumActivityMinutes);

    final room = snapQuarterDown(
      math.min(_activityRoomAt(index, lane, start, ignoring: activity.id), last - start),
    );

    end = start + math.max(kMinimumActivityMinutes, math.min(drag.minutes, room));
  }

  return validateActivityPlacement(
    index: index,
    activity: activity,
    teacherTaxCode: teacherTaxCode,
    startMinutes: start,
    endMinutes: end,
    kind: kind,
  );
}

// A handle dragged past the fixed end stops instead of inverting the block.
LessonPlacement planActivityResize(
  CalendarDayIndex index,
  ScheduledActivity scheduled,
  int startMinutes,
  int endMinutes,
)
{
  final moving = endMinutes == scheduled.endMinutes
      ? (math.min(startMinutes, endMinutes - kMinimumActivityMinutes), endMinutes)
      : (startMinutes, math.max(endMinutes, startMinutes + kMinimumActivityMinutes));

  return validateActivityPlacement(
    index: index,
    activity: scheduled.activity,
    teacherTaxCode: scheduled.teacherTaxCode,
    startMinutes: moving.$1,
    endMinutes: moving.$2,
    kind: LessonPlacementKind.resize,
  );
}
