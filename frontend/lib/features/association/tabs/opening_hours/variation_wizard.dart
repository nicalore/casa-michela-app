import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/constants/field_limits.dart';
import '../../../../core/language/app_language.dart';
import '../../../../core/utils/closing_holidays.dart';
import '../../../../core/utils/error_message.dart';
import '../../../../core/utils/rome_clock.dart';
import '../../../../core/utils/time_bucket.dart';
import '../../../../core/utils/week_range.dart';
import '../../../../services/api_service.dart';
import '../../../../shared/widgets/app_carousel_frame.dart';
import '../../../../shared/widgets/app_dialog_footer.dart';
import '../../../../shared/widgets/app_dialog_stack.dart';
import '../../../../shared/widgets/app_gradient_button.dart';
import '../../../../shared/widgets/app_segmented_tabs.dart';
import '../../../../shared/widgets/app_text_field.dart';
import '../../../../shared/widgets/snackbar.dart';
import '../../../lessons/utils/opening_window.dart';
import '../../../lessons/widgets/lessons_form_fields.dart';
import '../../../people/edit/widgets/person_edit_guide.dart';
import '../../models/opening_day_item.dart';
import '../../models/weekly_template_item.dart';
import 'begun_hours.dart';
import 'calendar_bounds.dart';
import 'combined_hours.dart';
import 'hours_date_field.dart';
import 'hours_drafts.dart';
import 'lost_calendars.dart';

const double _dialogButtonHeight = 52;
const double _dialogButtonFontSize = 14;

const double _wizardMaxWidth = 560;
const double _stackMaxWidth = _wizardMaxWidth + 2 * (AppCarouselFrame.arrowSize + AppCarouselFrame.gap);

enum _Change { unchanged, closed, varied }

// In the order the tabs show them.
List<(_Change, String)> get _changeOptions => [
  (_Change.unchanged, tr('Invariato', 'Unchanged')),
  (_Change.closed, tr('Chiuso', 'Closed')),
  (_Change.varied, tr('Orari diversi', 'Different hours')),
];

// For a mode already closed on every chosen day, where staying closed is no change.
List<(_Change, String)> get _closedDayOptions => [
  (_Change.closed, tr('Chiuso', 'Closed')),
  (_Change.varied, tr('Aperto', 'Open')),
];

class VariationWizard extends StatefulWidget
{
  final List<WeeklyTemplateItem> standardTemplates;

  // Today's hours in both modes, to refuse changing a band already under way.
  final List<OpeningDayItem> todayRows;

  final Future<void> Function() onSaved;

  final CombinedVariation? initial;

  const VariationWizard({
    super.key,
    required this.standardTemplates,
    this.todayRows = const [],
    required this.onSaved,
    this.initial,
  });

  @override
  State<VariationWizard> createState() => _VariationWizardState();
}

class _VariationWizardState extends State<VariationWizard>
{
  final ApiService _apiService = ApiService();

  final TextEditingController _fromCtrl = TextEditingController();
  final TextEditingController _toCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();

  // The end date follows the start date until typed in.
  bool _toTouched = false;

  final Map<String, _Change> _changes = {for (final mode in kHoursModes) mode: _Change.unchanged};

  final Map<String, BandDrafts> _bands = {
    for (final mode in kHoursModes) mode: {for (final bucket in TimeBucket.values) bucket: BandDraft()},
  };

  int _cardIndex = 0;
  bool _movingForward = true;
  bool _isSaving = false;

  bool get _isEditing => widget.initial != null;

  @override
  void initState()
  {
    super.initState();

    final initial = widget.initial;

    if (initial == null)
    {
      return;
    }

    _fromCtrl.text = formatDateString(initial.start);
    _toCtrl.text = formatDateString(initial.end);
    _toTouched = true;
    _noteCtrl.text = initial.note ?? '';

    for (final MapEntry(key: mode, value: bands) in initial.bandsByMode.entries)
    {
      _changes[mode] = initial.isClosed(mode) ? _Change.closed : _Change.varied;

      for (final band in bands)
      {
        final bucket = bucketFor(band.startTime);

        if (bucket != null)
        {
          _bands[mode]![bucket]!
            ..start = band.startTime
            ..end = band.endTime;
        }
      }
    }
  }

