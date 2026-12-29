import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/week_range.dart';
import '../../../core/utils/word_lists.dart';
import '../../../shared/widgets/app_field_label.dart';
import '../../../shared/widgets/app_add_row_button.dart';
import '../../../shared/widgets/app_dialog_footer.dart';
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/app_search_field.dart';
import '../../../shared/widgets/app_tooltip.dart';
import '../../../shared/widgets/desktop_tour.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/overflow_tooltip_text.dart';
import '../../../shared/widgets/scroll_edge_fade.dart';
import '../../../shared/widgets/shared_components.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../association/models/ministry_subject_item.dart';
import '../../people/models/person_item.dart';
import '../models/booking_summary_item.dart';
import '../models/subject_request.dart';
import '../utils/booking_wizard_strings.dart';
import '../utils/subject_change.dart';
import 'booking_fields_section.dart';
import 'person_avatar.dart';
import 'subject_pick_row.dart';

const double _dialogButtonHeight = 52;
const double _dialogButtonFontSize = 14;

String ministrySubjectName(List<MinistrySubjectItem> subjects, int? id, {String? fallback})
{
  for (final subject in subjects)
  {
    if (subject.id == id)
    {
      return subject.name;
    }
  }

  return fallback ?? tr('Materia da scegliere', 'Subject to choose');
}

List<String> teacherNames(List<PersonItem> teachers, List<String> taxCodes)
{
  final names = <String>[];

  for (final taxCode in taxCodes)
  {
    for (final teacher in teachers)
    {
      if (teacher.fiscalCode == taxCode)
      {
        names.add('${teacher.firstName} ${teacher.lastName}');
      }
    }
  }

  return names;
}

class SubjectRequestList extends StatelessWidget
{
  final List<SubjectRequestDraft> requests;

  // The full catalogue, for naming bookings written before the pupil changed programme.
  final List<MinistrySubjectItem> ministrySubjects;

  // The subjects choosable now; null means same as ministrySubjects.
  final List<MinistrySubjectItem>? offeredSubjects;

  final List<PersonItem> teachers;

  final String? studentGender;

  final String? emptyLabel;

  final VoidCallback? onAdd;

  // Both absent for a reader.
  final void Function(int index)? onRemove;

  final void Function(int index)? onEdit;

  // Another subject in the row's place, same booking.
  final void Function(int index)? onChange;

  // Rows shown without their actions, as a subject whose lesson has begun.
  final bool Function(int index)? isLocked;

  // Why a row cannot be removed, said when its delete is touched.
  final String? Function(int index)? removalRefusal;

  const SubjectRequestList({
    super.key,
    required this.requests,
    required this.ministrySubjects,
    required this.teachers,
    this.studentGender,
    this.onRemove,
    this.offeredSubjects,
    this.emptyLabel,
    this.onAdd,
    this.onEdit,
    this.onChange,
    this.isLocked,
    this.removalRefusal,
  });

  @override
  Widget build(BuildContext context)
  {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (requests.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              emptyLabel ?? tr('Nessuna materia richiesta.', 'No subjects requested.'),
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: AppTheme.trialMutedText,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        for (var index = 0; index < requests.length; index++)
          SubjectRequestTile(
            key: ObjectKey(requests[index]),
            draft: requests[index],
            ministrySubjects: ministrySubjects,
            offeredSubjects: offeredSubjects,
            teachers: teachers,
            studentGender: studentGender,
            onDelete: onRemove == null || (isLocked?.call(index) ?? false) ? null : () => onRemove!(index),
            deleteRefusal: removalRefusal?.call(index),
            onEdit: onEdit == null || (isLocked?.call(index) ?? false) ? null : () => onEdit!(index),
            onChange: onChange == null || (isLocked?.call(index) ?? false) ? null : () => onChange!(index),
          ),
        if (onAdd != null) ...[
          const SizedBox(height: 4),
          AppAddRowButton(label: tr('AGGIUNGI MATERIA', 'ADD SUBJECT'), dense: true, onTap: onAdd!),
        ],
      ],
    );
  }
}

