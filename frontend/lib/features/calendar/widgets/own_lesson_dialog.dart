import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../services/api_service.dart';
import '../../../core/utils/week_range.dart';
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/app_field_label.dart';
import '../../../shared/widgets/app_dialog_footer.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/desktop_tour.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../association/models/ministry_subject_item.dart';
import '../../association/notices/notice_message_view.dart' show noticeTextStyle;
import '../../lessons/models/booking_summary_item.dart';
import '../../lessons/models/calendar_day.dart';
import '../../lessons/models/lesson_item.dart';
import '../../lessons/widgets/booking_fields_section.dart' show bookingTagLabels;
import '../../lessons/widgets/calendar_lesson_block.dart' show lessonAbout, lessonTitle, lessonWhere;
import '../../lessons/widgets/person_avatar.dart';
import '../../psychologist/widgets/certifications_dialog.dart' show kCertificationLabels;
import '../calendar_tour.dart';
import '../pupil_calendar_tour.dart';
import '../utils/split_lesson.dart';
import 'teacher_note_dialog.dart';
import '../../people/models/person_item.dart';
import '../../people/models/school_enrollment_item.dart';
import '../../people/models/student_note_item.dart';
import '../../people/models/teaching_diary.dart';
import '../../people/utils/student_notes_strings.dart';
import '../../people/utils/unread_notes.dart';
import '../../people/widgets/person_detail_widgets.dart'
    show kObscuredLetterSpacing, kObscuredValue;
import '../../people/widgets/student_note_text.dart';
import '../../people/widgets/teaching_diary_view.dart';

const double _dialogWidth = 1280;

const double _singleWidth = 680;

// Twice the button's width: "AGGIUNGI OSSERVAZIONE" keeps to one line.
const double _noteFooterWidth = 680;

const double _cardGap = 20;

const double _labelGap = 24;

const double _rowPadding = 11;

// Read off the window: a LayoutBuilder cannot sit inside the IntrinsicHeight that levels the cards.
const double _twoColumnsFromWindow = 1160;

const double _headingGap = 14;

const double _noteGap = 14;

const String kVoiceEmpty = '—';

const String _empty = kVoiceEmpty;

const String _otherCertification = 'OTHER';

String get kStudentFailedNote => tr('Non è stato possibile leggere i dati dello studente.', "Couldn't read the student's details.");

String get _birthdayToday => tr('Oggi è il suo compleanno', "It's their birthday today");

const double _voiceIconGap = 6;

String get _sharedWith => tr('Questa lezione è in compresenza con un altro studente', 'This lesson is shared with another student');
String get kTeacherFailedNote => tr('Non è stato possibile leggere i dati del docente.', "Couldn't read the teacher's details.");

class LessonVoice
{
  final String label;
  final String value;

  final bool sensitive;

  final IconData? icon;

  // Counted in [value]; mobile opens them from the row.
  final List<StudentNoteItem>? notes;

  // Whose notes and which kind: where their images are fetched from.
  final String? notesTaxCode;
  final StudentNoteKind? notesKind;

  const LessonVoice({
    required this.label,
    required this.value,
    this.sensitive = false,
    this.icon,
    this.notes,
    this.notesTaxCode,
    this.notesKind,
  });
}

Widget voiceValueText(String value, TextStyle style, {IconData? icon})
{
  if (icon == null)
  {
    return Text(value, style: style);
  }

  return Text.rich(
    TextSpan(
      children: [
        TextSpan(text: value),
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(left: _voiceIconGap),
            child: Icon(icon, size: (style.fontSize ?? 16) + 2, color: AppTheme.trialGold),
          ),
        ),
      ],
    ),
    style: style,
  );
}

