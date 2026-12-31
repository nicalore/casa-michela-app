import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/layout/app_breakpoints.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_message.dart';
import '../../../core/utils/rome_clock.dart';
import '../../../core/utils/search_terms.dart';
import '../../../core/utils/time_bucket.dart';
import '../../../core/utils/week_range.dart';
import '../../../services/api_service.dart';
import '../../../shared/widgets/app_add_row_button.dart';
import '../../../shared/widgets/app_calendar_button.dart';
import '../../../shared/widgets/app_empty_card.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/app_load_failed.dart';
import '../../../shared/widgets/app_search_field.dart';
import '../../../shared/widgets/app_segmented_tabs.dart';
import '../../../shared/widgets/carousel_arrow_button.dart';
import '../../../shared/widgets/page_heading.dart';
import '../../../shared/widgets/page_transition.dart';
import '../../../shared/widgets/search_reveal.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../association/models/opening_day_item.dart';
import '../../association/tabs/opening_hours/calendar_bounds.dart';
import '../../bookings/utils/bookings_block_strings.dart' show kBookingsUnblockedByPayment;
import '../../lessons/utils/calendar_jump.dart';
import '../../lessons/utils/opening_window.dart';
import '../../lessons/widgets/lessons_day_bar.dart';
import '../../people/models/person_item.dart';
import '../../people/models/student_payments_item.dart';
import '../../people/utils/payments_strings.dart' show kPaymentsSection, kSettled;
import '../../people/widgets/admin_pay_dialog.dart';
import '../../people/widgets/student_payment_dialogs.dart' show goesOnOverInAppPayment;
import '../accounting_page.dart';
import '../export/accounting_pdf_export.dart';
import '../export/student_hours_pdf.dart';
import '../models/student_hours_items.dart';
import '../models/teacher_hours_items.dart';
import '../utils/accounting_jump.dart';
import '../utils/accounting_strings.dart';
import '../utils/summary_band.dart';
import '../widgets/add_student_dialog.dart';
import '../widgets/hours_table_parts.dart' show hoursDayLabelWidth, kHoursFirstMinute, kHoursLastMinute;
import '../widgets/student_hours_table.dart';
import '../widgets/summary_search.dart';

const double _dayLabelWidth = 250;
const double _denseDayLabelWidth = 200;
const double _confirmWidth = 300;

// The server's Italian label, compared as a code: never translated.
const String _studentRole = 'Studente';

// Accounting reaches back to the association's first month.
final DateTime _firstDay = DateTime(2023, 1, 1);

// The band under way, or the last one gone by.
TimeBucket _bandOf(DateTime now)
{
  return bucketFor(TimeOfDay(hour: now.hour, minute: now.minute)) ??
      (now.hour < 12 ? TimeBucket.morning : TimeBucket.evening);
}

class StudentHoursTab extends StatefulWidget
{
  // On screen among the page's summaries: shown again, it reads the band anew.
  final bool shown;

  const StudentHoursTab({super.key, this.shown = true});

  @override
  State<StudentHoursTab> createState() => _StudentHoursTabState();
}

class _StudentHoursTabState extends State<StudentHoursTab> with DestinationRefresh
{
  final ApiService _api = ApiService();

  late DateTime _today = _dateOf(romeNow());
  late DateTime _day = _today;
  late TimeBucket _band = _bandOf(romeNow());

  List<OpeningDayItem> _openings = const [];
  StudentHoursBand? _data;
  Object? _error;
  bool _busy = false;
  bool _exporting = false;
  bool _paying = false;

  // A later answer for another day or band drops an earlier one.
  int _request = 0;

  // The day changed and no band was chosen for it yet.
  bool _pickBand = false;

  Timer? _change;

  // Who is looked for by name: kept across days and bands.
  final TextEditingController _searchText = TextEditingController();
  final ValueNotifier<SearchTerms?> _search = ValueNotifier(null);

  static DateTime _dateOf(DateTime moment) => DateTime(moment.year, moment.month, moment.day);

