import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/language/app_language.dart';
import '../../core/layout/app_breakpoints.dart';
import '../../core/state/entity_writes.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/error_message.dart';
import '../../core/utils/rome_clock.dart';
import '../../core/utils/time_bucket.dart';
import '../../core/utils/week_range.dart';
import '../../core/utils/word_lists.dart';
import '../../routing/app_router.dart';
import '../../services/api_service.dart';
import '../../shared/widgets/app_dialog_footer.dart';
import '../../shared/widgets/app_dialog_stack.dart';
import '../../shared/widgets/app_empty_card.dart';
import '../../shared/widgets/app_gradient_button.dart';
import '../../shared/widgets/app_load_failed.dart';
import '../../shared/widgets/app_page_container.dart';
import '../../shared/widgets/app_top_bar.dart';
import '../../shared/widgets/carousel_arrow_button.dart';
import '../../shared/widgets/corner_glow.dart';
import '../../shared/widgets/desktop_tour.dart';
import '../../shared/widgets/dialog_components.dart';
import '../../shared/widgets/page_density.dart';
import '../../shared/widgets/page_transition.dart';
import '../../shared/widgets/page_watermark.dart';
import '../../shared/widgets/snackbar.dart';
import '../association/models/association_subject_item.dart';
import '../association/models/ministry_subject_item.dart';
import '../association/models/opening_day_item.dart';
import '../association/models/service_item.dart';
import '../association/models/study_program_item.dart';
import '../lessons/models/band_offer.dart';
import '../lessons/models/booking_summary_item.dart';
import '../lessons/models/presence_group.dart';
import '../lessons/models/presence_item.dart';
import '../lessons/models/subject_request.dart';
import '../lessons/utils/booking_window.dart';
import '../lessons/utils/booking_wizard_strings.dart' show BookingPupil;
import '../lessons/utils/lesson_lengths.dart' show hoursCanGrow;
import '../lessons/utils/opening_window.dart';
import '../lessons/utils/study_program_lookup.dart';
import '../lessons/widgets/band_note_parts.dart';
import '../lessons/widgets/presence_wizard.dart';
import '../lessons/widgets/subject_request_tile.dart';
import '../lessons/widgets/subject_request_wizard.dart';
import '../notifications/bookings_seen.dart';
import '../notifications/week_jump.dart';
import '../people/models/person_item.dart';
import '../people/person_jump.dart';
import 'bookings_tour.dart';
import 'utils/booking_moves.dart';
import 'utils/booking_replacement.dart';
import 'utils/booking_strings.dart';
import 'utils/bookings_block_strings.dart';
import 'widgets/blocked_bookings_card.dart';
import 'widgets/booking_day_row.dart';
import 'widgets/move_lesson_dialog.dart';

const double _headerGap = 22;
const double _rowGap = 12;

const double _weekLabelWidth = 250;
const double _denseWeekLabelWidth = 170;

// Below the wide window: header nearer the days.
const double _denseHeaderGap = 12;

const double _confirmWidth = 480;
const double _dialogButtonHeight = 52;
const double _dialogButtonFontSize = 14;

const Duration _tick = Duration(minutes: 1);

const String _parentRole = 'PARENT';
const String _studentRoleLabel = 'Studente';

// This week from its Monday; the next week unlocks Friday 20:00.
class BookingsPage extends StatefulWidget
{
  final String role;

  const BookingsPage({super.key, required this.role});

  @override
  State<BookingsPage> createState() => _BookingsPageState();
}

