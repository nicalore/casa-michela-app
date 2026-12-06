import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/alphabetical_order.dart';
import '../../../shared/widgets/app_check_mark.dart';
import '../../../shared/widgets/app_filter_pill.dart';
import '../../../shared/widgets/app_search_field.dart';
import '../../../shared/widgets/app_selectable_chip.dart';
import '../../../shared/widgets/app_tooltip.dart';
import '../../../shared/widgets/desktop_tour.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/filter_menu.dart' show FilterOption;
import '../../../shared/widgets/overflow_tooltip_text.dart';
import '../../../shared/widgets/scroll_edge_fade.dart';
import '../../../shared/widgets/shared_components.dart';
import '../../association/models/association_subject_item.dart';
import '../../association/models/service_item.dart';
import '../../association/models/study_program_item.dart';
import '../../association/models/subject_taxonomy.dart';
import '../../association/tabs/pupil_subjects_tab.dart' show subjectsFoundLabel;
import '../subjects_tour.dart';
import '../utils/program_scope_strings.dart';
import 'person_detail_widgets.dart';
import 'program_scope_dialog.dart';

// Shared by background, check mark and trailing swap: out-of-step animations read as flicker.
const Duration _selectFade = Duration(milliseconds: 180);

class CompetenceScope
{
  final int chosen;
  final int total;

  const CompetenceScope({required this.chosen, required this.total});

  bool get isAll => chosen >= total;

  String get label => isAll
      ? tr('Tutti i percorsi ($total)', 'All programmes ($total)')
      : tr('$chosen di $total percorsi', '$chosen of $total programmes');
}

class CompetenceRow extends StatefulWidget
{
  final String name;
  final String area;
  final bool selected;
  final CompetenceScope? scope;

  final String? subtitle;

  final bool hasPrograms;

  // Null leaves the body inert; only the trailing icon reacts.
  final VoidCallback? onTap;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  final String? addTour;
  final String? binTour;
  final String? rowTour;

  const CompetenceRow({
    super.key,
    required this.name,
    this.area = '',
    this.subtitle,
    this.hasPrograms = true,
    required this.selected,
    required this.scope,
    required this.onTap,
    required this.onAdd,
    required this.onRemove,
    this.addTour,
    this.binTour,
    this.rowTour,
  });

  @override
  State<CompetenceRow> createState() => _CompetenceRowState();
}

class _CompetenceRowState extends State<CompetenceRow>
{
  bool _hover = false;

  Widget _buildAdd()
  {
    final Widget button = DesktopTourTarget(
      id: widget.addTour,
      child: FadeHoverIconButton(
        icon: Icons.add_rounded,
        color: AppTheme.trialTealDeepText,
        hoverColor: AppTheme.trialGoldSurface,
        onTap: widget.onAdd,
      ),
    );

    if (!widget.hasPrograms)
    {
      return button;
    }

    return AppTooltip(
      message: tr('Aggiungi con tutti i percorsi', 'Add with all programmes'),
      waitDuration: const Duration(milliseconds: 400),
      child: button,
    );
  }

