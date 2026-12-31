import 'package:flutter/material.dart';

import '../../../../core/constants/field_limits.dart';
import '../../../../core/utils/error_message.dart';
import '../../../../core/utils/week_range.dart';
import '../../../../core/utils/word_lists.dart';
import '../../../../features/association/models/ministry_subject_item.dart';
import '../../../../features/calendar/widgets/teacher_note_dialog.dart' show diaryPartsOf, lessonSubjects;
import '../../../../features/lessons/models/lesson_item.dart';
import '../../../../features/people/utils/student_notes_strings.dart';
import '../../../../services/api_service.dart';
import '../../../shared/widgets/mobile_avatar.dart';
import '../../../shared/widgets/mobile_gold_button.dart';
import '../../../shared/widgets/mobile_notice.dart';
import '../../../shared/widgets/mobile_sheet.dart';
import '../../../shared/widgets/mobile_text_field.dart';

// Matches the lesson sheet's face.
const double _faceSize = 72;

const int _minLines = 2;
const int _maxLines = 5;

// Once sent the teacher only reads it, in the diary.
class MobileTeacherNotePage extends StatefulWidget
{
  final LessonItem lesson;
  final List<MinistrySubjectItem> ministrySubjects;

  final VoidCallback onSent;

  const MobileTeacherNotePage({
    super.key,
    required this.lesson,
    required this.ministrySubjects,
    required this.onSent,
  });

  @override
  State<MobileTeacherNotePage> createState() => _MobileTeacherNotePageState();
}

class _MobileTeacherNotePageState extends State<MobileTeacherNotePage>
{
  final List<TextEditingController> _fields = [for (final _ in kDiaryFields) TextEditingController()];

  bool _busy = false;

  @override
  void dispose()
  {
    for (final field in _fields)
    {
      field.dispose();
    }

    super.dispose();
  }

  // Refuses on tap with a reason, never through a disabled button.
  Future<void> _send() async
  {
    if (_busy)
    {
      return;
    }

    final List<String?> parts = diaryPartsOf(_fields);

    if (parts.nonNulls.isEmpty)
    {
      MobileNotice.show(context, kEmptyNote, error: true);
      return;
    }

    setState(() => _busy = true);

    try
    {
      await ApiService().createTeacherNote(widget.lesson.id, parts);

      if (mounted)
      {
        widget.onSent();
      }
    }
    catch (e)
    {
      if (mounted)
      {
        MobileNotice.show(context, readableApiError(e), error: true);
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context)
  {
    final LessonItem lesson = widget.lesson;
    final student = lesson.bookings.first.presence.student;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: MobileSheet(
        eyebrow: kNewNoteEyebrow,
        title: '${student.firstName} ${student.lastName}',
        subtitle: '${lessonSubjects(lesson, widget.ministrySubjects)}, ${dayInSentence(formatWeekdayColumnLabel(lesson.date))}',
        leading: MobileAvatar(
          firstName: student.firstName,
          lastName: student.lastName,
          imageUrl: student.profileImageUrl,
          size: _faceSize,
        ),
        aboveKeyboard: true,
        unsaved: () => diaryPartsOf(_fields).nonNulls.isEmpty ? MobileUnsaved.none : MobileUnsaved.text,
        saving: _busy,
        body: [
          const SizedBox(height: 18),
          MobileSheetText(diaryNoteHint(student.firstName, lessonSubjects(lesson, widget.ministrySubjects))),
          const SizedBox(height: 18),
          for (final (index, label) in kDiaryFields.indexed)
            Padding(
              padding: EdgeInsets.only(top: index == 0 ? 0 : 14),
              child: MobileTextField(
                controller: _fields[index],
                label: label,
                maxLength: FieldLimits.diaryPart,
                minLines: _minLines,
                maxLines: _maxLines,
                textCapitalization: TextCapitalization.sentences,
              ),
            ),
        ],
        footer: Padding(
          padding: const EdgeInsets.only(top: 24),
          child: MobileBackRow(
            child: MobileGoldButton(
              label: kSendLabel,
              icon: Icons.send_rounded,
              busy: _busy,
              onPressed: _send,
            ),
          ),
        ),
      ),
    );
  }
}