  @override
  void dispose()
  {
    _fromCtrl.dispose();
    _toCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  bool get _onAskedCard => _cardIndex == 0;

  String get _shownMode => kHoursModes[_cardIndex - 1];

  DateTime? get _from => isValidDateString(_fromCtrl.text.trim()) ? parseDateString(_fromCtrl.text.trim()) : null;

  DateTime? get _to => isValidDateString(_toCtrl.text.trim()) ? parseDateString(_toCtrl.text.trim()) : null;

  List<DateTime> get _dates
  {
    final from = _from;
    final to = _to;

    if (from == null || to == null)
    {
      return const [];
    }

    return [for (var day = from; !day.isAfter(to); day = addDays(day, 1)) day];
  }

  void _onFromChanged(String value)
  {
    if (!_toTouched)
    {
      _toCtrl.text = value;
    }
  }

  void _goToCard(int index)
  {
    setState(()
    {
      _movingForward = index > _cardIndex;
      _cardIndex = index;
    });
  }

  // "Orari diversi" starts from the first day's standard hours.
  void _choose(String mode, _Change change)
  {
    setState(()
    {
      _changes[mode] = change;

      final bands = _bands[mode]!;

      if (change == _Change.varied && !bands.values.any((band) => band.isOpen))
      {
        final from = _from;

        if (from != null)
        {
          final standard = draftsFromRows(standardRowsOf(widget.standardTemplates, from.weekday, mode));

          for (final bucket in TimeBucket.values)
          {
            bands[bucket]!
              ..start = standard[bucket]!.start
              ..end = standard[bucket]!.end;
          }
        }
      }
    });
  }

  // By the standard hours or for a holiday.
  bool _isAlreadyClosed(String mode)
  {
    final dates = _dates;

    return dates.isNotEmpty && dates.every((day) => standardHoursOn(widget.standardTemplates, day, mode).isEmpty);
  }

  // Null leaves the mode unchanged; an empty list, even from all bands closed, is a closure.
  List<(TimeOfDay, TimeOfDay)>? _bandsToWrite(String mode)
  {
    final List<(TimeOfDay, TimeOfDay)>? bands = switch (_changes[mode]!)
    {
      _Change.unchanged => null,
      _Change.closed => const [],
      _Change.varied => [
          for (final bucket in TimeBucket.values)
            if (_bands[mode]![bucket]!.isOpen) (_bands[mode]![bucket]!.start!, _bands[mode]![bucket]!.end!),
        ],
    };

    // Not written over a holiday, which would lose its name.
    return bands != null && bands.isEmpty && _isAlreadyClosed(mode) ? null : bands;
  }

  // Never on a holiday: closed by default, so even the weekday's own hours open it.
  bool _isStandardOn(DateTime day, String mode, List<(TimeOfDay, TimeOfDay)> bands)
  {
    if (isClosingHoliday(day))
    {
      return false;
    }

    final rows = standardRowsOf(widget.standardTemplates, day.weekday, mode);

    return TimeBucket.values.every((bucket)
    {
      final band = bands.where((band) => bucketFor(band.$1) == bucket).firstOrNull;
      final row = rows[bucket]!.firstOrNull;

      return BandDraft(start: band?.$1, end: band?.$2).matches(row?.startTime, row?.endTime);
    });
  }

  // A change matching the standard hours on every chosen day is no change.
  Map<String, List<(TimeOfDay, TimeOfDay)>> get _variedModes
  {
    final dates = _dates;

    return {
      for (final mode in kHoursModes)
        if (_bandsToWrite(mode) case final bands?)
          if (!dates.every((day) => _isStandardOn(day, mode, bands))) mode: bands,
    };
  }

  // Modes the edited variation touched that now keep their standard hours.
  List<String> get _releasedModes
  {
    final initial = widget.initial;

    if (initial == null)
    {
      return const [];
    }

    final varied = _variedModes;

    return [for (final mode in initial.bandsByMode.keys) if (!varied.containsKey(mode)) mode];
  }

  bool _validateDates()
  {
    final fromDate = _fromCtrl.text.trim();
    final toDate = _toCtrl.text.trim();

    if (!isValidDateString(fromDate))
    {
      CustomSnackBar.show(
        context: context,
        message: refusedDateError(fromDate, tr('Inserisci una data di inizio valida.', 'Enter a valid start date.')),
        isError: true,
      );
      return false;
    }

    if (!isValidDateString(toDate))
    {
      CustomSnackBar.show(
        context: context,
        message: refusedDateError(toDate, tr('Inserisci una data di fine valida.', 'Enter a valid end date.')),
        isError: true,
      );
      return false;
    }

    if (parseDateString(toDate).isBefore(parseDateString(fromDate)))
    {
      CustomSnackBar.show(
        context: context,
        message: tr(
          'La data di fine deve essere uguale o successiva alla data di inizio.',
          'The end date must be the same as or later than the start date.',
        ),
        isError: true,
      );
      return false;
    }

    final now = romeNow();

    if (parseDateString(fromDate).isBefore(DateTime(now.year, now.month, now.day)))
    {
      CustomSnackBar.show(context: context, message: kPastDaysError, isError: true);
      return false;
    }

    final horizon = calendarHorizon();

    if (parseDateString(toDate).isAfter(horizon))
    {
      CustomSnackBar.show(context: context, message: beyondHorizonError(horizon), isError: true);
      return false;
    }

    return true;
  }

  bool _validate()
  {
    if (!_validateDates())
    {
      return false;
    }

    if (_variedModes.isEmpty && _releasedModes.isEmpty)
    {
      CustomSnackBar.show(
        context: context,
        message: _dates.length == 1
            ? tr('Questi sono già gli orari standard del giorno scelto.', 'These are already the standard hours of the chosen day.')
            : tr(
                'Questi sono già gli orari standard di tutti i giorni scelti.',
                'These are already the standard hours of all the chosen days.',
              ),
        isError: true,
      );

      return false;
    }

    if (_begunChange() case (final mode, final band))
    {
      CustomSnackBar.show(context: context, message: begunHoursError(mode, band), isError: true);

      return false;
    }

    return true;
  }

  // Today's first band the save would change although its hours have begun.
  (String, TimeBucket)? _begunChange()
  {
    final now = romeNow();
    final today = DateTime(now.year, now.month, now.day);
    final dates = _dates;
    final varied = _variedModes;
    final restorations = _restorations(dates.first, dates.last);

    for (final mode in kHoursModes)
    {
      final written = dates.any((day) => isSameDate(day, today)) ? varied[mode] : null;
      final restored = restorations.any((row) => row.$1 == mode && !today.isBefore(row.$2) && !today.isAfter(row.$3));
      final next = written ?? (restored ? standardHoursOn(widget.standardTemplates, today, mode) : null);

      if (next == null)
      {
        continue;
      }

      final band = begunBandChanged(today, hoursOfRows(widget.todayRows, mode), next, now);

      if (band != null)
      {
        return (mode, band);
      }
    }

    return null;
  }

  // Days the edited variation stops covering: all for a released mode, else the trimmed ends.
  List<(String, DateTime, DateTime)> _restorations(DateTime start, DateTime end)
  {
    final initial = widget.initial;

    if (initial == null)
    {
      return const [];
    }

    final released = _releasedModes;

    return [
      for (final mode in initial.bandsByMode.keys)
        if (released.contains(mode))
          (mode, initial.start, initial.end)
        else ...[
          if (initial.start.isBefore(start))
            (mode, initial.start, addDays(start, -1).isBefore(initial.end) ? addDays(start, -1) : initial.end),
          if (initial.end.isAfter(end))
            (mode, addDays(end, 1).isAfter(initial.start) ? addDays(end, 1) : initial.start, initial.end),
        ],
    ];
  }

  bool _isOwnDay(DateTime day)
  {
    final initial = widget.initial;

    return initial != null && !day.isBefore(initial.start) && !day.isAfter(initial.end);
  }

  // A special closing or opening is never overwritten; holidays may be.
  Future<bool> _areDaysFree(List<DateTime> dates) async
  {
    final List<OpeningDayItem> rows;

    try
    {
      rows = await _apiService.getOpeningDays(dateFrom: dates.first, dateTo: dates.last);
    }
    catch (e)
    {
      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(e), isError: true);
      }

      return false;
    }

