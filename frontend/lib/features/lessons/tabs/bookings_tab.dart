import 'package:flutter/material.dart';

import '../../../core/language/app_language.dart';
import '../../../core/utils/alphabetical_order.dart';
import '../../../core/utils/time_bucket.dart';
import '../../../shared/widgets/app_empty_card.dart';
import '../../../shared/widgets/app_filter_pill.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/filter_menu.dart';
import '../../../shared/widgets/multi_select_filter_dialog.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../../shared/widgets/tab_layout.dart';
import '../../association/models/association_subject_item.dart';
import '../../association/models/ministry_subject_item.dart';
import '../../association/models/opening_day_item.dart';
import '../../association/models/service_item.dart';
import '../../association/models/study_program_item.dart';
import '../../bookings/utils/booking_replacement.dart';
import '../../bookings/utils/booking_strings.dart' show bandNoteDeletionWarning, modeBookingDeleted;
import '../../people/models/person_face.dart';
import '../../people/models/person_item.dart';
import '../models/booking_summary_item.dart';
import '../models/presence_group.dart';
import '../models/presence_item.dart';
import '../models/subject_request.dart';
import '../utils/booking_window.dart';
import '../utils/opening_window.dart';
import '../widgets/band_note_parts.dart';
import '../widgets/lessons_closed_day.dart';
import '../widgets/lessons_toolbar.dart';
import '../widgets/presence_card.dart';
import '../widgets/presence_wizard.dart';

class BookingsTab extends StatefulWidget
{
  final List<PresenceItem> presences;
  final List<PersonItem> students;

  final List<PersonItem> teachers;

  final List<MinistrySubjectItem> ministrySubjects;

  final List<AssociationSubjectItem> associationSubjects;
  final List<ServiceItem> services;

  final List<StudyProgramItem> studyPrograms;

  final List<DateTime> availableDays;
  final DateTime selectedDay;

  final List<OpeningDayItem> openingDays;

  // A day outside the booking window: shown, never changed.
  final bool readOnly;

  // False once the day has no band left to add to: the new button goes.
  final bool canAdd;

  // Subjects whose lesson has begun: shown, never changed.
  final Set<int> begunBookingIds;

  final LessonsDayView view;
  final ValueChanged<LessonsDayView> onViewSelected;

  final Future<bool> Function(String studentTaxCode, DateTime date, List<Map<String, dynamic>> modes, Function(String) onError) onCreateLessonRequest;
  final Future<bool> Function(String studentTaxCode, DateTime date, List<Map<String, dynamic>> modes, Function(String) onError) onReplaceLessonRequest;
  final Future<bool> Function(BookingSummaryItem booking, int presenceId, Function(String) onError) onDeleteBookingQuietly;
  final void Function(List<PresenceItem> slots) onDeleteGroup;
  final Future<bool> Function(BookingSummaryItem existing, int presenceId, Map<String, dynamic> subject, Function(String) onError) onEditBooking;
  final Future<bool> Function(String studentTaxCode, DateTime date, TimeBucket band, String? notes, Function(String) onError) onWriteBandNotes;

  // Opens the record of the pupil or of who asked, from the details.
  final ValueChanged<String>? onOpenPerson;

  const BookingsTab({
    super.key,
    required this.presences,
    required this.students,
    required this.teachers,
    required this.ministrySubjects,
    required this.associationSubjects,
    required this.services,
    required this.studyPrograms,
    required this.availableDays,
    required this.selectedDay,
    required this.openingDays,
    this.readOnly = false,
    this.canAdd = true,
    this.begunBookingIds = const {},
    required this.view,
    required this.onViewSelected,
    required this.onCreateLessonRequest,
    required this.onReplaceLessonRequest,
    required this.onDeleteBookingQuietly,
    required this.onDeleteGroup,
    required this.onEditBooking,
    required this.onWriteBandNotes,
    this.onOpenPerson,
  });

  @override
  State<BookingsTab> createState() => _BookingsTabState();
}

class _BookingsTabState extends State<BookingsTab>
{
  final TextEditingController _searchController = TextEditingController();

