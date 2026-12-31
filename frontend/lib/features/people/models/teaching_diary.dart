import '../../../core/utils/alphabetical_order.dart';
import 'person_item.dart';
import 'student_note_item.dart';

// What a pupil's teachers leave one another: the Board's notes and those after each lesson, newest first.
class TeachingDiary
{
  final List<StudentNoteItem> board;
  final List<StudentNoteItem> lessons;

  const TeachingDiary({this.board = const [], this.lessons = const []});

  TeachingDiary.of(PersonItem student)
      : board = student.technicalNotes ?? const [],
        lessons = student.teacherNotes ?? const [];

  int get length => board.length + lessons.length;

  bool get isEmpty => length == 0;

  // Each name once.
  List<String> get subjects
  {
    final Set<String> names = {for (final note in lessons) ...note.subjects};

    return names.toList()..sort(compareAlphabetically);
  }

  // The Board's notes are for every subject.
  TeachingDiary about(Set<String> names)
  {
    return TeachingDiary(
      board: board,
      lessons: [for (final note in lessons) if (note.subjects.any(names.contains)) note],
    );
  }
}
