import 'package:flutter/material.dart';

import '../../people/models/person_item.dart';
import '../models/booking_summary_item.dart';
import '../models/subject_request.dart';
import 'teacher_fit.dart';

// «Cambia materia»: a booked lesson takes another subject, in the same booking, band and hours.
const IconData kChangeSubjectIcon = Icons.find_replace_rounded;

// The lesson given up, as a request: its subject is not offered again in its place.
bool isChangedSubject(BookingSummaryItem? changing, bool Function(SubjectRequestDraft request) matches)
{
  return changing != null && matches(SubjectRequestDraft.fromBooking(changing));
}

bool isChangedDiscipline(BookingSummaryItem? changing, int subject, int discipline)
{
  return isChangedSubject(
    changing,
    (request) =>
        request.kind == BookingRequestKind.ministrySubject &&
        request.ministrySubjectId == subject &&
        request.associationSubjectIds.contains(discipline),
  );
}

// The new subject keeps the lesson's length, kind and notes; its topic was the old subject's.
// Preferred teachers stay where they teach the new discipline (a service has none to teach).
SubjectRequestDraft carryLessonOver(
  BookingSummaryItem old,
  SubjectRequestDraft picked, {
  required List<PersonItem> teachers,
  required int? studyProgramId,
})
{
  final Map<String, PersonItem> known = {for (final teacher in teachers) teacher.fiscalCode: teacher};
  final Set<int> disciplines = picked.disciplineIds;

  bool stays(String taxCode)
  {
    final PersonItem? teacher = known[taxCode];

    return teacher != null &&
        (disciplines.isEmpty || teacherFits(teacher, disciplineIds: disciplines, studyProgramId: studyProgramId));
  }

  picked
    ..duration = old.duration
    ..topic = ''
    ..notes = old.notes ?? '';
  picked.tags
    ..clear()
    ..addAll(picked.asksForTopicAndTag ? old.tags : const <String>[]);
  picked.preferredTeacherTaxCodes
    ..clear()
    ..addAll(old.preferredTeacherTaxCodes.where(stays));

  return picked;
}