  String _searchText = '';

  String? _filterMode;
  TimeBucket? _filterBucket;

  Set<String> _filterSubjects = {};

  // By pupil and day: an open details window follows its day even when the card moves, or leaves the filters.
  final Map<(String, DateTime), ValueNotifier<PresenceGroup>> _followed = {};

  ValueNotifier<PresenceGroup> _follow(PresenceGroup group)
  {
    return _followed.putIfAbsent((group.studentTaxCode, group.date), () => ValueNotifier(group));
  }

  bool get _hasFilters => _filterMode != null || _filterBucket != null || _filterSubjects.isNotEmpty;

  List<PresenceGroup> get _dayGroups
  {
    final selectedDay = widget.selectedDay;

    final onTheDay = widget.presences
        .where((presence) => isSameDate(presence.date, selectedDay))
        .toList();

    final groups = groupPresences(onTheDay);

    groups.sort((a, b)
    {
      final startComparison = a.startMinutes.compareTo(b.startMinutes);

      if (startComparison != 0)
      {
        return startComparison;
      }

      return compareByName(a.student, b.student);
    });

    return groups;
  }

  List<PresenceGroup> get _filteredGroups
  {
    final query = _searchText.toLowerCase();

    return _dayGroups.where((group)
    {
      final matchesQuery = group.student.fullName.toLowerCase().contains(query) ||
          group.booker.fullName.toLowerCase().contains(query);

      return matchesQuery && _matchesFilters(group);
    }).toList();
  }

  Set<String> _disciplinesOf(PresenceGroup group)
  {
    final names = <String>{};

    for (final slot in group.slots)
    {
      for (final booking in slot.bookings)
      {
        names.addAll(booking.associationSubjects.map((subject) => subject.name));

        final single = booking.associationSubject;

        if (single != null)
        {
          names.add(single.name);
        }
      }
    }

    return names;
  }

  List<String> get _subjectOptions
  {
    final subjects = <String>{};

    for (final group in _dayGroups)
    {
      subjects.addAll(_disciplinesOf(group));
    }

    final sorted = subjects.toList()..sort(compareAlphabetically);

    return sorted;
  }

  bool _matchesFilters(PresenceGroup group)
  {
    if (_filterSubjects.isNotEmpty &&
        !_disciplinesOf(group).any(_filterSubjects.contains))
    {
      return false;
    }

    if (_filterMode == null && _filterBucket == null)
    {
      return true;
    }

    return group.slots.any((slot) =>
        (_filterMode == null || slot.mode == _filterMode) &&
        (_filterBucket == null || bucketFor(slot.startTime) == _filterBucket));
  }

  @override
  void didUpdateWidget(BookingsTab oldWidget)
  {
    super.didUpdateWidget(oldWidget);

    if (_filterSubjects.isNotEmpty)
    {
      final available = _subjectOptions.toSet();

      _filterSubjects = _filterSubjects.where(available.contains).toSet();
    }

    final groups = {for (final group in _dayGroups) (group.studentTaxCode, group.date): group};

    // Post-frame: notifying the overlay dialog mid-build is an error.
    WidgetsBinding.instance.addPostFrameCallback((_)
    {
      if (!mounted)
      {
        return;
      }

      for (final MapEntry(:key, :value) in _followed.entries)
      {
        if (groups[key] case final PresenceGroup group)
        {
          value.value = group;
        }
      }
    });
  }

  @override
  void dispose()
  {
    _searchController.dispose();

    for (final follow in _followed.values)
    {
      follow.dispose();
    }

    super.dispose();
  }

  AppEmptyCard get _emptyCard
  {
    if (_hasFilters)
    {
      return AppEmptyCard(icon: Icons.filter_alt_off_rounded, message: tr('Nessuna richiesta corrisponde ai filtri scelti.', 'No requests match the chosen filters.'));
    }

    if (_searchText.isNotEmpty)
    {
      return AppEmptyCard(icon: Icons.search_off_rounded, message: tr('Nessuno studente trovato in questa giornata.', 'No students found on this day.'));
    }

    return AppEmptyCard(icon: Icons.edit_calendar_rounded, message: tr('Nessuna richiesta in questa giornata.', 'No requests on this day.'));
  }