Future<void> showOwnLessonDialog({
  required BuildContext context,
  required LessonItem lesson,
  required List<MinistrySubjectItem> ministrySubjects,
  required CalendarView view,
  // Null: the lesson's card alone, as for a teacher's day gone by.
  required Future<PersonItem>? other,
}) async
{
  // Read before opening, so the cards come up at their final size.
  PersonItem? person;

  try
  {
    person = await other;
  }
  catch (_) {}

  if (person != null && context.mounted)
  {
    await preloadStudentNoteImages(context, person);
  }

  if (!context.mounted)
  {
    return;
  }

  return showBlurredDialog<void>(
    context: context,
    barrierLabel: 'OwnLessonDetails',
    builder: (dialogContext) => _OwnLessonDialog(
      lesson: lesson,
      ministrySubjects: ministrySubjects,
      view: view,
      other: person,
      withOther: other != null,
    ),
  );
}

String sharedLessonSentence(LessonItem lesson)
{
  if (!lesson.isPartlyShared)
  {
    return _sharedWith;
  }

  final stretches = [
    for (final (start, end) in lesson.overlaps)
      tr(
        'dalle ${formatTimeOfDayShort(start)} alle ${formatTimeOfDayShort(end)}',
        'from ${formatTimeOfDayShort(start)} to ${formatTimeOfDayShort(end)}',
      ),
  ];

  return '$_sharedWith ${stretches.join(tr(' e ', ' and '))}';
}

String _joined(Iterable<String> values, {String separator = ', '})
{
  final kept = [for (final value in values) if (value.trim().isNotEmpty) value.trim()];

  return kept.isEmpty ? _empty : kept.join(separator);
}

LessonVoice _notesVoice(String label, PersonItem person, StudentNoteKind kind, List<StudentNoteItem>? notes)
{
  final List<StudentNoteItem> all = notes ?? const [];

  return LessonVoice(
    label: label,
    value: all.isEmpty ? _empty : notesCountLabel(all.length),
    notes: all,
    notesTaxCode: person.fiscalCode,
    notesKind: kind,
  );
}

String studentCertificationsOf(PersonItem person)
{
  final types = [
    for (final type in person.certificationTypes)
      if (type == _otherCertification)
        person.certificationOtherDetail?.trim() ?? ''
      else if (type == 'DSA' && (person.certificationDsaDetail?.trim().isNotEmpty ?? false))
        '${kCertificationLabels[type]} (${person.certificationDsaDetail!.trim()})'
      else
        kCertificationLabels[type] ?? type,
  ];

  return _joined(types, separator: ' – ');
}

SchoolEnrollmentItem? _currentYear(PersonItem person)
{
  final years = person.schoolEnrollments ?? const [];

  if (years.isEmpty)
  {
    return null;
  }

  return years.reduce((a, b) => a.startYear >= b.startYear ? a : b);
}

// [where]: the room, or "Online", for a pupil, who may change room lesson by lesson.
// [split]: for the teacher, who has the pupil in the booking's other parts.
List<LessonVoice> lessonVoicesOf(
  LessonItem lesson,
  List<MinistrySubjectItem> ministrySubjects, {
  bool where = false,
  bool split = false,
})
{
  String perBooking(String Function(BookingSummaryItem booking) said)
  {
    return _joined([for (final entry in lesson.bookings) said(entry.booking)]);
  }

  final topic = perBooking((booking) => booking.topic ?? '');
  final notes = perBooking((booking) => booking.notes ?? '');

  final disciplines = lessonAbout(lesson, ministrySubjects).disciplines;
  final String? parts = split ? lessonSplitSentence(lesson) : null;

  return [
    LessonVoice(
      label: tr('Orario', 'Time'),
      value: '${formatTimeRange(lesson.startTime, lesson.endTime)} (${formatMinutes(lesson.minutes)})',
    ),
    if (parts != null) LessonVoice(label: kSplitLessonLabel, value: parts),
    if (where) LessonVoice(label: tr('Stanza', 'Room'), value: lessonWhere(lesson).label),
    if (disciplines != null) LessonVoice(label: tr('Disciplina', 'Discipline'), value: disciplines),
    LessonVoice(
      label: tr('Materia', 'Subject'),
      value: perBooking((booking) => bookingSubject(booking, ministrySubjects)),
    ),
    LessonVoice(
      label: tr('Tipo di lezione', 'Lesson type'),
      value: perBooking((booking) => bookingTagLabels(booking.tags).join(', ')),
    ),
    LessonVoice(label: tr('Argomento', 'Topic'), value: topic),
    LessonVoice(label: tr('Note', 'Notes'), value: notes),
  ];
}

