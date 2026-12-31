import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../services/api_service.dart';
import '../models/student_note_item.dart';
import '../models/teaching_diary.dart';

// A teacher's notes still to open, each with its mark until they do; the server is told once.
class UnreadNotes extends ChangeNotifier
{
  final String _taxCode;
  final Set<(StudentNoteKind, int)> _marked;

  // Read already, the mark left on while they stay on screen.
  final Set<(StudentNoteKind, int)> _shown = {};

  UnreadNotes(this._taxCode, {required TeachingDiary diary, List<StudentNoteItem> methodological = const []})
      : _marked = {
          for (final note in diary.board) if (note.unread) (StudentNoteKind.technical, note.id),
          for (final note in diary.lessons) if (note.unread) (StudentNoteKind.teacher, note.id),
          for (final note in methodological) if (note.unread) (StudentNoteKind.methodological, note.id),
        };

  bool isMarked(StudentNoteKind kind, StudentNoteItem note) => _marked.contains((kind, note.id));

  bool hasMarked(StudentNoteKind kind, Iterable<StudentNoteItem> notes) => notes.any((note) => isMarked(kind, note));

  bool hasMarkedIn(TeachingDiary diary)
  {
    return hasMarked(StudentNoteKind.technical, diary.board) || hasMarked(StudentNoteKind.teacher, diary.lessons);
  }

  // Opened by the reader: its mark goes at once.
  void open(StudentNoteKind kind, StudentNoteItem note)
  {
    if (_marked.remove((kind, note.id)))
    {
      _tell(kind, [note.id]);
      notifyListeners();
    }
  }

  // Found open: marked this time only.
  void show(StudentNoteKind kind, Iterable<StudentNoteItem> notes)
  {
    final List<int> ids = [
      for (final note in notes)
        if (isMarked(kind, note) && _shown.add((kind, note.id))) note.id,
    ];

    if (ids.isNotEmpty)
    {
      _tell(kind, ids);
    }
  }

  // Those of [kind] found open are off the screen.
  void settle(StudentNoteKind kind)
  {
    final Set<(StudentNoteKind, int)> gone = {for (final key in _shown) if (key.$1 == kind) key};

    if (gone.isNotEmpty)
    {
      _shown.removeAll(gone);
      _marked.removeAll(gone);
      notifyListeners();
    }
  }

  // Not told, a note is marked again the next time.
  void _tell(StudentNoteKind kind, List<int> ids)
  {
    unawaited(ApiService().markNotesRead(_taxCode, kind, ids).catchError((Object _) {}));
  }
}