  Widget _buildFilters()
  {
    final subjects = _subjectOptions;

    return TabFiltersRow(
      filters: [
        AppFilterPill<String>.filter(
          prefix: tr('Modalità', 'Mode'),
          hint: tr('Presenza e online', 'In person and online'),
          icon: Icons.devices_outlined,
          value: _filterMode,
          menuWidth: 190,
          onChanged: (value) => setState(() => _filterMode = value),
          onClear: () => setState(() => _filterMode = null),
          options: [
            for (final mode in const [kPresenceMode, kOnlineMode])
              FilterOption(value: mode, label: modeLabel(mode)),
          ],
        ),
        AppFilterPill<TimeBucket>.filter(
          prefix: tr('Quando', 'When'),
          hint: tr('Tutta la giornata', 'All day'),
          icon: Icons.schedule_rounded,
          value: _filterBucket,
          menuWidth: 190,
          onChanged: (value) => setState(() => _filterBucket = value),
          onClear: () => setState(() => _filterBucket = null),
          options: [
            for (final bucket in TimeBucket.values)
              FilterOption(value: bucket, label: bandLabel(bucket)),
          ],
        ),
        if (subjects.isNotEmpty)
          AppCountFilterPill(
            label: tr('Discipline', 'Disciplines'),
            icon: Icons.auto_stories_outlined,
            count: _filterSubjects.length,
            onOpen: () => _showSubjectFilterDialog(subjects),
            onClear: () => setState(() => _filterSubjects = {}),
          ),
      ],
    );
  }

  void _showSubjectFilterDialog(List<String> subjects)
  {
    showBlurredDialog(
      context: context,
      barrierLabel: 'SubjectFilterDialog',
      builder: (context) => MultiSelectFilterDialog<String>(
        title: tr('Filtra per disciplina interna', 'Filter by internal discipline'),
        hint: tr('Es. Aritmetica', 'E.g. Arithmetic'),
        options: [
          for (final subject in subjects)
            MultiSelectFilterOption(value: subject, label: subject),
        ],
        initialSelected: _filterSubjects,
        onApply: (selected) => setState(() => _filterSubjects = selected),
      ),
    );
  }

  // True once an edit is saved.
  Future<bool> _showPresenceWizard({
    PresenceItem? presence,
    String? onlyMode,
    TimeBucket? band,
    bool openOnSubjects = false,
    bool onlyFreeBands = false,
    SubjectChange? changing,
    SubjectRequestDraft? carried,
  }) async
  {
    final bool? saved = await showBlurredDialog<bool>(
      context: context,
      barrierLabel: 'RequestWizard',
      builder: (context) => PresenceWizardDialog(
        existingPresence: presence,
        onlyMode: onlyMode,
        band: band,
        openOnSubjects: openOnSubjects,
        onlyFreeBands: onlyFreeBands,
        presences: widget.presences,
        openingDays: widget.openingDays,
        students: widget.students,
        teachers: widget.teachers,
        ministrySubjects: widget.ministrySubjects,
        associationSubjects: widget.associationSubjects,
        services: widget.services,
        studyPrograms: widget.studyPrograms,
        availableDays: widget.availableDays,
        defaultDate: widget.selectedDay,
        begunBookingIds: widget.begunBookingIds,
        onCreateLessonRequest: widget.onCreateLessonRequest,
        onReplaceLessonRequest: widget.onReplaceLessonRequest,
        changing: changing?.booking,
        onChangeSubject: changing?.save,
        hoursOnly: carried != null,
        carried: carried,
      ),
    );

    return saved ?? false;
  }