LessonVoice _studentAge(PersonItem person)
{
  final String label = tr('Età', 'Age');
  final age = person.age;

  if (age == null)
  {
    return LessonVoice(label: label, value: _empty);
  }

  final String years = tr('$age anni', '$age years old');

  if (!person.hasBirthdayToday)
  {
    return LessonVoice(label: label, value: years);
  }

  return LessonVoice(label: label, value: '$years – $_birthdayToday', icon: Icons.cake_rounded);
}

// [notes]: false on desktop, where they take a card of their own; the diary always stands apart.
List<LessonVoice> studentVoicesOf(PersonItem person, {bool notes = true})
{
  final year = _currentYear(person);
  final repeating = year != null && isRepeatingYear(year, person.schoolEnrollments ?? const []);

  return [
    _studentAge(person),
    LessonVoice(
      label: tr('Certificazioni', 'Certifications'),
      value: studentCertificationsOf(person),
      sensitive: true,
    ),
    LessonVoice(label: tr('Scuola', 'School'), value: person.schoolName?.trim() ?? _empty),
    LessonVoice(label: tr('Livello', 'Level'), value: person.educationLevel?.trim() ?? _empty),
    LessonVoice(
      label: tr('Percorso di studi', 'Study programme'),
      value: person.studyProgram == null ? _empty : studyProgramNameOnlyOf(person.studyProgram!),
    ),
    LessonVoice(label: tr('Classe', 'Class'), value: person.schoolClass?.trim() ?? _empty),
    LessonVoice(
      label: tr('Ripetente', 'Repeating the year'),
      value: year == null ? _empty : (repeating ? tr('Sì', 'Yes') : tr('No', 'No')),
    ),
    if (notes)
      _notesVoice(kMethodologicalNotesTitle, person, StudentNoteKind.methodological, person.methodologicalNotes),
    LessonVoice(
      label: tr('Altre informazioni', 'Other information'),
      value: _joined([person.allergiesNotes ?? '', person.medicationsNotes ?? ''], separator: '\n'),
      sensitive: true,
    ),
  ];
}

List<LessonVoice> teacherVoicesOf(PersonItem person)
{
  final age = person.age;

  return [
    LessonVoice(label: tr('Età', 'Age'), value: age == null ? _empty : tr('$age anni', '$age years old')),
    LessonVoice(label: tr('Studi scolastici', 'School education'), value: person.schoolEducation?.trim() ?? _empty),
    LessonVoice(label: tr('Studi universitari', 'University education'), value: person.universityEducation?.trim() ?? _empty),
  ];
}

class _OwnLessonDialog extends StatefulWidget
{
  final LessonItem lesson;
  final List<MinistrySubjectItem> ministrySubjects;
  final CalendarView view;

  // Null when it could not be read.
  final PersonItem? other;

  final bool withOther;

  const _OwnLessonDialog({
    required this.lesson,
    required this.ministrySubjects,
    required this.view,
    required this.other,
    required this.withOther,
  });

  @override
  State<_OwnLessonDialog> createState() => _OwnLessonDialogState();
}

class _OwnLessonDialogState extends State<_OwnLessonDialog>
{
  late PersonItem? _other = widget.other;