    final taken = {
      for (final row in rows)
        if (row.isOverride && !row.isHoliday && !_isOwnDay(row.date))
          DateTime(row.date.year, row.date.month, row.date.day),
    }.toList()..sort();

    if (taken.isEmpty)
    {
      return true;
    }

    if (mounted)
    {
      CustomSnackBar.show(context: context, message: _takenDaysError(taken, dates.length), isError: true);
    }

    return false;
  }

  String _takenDaysError(List<DateTime> taken, int chosen)
  {
    if (taken.length == 1)
    {
      final day = formatWeekdayColumnLabel(taken.single);

      return tr(
        '$day ha già una chiusura o apertura straordinaria.',
        '$day already has a special closing or opening.',
      );
    }

    if (taken.length == chosen)
    {
      return tr(
        'Tutti i giorni scelti hanno già una chiusura o apertura straordinaria.',
        'All the chosen days already have a special closing or opening.',
      );
    }

    return tr(
      '${taken.length} dei giorni scelti hanno già una chiusura o apertura straordinaria.',
      '${taken.length} of the chosen days already have a special closing or opening.',
    );
  }

  // Days dropped from an edited variation changed too.
  void _announce(DateTime first, DateTime last)
  {
    final initial = widget.initial;
    final DateTime from = initial != null && initial.start.isBefore(first) ? initial.start : first;
    final DateTime to = initial != null && initial.end.isAfter(last) ? initial.end : last;

    unawaited(_apiService.announceOpeningHours(dateFrom: from, dateTo: to).catchError((Object _) {}));
  }

  Future<void> _save() async
  {
    if (_isSaving || !_validate())
    {
      return;
    }

    setState(() => _isSaving = true);

    final dates = _dates;
    final note = _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim();
    final varied = _variedModes;
    final closes = varied.values.any((bands) => bands.isEmpty);

    // Checked before any write, so a refusal leaves every day as it was.
    if (varied.isNotEmpty && !await _areDaysFree(dates))
    {
      if (mounted)
      {
        setState(() => _isSaving = false);
      }

      return;
    }

    if (!mounted)
    {
      return;
    }

    // Asked once for the whole save.
    final confirmation = LossConfirmation(
      confirmLabel: closes ? tr('CHIUDI COMUNQUE', 'CLOSE ANYWAY') : tr('SALVA COMUNQUE', 'SAVE ANYWAY'),
    );

    for (final (mode, from, to) in _restorations(dates.first, dates.last))
    {
      try
      {
        final done = await confirmation.run(
          context,
          (confirm) => _apiService.restoreStandardHours(dateFrom: from, dateTo: to, mode: mode, confirm: confirm),
        );

        if (!done)
        {
          if (mounted)
          {
            setState(() => _isSaving = false);
          }

          return;
        }
      }
      catch (e)
      {
        if (mounted)
        {
          setState(() => _isSaving = false);
          CustomSnackBar.show(
            context: context,
            message: tr(
              'Impossibile aggiornare i giorni rimossi dalla variazione. Riprova.',
              "Couldn't update the days removed from the schedule change. Try again.",
            ),
            isError: true,
          );
        }

        return;
      }

      if (!mounted)
      {
        return;
      }
    }

    final written = <DateTime>{};
    final errors = <String>[];

    // One call per day: delete-then-create would close it briefly, dropping lessons and calendar.
    outer:
    for (final date in dates)
    {
      for (final MapEntry(key: mode, value: bands) in varied.entries)
      {
        if (!mounted)
        {
          return;
        }

        try
        {
          final done = await confirmation.run(
            context,
            (confirm) => _apiService.replaceOpeningDay(
              date: date,
              mode: mode,
              bands: bands,
              note: note,
              confirm: confirm,
              editedFrom: widget.initial?.start,
              editedTo: widget.initial?.end,
            ),
          );

          if (done)
          {
            written.add(date);
          }
          else if (confirmation.declined)
          {
            break outer;
          }
        }
        catch (e)
        {
          errors.add('${formatDayMonthShort(date)}: ${readableApiError(e)}');
        }
      }
    }

    if (!mounted)
    {
      return;
    }

    setState(() => _isSaving = false);

    if (confirmation.declined && written.isEmpty && errors.isEmpty && varied.isNotEmpty)
    {
      return;
    }

    _announce(dates.first, dates.last);

    final String message;

    if (errors.isNotEmpty)
    {
      message = tr(
        '${written.length}/${dates.length} giorni salvati, ${errors.length} operazioni non riuscite.',
        '${written.length}/${dates.length} days saved, ${errors.length} operations failed.',
      );
    }
    else if (varied.isEmpty)
    {
      message = tr('Variazione eliminata.', 'Schedule change deleted.');
    }
    else
    {
      final closesAll = varied.values.every((bands) => bands.isEmpty);
      final int days = written.length;

      if (isEnglish)
      {
        final action = _isEditing ? 'Schedule change' : (closesAll ? 'Closing' : 'Opening');

        message = '$action applied to $days ${days == 1 ? 'day' : 'days'}.';
      }
      else
      {
        final action = _isEditing ? 'Variazione' : (closesAll ? 'Chiusura' : 'Apertura');

        message = '$action applicata a $days giorn${days == 1 ? 'o' : 'i'}.';
      }
    }

    CustomSnackBar.show(context: context, message: message, isError: errors.isNotEmpty);

    await widget.onSaved();

    if (mounted)
    {
      Navigator.of(context).pop();
    }
  }

  Widget _buildAsked()
  {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: HoursDateField(label: tr('Dal', 'From'), controller: _fromCtrl, onChanged: _onFromChanged),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: HoursDateField(label: tr('Al', 'To'), controller: _toCtrl, onChanged: (_) => _toTouched = true),
            ),
          ],
        ),
        const SizedBox(height: 8),
        AppTextField(
          controller: _noteCtrl,
          label: tr('Motivazione (opzionale)', 'Reason (optional)'),
          hintText: tr('Es. Riunione', 'E.g. Meeting'),
          maxLength: FieldLimits.notes,
          textCapitalization: TextCapitalization.sentences,
        ),
      ],
    );
  }

  Widget _buildMode(String mode)
  {
    final change = _changes[mode]!;
    final options = _isAlreadyClosed(mode) ? _closedDayOptions : _changeOptions;
    final selected = options.indexWhere((option) => option.$1 == change);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSegmentedTabs(
          labels: [for (final (_, label) in options) label],
          // Untouched on a closed day: closed.
          selectedIndex: selected < 0 ? 0 : selected,
          padding: EdgeInsets.zero,
          onSelected: (index) => _choose(mode, options[index].$1),
        ),
        if (change == _Change.varied) ...[
          const SizedBox(height: 24),
          BandSliders(drafts: _bands[mode]!, onChanged: () => setState(() {})),
        ],
      ],
    );
  }

  Widget? get _header
  {
    final dates = _dates;

    if (_onAskedCard || dates.isEmpty)
    {
      return null;
    }

    return AppDialogPill(
      expand: true,
      child: WizardFact(
        label: dates.length == 1 ? tr('Giornata', 'Day') : tr('Giornate', 'Days'),
        value: dates.length == 1 ? formatWeekdayColumnLabel(dates.first) : formatDateSpan(dates.first, dates.last),
      ),
    );
  }

  PersonEditGuide get _guide
  {
    if (_onAskedCard)
    {
      return PersonEditGuide(
        question: tr('Quando e perché?', 'When and why?'),
        hint: tr(
          'Indica il giorno o i giorni della variazione e, se vuoi, il motivo.',
          'Give the day or days of the schedule change and, if you like, the reason.',
        ),
      );
    }

    return PersonEditGuide(
      question: _shownMode == kPresenceMode
          ? tr('Cosa cambia in presenza?', 'What changes in person?')
          : tr('Cosa cambia online?', 'What changes online?'),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    return AppDialogStack(
      eyebrow: _isEditing ? tr('Variazione', 'Schedule change') : tr('Chiusura o apertura straordinaria', 'Special closing or opening'),
      title: _isEditing ? tr('Modifica variazione', 'Edit schedule change') : tr('Crea variazione', 'Create schedule change'),
      shrinkTitle: true,
      onClose: () => Navigator.of(context).pop(),
      maxWidth: _stackMaxWidth,
      footer: AppDialogFooter.single(
        AppGradientButton(
          label: tr('SALVA', 'SAVE'),
          icon: Icons.check_rounded,
          busy: _isSaving,
          height: _dialogButtonHeight,
          fontSize: _dialogButtonFontSize,
          onPressed: _save,
        ),
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _wizardMaxWidth),
            child: AppDialogPill(expand: true, child: _guide),
          ),
        ),
        AppCarouselFrame(
          index: _cardIndex,
          movingForward: _movingForward,
          header: _header,
          maxContentWidth: _wizardMaxWidth,
          canGoBack: _cardIndex > 0,
          canGoForward: _cardIndex < kHoursModes.length,
          onBack: () => _goToCard(_cardIndex - 1),
          onForward: () => _goToCard(_cardIndex + 1),
          child: AppDialogPill(
            expand: true,
            child: _onAskedCard ? _buildAsked() : _buildMode(_shownMode),
          ),
        ),
      ],
    );
  }
}