  @override
  Widget build(BuildContext context)
  {
    if (!isOpenOn(widget.openingDays, widget.selectedDay, kPresenceMode) &&
        !isOpenOn(widget.openingDays, widget.selectedDay, kOnlineMode))
    {
      return LessonsClosedDay(
        leftovers: [for (final group in _dayGroups) _buildRequestCard(group)],
      );
    }

    final groups = _filteredGroups;

    return TabContent(
      header: [
        LessonsToolbar(
          view: widget.view,
          onViewSelected: widget.onViewSelected,
          searchController: _searchController,
          onSearchChanged: (value) => setState(() => _searchText = value),
          searchHint: tr('Cerca studente o prenotante...', 'Search student or booker...'),
          actionLabel: tr('NUOVA RICHIESTA', 'NEW REQUEST'),
          onAction: widget.readOnly || !widget.canAdd ? null : _showPresenceWizard,
        ),
        const TabHeaderGap(wide: 20, dense: 10),
        _buildFilters(),
        const TabHeaderGap(wide: 28, dense: 12),
      ],
      empty: groups.isEmpty ? _emptyCard : null,
      body: EntityCardGrid(
        denseWidth: kDenseWideCardWidth,
        children: [for (final group in groups) _buildRequestCard(group)],
      ),
    );
  }

  // One write, closed bands too: administrators are not held by the deadlines.
  // Over the request's window: written as it stands, so the window follows.
  void _editNote(PresenceGroup group, TimeBucket band)
  {
    showBandNoteDialog(
      context: context,
      eyebrow: '${group.student.firstName}, ${formatAvailableDayInSentence(group.date)}, ${bandLabel(band).toLowerCase()}',
      note: bandNoteOf(group.slots.where((slot) => bucketFor(slot.startTime) == band)),
      hinted: false,
      onSave: (notes) => widget.onWriteBandNotes(
        group.studentTaxCode,
        group.date,
        band,
        notes,
        (message) => CustomSnackBar.show(context: context, message: message, isError: true),
      ),
    );
  }

  void _deleteNote(PresenceGroup group, TimeBucket band)
  {
    showBandNoteDeletion(
      context: context,
      eyebrow: tr('Eliminazione', 'Deletion'),
      warning: bandNoteDeletionWarning(group.date, pupil: group.student.fullName),
      onConfirmed: () => widget.onWriteBandNotes(
        group.studentTaxCode,
        group.date,
        band,
        null,
        (message) => CustomSnackBar.show(context: context, message: message, isError: true),
      ),
    );
  }

  Future<void> _deleteMode(PresenceGroup group, String mode) async
  {
    final bool deleted = await widget.onReplaceLessonRequest(
      group.studentTaxCode,
      group.date,
      [modeReplacement(group, mode, dropping: TimeBucket.values.toSet())],
      (message) => CustomSnackBar.show(context: context, message: message, isError: true),
    );

    if (deleted && mounted)
    {
      CustomSnackBar.show(context: context, message: modeBookingDeleted(mode), isError: false);
    }
  }

  Widget _buildRequestCard(PresenceGroup group)
  {
    final ValueNotifier<PresenceGroup> follow = _follow(group);

    return PresenceCard(
      group: group,
      follow: follow,
      ministrySubjects: widget.ministrySubjects,
      students: widget.students,
      studyPrograms: widget.studyPrograms,
      teachers: widget.teachers,
      openingDays: widget.openingDays,
      onEditMode: (mode, {TimeBucket? subjectsOf, bool freeBands = false, SubjectChange? changing, SubjectRequestDraft? hoursWith}) =>
          _showPresenceWizard(
        presence: follow.value.first,
        onlyMode: mode,
        band: subjectsOf ?? hoursWith?.band,
        openOnSubjects: subjectsOf != null,
        onlyFreeBands: freeBands,
        changing: changing,
        carried: hoursWith,
      ),
      onDelete: () => widget.onDeleteGroup(follow.value.slots),
      onDeleteMode: (mode) => _deleteMode(follow.value, mode),
      onEditNote: (band) => _editNote(follow.value, band),
      onDeleteNote: (band) => _deleteNote(follow.value, band),
      onEditSubject: widget.onEditBooking,
      onDeleteSubject: widget.onDeleteBookingQuietly,
      readOnly: widget.readOnly,
      begunBookingIds: widget.begunBookingIds,
      onOpenPerson: widget.onOpenPerson,
    );
  }
}