class SubjectRequestTile extends StatefulWidget
{
  final SubjectRequestDraft draft;
  final List<MinistrySubjectItem> ministrySubjects;
  final List<MinistrySubjectItem>? offeredSubjects;
  final List<PersonItem> teachers;
  final String? studentGender;

  final VoidCallback? onDelete;
  final VoidCallback? onEdit;
  final VoidCallback? onChange;

  // Set when the delete is refused: touching it says why.
  final String? deleteRefusal;

  const SubjectRequestTile({
    super.key,
    required this.draft,
    required this.ministrySubjects,
    required this.teachers,
    this.studentGender,
    this.onDelete,
    this.offeredSubjects,
    this.onEdit,
    this.onChange,
    this.deleteRefusal,
  });

  @override
  State<SubjectRequestTile> createState() => _SubjectRequestTileState();
}

class _SubjectRequestTileState extends State<SubjectRequestTile>
{
  bool _hover = false;

  String get _title
  {
    if (widget.draft.kind != BookingRequestKind.ministrySubject)
    {
      return widget.draft.displayName;
    }

    return ministrySubjectName(widget.ministrySubjects, widget.draft.ministrySubjectId);
  }

  // Named by its discipline, even a subject's only one.
  String? get _discipline =>
      subjectDisciplineName(widget.ministrySubjects, widget.draft.ministrySubjectId, widget.draft.associationSubjectIds);

  // The discipline leads and its subject goes under it, as on the calendar's cards.
  String get _heading => _discipline ?? _title;

  // The subject under its discipline; none when the heading already names it.
  String? get _subject => _discipline == null ? null : _title;

  String? get _length
  {
    final int? duration = widget.draft.duration;

    return duration == null ? null : formatMinutes(duration);
  }

  // Only the subject gives way: the length of the lesson is always shown whole.
  Widget? _buildSummary()
  {
    final String? subject = _subject;
    final String? length = _length;

    if (subject == null && length == null)
    {
      return null;
    }

    final TextStyle style = GoogleFonts.plusJakartaSans(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: AppTheme.trialMutedText,
    );

    return Row(
      children: [
        if (subject != null)
          Flexible(
            child: OverflowTooltipText(text: subject, maxLines: 1, style: style),
          ),
        if (length != null)
          Text(
            subject == null ? length : '$kShortSeparator$length',
            maxLines: 1,
            softWrap: false,
            style: style,
          ),
      ],
    );
  }

  // A refused delete says why and leaves everything open.
  bool _refuseDeletion(BuildContext context)
  {
    final String? refusal = widget.deleteRefusal;

    if (refusal == null)
    {
      return false;
    }

    CustomSnackBar.show(context: context, message: refusal, isError: true);

    return true;
  }

  void _showDetails()
  {
    showBlurredDialog<void>(
      context: context,
      barrierLabel: 'SubjectRequestDetails',
      builder: (dialogContext) => _SubjectRequestDetailsDialog(
        title: _heading,
        draft: widget.draft,
        ministrySubjects: widget.ministrySubjects,
        teachers: widget.teachers,
        studentGender: widget.studentGender,
        onEdit: widget.onEdit == null
            ? null
            : ()
              {
                Navigator.of(dialogContext).pop();
                widget.onEdit!();
              },
        onDelete: widget.onDelete == null
            ? null
            : ()
              {
                if (_refuseDeletion(dialogContext))
                {
                  return;
                }

                Navigator.of(dialogContext).pop();
                widget.onDelete!();
              },
      ),
    );
  }

