import 'package:flutter/material.dart';

import '../../../core/language/app_language.dart';
import '../../../services/api_service.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_filter_pill.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/filter_menu.dart';
import '../../../shared/widgets/page_density.dart';
import '../models/person_item.dart';
import '../models/student_note_item.dart';
import '../models/teaching_diary.dart';
import '../utils/student_notes_strings.dart';
import 'teaching_diary_view.dart';

const double _filterMenuWidth = 280;

// A pupil's diary for the administrators: every subject's, or the one they choose.
class TeachingDiaryCard extends StatefulWidget
{
  final PersonItem student;

  final VoidCallback onAdd;
  final ValueChanged<StudentNoteItem> onEdit;
  final void Function(StudentNoteKind kind, StudentNoteItem note) onDelete;

  const TeachingDiaryCard({
    super.key,
    required this.student,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  State<TeachingDiaryCard> createState() => _TeachingDiaryCardState();
}

class _TeachingDiaryCardState extends State<TeachingDiaryCard>
{
  String? _subject;

  Widget _buildFilter(List<String> subjects, String? subject)
  {
    final String word = tr('Materia', 'Subject');

    return AppFilterPill<String>.filter(
      prefix: word,
      hint: word,
      icon: Icons.menu_book_rounded,
      value: subject,
      menuWidth: _filterMenuWidth,
      wholeLabels: true,
      bareWhenMinimal: true,
      options: [for (final name in subjects) FilterOption(value: name, label: name)],
      onChanged: (name) => setState(() => _subject = name),
      onClear: () => setState(() => _subject = null),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final bool dense = AppPageDensity.of(context);
    final TeachingDiary diary = TeachingDiary.of(widget.student);
    final List<String> subjects = diary.subjects;

    // Its last note may have just been deleted.
    final String? subject = subjects.contains(_subject) ? _subject : null;

    return AppCard(
      title: kTeachingDiaryTitle,
      compact: !dense,
      selectable: false,
      leading: AppCardBadge(icon: Icons.menu_book_rounded, compact: !dense),
      trailingFit: AppCardTrailing.endOrBelow,
      trailing: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 12,
        children: [
          if (subjects.length > 1) _buildFilter(subjects, subject),
          AppGradientButton(
            label: kAddLabel,
            icon: Icons.add_rounded,
            height: 40,
            radius: 20,
            fontSize: 13,
            onPressed: widget.onAdd,
          ),
        ],
      ),
      child: TeachingDiaryView.managed(
        key: ValueKey(subject),
        taxCode: widget.student.fiscalCode,
        diary: subject == null ? diary : diary.about({subject}),
        editor: ApiService().lastKnownIdentity?.taxCode,
        onEdit: widget.onEdit,
        onDelete: widget.onDelete,
      ),
    );
  }
}
