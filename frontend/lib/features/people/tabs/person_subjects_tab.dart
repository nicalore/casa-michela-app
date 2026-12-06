import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/layout/app_breakpoints.dart';
import '../../../core/layout/dense_text_scale.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/alphabetical_order.dart';
import '../../../core/utils/error_message.dart';
import '../../../services/api_service.dart';
import '../../../shared/widgets/app_empty_card.dart';
import '../../../shared/widgets/page_transition.dart';
import '../../../shared/widgets/app_dialog_footer.dart';
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/app_filter_pill.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/app_search_field.dart';
import '../../../shared/widgets/desktop_tour.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/filter_menu.dart' show FilterOption;
import '../../../shared/widgets/overflow_tooltip_text.dart';
import '../../../shared/widgets/scroll_edge_fade.dart';
import '../../../shared/widgets/shared_components.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../../shared/widgets/tab_layout.dart';
import '../../association/models/study_program_item.dart';
import '../../association/models/subject_taxonomy.dart';
import '../models/person_item.dart';
import '../models/teacher_subject_item.dart';
import '../subjects_tour.dart';
import '../utils/program_scope_strings.dart';
import '../widgets/competence_picker.dart';
import '../widgets/program_scope_dialog.dart';
import '../widgets/teacher_competences_editor.dart';
import '../widgets/person_detail_widgets.dart';

const double _subjectCardWidth = 360;

const double _subjectCardGap = 16;
const double _subjectCardRadius = 30;

const double _subjectCardHeight = 96;

const int _subjectCardTitleLines = 2;
const double _subjectCardTitleHeight = 1.15;
const double _subjectCardDetailHeight = 1.25;

// Below the wide window, as the other card lists (AppCatalogueCard).
const double _denseCardHeight = 68;
const double _denseCardRadius = 20;
const double _denseToolIcon = 18;
const double _denseToolPadding = 7;

// The button's label is long: it goes under the search sooner, so the field keeps its width.
const double _denseStackBelow = 560;

const double _confirmWidth = 480;

String get _updatedMessage => tr('Discipline aggiornate con successo!', 'Disciplines updated successfully!');

enum _SubjectSort
{
  nameAsc,
  nameDesc;

  String get label => switch (this)
  {
    nameAsc => tr('Nome (A-Z)', 'Name (A-Z)'),
    nameDesc => tr('Nome (Z-A)', 'Name (Z-A)'),
  };
}

List<FilterOption<String>> _areaPillOptions()
{
  return [
    for (final area in subjectAreas)
      FilterOption(value: area.value, label: area.label),
    FilterOption(value: kServicesFilterValue, label: tr('Servizi', 'Services')),
  ];
}

List<Map<String, dynamic>> _competencesOf(Iterable<TeacherSubjectItem> subjects)
{
  return [
    for (final subject in subjects)
      <String, dynamic>{
        'subject_id': subject.subjectId,
        'study_program_ids': subject.studyProgramIds,
      },
  ];
}

class PersonSubjectsTab extends StatefulWidget
{
  final PersonItem person;
  final VoidCallback onUpdate;

  final Widget? footer;

  const PersonSubjectsTab({
    super.key,
    required this.person,
    required this.onUpdate,
    this.footer,
  });

  @override
  State<PersonSubjectsTab> createState() => _PersonSubjectsTabState();
}

class _PersonSubjectsTabState extends State<PersonSubjectsTab>
{
  final TextEditingController _searchController = TextEditingController();

  String _searchText = '';
  _SubjectSort _sort = _SubjectSort.nameAsc;
  String? _filterArea;

  // The catalogue of programmes, read once the first edit asks for it.
  List<StudyProgramItem>? _programs;

  bool _isSaving = false;

  @override
  void dispose()
  {
    _searchController.dispose();
    super.dispose();
  }

  List<TeacherSubjectItem> get _subjects => widget.person.teacherSubjects ?? const [];