  @override
  void initState()
  {
    super.initState();

    final CalendarJump? jump = AccountingJumps.studentHours.take();

    if (jump != null)
    {
      _day = jump.day;
      _band = jump.band;
    }

    _pickBand = jump == null;
    AccountingJumps.studentHours.asked.addListener(_jump);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(StudentHoursTab oldWidget)
  {
    super.didUpdateWidget(oldWidget);

    if (widget.shown && !oldWidget.shown)
    {
      unawaited(_load());
    }
  }

  @override
  void dispose()
  {
    AccountingJumps.studentHours.asked.removeListener(_jump);
    _change?.cancel();
    _searchText.dispose();
    _search.dispose();
    super.dispose();
  }

  // Asked from the monthly summary while this one stood behind it.
  void _jump()
  {
    final CalendarJump? jump = AccountingJumps.studentHours.take();

    if (jump == null || !mounted)
    {
      return;
    }

    setState(()
    {
      _day = jump.day;
      _band = jump.band;
      _pickBand = false;
      _data = null;
    });

    unawaited(_load());
  }

  @override
  void onDestinationShown()
  {
    unawaited(_load());
  }

  bool _isClosed(TimeBucket band) => unionOpeningWindow(_openings, _day, band) == null;

  // The band under way; a shut one gives way to the first open one after it, else the last open one.
  TimeBucket _currentBand()
  {
    final TimeBucket current = _bandOf(romeNow());
    final List<TimeBucket> open = [for (final band in TimeBucket.values) if (!_isClosed(band)) band];

    if (!_isClosed(current) || open.isEmpty)
    {
      return current;
    }

    return open.firstWhere((band) => band.index >= current.index, orElse: () => open.last);
  }

  Future<void> _load() async
  {
    final int request = ++_request;
    final DateTime day = _day;
    _change?.cancel();
    _today = _dateOf(romeNow());

    try
    {
      final Future<List<OpeningDayItem>> openings = _api.getOpeningDays(dateFrom: day, dateTo: day);

      // A new day reads every band, to open on the one to look at.
      final Future<List<StudentHoursBand>>? bands = _pickBand
          ? Future.wait([for (final band in TimeBucket.values) _api.getStudentHours(day, band)])
          : null;

      await Future.wait([openings, ?bands]);

      if (!mounted || request != _request)
      {
        return;
      }

      _openings = await openings;

      final StudentHoursBand data;

      if (bands != null)
      {
        final List<StudentHoursBand> read = await bands;

        _band = bandToReview([
              for (final band in read) (status: band.status, lessonsOver: band.lessonsOver),
            ]) ??
            _currentBand();
        _pickBand = false;
        data = read[_band.index];
      }
      else
      {
        data = await _api.getStudentHours(day, _band);

        if (!mounted || request != _request)
        {
          return;
        }
      }

      setState(()
      {
        _data = data;
        _error = null;
      });

      _awaitNextChange(data);
    }
    catch (error)
    {
      if (!mounted || request != _request)
      {
        return;
      }

      setState(() => _error = error);
    }
  }

  // The band begins, then ends: read it again then, it may be confirmed.
  void _awaitNextChange(StudentHoursBand data)
  {
    final int? next = data.nextChange;

    if (next == null || !isSameDate(data.date, _today))
    {
      return;
    }

    final DateTime now = romeNow();
    final DateTime due = DateTime(now.year, now.month, now.day, next ~/ 60, next % 60, 5);
    final Duration wait = due.difference(now);

    _change = Timer(wait.isNegative ? const Duration(seconds: 5) : wait, () => unawaited(_load()));
  }

  void _showDay(DateTime day)
  {
    setState(()
    {
      _day = _dateOf(day);
      _pickBand = true;
      _data = null;
    });

    unawaited(_load());
  }

  void _showBand(int index)
  {
    setState(()
    {
      _band = TimeBucket.values[index];
      _pickBand = false;
      _data = null;
    });

    unawaited(_load());
  }

  // Every write answers with the band as it now stands.
  Future<void> _write(Future<StudentHoursBand> Function() call) async
  {
    if (_busy)
    {
      return;
    }

    final DateTime day = _day;
    final TimeBucket band = _band;

    setState(() => _busy = true);

    try
    {
      final StudentHoursBand data = await call();

      // Another day or band is shown by now: its own load has the last word.
      if (mounted && isSameDate(day, _day) && band == _band)
      {
        // A load begun before this write would bring the band back as it was.
        _request++;
        setState(() => _data = data);
        _change?.cancel();
        _awaitNextChange(data);
      }
    }
    catch (error)
    {
      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(error), isError: true);
      }
    }
    finally
    {
      if (mounted)
      {
        setState(() => _busy = false);
      }
    }
  }

  void _editWork(StudentHoursRow row, int index, HoursSpan span)
  {
    final List<HoursSpan> work = [for (final (at, old) in row.work.indexed) at == index ? span : old];

    unawaited(_write(() => _api.updateStudentHours(_day, _band, row.taxCode, work: work)));
  }

  void _act(StudentHoursRow row, StudentHoursAction action)
  {
    switch (action)
    {
      case StudentHoursAction.addStretch:
        _addStretch(row);
      case StudentHoursAction.dropLastStretch:
        final List<HoursSpan> work = row.work.sublist(0, row.work.length - 1);

        unawaited(_write(() => _api.updateStudentHours(_day, _band, row.taxCode, work: work)));
      case StudentHoursAction.markAbsent:
        unawaited(_write(() => _api.updateStudentHours(_day, _band, row.taxCode, absent: true)));
      case StudentHoursAction.markPresent:
        unawaited(_write(() => _api.updateStudentHours(_day, _band, row.taxCode, absent: false)));
      case StudentHoursAction.countInTariff:
        unawaited(_write(() => _api.updateStudentHours(_day, _band, row.taxCode, inTariff: true)));
      case StudentHoursAction.countApart:
        unawaited(_write(() => _api.updateStudentHours(_day, _band, row.taxCode, inTariff: false)));
      case StudentHoursAction.align:
      case StudentHoursAction.takeOut:
        unawaited(_write(() => _api.dropStudentHours(_day, _band, row.taxCode)));
    }
  }

  // An hour after the last stretch, as far as the summary goes.
  void _addStretch(StudentHoursRow row)
  {
    final int last = row.work.isEmpty ? bandStartMinutes(_band) : row.work.last.end;
    final int end = kHoursLastMinute;

    if (last >= end)
    {
      CustomSnackBar.show(context: context, message: kNoRoomForStretch, isError: true);

      return;
    }

    final List<HoursSpan> work = [...row.work, HoursSpan(last, last + 60 > end ? end : last + 60)];

    unawaited(_write(() => _api.updateStudentHours(_day, _band, row.taxCode, work: work)));
  }

  // The whole day, every band read anew: the tab opens at the tap, before any await.
  Future<void> _exportPdf() async
  {
    if (_exporting)
    {
      return;
    }

    final DateTime day = _day;

    setState(() => _exporting = true);

    await exportAccountingPdf(
      context,
      title: dailyStudentsPdfTab(day),
      fileName: dailyStudentsPdfFile(day),
      bytes: () async
      {
        final List<StudentHoursBand> read = await Future.wait([
          for (final band in TimeBucket.values) _api.getStudentHours(day, band),
        ]);

        return buildStudentHoursPdf(day, [
          for (final (index, band) in TimeBucket.values.indexed) (band: band, data: read[index]),
        ]);
      },
    );

    if (mounted)
    {
      setState(() => _exporting = false);
    }
  }

  // The window of their record, on what they owe now: the line follows by itself.
  Future<void> _pay(StudentHoursRow row) async
  {
    if (_paying)
    {
      return;
    }

    _paying = true;

    final PersonItem person = PersonItem(
      fiscalCode: row.taxCode,
      firstName: row.firstName,
      lastName: row.lastName,
      roles: const [_studentRole],
      createdAt: _today,
    );

    try
    {
      final StudentPaymentsItem payments = await _api.getStudentPayments(row.taxCode);

      if (!mounted || !await goesOnOverInAppPayment(context, person, payments) || !mounted)
      {
        return;
      }

      final StudentPaymentsItem? saved = await showAdminPayDialog(context: context, person: person, payments: payments);

      if (!mounted)
      {
        return;
      }

      if (saved != null)
      {
        final bool unblocked = payments.bookingsBlockedSince != null && saved.bookingsBlockedSince == null;

        CustomSnackBar.show(context: context, message: unblocked ? '$kSettled $kBookingsUnblockedByPayment' : kSettled);
      }

      // Read again even when nothing was saved: the window may have been refused for hours changed since.
      await _load();
    }
    catch (error)
    {
      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(error), isError: true);
      }
    }
    finally
    {
      _paying = false;
    }
  }

  // Their record, on its payments; its way back leads here.
  void _openStudent(StudentHoursRow row)
  {
    context.go(
      Uri(
        path: '/people/${row.taxCode}',
        queryParameters: {'from': kAccountingRoute, 'section': kPaymentsSection},
      ).toString(),
    );
  }

  Future<void> _addStudent() async
  {
    final StudentHoursBand? data = _data;

    if (data == null)
    {
      return;
    }

    try
    {
      final List<PersonItem> students = [
        for (final person in await _api.getPeople())
          if (person.roles.contains(_studentRole)) person,
      ];

      if (!mounted)
      {
        return;
      }

      final StudentHoursBand? added = await showAddStudentDialog(
        context,
        day: _day,
        band: _band,
        students: students,
        // Out of the calendar, they may have come all the same.
        present: {for (final row in data.rows) if (!row.gone) row.taxCode},
      );

      if (added != null && mounted)
      {
        setState(() => _data = added);
      }
    }
    catch (error)
    {
      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(error), isError: true);
      }
    }
  }

  Widget _buildDayNav(bool dense)
  {
    final double button = dense ? 36 : CarouselArrowButton.defaultSize;

    final String day = '${formatWeekdayColumnLabel(_day)} ${_day.year}';
    final TextStyle style = GoogleFonts.plusJakartaSans(
      fontSize: dense ? 14 : 15,
      fontWeight: FontWeight.w600,
      color: AppTheme.trialInk,
    );

    final Widget label = Text(
      day,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: style,
    );

    // On the narrowest windows the whole line shrinks a little rather than cut the day.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppCalendarButton(
            selected: _day,
            today: _today,
            first: _firstDay,
            last: calendarHorizon(_today),
            onPicked: _showDay,
            size: button,
          ),
          SizedBox(width: dense ? 8 : 12),
          CarouselArrowButton(
            icon: Icons.chevron_left_rounded,
            isDisabled: !_day.isAfter(_firstDay),
            size: button,
            onTap: () => _showDay(addDays(_day, -1)),
          ),
          SizedBox(width: dense ? 6 : 8),
          // Below the wide window the text is larger: the day takes the room it needs.
          SizedBox(
            width: dense ? hoursDayLabelWidth(context, day, style, _denseDayLabelWidth) : _dayLabelWidth,
            child: Center(child: label),
          ),
          SizedBox(width: dense ? 6 : 8),
          CarouselArrowButton(
            icon: Icons.chevron_right_rounded,
            isDisabled: !_day.isBefore(calendarHorizon(_today)),
            size: button,
            onTap: () => _showDay(addDays(_day, 1)),
          ),
        ],
      ),
    );
  }

  // The search at the left; the bands to the left of the days, both on the right.
  Widget _buildNav(bool dense)
  {
    return SummaryToolbar(
      gap: dense ? 16 : 24,
      runGap: dense ? 10 : 14,
      search: AppSearchField(
        controller: _searchText,
        hintText: kStudentHint,
        onChanged: (text) => _search.value = SearchTerms.of(text),
      ),
      controls: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: dense ? 16 : 24,
        runSpacing: 10,
        children: [
          AppSegmentedTabs(
            labels: [for (final band in TimeBucket.values) bandLabel(band)],
            selectedIndex: _band.index,
            onSelected: _showBand,
            hugContent: true,
            padding: EdgeInsets.zero,
            height: dense ? 40 : 44,
            fontSize: dense ? 13.5 : 14,
          ),
          _buildDayNav(dense),
        ],
      ),
    );
  }

  Widget? _buildStatus(StudentHoursBand data)
  {
    return switch (data.status)
    {
      TeacherHoursStatus.live => BandStatePill(label: kLiveStatus, accent: AppTheme.trialTealDeepText, surface: AppTheme.surface),
      TeacherHoursStatus.ready => BandStatePill(
          label: kReadyStatus,
          accent: AppTheme.modifiedAccent,
          surface: AppTheme.trialGoldSurface,
        ),
      TeacherHoursStatus.confirmed => BandStatePill(
          label: kConfirmedStatus,
          icon: Icons.check_rounded,
          accent: AppTheme.trialTealDeepText,
          surface: AppTheme.todaySurface,
        ),
      _ => null,
    };
  }

  Widget _buildHeading(StudentHoursBand data, bool dense)
  {
    final Widget? status = _buildStatus(data);

    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              studentsCount(data.rows.length),
              maxLines: 1,
              style: GoogleFonts.plusJakartaSans(
                fontSize: dense ? 15 : 16,
                fontWeight: FontWeight.w600,
                color: AppTheme.trialMutedText,
              ),
            ),
          ),
          ?status,
        ],
      ),
    );
  }

  Widget _buildButton(StudentHoursBand data)
  {
    final int? lastEnd = data.lastEnd;

    final Widget button = switch (data.status)
    {
      TeacherHoursStatus.confirmed => AppGradientButton(
          label: kEditHours,
          icon: Icons.edit_rounded,
          width: _confirmWidth,
          height: 50,
          fontSize: 14,
          busy: _busy,
          onPressed: () => unawaited(_write(() => _api.reopenStudentHours(_day, _band))),
        ),
      TeacherHoursStatus.ready => AppGradientButton(
          label: kConfirmHours,
          icon: Icons.check_rounded,
          width: _confirmWidth,
          height: 50,
          fontSize: 14,
          busy: _busy,
          onPressed: () => unawaited(_write(() => _api.confirmStudentHours(_day, _band))),
        ),
      _ => AppGradientButton(
          label: kConfirmHours,
          icon: Icons.check_rounded,
          width: _confirmWidth,
          height: 50,
          fontSize: 14,
          disabledReason: lastEnd == null ? null : confirmFrom(lastEnd),
          onPressed: () {},
        ),
    };

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 14,
      runSpacing: 12,
      children: [
        button,
        AppGradientButton(
          label: kExportPdf,
          icon: Icons.picture_as_pdf_outlined,
          width: _confirmWidth,
          height: 50,
          fontSize: 14,
          busy: _exporting,
          onPressed: () => unawaited(_exportPdf()),
        ),
      ],
    );
  }

  // A pupil may come unplanned: any band of any day, the association open or not.
  Widget _buildAddButton()
  {
    return AppAddRowButton(
      label: kAddStudent,
      dense: true,
      alignment: Alignment.center,
      onTap: () => unawaited(_addStudent()),
    );
  }

  Widget _buildBody(StudentHoursBand data, bool dense)
  {
    if (data.status == TeacherHoursStatus.empty)
    {
      return AppEmptyRoom(
        card: AppEmptyCard(icon: Icons.event_note_rounded, message: kNothingPlanned),
        below: [_buildAddButton()],
      );
    }

    // Each block runs in after the one above it, as on the other pages.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageTransitionItem(slot: PageTransitionItem.header, child: _buildHeading(data, dense)),
        const SizedBox(height: kPageHeadingGap),
        Expanded(
          child: PageTransitionScrollView(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PageTransitionItem(
                    slot: PageTransitionItem.list,
                    child: IgnorePointer(
                      // A change made while another is being saved would be lost: none is taken meanwhile.
                      ignoring: _busy,
                      child: SearchReveal(
                        search: _search,
                        child: StudentHoursTable(
                          band: data,
                          editable: !data.isConfirmed,
                          firstMinute: kHoursFirstMinute,
                          lastMinute: kHoursLastMinute,
                          onWork: _editWork,
                          onAction: _act,
                          onAddStudent: () => unawaited(_addStudent()),
                          onOpenStudent: _openStudent,
                          onPay: (row) => unawaited(_pay(row)),
                          search: _search,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  PageTransitionItem(slot: PageTransitionItem.list + 1, child: _buildButton(data)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final bool dense = AppBreakpoints.of(context).isDense;
    final StudentHoursBand? data = _data;
    final Object? error = _error;

    final Widget body = switch ((data, error))
    {
      (_, final Object failure) when data == null => AppLoadFailedRoom(
          error: failure,
          message: readableApiError(failure),
          onRetry: _load,
        ),
      (final StudentHoursBand band, _) => _buildBody(band, dense),
      _ => Center(child: CircularProgressIndicator(color: AppTheme.trialTurquoise)),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageTransitionItem(slot: PageTransitionItem.frame, child: _buildNav(dense)),
        SizedBox(height: dense ? 14 : 18),
        Expanded(child: body),
      ],
    );
  }
}