  Widget _buildTrailing()
  {
    return AnimatedSwitcher(
      duration: _selectFade,
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeOut,
      transitionBuilder: (child, animation) => FadeTransition(opacity: animation, child: child),
      // Held to the right edge while they cross, the + and the bin never pass through the middle.
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerRight,
        children: [...previous, ?current],
      ),
      child: Row(
        key: ValueKey(widget.selected),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.selected) ...[
            _buildScope(),
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: DesktopTourTarget(
                id: widget.binTour,
                child: FadeHoverIconButton(
                  icon: Icons.delete_outline_rounded,
                  color: AppTheme.trialDangerText,
                  hoverColor: AppTheme.trialGoldSurface,
                  onTap: widget.onRemove,
                ),
              ),
            ),
          ]
          else
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: _buildAdd(),
            ),
        ],
      ),
    );
  }

  Widget _buildScope()
  {
    final CompetenceScope? scope = widget.scope;

    if (scope == null)
    {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Text(
        scope.label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: AppTheme.trialTealDeepText,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final bool tappable = widget.onTap != null;

    // The margin outside: the tour lights the row alone.
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DesktopTourTarget(
        id: widget.rowTour,
        child: MouseRegion(
          cursor: tappable ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: _selectFade,
              curve: Curves.easeOut,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                // Not Colors.transparent: the fade would pass through grey.
                color: widget.selected
                    ? kPickedSurface
                    : kPickedSurface.withValues(alpha: 0),
                borderRadius: BorderRadius.circular(16),
                // Always present so hover does not shift the contents.
                border: Border.all(
                  color: _hover && tappable
                      ? AppTheme.trialGold
                      : AppTheme.trialGold.withValues(alpha: 0),
                  width: 2,
                ),
              ),
              child: Row(
                children: [
                  AppCheckMark(selected: widget.selected),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        OverflowTooltipText(
                          text: widget.name,
                          maxLines: 1,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.trialOceanText,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.subtitle ?? subjectAreaLabel(widget.area),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            height: 1.35,
                            color: AppTheme.trialMutedText,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _buildTrailing(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Area-filter sentinel; cannot collide with real area values.
const String kServicesFilterValue = '__SERVICES__';

// Disciplines and services are counted apart: a service is not a discipline.
String competencesFoundLabel({required int subjects, required int services, required bool onlyServices})
{
  if (onlyServices || (subjects == 0 && services > 0))
  {
    return services == 1 ? tr('1 servizio trovato', '1 service found') : tr('$services servizi trovati', '$services services found');
  }

  if (services == 0)
  {
    return subjectsFoundLabel(subjects);
  }

  final String subjectsIt = subjects == 1 ? '1 disciplina' : '$subjects discipline';
  final String subjectsEn = subjects == 1 ? '1 discipline' : '$subjects disciplines';
  final String servicesIt = services == 1 ? '1 servizio' : '$services servizi';
  final String servicesEn = services == 1 ? '1 service' : '$services services';

  return tr('$subjectsIt e $servicesIt trovati', '$subjectsEn and $servicesEn found');
}

class CompetencesFoundCount extends StatelessWidget
{
  final int subjects;
  final int services;
  final bool onlyServices;

  const CompetencesFoundCount({
    super.key,
    required this.subjects,
    required this.services,
    required this.onlyServices,
  });

  @override
  Widget build(BuildContext context)
  {
    return Text(
      competencesFoundLabel(subjects: subjects, services: services, onlyServices: onlyServices),
      style: GoogleFonts.plusJakartaSans(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: AppTheme.trialMutedText,
      ),
    );
  }
}

sealed class CompetenceEntry
{
  const CompetenceEntry();

  String get name;
  DateTime get createdAt;
}

final class SubjectEntry extends CompetenceEntry
{
  final AssociationSubjectItem subject;

  const SubjectEntry(this.subject);

  @override
  String get name => subject.name;

  @override
  DateTime get createdAt => subject.createdAt;
}

final class ServiceEntry extends CompetenceEntry
{
  final ServiceItem service;

  const ServiceEntry(this.service);

  @override
  String get name => service.name;

  @override
  DateTime get createdAt => service.createdAt;
}

enum CompetenceSort
{
  nameAsc,
  nameDesc,
  dateDesc,
  dateAsc;

  String get label => switch (this)
  {
    CompetenceSort.nameAsc => tr('Nome (A-Z)', 'Name (A-Z)'),
    CompetenceSort.nameDesc => tr('Nome (Z-A)', 'Name (Z-A)'),
    CompetenceSort.dateDesc => tr('Più recente', 'Newest'),
    CompetenceSort.dateAsc => tr('Meno recente', 'Oldest'),
  };

  int compare(CompetenceEntry a, CompetenceEntry b)
  {
    return switch (this)
    {
      CompetenceSort.nameAsc => compareAlphabetically(a.name, b.name),
      CompetenceSort.nameDesc => compareAlphabetically(b.name, a.name),
      CompetenceSort.dateDesc => b.createdAt.compareTo(a.createdAt),
      CompetenceSort.dateAsc => a.createdAt.compareTo(b.createdAt),
    };
  }
}

// isSelected/programsBySubject/selectedServices are caller-owned and edited in place.
class CompetenceCatalogue extends StatefulWidget
{
  final List<AssociationSubjectItem> subjects;
  final Map<int, List<StudyProgramItem>> programsBySubjectId;

  final Map<int, bool> isSelected;
  final Map<int, Set<int>> programsBySubject;

  // Keyed by name: the name is a service's key.
  final List<ServiceItem> services;
  final Set<String> selectedServices;

  final bool isLoading;
  final VoidCallback onChanged;

  // A discipline was chosen, by its + or by confirming its programmes.
  final VoidCallback? onChosen;

  // False inside a scrolling page: a nested scroll would swallow the wheel and clip rows.
  final bool scrollable;

  final Widget Function(BuildContext context, Widget filters, Widget list) builder;

  const CompetenceCatalogue({
    super.key,
    required this.subjects,
    required this.programsBySubjectId,
    required this.isSelected,
    required this.programsBySubject,
    required this.services,
    required this.selectedServices,
    required this.onChanged,
    required this.builder,
    this.isLoading = false,
    this.scrollable = true,
    this.onChosen,
  });

  @override
  State<CompetenceCatalogue> createState() => _CompetenceCatalogueState();
}

class _CompetenceCatalogueState extends State<CompetenceCatalogue>
{
  final TextEditingController _searchController = TextEditingController();

  String _searchText = '';
  CompetenceSort _sort = CompetenceSort.nameAsc;
  String? _filterArea;

  bool _onlySelected = false;

  // The last discipline chosen: its bin and row are the ones a tour lights.
  int? _chosen;

  @override
  void dispose()
  {
    _searchController.dispose();
    super.dispose();
  }

  List<StudyProgramItem> _programsOf(AssociationSubjectItem subject) =>
      widget.programsBySubjectId[subject.id] ?? const [];

  int get _selectedCount =>
      widget.isSelected.values.where((selected) => selected).length +
      widget.selectedServices.length;

  bool get _showingOnlyServices => _filterArea == kServicesFilterValue;

  // Subjects with no programmes are excluded: they cannot be assigned.
  List<CompetenceEntry> get _filteredEntries
  {
    final String query = _searchText.toLowerCase();
    final List<CompetenceEntry> result = [];

    if (!_showingOnlyServices)
    {
      for (final subject in widget.subjects)
      {
        if (_programsOf(subject).isEmpty)
        {
          continue;
        }

        if (_onlySelected && !(widget.isSelected[subject.id] ?? false))
        {
          continue;
        }

        if (_filterArea != null && subject.area != _filterArea)
        {
          continue;
        }

        if (subject.name.toLowerCase().contains(query))
        {
          result.add(SubjectEntry(subject));
        }
      }
    }

    if (_filterArea == null || _showingOnlyServices)
    {
      for (final service in widget.services)
      {
        if (_onlySelected && !widget.selectedServices.contains(service.name))
        {
          continue;
        }

        if (service.name.toLowerCase().contains(query))
        {
          result.add(ServiceEntry(service));
        }
      }
    }

    result.sort(_sort.compare);

    return result;
  }

  // The + assigns the discipline to every programme that teaches it.
  void _select(AssociationSubjectItem subject)
  {
    widget.isSelected[subject.id] = true;
    widget.programsBySubject[subject.id] =
        _programsOf(subject).map((program) => program.id).toSet();

    widget.onChanged();
    setState(() => _chosen = subject.id);
    widget.onChosen?.call();
  }

  void _deselect(int subjectId)
  {
    widget.isSelected[subjectId] = false;
    widget.programsBySubject.remove(subjectId);

    widget.onChanged();
    setState(() {});
  }

  void _toggleService(ServiceItem service, bool selected)
  {
    if (selected)
    {
      widget.selectedServices.add(service.name);
    }
    else
    {
      widget.selectedServices.remove(service.name);
    }

    widget.onChanged();
    setState(() {});
  }

  void _openPrograms(AssociationSubjectItem subject)
  {
    showBlurredDialog(
      context: context,
      barrierLabel: 'ProgramsSelection',
      builder: (context) => ProgramScopeDialog(
        subjectName: subject.name,
        programs: _programsOf(subject),
        emptyRefusal: widget.isSelected[subject.id] != true ? kPickProgramToAdd : null,
        // An unchosen discipline starts with all programmes ticked.
        initialSelected: widget.programsBySubject[subject.id] ??
            _programsOf(subject).map((program) => program.id).toSet(),
        // Confirming with no programme left means giving up the discipline.
        onSave: (selected)
        {
          if (selected.isEmpty)
          {
            _deselect(subject.id);

            return;
          }

          widget.isSelected[subject.id] = true;
          widget.programsBySubject[subject.id] = selected;

          widget.onChanged();
          setState(() => _chosen = subject.id);
          widget.onChosen?.call();
        },
      ),
    );
  }

  CompetenceScope _scopeOf(AssociationSubjectItem subject)
  {
    return CompetenceScope(
      chosen: (widget.programsBySubject[subject.id] ?? const <int>{}).length,
      total: _programsOf(subject).length,
    );
  }

  Widget _buildFilters()
  {
    final List<CompetenceEntry> entries = _filteredEntries;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSearchField(
          controller: _searchController,
          hintText: tr('Cerca disciplina o servizio...', 'Search for a discipline or service...'),
          onChanged: (value) => setState(() => _searchText = value),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AppFilterPill<CompetenceSort>.setting(
              prefix: tr('Ordina', 'Sort'),
              hint: tr('Ordina', 'Sort'),
              icon: Icons.sort_rounded,
              value: _sort,
              menuWidth: 190,
              onChanged: (value) => setState(() => _sort = value),
              options: CompetenceSort.values
                  .map((sort) => FilterOption(value: sort, label: sort.label))
                  .toList(),
            ),
            AppFilterPill<String>.filter(
              prefix: 'Area',
              hint: tr('Tutte le aree', 'All areas'),
              icon: Icons.category_rounded,
              value: _filterArea,
              menuWidth: 220,
              onChanged: (value) => setState(() => _filterArea = value),
              onClear: () => setState(() => _filterArea = null),
              options: [
                for (final area in subjectAreas)
                  FilterOption(value: area.value, label: area.label),
                FilterOption(value: kServicesFilterValue, label: tr('Servizi', 'Services')),
              ],
            ),
            AppSelectableChip(
              label: tr('Solo selezionate ($_selectedCount)', 'Selected only ($_selectedCount)'),
              selected: _onlySelected,
              onSelected: (value) => setState(() => _onlySelected = value),
            ),
          ],
        ),
        const SizedBox(height: 20),
        // Hidden, not removed, while loading: the list would jump when it appears.
        Opacity(
          opacity: widget.isLoading ? 0 : 1,
          child: CompetencesFoundCount(
            subjects: entries.whereType<SubjectEntry>().length,
            services: entries.whereType<ServiceEntry>().length,
            onlyServices: _showingOnlyServices,
          ),
        ),
      ],
    );
  }

  Widget _buildList()
  {
    if (widget.isLoading)
    {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator(color: AppTheme.trialTurquoise)),
      );
    }

    if (widget.subjects.isEmpty && widget.services.isEmpty)
    {
      return PersonEmptyState(
        message: tr('Nessuna disciplina o servizio da aggiungere.', 'No disciplines or services to add.'),
      );
    }

    final List<CompetenceEntry> entries = _filteredEntries;

    if (entries.isEmpty)
    {
      final String what = _showingOnlyServices ? 'servizio' : 'elemento';
      final String english = _showingOnlyServices ? 'No service' : 'Nothing';

      return PersonEmptyState(
        message: _onlySelected
            ? tr('Nessun $what selezionato.', '$english selected.')
            : tr('Nessun $what trovato per questa ricerca.', '$english found for this search.'),
      );
    }

    // The tour lights the + of the first discipline still to choose.
    final int plusAt = entries.indexWhere(
      (entry) => entry is SubjectEntry && !(widget.isSelected[entry.subject.id] ?? false),
    );

    final Widget rows = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, entry) in entries.indexed)
            switch (entry)
            {
              SubjectEntry(:final subject) => CompetenceRow(
                  key: ValueKey('subject-${subject.id}'),
                  name: subject.name,
                  area: subject.area,
                  subtitle: descriptionOrNull(subject.description),
                  selected: widget.isSelected[subject.id] ?? false,
                  scope: (widget.isSelected[subject.id] ?? false)
                      ? _scopeOf(subject)
                      : null,
                  onTap: () => _openPrograms(subject),
                  onAdd: () => _select(subject),
                  onRemove: () => _deselect(subject.id),
                  addTour: index == plusAt ? kTourSubjectsPlus : null,
                  binTour: subject.id == _chosen ? kTourSubjectsChosenBin : null,
                  rowTour: subject.id == _chosen ? kTourSubjectsChosenRow : null,
                ),
              ServiceEntry(:final service) => CompetenceRow(
                  key: ValueKey('service-${service.name}'),
                  name: service.name,
                  subtitle: tr('Servizio', 'Service'),
                  hasPrograms: false,
                  selected: widget.selectedServices.contains(service.name),
                  scope: null,
                  onTap: widget.selectedServices.contains(service.name)
                      ? null
                      : () => _toggleService(service, true),
                  onAdd: () => _toggleService(service, true),
                  onRemove: () => _toggleService(service, false),
                ),
            },
        ],
      );

    return widget.scrollable ? ScrollEdgeFade(child: SingleChildScrollView(child: rows)) : rows;
  }

  @override
  Widget build(BuildContext context)
  {
    return widget.builder(context, _buildFilters(), _buildList());
  }
}