  Widget _buildHeader()
  {
    final Widget? summary = _buildSummary();

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _showDetails,
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  OverflowTooltipText(
                    text: _heading,
                    maxLines: 1,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.trialOceanText,
                    ),
                  ),
                  if (summary != null) ...[
                    const SizedBox(height: 2),
                    summary,
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (widget.onEdit != null)
              FadeHoverIconButton(
                icon: Icons.edit_outlined,
                color: AppTheme.trialTealDeepText,
                hoverColor: AppTheme.trialGoldSurface,
                onTap: widget.onEdit!,
              ),
            if (widget.onChange case final change?)
              AppTooltip(
                message: kChangeSubjectLabel,
                child: FadeHoverIconButton(
                  icon: kChangeSubjectIcon,
                  color: AppTheme.trialTealDeepText,
                  hoverColor: AppTheme.trialGoldSurface,
                  onTap: change,
                ),
              ),
            if (widget.onDelete case final delete?)
              FadeHoverIconButton(
                icon: Icons.delete_outline_rounded,
                color: AppTheme.trialDangerText,
                hoverColor: AppTheme.trialGoldSurface,
                onTap: ()
                {
                  if (!_refuseDeletion(context))
                  {
                    delete();
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
      decoration: BoxDecoration(
        color: AppTheme.trialPaper,
        borderRadius: BorderRadius.circular(16),
        // Border always present (transparent when idle) so hover does not shift layout.
        border: Border.all(
          color: _hover
              ? AppTheme.trialGold
              : AppTheme.trialGold.withValues(alpha: 0),
          width: 2,
        ),
      ),
      child: _buildHeader(),
    );
  }
}

class _SubjectRequestDetailsDialog extends StatelessWidget
{
  static const double _maxWidth = 560;

  static const double _loneButtonWidth = 240;

  static const String _empty = '—';

  final String title;

  final SubjectRequestDraft draft;
  final List<MinistrySubjectItem> ministrySubjects;
  final List<PersonItem> teachers;
  final String? studentGender;

  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const _SubjectRequestDetailsDialog({
    required this.title,
    required this.draft,
    required this.ministrySubjects,
    required this.teachers,
    required this.studentGender,
    required this.onDelete,
    this.onEdit,
  });

  List<(String, String)> get _voices
  {
    String said(String value) => value.trim().isEmpty ? _empty : value.trim();

    final bool named =
        subjectDisciplineName(ministrySubjects, draft.ministrySubjectId, draft.associationSubjectIds) != null;

    return [
      if (named) (tr('Materia', 'Subject'), ministrySubjectName(ministrySubjects, draft.ministrySubjectId)),
      (kDurationLabel, draft.duration == null ? _empty : formatMinutes(draft.duration!)),
      (kLessonKindLabel, said(bookingTagLabels(draft.tags).join(', '))),
      (tr('Argomento', 'Topic'), said(draft.topic)),
      (preferredTeachersLabel(studentGender), said(teacherNames(teachers, draft.preferredTeacherTaxCodes).join(', '))),
      (kTeacherNotesLabel, said(draft.notes)),
    ];
  }

  Widget _buildVoice(String label, String value, {required bool first})
  {
    final isEmpty = value == _empty;

    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppFieldLabel(label),
          const SizedBox(height: 6),
          Text(
            value,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              height: 1.45,
              color: isEmpty ? AppTheme.trialMutedText : AppTheme.trialInk,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final VoidCallback? delete = onDelete;

    final Widget? deleteButton = delete == null
        ? null
        : AppGradientButton(
            label: tr('ELIMINA', 'DELETE'),
            icon: Icons.delete_outline_rounded,
            gradient: AppTheme.dangerGradient,
            accent: AppTheme.trialDangerText,
            height: _dialogButtonHeight,
            fontSize: _dialogButtonFontSize,
            onPressed: delete,
          );

    final voices = _voices;

    return AppDialogStack(
      eyebrow: tr('Disciplina richiesta', 'Discipline requested'),
      title: title,
      maxWidth: _maxWidth,
      footer: deleteButton == null
          ? null
          : onEdit == null
          ? Center(child: SizedBox(width: _loneButtonWidth, child: deleteButton))
          : AppDialogFooter(
              secondary: deleteButton,
              primary: AppGradientButton(
                label: tr('MODIFICA', 'EDIT'),
                icon: Icons.edit_outlined,
                height: _dialogButtonHeight,
                fontSize: _dialogButtonFontSize,
                onPressed: onEdit!,
              ),
            ),
      children: [
        AppDialogPill(
          expand: true,
          child: SelectionArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < voices.length; i++)
                  _buildVoice(voices[i].$1, voices[i].$2, first: i == 0),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

const double _teacherListMaxHeight = 340;

class TeacherPicker extends StatefulWidget
{
  // Null: no heading, the window's title says it already.
  final String? label;
  final IconData icon;

  final String? hint;

  final List<String> chosen;

  final List<PersonItem> offered;

  // Null: no ceiling and no counter.
  final int? max;

  final VoidCallback onChanged;

  // The search field, for a tour to light.
  final String? searchTour;

  const TeacherPicker({
    super.key,
    this.label,
    required this.icon,
    required this.chosen,
    required this.offered,
    required this.onChanged,
    this.max,
    this.hint,
    this.searchTour,
  });

  @override
  State<TeacherPicker> createState() => _TeacherPickerState();
}

class _TeacherPickerState extends State<TeacherPicker>
{
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  String _query = '';

  @override
  void dispose()
  {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  bool get _full => widget.max != null && widget.chosen.length >= widget.max!;

  List<PersonItem> get _available
  {
    final query = _query.trim().toLowerCase();

    return widget.offered.where((teacher)
    {
      if (query.isEmpty)
      {
        return true;
      }

      return '${teacher.firstName} ${teacher.lastName}'.toLowerCase().contains(query);
    }).toList();
  }

  void _add(PersonItem teacher)
  {
    if (_full)
    {
      return;
    }

    setState(() => widget.chosen.add(teacher.fiscalCode));

    widget.onChanged();
  }

  void _remove(String taxCode)
  {
    widget.chosen.remove(taxCode);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context)
  {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.label case final String label)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Icon(widget.icon, size: 15, color: AppTheme.trialMutedText),
                const SizedBox(width: 8),
                Expanded(
                  child: AppFieldLabel(label),
                ),
                if (widget.max case final int max) ...[
                  const SizedBox(width: 8),
                  Text(
                    tr('${widget.chosen.length} di $max', '${widget.chosen.length} of $max'),
                    style: GoogleFonts.plusJakartaSans(
                      color: AppTheme.trialTealDeepText,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (widget.offered.isEmpty)
          Center(
            child: Text(
              kNoTeachers,
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: AppTheme.trialMutedText,
                fontStyle: FontStyle.italic,
              ),
            ),
          )
        else ...[
          DesktopTourTarget(
            id: widget.searchTour,
            child: AppSearchField(
              controller: _controller,
              hintText: _full ? kTeachersFull : widget.hint ?? kSearchTeacher,
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          const SizedBox(height: 10),
          if (_available.isEmpty)
            Center(
              child: Text(
                _full ? kTeachersFullNoMatch : kNoTeacherMatch,
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.trialMutedText,
                  fontStyle: FontStyle.italic,
                ),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: _teacherListMaxHeight),
              child: Scrollbar(
                controller: _scrollController,
                thumbVisibility: true,
                child: ScrollEdgeFade(
                  child: SingleChildScrollView(
                    controller: _scrollController,
                    padding: const EdgeInsets.only(right: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final teacher in _available)
                          SubjectPickRow(
                            key: ValueKey(teacher.fiscalCode),
                            name: '${teacher.firstName} ${teacher.lastName}',
                            leading: PersonAvatar(person: teacher, size: PersonAvatar.pickerSize),
                            selected: widget.chosen.contains(teacher.fiscalCode),
                            hasChoice: false,
                            onSelected: (selected) => selected
                                ? _add(teacher)
                                : setState(() => _remove(teacher.fiscalCode)),
                            onEditDisciplines: () {},
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}