  late final UnreadNotes? _unread = switch (_student)
  {
    null => null,
    final student => UnreadNotes(
        student.fiscalCode,
        diary: _diaryOf(student),
        methodological: student.methodologicalNotes ?? const [],
      ),
  };

  LessonItem get lesson => widget.lesson;
  List<MinistrySubjectItem> get ministrySubjects => widget.ministrySubjects;
  bool get withOther => widget.withOther;

  bool get _byStudent => widget.view == CalendarView.byStudent;

  PersonItem? get _student => _byStudent ? null : _other;

  // The same subject at two school levels is one diary: they go by name.
  TeachingDiary _diaryOf(PersonItem student)
  {
    return TeachingDiary.of(student).about(lessonSubjectNames(lesson, ministrySubjects));
  }

  @override
  void dispose()
  {
    _unread?.dispose();
    super.dispose();
  }

  Future<void> _addNote() async
  {
    if (!await showTeacherNoteDialog(context, lesson, ministrySubjects) || !mounted)
    {
      return;
    }

    CustomSnackBar.show(context: context, message: kNoteSent);

    if (_student case final student?)
    {
      await _reload(student);
    }
  }

  // The note just sent takes its place in the diary; failing, it is there the next time.
  Future<void> _reload(PersonItem student) async
  {
    try
    {
      final PersonItem fresh = await ApiService().getPerson(student.fiscalCode);

      if (mounted)
      {
        setState(() => _other = fresh);
      }
    }
    catch (_) {}
  }

  Widget _buildNote(String text)
  {
    return Text(
      text,
      style: GoogleFonts.plusJakartaSans(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        fontStyle: FontStyle.italic,
        height: 1.4,
        color: AppTheme.trialMutedText,
      ),
    );
  }

  Widget _buildLessonSection()
  {
    return DesktopTourTarget(
      id: kTourLessonDetails,
      child: LessonDialogSection(
        heading: withOther ? tr('Lezione', 'Lesson') : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LessonVoicesTable(voices: lessonVoicesOf(lesson, ministrySubjects, where: _byStudent, split: !_byStudent)),
            // Co-presence (lesson.isShared) is not shown to students and parents.
          ],
        ),
      ),
    );
  }

  Widget _buildOtherSection()
  {
    final person = _other;

    return DesktopTourTarget(
      id: person == null ? null : kTourLessonStudent,
      child: LessonDialogSection(
        heading: _byStudent ? tr('Docente', 'Teacher') : tr('Studente', 'Student'),
        child: person == null
            ? _buildNote(_byStudent ? kTeacherFailedNote : kStudentFailedNote)
            : LessonVoicesTable(
                voices: _byStudent ? teacherVoicesOf(person) : studentVoicesOf(person, notes: false),
              ),
      ),
    );
  }

  Widget _buildMethodological(PersonItem student)
  {
    return DesktopTourTarget(
      id: kTourLessonMethodological,
      child: LessonDialogSection(
        child: _MethodologicalNotes(
          taxCode: student.fiscalCode,
          notes: student.methodologicalNotes ?? const [],
          unread: _unread!,
        ),
      ),
    );
  }

  Widget _buildDiary(PersonItem student)
  {
    return DesktopTourTarget(
      id: kTourLessonDiary,
      child: LessonDialogSection(
        child: TeachingDiaryView(
          taxCode: student.fiscalCode,
          diary: _diaryOf(student),
          subject: lessonSubjects(lesson, ministrySubjects),
          unread: _unread!,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final face = _byStudent ? lesson.teacher : lesson.bookings.firstOrNull?.presence.student;
    final wide = MediaQuery.sizeOf(context).width >= _twoColumnsFromWindow;
    final PersonItem? student = _student;

    return _LessonTourStart(
      teacher: !_byStudent,
      child: AppDialogStack(
        eyebrow: tr('Lezione', 'Lesson'),
        title: lessonTitle(lesson, view: widget.view),
        leading: face == null ? null : PersonAvatar(person: face, size: PersonAvatar.titleSize),
        subtitle: Text(
          formatWeekdayColumnLabel(lesson.date),
          style: GoogleFonts.plusJakartaSans(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            height: 1.3,
            color: AppTheme.trialMutedText,
          ),
        ),
        maxWidth: withOther ? _dialogWidth : _singleWidth,
        footer: _byStudent
            ? null
            : AppDialogFooter.single(
                maxWidth: _noteFooterWidth,
                DesktopTourTarget(
                  id: kTourLessonNote,
                  child: AppGradientButton(
                    label: kAddNoteLabel,
                    icon: Icons.add_rounded,
                    height: 52,
                    fontSize: 14,
                    onPressed: _addNote,
                  ),
                ),
              ),
        children: [
          if (!withOther)
            _buildLessonSection()
          else if (wide) ...[
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The row is one piece of the stack; nested pieces stagger the two cards.
                  Expanded(
                    child: AppDialogPiece(index: 1, named: false, child: _buildLessonSection()),
                  ),
                  const SizedBox(width: _cardGap),
                  Expanded(
                    child: AppDialogPiece(index: 2, named: false, child: _buildOtherSection()),
                  ),
                ],
              ),
            ),
            // After the two cards, as when they stand one under the other.
            if (student != null) ...[
              AppDialogPiece(index: 3, named: false, child: _buildMethodological(student)),
              AppDialogPiece(index: 4, named: false, child: _buildDiary(student)),
            ],
          ]
          else ...[
            _buildLessonSection(),
            _buildOtherSection(),
            if (student != null) ...[
              _buildMethodological(student),
              _buildDiary(student),
            ],
          ],
        ],
      ),
    );
  }
}