  List<String> get _services => widget.person.teacherServices ?? const [];

  // The server refuses a teacher left with nothing: the last one is stopped before asking.
  bool get _holdsOneOnly => _subjects.length + _services.length == 1;

  bool get _showingOnlyServices => _filterArea == kServicesFilterValue;

  List<TeacherSubjectItem> get _filteredSubjects
  {
    if (_showingOnlyServices)
    {
      return const [];
    }

    final query = _searchText.toLowerCase();

    return _subjects.where((subject)
    {
      final matchesArea = _filterArea == null || subject.subjectArea == _filterArea;

      return subject.subjectName.toLowerCase().contains(query) && matchesArea;
    }).toList();
  }

  List<String> get _filteredServices
  {
    if (_filterArea != null && !_showingOnlyServices)
    {
      return const [];
    }

    final query = _searchText.toLowerCase();

    return _services.where((service) => service.toLowerCase().contains(query)).toList();
  }

  Future<void> _save(List<Map<String, dynamic>> competences, List<String> services) async
  {
    if (_isSaving)
    {
      return;
    }

    setState(() => _isSaving = true);

    try
    {
      await ApiService().updateTeacherCompetences(
        widget.person.fiscalCode,
        competences,
        services,
        widget.person.teacherUpdatedAt,
      );

      if (mounted)
      {
        CustomSnackBar.show(context: context, message: _updatedMessage, isError: false);
        widget.onUpdate();
      }
    }
    catch (e)
    {
      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(e), isError: true);

        // A refused save may be a stale updated_at: the next one must send the fresh one.
        widget.onUpdate();
      }
    }
    finally
    {
      if (mounted)
      {
        setState(() => _isSaving = false);
      }
    }
  }

  void _removeSubject(TeacherSubjectItem subject)
  {
    _save(
      _competencesOf(_subjects.where((held) => held.subjectId != subject.subjectId)),
      _services,
    );
  }

  void _removeService(String service)
  {
    _save(
      _competencesOf(_subjects),
      _services.where((held) => held != service).toList(),
    );
  }

  void _rescopeSubject(TeacherSubjectItem subject, Set<int> programIds)
  {
    _save(
      [
        for (final held in _subjects)
          <String, dynamic>{
            'subject_id': held.subjectId,
            'study_program_ids': held.subjectId == subject.subjectId
                ? programIds.toList()
                : held.studyProgramIds,
          },
      ],
      _services,
    );
  }

  Future<List<StudyProgramItem>?> _programsTeaching(int subjectId) async
  {
    try
    {
      _programs ??= await ApiService().getStudyPrograms();
    }
    catch (e)
    {
      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(e), isError: true);
      }

      return null;
    }

    return _programs!.where((program) => program.teaches(subjectId)).toList();
  }

  Future<void> _openScopeDialog(TeacherSubjectItem subject) async
  {
    final List<StudyProgramItem>? programs = await _programsTeaching(subject.subjectId);

    if (programs == null || !mounted)
    {
      return;
    }

    showBlurredDialog(
      context: context,
      barrierLabel: 'ProgramsSelection',
      builder: (context) => ProgramScopeDialog(
        subjectName: subject.subjectName,
        programs: programs,
        initialSelected: subject.studyProgramIds.toSet(),
        emptyRefusal: _holdsOneOnly ? kKeepOneCompetence : null,
        // Confirming with no programme left means giving up the discipline.
        onSave: (selected) => selected.isEmpty
            ? _removeSubject(subject)
            : _rescopeSubject(subject, selected),
      ),
    );
  }

  void _confirmRemoval({required TextSpan warning, required VoidCallback onConfirm})
  {
    if (_holdsOneOnly)
    {
      CustomSnackBar.show(context: context, message: kKeepOneCompetence, isError: true);

      return;
    }

    showBlurredDialog<void>(
      context: context,
      barrierLabel: 'ConfirmCompetenceRemoval',
      builder: (confirmContext) => AppDialogStack(
        eyebrow: tr('Rimozione', 'Removal'),
        title: tr('Confermi?', 'Are you sure?'),
        showClose: false,
        maxWidth: _confirmWidth,
        footer: AppDialogFooter(
          secondary: AppGradientButton(
            label: tr('ANNULLA', 'CANCEL'),
            icon: Icons.close_rounded,
            gradient: AppTheme.dismissGradient,
            accent: AppTheme.dismissAccent,
            height: kPersonDialogButtonHeight,
            fontSize: kPersonDialogButtonFontSize,
            onPressed: () => Navigator.pop(confirmContext),
          ),
          primary: AppGradientButton(
            label: tr('RIMUOVI', 'REMOVE'),
            icon: Icons.delete_outline_rounded,
            gradient: AppTheme.dangerGradient,
            accent: AppTheme.trialDangerText,
            height: kPersonDialogButtonHeight,
            fontSize: kPersonDialogButtonFontSize,
            onPressed: ()
            {
              Navigator.pop(confirmContext);
              onConfirm();
            },
          ),
        ),
        children: [
          AppDialogPill(
            child: Text.rich(
              warning,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                height: 1.45,
                color: AppTheme.trialInk,
              ),
            ),
          ),
        ],
      ),
    );
  }

  TextSpan _warning(String before, String name, String after)
  {
    return TextSpan(
      children: [
        TextSpan(text: before),
        TextSpan(
          text: name,
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
        ),
        TextSpan(text: after),
      ],
    );
  }

  void _confirmRemoveSubject(TeacherSubjectItem subject)
  {
    _confirmRemoval(
      warning: _warning(
        tr('La disciplina ', 'The discipline '),
        subject.subjectName,
        tr(' verrà rimossa.', ' will be removed.'),
      ),
      onConfirm: () => _removeSubject(subject),
    );
  }

  void _confirmRemoveService(String service)
  {
    _confirmRemoval(
      warning: _warning(
        tr('Il servizio ', 'The service '),
        service,
        tr(' verrà rimosso da quelli seguiti.', ' will be removed from the services followed.'),
      ),
      onConfirm: () => _removeService(service),
    );
  }

  List<Widget> _buildCards()
  {
    final entries = <({String name, TeacherSubjectItem? subject})>[
      for (final subject in _filteredSubjects) (name: subject.subjectName, subject: subject),
      for (final service in _filteredServices) (name: service, subject: null),
    ];

    entries.sort((a, b) => _sort == _SubjectSort.nameAsc
        ? compareAlphabetically(a.name, b.name)
        : compareAlphabetically(b.name, a.name));

    // The tour lights the pencil and the bin of the first discipline; services have no pencil.
    final int toolsAt = entries.indexWhere((entry) => entry.subject != null);

    return [
      for (final (index, entry) in entries.indexed)
        if (entry.subject case final subject?)
          _CompetenceCard(
            title: subject.subjectName,
            subtitle: subject.studyPrograms.length == 1
                ? tr('1 percorso', '1 programme')
                : tr('${subject.studyPrograms.length} percorsi', '${subject.studyPrograms.length} programmes'),
            toolsTour: index == toolsAt ? kTourSubjectsTools : null,
            onEdit: () => _openScopeDialog(subject),
            onRemove: () => _confirmRemoveSubject(subject),
          )
        else
          _CompetenceCard(
            title: entry.name,
            subtitle: tr('Servizio', 'Service'),
            onRemove: () => _confirmRemoveService(entry.name),
          ),
    ];
  }

  void _openAddDialog()
  {
    showBlurredDialog(
      context: context,
      barrierLabel: 'AddSubjects',
      builder: (context) => _SubjectsAddDialog(
        person: widget.person,
        onUpdate: widget.onUpdate,
      ),
    );
  }

  Widget _buildAddButton()
  {
    return DesktopTourTarget(
      id: kTourSubjectsAdd,
      child: AppGradientButton(
        label: tr('AGGIUNGI DISCIPLINE', 'ADD DISCIPLINES'),
        icon: Icons.add_rounded,
        onPressed: _openAddDialog,
      ),
    );
  }

  Widget _buildSearch()
  {
    return AppSearchField(
      controller: _searchController,
      hintText: tr('Cerca disciplina o servizio...', 'Search discipline or service...'),
      onChanged: (value) => setState(() => _searchText = value),
    );
  }

  List<Widget> _buildPills()
  {
    return [
      AppFilterPill<_SubjectSort>.setting(
        prefix: tr('Ordina', 'Sort'),
        hint: tr('Ordina', 'Sort'),
        icon: Icons.sort_rounded,
        value: _sort,
        menuWidth: 190,
        onChanged: (value) => setState(() => _sort = value),
        options: _SubjectSort.values
            .map((sort) => FilterOption(value: sort, label: sort.label))
            .toList(),
      ),
      AppFilterPill<String>.filter(
        prefix: tr('Area', 'Area'),
        hint: tr('Tutte le aree', 'All areas'),
        icon: Icons.category_rounded,
        value: _filterArea,
        menuWidth: 220,
        onChanged: (value) => setState(() => _filterArea = value),
        onClear: () => setState(() => _filterArea = null),
        options: _areaPillOptions(),
      ),
    ];
  }

  String get _countLabel => competencesFoundLabel(
        subjects: _filteredSubjects.length,
        services: _filteredServices.length,
        onlyServices: _showingOnlyServices,
      );

  Widget _buildFilters()
  {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSearch(),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: _buildPills(),
        ),
        const SizedBox(height: 20),
        CompetencesFoundCount(
          subjects: _filteredSubjects.length,
          services: _filteredServices.length,
          onlyServices: _showingOnlyServices,
        ),
      ],
    );
  }

  // Below the wide window: the add button beside the search, as in the other card lists.
  Widget _buildDense(List<Widget> cards)
  {
    return TabContent(
      header: [
        TabHeaderRow(
          stackBelow: _denseStackBelow,
          search: _buildSearch(),
          action: DesktopTourTarget(
            id: kTourSubjectsAdd,
            child: tabActionButton(label: tr('AGGIUNGI DISCIPLINE', 'ADD DISCIPLINES'), onPressed: _openAddDialog),
          ),
        ),
        const TabHeaderGap(wide: 16, dense: 10),
        TabFiltersRow(
          filters: _buildPills(),
          countLabel: _countLabel,
        ),
        const TabHeaderGap(wide: 16, dense: 12),
      ],
      bodyTour: kTourSubjectsHeld,
      empty: cards.isEmpty ? _buildEmptyCard() : null,
      body: EntityCardGrid(denseWidth: kDenseWideCardWidth, children: cards),
      footer: widget.footer,
    );
  }

  AppEmptyCard _buildEmptyCard()
  {
    if (_subjects.isEmpty && _services.isEmpty)
    {
      return AppEmptyCard(
        icon: Icons.auto_stories_rounded,
        message: tr('Nessuna disciplina o servizio a sistema.', 'No discipline or service in the system.'),
      );
    }

    return AppEmptyCard(
      icon: Icons.search_off_rounded,
      message: _showingOnlyServices
          ? tr('Nessun servizio trovato per questa ricerca.', 'No service found for this search.')
          : tr('Nessuna disciplina trovata per questa ricerca.', 'No discipline found for this search.'),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final cards = _buildCards();

    if (AppBreakpoints.of(context).isDense)
    {
      return _buildDense(cards);
    }

    return ScrollEdgeFade(
      child: TransitionScrollView(
        padding: const EdgeInsets.only(top: 16, bottom: 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1520),
            child: LayoutBuilder(
              builder: (context, constraints)
              {
                final columns = ((constraints.maxWidth + _subjectCardGap) /
                        (_subjectCardWidth + _subjectCardGap))
                    .floor();

                final int closing = cards.isEmpty
                    ? PageTransitionItem.list + 1
                    : PageTransitionItem.list + (cards.length - 1) ~/ columns + columns;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PageTransitionItem(
                      slot: PageTransitionItem.header,
                      child: _buildFilters(),
                    ),
                    const SizedBox(height: 16),
                    if (cards.isEmpty)
                      PageTransitionItem(
                        slot: PageTransitionItem.list,
                        child: DesktopTourTarget(
                          id: kTourSubjectsHeld,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 32),
                            child: Center(child: _buildEmptyCard()),
                          ),
                        ),
                      )
                    else
                      DesktopTourTarget(
                        id: kTourSubjectsHeld,
                        child: Wrap(
                          spacing: _subjectCardGap,
                          runSpacing: _subjectCardGap,
                          children: [
                            for (final card in cards)
                              PageTransitionItem.wave(child: card),
                          ],
                        ),
                      ),
                    const SizedBox(height: 48),
                    PageTransitionItem(
                      slot: closing,
                      child: Center(child: _buildAddButton()),
                    ),
                    if (widget.footer != null) ...[
                      const SizedBox(height: 48),
                      widget.footer!,
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _CompetenceCard extends StatefulWidget
{
  final String title;
  final String subtitle;

  // Services have no programmes to edit.
  final VoidCallback? onEdit;
  final VoidCallback onRemove;

  final String? toolsTour;

  const _CompetenceCard({
    required this.title,
    required this.subtitle,
    this.onEdit,
    required this.onRemove,
    this.toolsTour,
  });

  @override
  State<_CompetenceCard> createState() => _CompetenceCardState();
}

class _CompetenceCardState extends State<_CompetenceCard>
{
  bool _isHovering = false;

  Widget _tool(IconData icon, Color color, VoidCallback onTap, bool dense)
  {
    return FadeHoverIconButton(
      icon: icon,
      color: color,
      hoverColor: AppTheme.trialGoldSurface,
      iconSize: dense ? _denseToolIcon : 24,
      padding: dense ? _denseToolPadding : 6,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final bool dense = AppBreakpoints.of(context).isDense;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovering = true),
      onExit: (_) => setState(() => _isHovering = false),
      // Only the hover border fades: sizes that follow the window stay out of the animation.
      child: SizedBox(
        width: dense ? null : _subjectCardWidth,
        height: (dense ? _denseCardHeight : _subjectCardHeight) + largeTextRoom(context, dense ? 36 : 64),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(dense ? _denseCardRadius : _subjectCardRadius),
            border: Border.all(
              color: _isHovering
                  ? AppTheme.trialGold
                  : AppTheme.trialGold.withValues(alpha: 0),
              width: 2,
            ),
            boxShadow: AppTheme.cardShadow,
          ),
          foregroundDecoration: _isHovering ? null : AppTheme.cardEdge(dense ? _denseCardRadius : _subjectCardRadius),
          child: Padding(
            padding: dense ? const EdgeInsets.fromLTRB(16, 8, 8, 8) : const EdgeInsets.fromLTRB(22, 16, 14, 16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      OverflowTooltipText(
                        text: widget.title,
                        // Dense: one line, as the other cards; the whole name shows on hover.
                        maxLines: dense ? 1 : _subjectCardTitleLines,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: dense ? 15.5 : 17,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.trialOceanText,
                          height: _subjectCardTitleHeight,
                        ),
                      ),
                      SizedBox(height: dense ? 3 : 4),
                      Text(
                        widget.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: dense ? 12.5 : 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.trialMutedText,
                          height: _subjectCardDetailHeight,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: dense ? 6 : 10),
                DesktopTourTarget(
                  id: widget.toolsTour,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.onEdit case final VoidCallback edit)
                        _tool(Icons.edit_outlined, AppTheme.trialTealDeepText, edit, dense),
                      _tool(Icons.delete_outline_rounded, AppTheme.trialDangerText, widget.onRemove, dense),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// Offers only competences not held yet; held ones are sent along unchanged.
class _SubjectsAddDialog extends StatefulWidget
{
  final PersonItem person;
  final VoidCallback onUpdate;

  const _SubjectsAddDialog({required this.person, required this.onUpdate});

  @override
  State<_SubjectsAddDialog> createState() => _SubjectsAddDialogState();
}

class _SubjectsAddDialogState extends State<_SubjectsAddDialog>
{
  TeacherCompetencesDraft? _draft;

  bool _isSubmitting = false;

  // The first draft comes once the catalogue is read: its rows can be lit.
  void _onDraft(TeacherCompetencesDraft draft)
  {
    if (_draft == null)
    {
      startSubjectsTour(context, subjectsCatalogueTour);
    }

    _draft = draft;
  }

  // Told after the frame: a tour waiting for it redraws itself, which a build in progress forbids.
  @override
  void initState()
  {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => subjectsCatalogueOpen.value = true);
  }

  @override
  void dispose()
  {
    WidgetsBinding.instance.addPostFrameCallback((_) => subjectsCatalogueOpen.value = false);
    super.dispose();
  }

  Future<void> _submitForm() async
  {
    final TeacherCompetencesDraft? draft = _draft;

    if (draft == null || draft.isEmpty)
    {
      CustomSnackBar.show(
        context: context,
        message: tr('Seleziona almeno una disciplina o un servizio per salvare.', 'Select at least one discipline or service to save.'),
        isError: true,
      );

      return;
    }

    setState(() => _isSubmitting = true);

    try
    {
      // Read again: another device may have saved while this window stood open.
      final PersonItem person = await ApiService().getPerson(widget.person.fiscalCode);

      await ApiService().updateTeacherCompetences(
        person.fiscalCode,
        [
          ..._competencesOf(person.teacherSubjects ?? const []),
          ...draft.competences,
        ],
        [...person.teacherServices ?? const <String>[], ...draft.services],
        person.teacherUpdatedAt,
      );

      if (mounted)
      {
        CustomSnackBar.show(context: context, message: _updatedMessage, isError: false);

        Navigator.of(context).pop();
        widget.onUpdate();
      }
    }
    catch (e)
    {
      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(e), isError: true);
      }
    }
    finally
    {
      if (mounted)
      {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context)
  {
    return AppDialogStack(
      eyebrow: tr('Discipline', 'Disciplines'),
      title: tr('Aggiungi discipline', 'Add disciplines'),
      maxWidth: 860,
      fillLast: true,
      footer: AppDialogFooter.single(
        DesktopTourTarget(
          id: kTourSubjectsConfirm,
          child: AppGradientButton(
            label: tr('CONFERMA', 'CONFIRM'),
            icon: Icons.check_rounded,
            busy: _isSubmitting,
            height: kPersonDialogButtonHeight,
            fontSize: kPersonDialogButtonFontSize,
            onPressed: _submitForm,
          ),
        ),
      ),
      children: [
        TeacherCompetencesEditor(
          person: widget.person,
          onlyNew: true,
          onChanged: _onDraft,
          onChosen: () => startSubjectsTour(context, subjectsChosenTour),
          builder: (context, filters, list) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppDialogPiece(
                index: 1,
                named: false,
                child: DesktopTourTarget(
                  id: kTourSubjectsFilters,
                  child: AppDialogPill(expand: true, child: filters),
                ),
              ),
              const SizedBox(height: 26),
              Flexible(
                child: AppDialogPiece(
                  index: 2,
                  named: false,
                  child: DesktopTourTarget(
                    id: kTourSubjectsList,
                    child: AppDialogPill(expand: true, child: list),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