class _BookingsPageState extends State<BookingsPage>
    with DestinationRefresh, EntityWrites
{
  final ApiService _apiService = ApiService();

  DateTime _now = romeNow();

  Timer? _clock;

  // 0 for the week of today, 1 for the next.
  int _weekIndex = 0;

  bool _isLoading = true;
  bool _failed = false;
  Object? _loadFailure;

  List<PresenceItem> _presences = [];
  List<OpeningDayItem> _openingDays = [];

  List<PersonItem> _teachers = [];
  List<MinistrySubjectItem> _ministrySubjects = [];
  List<AssociationSubjectItem> _associationSubjects = [];
  List<ServiceItem> _services = [];
  List<StudyProgramItem> _studyPrograms = [];

  List<PersonItem> _pupils = [];

  // Pupils whose bookings an administrator blocked, read again with the bookings.
  Set<String> _blockedPupils = {};

  // Tour parts the rows showed last: any new one is toured at once.
  Set<BookingsTourMark> _partsOnShow = const {};

  bool get _isParent => widget.role == _parentRole;

  // A pupil the parents answer for only looks, unless allowed to book too.
  bool get _isReadOnly
  {
    final identity = _apiService.lastKnownIdentity;

    return !_isParent &&
        (identity?.hasParentalResponsibility ?? false) &&
        !identity!.autonomousBookings;
  }

  DateTime get _today => DateTime(_now.year, _now.month, _now.day);

  DateTime get _thisMonday => startOfWeek(_today);

  bool get _isNextWeekUnlocked => isNextWeekUnlocked(_now);

  List<DateTime> get _shownDays => daysOfWeek(addDays(_thisMonday, 7 * _weekIndex));

  @override
  void initState()
  {
    super.initState();

    _clock = Timer.periodic(_tick, (_)
    {
      // Offstage the tick is skipped; onDestinationShown realigns the clock.
      if (destinationShown)
      {
        _advanceClock();
      }
    });

    // Opened from a notification: straight to the week it is about.
    _weekIndex = _weekOf(WeekJumps.bookings.take(role: widget.role));
    bookingsNextWeekShown.value = _weekIndex == 1;

    _loadData();
    desktopTourLit.addListener(_onTourLit);
    WeekJumps.bookings.asked.addListener(_jump);
  }

  @override
  void dispose()
  {
    _clock?.cancel();
    desktopTourLit.removeListener(_onTourLit);
    WeekJumps.bookings.asked.removeListener(_jump);
    super.dispose();
  }

  void _showWeek(int index)
  {
    setState(() => _weekIndex = index);
    bookingsNextWeekShown.value = index == 1;
    _markSeen();
  }

  // Every child's week is on screen at once: the lessons booked by others in it are seen.
  void _markSeen()
  {
    if (!destinationShown || _isLoading || _failed)
    {
      return;
    }

    for (final pupil in _pupils)
    {
      unawaited(markBookingsSeen(pupil.fiscalCode, _shownDays.first));
    }
  }

  Future<void> _startTours() async
  {
    // Judged on the rows the data just set will draw.
    await WidgetsBinding.instance.endOfFrame;

    final BookingsTourReader? reader = bookingsTourReader();

    // A tour on show goes on undisturbed: the page is not turned back under it.
    if (!mounted || reader == null || _pupils.isEmpty || isDesktopTourShown)
    {
      return;
    }

    final DesktopTour page = bookingsPageTour(
      reader: reader,
      genders: [for (final pupil in _pupils) pupil.gender],
      showThisWeek: () => _showWeek(0),
    );

    if (!await bookingsTourSeen(page))
    {
      if (mounted)
      {
        _showWeek(0);
        startBookingsTour(context, page);
      }

      return;
    }

    final DesktopTour nextWeek = bookingsNextWeekTour(showThisWeek: () => _showWeek(0));

    if (reader != BookingsTourReader.reading && _isNextWeekUnlocked && mounted && !await bookingsTourSeen(nextWeek))
    {
      if (mounted)
      {
        _showWeek(0);
        startBookingsTour(context, nextWeek);
      }

      return;
    }

    final DesktopTour? late = await bookingsLatePageTour(reader);

    if (late != null && mounted)
    {
      startBookingsTour(context, late);
    }
  }

  // A tour just ended may leave room for the one still due.
  void _onTourLit()
  {
    if (mounted && desktopTourLit.value.isEmpty && !_isLoading && !_failed && destinationShown)
    {
      _startTours();
    }
  }

  // 1 for a day of next week once it is open, else 0.
  int _weekOf(DateTime? day)
  {
    return day != null && startOfWeek(day).isAfter(_thisMonday) && _isNextWeekUnlocked ? 1 : 0;
  }

  // Page already open: shows the notified week and reloads it in full.
  void _jump()
  {
    final DateTime? day = WeekJumps.bookings.take(role: widget.role);

    if (day == null || !mounted)
    {
      return;
    }

    _showWeek(_weekOf(day));

    setState(()
    {
      _isLoading = true;
      _failed = false;
    });

    _loadData();
  }

  @override
  void onDestinationShown()
  {
    _advanceClock();

    // A full read under way, as a notification asks for, is fresh enough.
    if (!_isLoading)
    {
      _loadData(quiet: true);
    }
  }

  // Reloads once Monday midnight shifts the weeks.
  void _advanceClock()
  {
    final DateTime before = _thisMonday;
    final bool wasUnlocked = _isNextWeekUnlocked;

    setState(()
    {
      _now = romeNow();

      if (!_isNextWeekUnlocked)
      {
        _weekIndex = 0;
      }
    });

    bookingsNextWeekShown.value = _weekIndex == 1;

    // Friday 20:00 with the page open: the arrow appears, and its tour with it.
    if (!wasUnlocked && _isNextWeekUnlocked && !_isLoading)
    {
      _startTours();
    }

    if (!isSameDate(before, _thisMonday))
    {
      _loadData(quiet: true);
    }
  }

  // Own record or the children's: the full register is admin-only.
  Future<List<PersonItem>> _readPupils() async
  {
    final me = _apiService.lastKnownIdentity ?? await _apiService.me();
    final reader = await _apiService.getPerson(me.taxCode);

    if (!_isParent)
    {
      return [reader];
    }

    final List<PersonItem> children = await Future.wait([
      for (final child in reader.children ?? const [])
        _apiService.getPerson(child.fiscalCode),
    ]);

    return children.where((child) => child.roles.contains(_studentRoleLabel)).toList();
  }

  // Both weeks are always fetched so the Friday unlock needs no reload.
  Future<void> _loadData({bool quiet = false}) async
  {
    final DateTime from = _thisMonday;
    final DateTime to = addDays(from, 13);

    try
    {
      final bool catalogued = _teachers.isNotEmpty && _pupils.isNotEmpty;

      final results = await Future.wait([
        _apiService.getPresences(dateFrom: from, dateTo: to),
        _apiService.getOpeningDays(dateFrom: from, dateTo: to, mode: kPresenceMode),
        _apiService.getOpeningDays(dateFrom: from, dateTo: to, mode: kOnlineMode),
        // The server refuses a blocked pupil's bookings anyway: a failed read leaves the page usable.
        _apiService.getBlockedPupils().catchError((Object _) => <String>{}),
        if (!catalogued) ...[
          _apiService.getTeachers(),
          _apiService.getMinistrySubjects(),
          _apiService.getAssociationSubjects(),
          _apiService.getServices(),
          _apiService.getStudyPrograms(),
        ],
      ]);

      List<PersonItem>? pupils;

      if (!catalogued)
      {
        pupils = await _readPupils();
      }

      if (!mounted)
      {
        return;
      }

      setState(()
      {
        _presences = results[0] as List<PresenceItem>;
        _openingDays = [
          ...results[1] as List<OpeningDayItem>,
          ...results[2] as List<OpeningDayItem>,
        ];
        _blockedPupils = results[3] as Set<String>;

        if (!catalogued)
        {
          _teachers = results[4] as List<PersonItem>;
          _ministrySubjects = results[5] as List<MinistrySubjectItem>;
          _associationSubjects = results[6] as List<AssociationSubjectItem>;
          _services = results[7] as List<ServiceItem>;
          _studyPrograms = results[8] as List<StudyProgramItem>;
          _pupils = pupils!;
        }

        _isLoading = false;
        _failed = false;
      });

      _markSeen();
      _startTours();
    }
    catch (e, stackTrace)
    {
      reportCaughtError(e, stackTrace, during: 'il caricamento delle prenotazioni');

      if (!mounted)
      {
        return;
      }

      setState(()
      {
        _isLoading = false;
        _failed = !quiet || _pupils.isEmpty;
        _loadFailure = e;
      });
    }
  }

  Future<void> _refreshPresence(int presenceId) async
  {
    try
    {
      final refreshed = await _apiService.getPresence(presenceId);

      if (mounted)
      {
        setState(() => _presences = _presences.map((p) => p.id == presenceId ? refreshed : p).toList());
      }
    }
    catch (e, stackTrace)
    {
      reportCaughtError(e, stackTrace, during: 'la rilettura di una prenotazione');
    }
  }

  Future<bool> _executeCreateLessonRequest(String studentTaxCode, DateTime date, List<Map<String, dynamic>> modes, Function(String) onError)
  {
    return write(
      call: () => _apiService.createLessonRequest(
        studentTaxCode: studentTaxCode,
        date: date,
        modes: modes,
      ),
      apply: (created) => _presences = [..._presences, ...created],
      onError: onError,
    );
  }

  Future<bool> _executeReplaceLessonRequest(String studentTaxCode, DateTime date, List<Map<String, dynamic>> modes, Function(String) onError)
  {
    return write(
      call: () => _apiService.replaceLessonRequest(
        studentTaxCode: studentTaxCode,
        date: date,
        modes: modes,
      ),
      apply: (day) => _presences = [
        for (final presence in _presences)
          if (presence.studentTaxCode != studentTaxCode || !isSameDate(presence.date, date)) presence,
        ...day,
      ],
      onError: _readAgainAfter(onError),
    );
  }

  // A refused write may mean the day changed elsewhere.
  Function(String) _readAgainAfter(Function(String) onError)
  {
    return (message)
    {
      onError(message);
      _loadData(quiet: true);
    };
  }

  // [onto] is the row the lesson moves to, read again with the one it leaves.
  Future<bool> _executeEditBooking(BookingSummaryItem existing, int presenceId, Map<String, dynamic> subject, Function(String) onError, {int? onto}) async
  {
    try
    {
      await _apiService.updateBooking(
        id: existing.id,
        subject: subject,
        expectedUpdatedAt: existing.updatedAt,
      );
    }
    catch (e)
    {
      onError(readableApiError(e));

      return false;
    }

    await _refreshPresence(presenceId);

    if (onto != null && onto != presenceId)
    {
      await _refreshPresence(onto);
    }

    return true;
  }

  Future<bool> _executeDeleteBookingQuietly(BookingSummaryItem booking, int presenceId, Function(String) onError) async
  {
    try
    {
      await _apiService.deleteBooking(booking.id);
    }
    catch (e)
    {
      onError(readableApiError(e));

      return false;
    }

    await _refreshPresence(presenceId);

    return true;
  }

  void _showError(String message)
  {
    if (mounted)
    {
      CustomSnackBar.show(context: context, message: message, isError: true);
    }
  }

  // The note of a band already booked, on its own.
  void _editBandNote(DateTime day, BookingLane lane, String mode, TimeBucket band)
  {
    final PersonItem pupil = lane.pupil;
    final String when = '${formatAvailableDayLabel(day)}, ${bandLabel(band).toLowerCase()}';

    showBandNoteDialog(
      context: context,
      eyebrow: _isParent ? '${pupil.firstName}, ${dayInSentence(when)}' : when,
      note: bandNoteOf(lane.group?.slotsFor(mode, band: band) ?? const []),
      onSave: (notes) => _writeBandNote(day, lane, band, notes),
    );
  }

  // Null [notes] deletes it.
  Future<bool> _writeBandNote(DateTime day, BookingLane lane, TimeBucket band, String? notes)
  {
    final String pupil = lane.pupil.fiscalCode;

    return write(
      call: () => _apiService.writeBandNotes(studentTaxCode: pupil, date: day, band: band, notes: notes),
      apply: (rows) => _presences = [
        for (final presence in _presences)
          if (presence.studentTaxCode != pupil || !isSameDate(presence.date, day)) presence,
        ...rows,
      ],
      onError: _showError,
    );
  }

  // True once saved.
  Future<bool> _showWizard(
    DateTime day,
    BookingLane lane,
    String mode, {
    bool openOnSubjects = false,
    bool hoursOnly = false,
    TimeBucket? band,
    bool onlyFreeBands = false,
    ({BookingSummaryItem booking, Future<bool> Function(SubjectRequestDraft draft) save})? changing,
    SubjectRequestDraft? carried,
  }) async
  {
    final bool? saved = await showBlurredDialog<bool>(
      context: context,
      barrierLabel: 'PresenceWizard',
      builder: (context) => PresenceWizardDialog(
        isOwn: true,
        isSelf: !_isParent,
        existingPresence: lane.group?.first,
        defaultStudentTaxCode: lane.pupil.fiscalCode,
        onlyMode: mode,
        openOnSubjects: openOnSubjects,
        hoursOnly: hoursOnly,
        presences: _presences,
        students: _pupils,
        teachers: _teachers,
        ministrySubjects: _ministrySubjects,
        associationSubjects: _associationSubjects,
        services: _services,
        studyPrograms: _studyPrograms,
        availableDays: computeAvailableDays(romeNow()),
        defaultDate: day,
        openingDays: _openingDays,
        band: band,
        onlyFreeBands: onlyFreeBands,
        onCreateLessonRequest: _executeCreateLessonRequest,
        onReplaceLessonRequest: _executeReplaceLessonRequest,
        changing: changing?.booking,
        onChangeSubject: changing?.save,
        carried: carried,
      ),
    );

    return saved ?? false;
  }

  BookingMovePlanner get _planner => BookingMovePlanner(openingDays: _openingDays, presences: _presences, now: _now);

  ({PresenceItem slot, BookingSummaryItem booking})? _whereItHangs(BookingSummaryItem booking)
  {
    return _planner.whereItHangs(booking);
  }

  List<MinistrySubjectItem> _offeredSubjectsFor(PersonItem pupil)
  {
    final allowed = allowedMinistrySubjectIds(pupil, _studyPrograms);

    return _ministrySubjects.where((subject) => allowed.contains(subject.id)).toList();
  }

  SubjectRequestDraft _draftOf(BookingSummaryItem booking, {TimeBucket? band})
  {
    return SubjectRequestDraft.fromBooking(
      booking,
      ministrySubjectName: ministrySubjectName(_ministrySubjects, booking.ministrySubjectId, fallback: ''),
      band: band,
    );
  }

  // The band's subjects, the lesson's own left out: the pick is written over it.
  void _changeLesson(BookingLane lane, BookingSummaryItem booking)
  {
    final held = _whereItHangs(booking);
    final PresenceGroup? group = lane.group;

    if (held == null || group == null)
    {
      return;
    }

    _showWizard(
      group.date,
      lane,
      held.slot.mode,
      openOnSubjects: true,
      band: bucketFor(held.slot.startTime),
      // A change never moves the lesson: it stays in its own band.
      changing: (
        booking: held.booking,
        save: (draft) => _writeLesson(group, held.slot, held.booking, draft..band = bucketFor(held.slot.startTime)),
      ),
    );
  }

  void _editLesson(BookingLane lane, BookingSummaryItem booking)
  {
    final held = _whereItHangs(booking);

    if (held != null)
    {
      _showLessonWizard(lane, held.slot, held.booking);
    }
  }

  void _showLessonWizard(BookingLane lane, PresenceItem slot, BookingSummaryItem existing)
  {
    final PresenceGroup? group = lane.group;

    if (group == null)
    {
      return;
    }

    // The catalogue comes already vetted by the server.
    final teachers = askableTeachers(_teachers, group.notPreferredTeacherTaxCodes);
    final offered = {for (final teacher in teachers) teacher.fiscalCode};
    final TimeBucket? band = bucketFor(slot.startTime);

    // The picker shows only these, so drop the rest from the draft or they could never be removed.
    showBlurredDialog(
      context: context,
      barrierLabel: 'SubjectRequestWizard',
      builder: (context) => SubjectRequestWizard(
        mode: slot.mode,
        draft: _draftOf(existing, band: band)..preferredTeacherTaxCodes.retainWhere(offered.contains),
        ministrySubjects: _offeredSubjectsFor(lane.pupil),
        teachers: teachers,
        studentStudyProgramId: currentStudyProgramId(lane.pupil),
        studentName: lane.pupil.firstName,
        isSelf: !_isParent,
        studentGender: lane.pupil.gender,
        isEditing: true,
        // The wizard counts [existing] itself; a booked lesson changes band only by moving.
        bands: [
          for (final offer in groupBandOffers(group, slot.mode, skip: existing, isOpen: (other) => !haveBookingsClosed(group.date, other, _now)))
            if (offer.band == band) offer,
        ],
        toured: true,
        onEditHours: hoursCanGrow(_openingDays, group, slot.mode, band)
            ? (draft) => _showWizard(group.date, lane, slot.mode, hoursOnly: true, band: band, carried: draft)
            : null,
        onSave: (draft) => _writeLesson(group, slot, existing, draft),
      ),
    );
  }

  Future<bool> _writeLesson(PresenceGroup group, PresenceItem slot, BookingSummaryItem existing, SubjectRequestDraft draft) async
  {
    if (!draft.isComplete)
    {
      _showError(kLessonIncomplete);

      return false;
    }

    final TimeBucket? band = bucketFor(slot.startTime);
    final PresenceItem? onto = draft.band == band ? null : group.slotsFor(slot.mode, band: draft.band).firstOrNull;

    final success = await _executeEditBooking(existing, slot.id, {...draft.toJson(), 'presence_id': ?onto?.id}, _showError, onto: onto?.id);

    if (success && mounted)
    {
      CustomSnackBar.show(context: context, message: kLessonEdited, isError: false);
    }

    return success;
  }

  bool _canMoveLesson(DateTime day, BookingLane lane, BookingSummaryItem booking)
  {
    return _planner.canMoveLesson(day, lane.group, booking);
  }

  void _showMoveLesson(DateTime day, BookingLane lane, BookingSummaryItem booking)
  {
    final PresenceGroup? group = lane.group;
    final held = _whereItHangs(booking);

    if (group == null || held == null)
    {
      return;
    }

    final BookingMove move = BookingMove.one(group, held.slot, held.booking);

    _showMove(
      day,
      lane,
      group,
      move,
      title: bookingTitle(held.booking, _ministrySubjects),
      days: _planner.moveDays(day, lane.pupil.fiscalCode, move, who: _whoMoves(lane)),
    );
  }

  String? _blockMoveRefusal(DateTime day, BookingLane lane, String mode, TimeBucket band)
  {
    return _planner.blockMoveRefusal(day, lane.group, mode, band);
  }

  void _showMoveBlock(DateTime day, BookingLane lane, String mode, TimeBucket band)
  {
    final PresenceGroup? group = lane.group;

    if (group == null)
    {
      return;
    }

    final BookingMove move = BookingMove.all(group, mode, band);

    _showMove(
      day,
      lane,
      group,
      move,
      title: allLessonsTitle(mode, band: band),
      days: _planner.moveDays(day, lane.pupil.fiscalCode, move, who: _whoMoves(lane)),
    );
  }

  void _showMove(
    DateTime day,
    BookingLane lane,
    PresenceGroup group,
    BookingMove move, {
    required String title,
    required List<MoveDay> days,
  })
  {
    showBlurredDialog<void>(
      context: context,
      barrierLabel: 'MoveLessons',
      builder: (dialogContext) => MoveLessonDialog(
        day: day,
        title: title,
        count: move.bookings.length,
        days: days,
        onMove: (target, option, hours) async
        {
          Navigator.pop(dialogContext);
          await _moveLessons(target.day, lane, group, move, option, hours);
        },
      ),
    );
  }

  void _moved(int count)
  {
    if (mounted)
    {
      CustomSnackBar.show(
        context: context,
        message: lessonsMoved(count),
        isError: false,
      );
    }
  }

  // [group] belongs to the day the lessons leave, not to [day].
  Future<void> _moveLessons(
    DateTime day,
    BookingLane lane,
    PresenceGroup group,
    BookingMove move,
    MoveOption option,
    List<(TimeOfDay, TimeOfDay)> hours,
  ) async
  {
    final bool moved = await write(
      call: () => _apiService.replaceLessonRequestDays(
        studentTaxCode: lane.pupil.fiscalCode,
        days: _planner.moveRequest(
          from: group,
          move: move,
          day: day,
          option: option,
          hours: hours,
        ),
      ),
      apply: (written) => _presences = [
        for (final presence in _presences)
          if (presence.studentTaxCode != lane.pupil.fiscalCode ||
              !(isSameDate(presence.date, day) || isSameDate(presence.date, group.date)))
            presence,
        ...written,
      ],
      onError: _readAgainAfter(_showError),
    );

    if (moved)
    {
      _moved(move.bookings.length);
    }
  }

  // [bold] leads the warning, as the name of what goes.
  void _confirm(DateTime day, String warning, {String? bold, required VoidCallback onConfirmed})
  {
    showBlurredDialog<void>(
      context: context,
      barrierLabel: 'ConfirmBookingDeletion',
      builder: (confirmContext) => AppDialogStack(
        eyebrow: formatAvailableDayLabel(day),
        title: tr('Confermi?', 'Are you sure?'),
        shrinkTitle: true,
        showClose: false,
        maxWidth: _confirmWidth,
        footer: AppDialogFooter(
          secondary: AppGradientButton(
            label: tr('ANNULLA', 'CANCEL'),
            icon: Icons.close_rounded,
            gradient: AppTheme.dismissGradient,
            accent: AppTheme.dismissAccent,
            height: _dialogButtonHeight,
            fontSize: _dialogButtonFontSize,
            onPressed: () => Navigator.pop(confirmContext),
          ),
          primary: AppGradientButton(
            label: tr('ELIMINA', 'DELETE'),
            icon: Icons.delete_outline_rounded,
            gradient: AppTheme.dangerGradient,
            accent: AppTheme.trialDangerText,
            height: _dialogButtonHeight,
            fontSize: _dialogButtonFontSize,
            onPressed: ()
            {
              Navigator.pop(confirmContext);
              onConfirmed();
            },
          ),
        ),
        children: [
          AppDialogPill(
            child: Text.rich(
              TextSpan(
                children: [
                  if (bold != null) TextSpan(text: bold, style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(text: warning),
                ],
              ),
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

  String? _named(BookingLane lane) => _isParent ? lane.pupil.firstName : null;

  BookingPupil _whoMoves(BookingLane lane) => (isSelf: !_isParent, name: _named(lane), gender: lane.pupil.gender);

  // A null [band] clears every band of [modes]; one write either way.
  Future<void> _clear(PresenceGroup group, Iterable<String> modes, {TimeBucket? band, required String done}) async
  {
    final bool cleared = await _executeReplaceLessonRequest(
      group.studentTaxCode,
      group.date,
      [
        for (final mode in modes)
          modeReplacement(
            group,
            mode,
            dropping: band == null ? TimeBucket.values.toSet() : {band},
            closed: (other) => haveBookingsClosed(group.date, other, _now),
          ),
      ],
      _showError,
    );

    if (cleared && mounted)
    {
      CustomSnackBar.show(context: context, message: done, isError: false);
    }
  }

  Future<void> _deleteLesson(PresenceItem slot, BookingSummaryItem booking) async
  {
    if (await _executeDeleteBookingQuietly(booking, slot.id, _showError) && mounted)
    {
      CustomSnackBar.show(context: context, message: kLessonDeleted, isError: false);
    }
  }

  void _confirmDeleteDay(DateTime day, BookingLane lane)
  {
    final PresenceGroup? group = lane.group;

    if (group == null)
    {
      return;
    }

    _confirm(
      day,
      bookingDeletionWarning(day, pupil: _named(lane)),
      onConfirmed: () => _clear(group, const [kPresenceMode, kOnlineMode], done: kBookingDeleted),
    );
  }

  void _confirmDeleteBand(DateTime day, BookingLane lane, String mode, TimeBucket band)
  {
    final PresenceGroup? group = lane.group;

    if (group == null)
    {
      return;
    }

    _confirm(
      day,
      bookingDeletionWarning(day, pupil: _named(lane), mode: mode, band: band),
      onConfirmed: () => _clear(group, [mode], band: band, done: kBookingDeleted),
    );
  }

  void _confirmDeleteLesson(DateTime day, BookingLane lane, BookingSummaryItem booking)
  {
    final PresenceGroup? group = lane.group;
    final held = _whereItHangs(booking);

    if (group == null || held == null)
    {
      return;
    }

    final PresenceItem slot = held.slot;
    final TimeBucket? band = bucketFor(slot.startTime);

    // The only lesson of a band takes the band's booking with it.
    final bool last = group.requestsFor(slot.mode, band: band).length == 1;

    final warning = lessonDeletionWarning(
      bookingRemovalName(held.booking, _ministrySubjects),
      service: held.booking.kind == BookingRequestKind.service,
    );

    _confirm(
      day,
      warning.text,
      bold: warning.bold,
      onConfirmed: () => last
          ? _clear(group, [slot.mode], band: band, done: modeBookingDeleted(slot.mode, band: band))
          : _deleteLesson(slot, held.booking),
    );
  }

  PresenceGroup? _groupOn(DateTime day, PersonItem pupil)
  {
    return _planner.groupOn(day, pupil.fiscalCode);
  }

  List<BookingLane> _lanesOn(DateTime day)
  {
    return [
      for (final pupil in _pupils)
        BookingLane(pupil: pupil, group: _groupOn(day, pupil), blocked: _blockedPupils.contains(pupil.fiscalCode)),
    ];
  }

  int _bookedDays(PersonItem pupil)
  {
    return _shownDays.where((day) => _groupOn(day, pupil) != null).length;
  }

  String get _summary
  {
    final bool thisWeek = _weekIndex == 0;

    if (_isReadOnly)
    {
      return bookedForYouDays(_bookedDays(_pupils.single), thisWeek: thisWeek);
    }

    if (!_isParent)
    {
      return ownBookedDays(_bookedDays(_pupils.single), thisWeek: thisWeek);
    }

    if (_pupils.length == 1)
    {
      final PersonItem pupil = _pupils.single;

      return pupilBookedDays(pupil.firstName, _bookedDays(pupil), thisWeek: thisWeek);
    }

    final String week = thisWeek ? tr('questa settimana', 'this week') : tr('la settimana prossima', 'next week');
    final String counts = _pupils.map((pupil) => '${pupil.firstName} ${_bookedDays(pupil)}').join(', ');

    return tr('Giorni prenotati $week: $counts', 'Days booked $week: $counts');
  }

  String get _summaryLine
  {
    return [
      if (!_isLoading && !_failed && _pupils.isNotEmpty) _summary,
      if (!_isNextWeekUnlocked && !_isReadOnly) tr('La settimana prossima si sblocca venerdì alle 20:00', 'Next week unlocks on Friday at 20:00'),
    ].join('\n');
  }

  // Below the wide window the same lines, smaller.
  Widget _buildHeader(AppWindowSize size)
  {
    final List<DateTime> days = _shownDays;
    final bool dense = size.isDense;

    final Widget facts = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          formatDateSpan(days.first, days.last),
          style: GoogleFonts.plusJakartaSans(
            fontSize: dense ? 18 : 21,
            fontWeight: FontWeight.w700,
            height: 1.2,
            color: AppTheme.trialOceanText,
          ),
        ),
        if (_summaryLine.isNotEmpty) ...[
          SizedBox(height: dense ? 3 : 6),
          Text(
            _summaryLine,
            style: GoogleFonts.plusJakartaSans(
              fontSize: dense ? 13.5 : 15,
              fontWeight: FontWeight.w600,
              height: 1.3,
              color: AppTheme.trialMutedText,
            ),
          ),
        ],
        if (!_isReadOnly) ...[
          SizedBox(height: dense ? 3 : 6),
          DesktopTourTarget(
            id: kTourBookingsDeadlines,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(Icons.lock_outline_rounded, size: dense ? 14 : 15, color: AppTheme.trialMutedText),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    kBookingDeadlines,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: dense ? 13 : 14.5,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                      color: AppTheme.trialMutedText,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );

    if (!_isNextWeekUnlocked)
    {
      return facts;
    }

    if (size.isNarrow)
    {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          facts,
          const SizedBox(height: 16),
          _buildWeekNav(compact: true, dense: dense),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: facts),
        const SizedBox(width: 24),
        _buildWeekNav(compact: false, dense: dense),
      ],
    );
  }

  // Fixed label width keeps the arrows still as the text changes.
  Widget _buildWeekNav({required bool compact, bool dense = false})
  {
    final Widget label = Text(
      _weekIndex == 0 ? tr('Questa settimana', 'This week') : tr('Settimana prossima', 'Next week'),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: GoogleFonts.plusJakartaSans(
        fontSize: dense ? 13.5 : 15,
        fontWeight: FontWeight.w600,
        color: AppTheme.trialInk,
      ),
    );

    return Row(
      mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
      children: [
        CarouselArrowButton(
          icon: Icons.chevron_left_rounded,
          isDisabled: _weekIndex == 0,
          onTap: () => _showWeek(0),
        ),
        const SizedBox(width: 8),
        if (compact)
          Expanded(child: label)
        else
          SizedBox(width: dense ? _denseWeekLabelWidth : _weekLabelWidth, child: label),
        const SizedBox(width: 8),
        DesktopTourTarget(
          id: kTourBookingsNext,
          child: CarouselArrowButton(
            icon: Icons.chevron_right_rounded,
            isDisabled: _weekIndex == 1,
            onTap: () => _showWeek(1),
          ),
        ),
      ],
    );
  }

  void _noticeNewParts(Set<BookingsTourMark> parts)
  {
    final bool fresh = !_partsOnShow.containsAll(parts);

    _partsOnShow = parts;

    if (fresh)
    {
      WidgetsBinding.instance.addPostFrameCallback((_)
      {
        if (mounted)
        {
          _startTours();
        }
      });
    }
  }

  // Each tour mark on the first day showing it at its best, else at all; past days last.
  Map<BookingsTourMark, DateTime> get _tourFirsts
  {
    final DateTime today = _today;
    final List<Map<BookingsTourMark, DateTime>> tiers = [{}, {}, {}];

    for (final day in _shownDays)
    {
      final BookingsTourPlaces places = bookingsTourPlacesOf(
        day: day,
        lanes: _lanesOn(day),
        openingDays: _openingDays,
        now: _now,
        readOnly: _isReadOnly,
      );

      for (final mark in places.marks)
      {
        final int tier = day.isBefore(today) ? 2 : (places.best.contains(mark) ? 0 : 1);

        tiers[tier].putIfAbsent(mark, () => day);
      }
    }

    return {...tiers[2], ...tiers[1], ...tiers[0]};
  }

  bool get _hasNoPupils => !_isLoading && !_failed && _pupils.isEmpty;

  List<PersonItem> get _blocked => [for (final pupil in _pupils) if (_blockedPupils.contains(pupil.fiscalCode)) pupil];

  // Every pupil blocked: the days read as past.
  bool get _allBlocked => _pupils.isNotEmpty && _blocked.length == _pupils.length;

  Widget _buildBlockedCard(List<PersonItem> blocked)
  {
    final BlockReader who = blockReaderOf(widget.role);
    final (String title, String line) = blockedNotice(
      pupils: [for (final pupil in blocked) (name: pupil.firstName, gender: pupil.gender)],
      who: who,
    );

    return BlockedBookingsCard(
      title: title,
      line: line,
      dense: AppBreakpoints.of(context).isDense,
      onPayments: seesPayments(who) ? () => _openPayments(blocked.first) : null,
    );
  }

  // A parent lands on the first blocked child.
  void _openPayments(PersonItem pupil)
  {
    if (_isParent)
    {
      ChildPaymentsJumps.request(pupil.fiscalCode);
    }

    appRouter.go('${homeForRole(widget.role)}/payments');
  }

  Widget _buildRows()
  {
    if (_isLoading)
    {
      return Padding(
        padding: EdgeInsets.only(top: 60),
        child: Center(child: CircularProgressIndicator(color: AppTheme.trialTurquoise)),
      );
    }

    final DateTime today = _today;
    final Map<BookingsTourMark, DateTime> firsts = _tourFirsts;

    _noticeNewParts(firsts.keys.toSet());

    final List<PersonItem> blocked = _blocked;
    final bool allBlocked = _allBlocked;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (blocked.isNotEmpty) ...[
          _buildBlockedCard(blocked),
          const SizedBox(height: _rowGap),
        ],
        for (final day in _shownDays) ...[
          if (!isSameDate(day, _shownDays.first)) const SizedBox(height: _rowGap),
          BookingDayRow(
            day: day,
            isToday: isSameDate(day, today),
            isPast: day.isBefore(today) || allBlocked,
            lanes: _lanesOn(day),
            openingDays: _openingDays,
            now: _now,
            ministrySubjects: _ministrySubjects,
            teachers: _teachers,
            readOnly: _isReadOnly,
            tourMarks: {
              for (final MapEntry(key: mark, value: first) in firsts.entries)
                if (isSameDate(first, day)) mark,
            },
            onAdd: (lane, mode) => _showWizard(day, lane, mode, onlyFreeBands: true),
            onEditHours: (lane, mode, band) => _showWizard(day, lane, mode, hoursOnly: true, band: band),
            onAddLesson: (lane, mode, band) => _showWizard(day, lane, mode, openOnSubjects: true, band: band),
            onEditNote: (lane, mode, band) => _editBandNote(day, lane, mode, band),
            onDeleteNote: (lane, mode, band) => _confirm(
              day,
              bandNoteDeletionWarning(day, pupil: _named(lane)),
              onConfirmed: () => _writeBandNote(day, lane, band, null),
            ),
            onEditLesson: _editLesson,
            onChangeLesson: _changeLesson,
            canMoveLesson: (lane, booking) => _canMoveLesson(day, lane, booking),
            onMoveLesson: (lane, booking) => _showMoveLesson(day, lane, booking),
            blockMoveRefusal: (lane, mode, band) => _blockMoveRefusal(day, lane, mode, band),
            onMoveBlock: (lane, mode, band) => _showMoveBlock(day, lane, mode, band),
            onDeleteLesson: (lane, booking) => _confirmDeleteLesson(day, lane, booking),
            onDeleteBand: (lane, mode, band) => _confirmDeleteBand(day, lane, mode, band),
            onDeleteDay: (lane) => _confirmDeleteDay(day, lane),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    return Scaffold(
      body: AppPageContainer(
        minWidth: AppDimensions.minDashboardWidth,
        // Below the wide window the days scroll inside the page, which fits the window.
        minHeight: AppBreakpoints.of(context).isDense ? 0 : AppDimensions.minDashboardHeight,
        builder: (context, width, height)
        {
          final AppWindowSize size = AppBreakpoints.of(context);
          final double margin = AppBreakpoints.pageMargin(size);

          final double contentWidth = width - 2 * margin;

          return Container(
            width: width,
            height: height,
            color: AppTheme.pagePaper,
            child: Stack(
              children: [
                const CornerGlow(
                  corner: GlowCorner.topRight,
                  tint: AppTheme.trialDeepWater,
                  edgeTint: AppTheme.trialOcean,
                  intensity: 1.25,
                ),
                CornerGlow(
                  corner: GlowCorner.bottomLeft,
                  tint: AppTheme.trialSeaGreen,
                  edgeTint: AppTheme.trialTealDeep,
                ),
                const PageWatermark(),
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(margin, AppTopBar.contentTopInsetFor(size), margin, 28),
                    child: Center(
                      child: SizedBox(
                        width: contentWidth,
                        child: AppPageDensity(
                          dense: size.isDense,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              PageTransitionItem(
                                slot: PageTransitionItem.header,
                                child: _buildHeader(size),
                              ),
                              SizedBox(height: size.isDense ? _denseHeaderGap : _headerGap),
                              Expanded(
                                child: DesktopTourTarget(
                                  id: kTourBookingsDays,
                                  child: _hasNoPupils
                                      ? Center(
                                          child: PageTransitionItem(
                                            slot: PageTransitionItem.list,
                                            child: AppEmptyCard(icon: Icons.family_restroom_rounded, message: kNoPupils),
                                          ),
                                        )
                                      : _failed && !_isLoading
                                      ? AppLoadFailedRoom(
                                          error: _loadFailure,
                                          message: kBookingsLoadFailed,
                                          onRetry: _loadData,
                                        )
                                      : PageTransitionScrollView(
                                          child: PageTransitionItem(
                                            slot: PageTransitionItem.list,
                                            child: _buildRows(),
                                          ),
                                        ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                AppTopBar(currentRoute: '${homeForRole(widget.role)}/bookings'),
              ],
            ),
          );
        },
      ),
    );
  }
}