// Tells the page's tour the window is up, and shows a teacher the parts never seen.
class _LessonTourStart extends StatefulWidget
{
  final bool teacher;
  final Widget child;

  const _LessonTourStart({required this.teacher, required this.child});

  @override
  State<_LessonTourStart> createState() => _LessonTourStartState();
}

class _LessonTourStartState extends State<_LessonTourStart>
{
  Animation<double>? _route;

  // Told after the frame: a tour waiting for it redraws itself, which a build in progress forbids.
  @override
  void initState()
  {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) async
    {
      if (!mounted)
      {
        return;
      }

      _route = ModalRoute.of(context)?.animation?..addStatusListener(_onRoute);
      calendarLessonCloser = _closeWindow;

      // Inside the page's tour the window is told by that tour.
      final bool touring = isDesktopTourShown;

      calendarLessonOpen.value = true;

      final DesktopTour? tour = touring
          ? null
          : (widget.teacher ? await calendarLessonTour() : await pupilCalendarLessonTour());

      if (tour != null && mounted)
      {
        if (widget.teacher)
        {
          startCalendarTour(context, tour);
        }
        else
        {
          startPupilCalendarTour(context, tour);
        }
      }
    });
  }

  @override
  void dispose()
  {
    _route?.removeStatusListener(_onRoute);

    if (calendarLessonCloser == _closeWindow)
    {
      calendarLessonCloser = null;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => calendarLessonOpen.value = false);
    super.dispose();
  }

  void _closeWindow()
  {
    if (mounted)
    {
      Navigator.of(context).pop();
    }
  }

  // Leaving, the window already counts as closed: a tour over it leaves with it.
  void _onRoute(AnimationStatus status)
  {
    if (status == AnimationStatus.reverse || status == AnimationStatus.dismissed)
    {
      calendarLessonOpen.value = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _VoiceValue extends StatelessWidget
{
  final String value;

  final IconData? icon;

  final double letterSpacing;

  const _VoiceValue({required this.value, this.icon, this.letterSpacing = 0});

  @override
  Widget build(BuildContext context)
  {
    return voiceValueText(
      value,
      GoogleFonts.plusJakartaSans(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        height: 1.45,
        letterSpacing: letterSpacing,
        color: value == _empty ? AppTheme.trialMutedText : AppTheme.trialInk,
      ),
      icon: icon,
    );
  }
}

class _ObscurableValue extends StatefulWidget
{
  final String value;

  const _ObscurableValue({required this.value});

  @override
  State<_ObscurableValue> createState() => _ObscurableValueState();
}

class _ObscurableValueState extends State<_ObscurableValue>
{
  bool _isVisible = false;

  @override
  Widget build(BuildContext context)
  {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _VoiceValue(
            value: _isVisible ? widget.value : kObscuredValue,
            letterSpacing: _isVisible ? 0 : kObscuredLetterSpacing,
          ),
        ),
        const SizedBox(width: 8),
        _EyeButton(open: _isVisible, onPressed: () => setState(() => _isVisible = !_isVisible)),
      ],
    );
  }
}

