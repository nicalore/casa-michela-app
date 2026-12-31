import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/field_limits.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_message.dart';
import '../../../services/api_service.dart';
import '../../../shared/widgets/app_dialog_footer.dart';
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../association/notices/notice_markdown.dart';
import '../../lessons/widgets/person_avatar.dart';
import '../models/person_item.dart';
import '../models/student_note_item.dart';
import '../utils/student_notes_strings.dart';

const double _dialogWidth = 900;
const int _lines = 6;

// Where an image stood in a note written in Markdown.
const String _embed = '\uFFFC';

// An administrator's note in a pupil's diary, for every subject; new without [note], true once saved.
Future<bool> showBoardNoteDialog(BuildContext context, PersonItem student, {StudentNoteItem? note}) async
{
  final bool? saved = await showBlurredDialog<bool>(
    context: context,
    barrierLabel: 'BoardNote',
    builder: (context) => _BoardNoteDialog(student: student, note: note),
  );

  return saved ?? false;
}

String _plainText(StudentNoteItem note)
{
  return note.markdown ? noticeDocument(note.text).toPlainText().replaceAll(_embed, '').trim() : note.text;
}

class _BoardNoteDialog extends StatefulWidget
{
  final PersonItem student;
  final StudentNoteItem? note;

  const _BoardNoteDialog({required this.student, required this.note});

  @override
  State<_BoardNoteDialog> createState() => _BoardNoteDialogState();
}

class _BoardNoteDialogState extends State<_BoardNoteDialog>
{
  late final TextEditingController _text = TextEditingController(
    text: widget.note == null ? '' : _plainText(widget.note!),
  );

  bool _saving = false;

  @override
  void dispose()
  {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async
  {
    final String text = _text.text.trim();

    if (text.isEmpty || text.length > FieldLimits.studentNote)
    {
      CustomSnackBar.show(context: context, message: text.isEmpty ? kEmptyNote : kNoteTooLong, isError: true);

      return;
    }

    setState(() => _saving = true);

    try
    {
      await ApiService().saveTechnicalNote(widget.student.fiscalCode, noteId: widget.note?.id, text: text);

      if (mounted)
      {
        Navigator.of(context).pop(true);
      }
    }
    catch (error)
    {
      if (!mounted)
      {
        return;
      }

      setState(() => _saving = false);
      CustomSnackBar.show(context: context, message: readableApiError(error), isError: true);
    }
  }

  @override
  Widget build(BuildContext context)
  {
    final PersonItem student = widget.student;
    final bool editing = widget.note != null;

    return AppDialogStack(
      eyebrow: editing ? kEditNoteEyebrow : kNewNoteEyebrow,
      title: '${student.firstName} ${student.lastName}',
      leading: PersonAvatar(person: student, size: PersonAvatar.titleSize),
      maxWidth: _dialogWidth,
      footer: AppDialogFooter.single(
        AppGradientButton(
          label: editing ? kSaveChangesLabel : kSaveLabel,
          icon: Icons.check_rounded,
          height: 52,
          fontSize: 14,
          busy: _saving,
          onPressed: _save,
        ),
      ),
      children: [
        AppDialogPill(
          expand: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                notesReadersHint(student.firstName),
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  height: 1.45,
                  color: AppTheme.trialMutedText,
                ),
              ),
              const SizedBox(height: 14),
              AppTextField(
                controller: _text,
                label: kNoteFieldLabel,
                showLabel: false,
                hintText: '',
                minLines: _lines,
                maxLines: _lines,
                maxLength: FieldLimits.studentNote,
                textCapitalization: TextCapitalization.sentences,
                keyboardType: TextInputType.multiline,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
