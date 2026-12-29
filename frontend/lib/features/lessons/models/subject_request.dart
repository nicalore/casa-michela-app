import '../../../core/language/app_language.dart';
import '../../../core/utils/time_bucket.dart';
import '../../association/models/ministry_subject_item.dart';
import 'booking_summary_item.dart';
import 'lesson_item.dart';

class SubjectRequestDraft
{
  BookingRequestKind kind;

  // Ministry-subject kind only; empty for the other two kinds.
  int? ministrySubjectId;
  Set<int> associationSubjectIds;

  // Standalone-discipline kind only. Name kept beside the id: the card
  // showing it has no catalogue at hand.
  int? associationSubjectId;
  String? associationSubjectName;

  // Service kind only: the name is also the key.
  String? serviceName;

  int? duration;

  // Meaningless on a service.
  List<String> tags;

  // Preferences, not constraints: the timetable decides who actually teaches.
  // The teachers a pupil would rather not have are theirs, not the booking's.
  List<String> preferredTeacherTaxCodes;

  // Meaningless on a service.
  String topic;

  String notes;

  // The stored row this is, where it is one already.
  BookingSummaryItem? existing;

  // A subject belongs to the band it was booked in.
  TimeBucket? band;

  SubjectRequestDraft({
    this.kind = BookingRequestKind.ministrySubject,
    this.ministrySubjectId,
    Set<int>? associationSubjectIds,
    this.associationSubjectId,
    this.associationSubjectName,
    this.serviceName,
    this.duration,
    List<String>? tags,
    List<String>? preferredTeacherTaxCodes,
    this.topic = '',
    this.notes = '',
    this.existing,
    this.band,
  })  : tags = tags ?? <String>[],
        associationSubjectIds = associationSubjectIds ?? <int>{},
        preferredTeacherTaxCodes = preferredTeacherTaxCodes ?? <String>[];

  // Copies every stored field: edits write back what they were handed, so a
  // partial draft would lose the rest. [ministrySubjectName] is the caller's to resolve.
  factory SubjectRequestDraft.fromBooking(
    BookingSummaryItem booking, {
    String? ministrySubjectName,
    TimeBucket? band,
  })
  {
    return SubjectRequestDraft(
      kind: booking.kind,
      ministrySubjectId: booking.ministrySubjectId,
      associationSubjectIds:
          booking.associationSubjects.map((subject) => subject.id).toSet(),
      associationSubjectId: booking.associationSubject?.id,
      associationSubjectName: booking.associationSubject?.name,
      serviceName: booking.serviceName,
      duration: booking.duration,
      tags: [...booking.tags],
      preferredTeacherTaxCodes: [...booking.preferredTeacherTaxCodes],
      topic: booking.topic ?? '',
      notes: booking.notes ?? '',
      existing: booking,
      band: band,
    )..ministrySubjectName = ministrySubjectName;
  }

  // Max teachers a pupil may ask for on one subject.
  static const int maxPreferredTeachers = 3;

  bool get asksForDisciplines => kind == BookingRequestKind.ministrySubject;
  bool get asksForTopicAndTag => kind != BookingRequestKind.service;

  // A service has no disciplines, so it counts against no daily ceiling.
  Set<int> get disciplineIds => switch (kind)
  {
    BookingRequestKind.ministrySubject => {...associationSubjectIds},
    BookingRequestKind.associationSubject =>
      associationSubjectId == null ? const <int>{} : {associationSubjectId!},
    BookingRequestKind.service => const <int>{},
  };

  bool get isComplete
  {
    if (duration == null)
    {
      return false;
    }

    return switch (kind)
    {
      BookingRequestKind.ministrySubject =>
        ministrySubjectId != null && associationSubjectIds.isNotEmpty,
      BookingRequestKind.associationSubject => associationSubjectId != null,
      BookingRequestKind.service => serviceName != null,
    };
  }

  // Only known if the builder provided it; used for display without a catalogue.
  String? ministrySubjectName;

  String get displayName => switch (kind)
  {
    BookingRequestKind.ministrySubject => ministrySubjectName ?? tr('Materia', 'Subject'),
    BookingRequestKind.associationSubject => associationSubjectName ?? tr('Disciplina', 'Discipline'),
    BookingRequestKind.service => serviceName ?? tr('Servizio', 'Service'),
  };

  SubjectRequestDraft copy()
  {
    return SubjectRequestDraft(
      kind: kind,
      ministrySubjectId: ministrySubjectId,
      associationSubjectIds: {...associationSubjectIds},
      associationSubjectId: associationSubjectId,
      associationSubjectName: associationSubjectName,
      serviceName: serviceName,
      duration: duration,
      tags: [...tags],
      preferredTeacherTaxCodes: [...preferredTeacherTaxCodes],
      topic: topic,
      notes: notes,
      existing: existing,
      band: band,
    )..ministrySubjectName = ministrySubjectName;
  }

  Map<String, dynamic> toJson()
  {
    return {
      'duration': duration,
      if (kind == BookingRequestKind.ministrySubject) ...{
        'ministry_subject_id': ministrySubjectId,
        'association_subject_ids': associationSubjectIds.toList(),
      },
      if (kind == BookingRequestKind.associationSubject)
        'association_subject_id': associationSubjectId,
      if (kind == BookingRequestKind.service) 'service_name': serviceName,
      if (asksForTopicAndTag) ...{
        'tags': tags,
        if (topic.isNotEmpty) 'topic': topic,
      },
      if (notes.isNotEmpty) 'notes': notes,
      'preferred_teacher_tax_codes': preferredTeacherTaxCodes,
    };
  }

  Map<String, dynamic> toRequestJson()
  {
    final BookingSummaryItem? stored = existing;
    final TimeBucket? band = this.band;

    return {
      ...toJson(),
      'band': ?(band == null ? null : LessonItem.formatBand(band)),
      if (stored != null) ...{
        'booking_id': stored.id,
        'expected_updated_at': stored.updatedAt.toIso8601String(),
      },
    };
  }
}

// As [bookingHeading], also for a subject not saved yet.
({String heading, String? subject}) requestHeading(SubjectRequestDraft request, List<MinistrySubjectItem> ministrySubjects)
{
  if (request.existing case final BookingSummaryItem booking)
  {
    return bookingHeading(booking, ministrySubjects);
  }

  final String? discipline = subjectDisciplineName(ministrySubjects, request.ministrySubjectId, request.associationSubjectIds);

  return discipline == null
      ? (heading: request.displayName, subject: null)
      : (heading: discipline, subject: request.displayName);
}