class _EyeButton extends StatelessWidget
{
  final bool open;
  final VoidCallback onPressed;

  const _EyeButton({required this.open, required this.onPressed});

  @override
  Widget build(BuildContext context)
  {
    return IconButton(
      onPressed: onPressed,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(),
      // A padded 48 px target hangs the eye below the first line.
      style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      icon: Icon(
        open ? Icons.visibility_off_outlined : Icons.visibility_outlined,
        size: 22,
        color: AppTheme.trialMutedText,
      ),
    );
  }
}

// Masked until the eye opens them; then the latest, the others a page at a time.
class _MethodologicalNotes extends StatefulWidget
{
  final String taxCode;
  final List<StudentNoteItem> notes;
  final UnreadNotes unread;

  const _MethodologicalNotes({required this.taxCode, required this.notes, required this.unread});

  @override
  State<_MethodologicalNotes> createState() => _MethodologicalNotesState();
}

class _MethodologicalNotesState extends State<_MethodologicalNotes>
{
  static const int _perPage = 3;

  static const StudentNoteKind _kind = StudentNoteKind.methodological;

  // As a voice's value, in the family that carries Markdown's other weights.
  static TextStyle get _noteStyle => noticeTextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.45);

  bool _isVisible = false;
  int _page = 0;

  int get _pages => (widget.notes.length / _perPage).ceil();

  Iterable<StudentNoteItem> get _shown => widget.notes.skip(_page * _perPage).take(_perPage);

  bool _hasMarked(Iterable<StudentNoteItem> notes) => widget.unread.hasMarked(_kind, notes);

  void _toggle()
  {
    setState(()
    {
      _isVisible = !_isVisible;
      _page = 0;
    });

    _isVisible ? widget.unread.show(_kind, _shown) : widget.unread.settle(_kind);
  }

  void _turnTo(int page)
  {
    setState(() => _page = page);
    widget.unread.show(_kind, _shown);
  }

  Widget _buildPager()
  {
    return NotesPager(
      page: _page,
      pages: _pages,
      markedBefore: _hasMarked(widget.notes.take(_page * _perPage)),
      markedAfter: _hasMarked(widget.notes.skip((_page + 1) * _perPage)),
      onPage: _turnTo,
    );
  }

  Widget? _buildTools({required bool paged})
  {
    if (widget.notes.isEmpty)
    {
      return null;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (paged) ...[_buildPager(), const SizedBox(width: 18)],
        _EyeButton(open: _isVisible, onPressed: _toggle),
      ],
    );
  }

  Widget _buildNote(int index, StudentNoteItem note)
  {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: index == 0 ? null : Border(top: BorderSide(color: AppTheme.trialLine)),
      ),
      child: Padding(
        padding: EdgeInsets.only(top: index == 0 ? 0 : _noteGap, bottom: index == _shown.length - 1 ? 0 : _noteGap),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NoteDate(note, marked: widget.unread.isMarked(_kind, note)),
            Text(note.authorName, style: noteAuthorStyle),
            const SizedBox(height: 4),
            StudentNoteText(taxCode: widget.taxCode, kind: _kind, note: note, style: _noteStyle),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(double width)
  {
    final bool paged = _isVisible && _pages > 1;
    final bool pagerBeside = width >= kNotesPagerBesideFrom;
    final bool hidden = widget.notes.isNotEmpty && !_isVisible;

    return DesktopTourTarget(
      id: hidden ? kTourLessonSensitive : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NotesHeading(
            title: kMethodologicalNotesTitle,
            marked: _hasMarked(widget.notes),
            trailing: _buildTools(paged: paged && pagerBeside),
          ),
          const SizedBox(height: 10),
          if (paged && !pagerBeside)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Align(alignment: Alignment.centerRight, child: _buildPager()),
            ),
          if (hidden)
            const _VoiceValue(value: kObscuredValue, letterSpacing: kObscuredLetterSpacing)
          else if (widget.notes.isEmpty)
            const _VoiceValue(value: _empty)
          else
            for (final (index, note) in _shown.indexed) _buildNote(index, note),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    return LayoutBuilder(
      builder: (context, constraints) => ListenableBuilder(
        listenable: widget.unread,
        builder: (context, _) => _buildCard(constraints.maxWidth),
      ),
    );
  }
}

class LessonDialogSection extends StatelessWidget
{
  // Null for a card alone under the title, which already says what it is.
  final String? heading;

  final Widget child;

  const LessonDialogSection({super.key, this.heading, required this.child});

  @override
  Widget build(BuildContext context)
  {
    return AppDialogPill(
      expand: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (heading case final heading?)
            Padding(
              padding: const EdgeInsets.only(bottom: _headingGap),
              child: Text(
                heading.toUpperCase(),
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.4,
                  color: AppTheme.trialMutedText,
                ),
              ),
            ),
          child,
        ],
      ),
    );
  }
}

class LessonVoicesTable extends StatelessWidget
{
  final List<LessonVoice> voices;

  const LessonVoicesTable({super.key, required this.voices});

  // Measured over the ambient style, as the labels are drawn.
  double _labelWidth(BuildContext context)
  {
    final TextStyle style = DefaultTextStyle.of(context).style.merge(fieldLabelStyle());
    final TextScaler scaler = MediaQuery.textScalerOf(context);

    var widest = 0.0;

    for (final voice in voices)
    {
      final painter = TextPainter(
        text: TextSpan(text: voice.label, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();

      widest = math.max(widest, painter.width);
      painter.dispose();
    }

    return widest.ceilToDouble();
  }

  bool _isMasked(LessonVoice voice) => voice.sensitive && voice.value != _empty;

  Widget _buildValue(LessonVoice voice)
  {
    return _isMasked(voice)
        ? _ObscurableValue(value: voice.value)
        : _VoiceValue(value: voice.value, icon: voice.icon);
  }

  @override
  Widget build(BuildContext context)
  {
    // Measured again once fonts load, as the labels themselves are laid out again.
    return ListenableBuilder(
      listenable: PaintingBinding.instance.systemFonts,
      builder: (context, _) => _buildRows(context, _labelWidth(context)),
    );
  }

  Widget _buildRows(BuildContext context, double labelWidth)
  {
    return SelectionArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, voice) in voices.indexed)
            DecoratedBox(
              decoration: BoxDecoration(
                border: index == 0 ? null : Border(top: BorderSide(color: AppTheme.trialLine)),
              ),
              child: Padding(
                padding: EdgeInsets.only(top: index == 0 ? 0 : _rowPadding, bottom: _rowPadding),
                child: DesktopTourTarget(
                  id: _isMasked(voice) ? kTourLessonSensitive : null,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      SizedBox(width: labelWidth, child: AppFieldLabel(voice.label)),
                      const SizedBox(width: _labelGap),
                      Expanded(child: _buildValue(voice)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
