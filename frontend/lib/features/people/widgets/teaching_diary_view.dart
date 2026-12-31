import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/platform/visual_effects.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/word_lists.dart';
import '../../../shared/widgets/attention_mark.dart';
import '../../../shared/widgets/carousel_arrow_button.dart';
import '../../../shared/widgets/folding_box.dart';
import '../../../shared/widgets/page_density.dart';
import '../../../shared/widgets/shared_components.dart';
import '../../association/notices/notice_message_view.dart' show noticeTextStyle;
import '../models/student_note_item.dart';
import '../models/teaching_diary.dart';
import '../utils/student_notes_strings.dart';
import '../utils/unread_notes.dart';
import 'person_detail_widgets.dart' show missingValue;
import 'student_note_text.dart';
import 'student_notes_card.dart' show noteDate;

// A row each until opened: a page never grows with the diary.
const int _perPage = 6;

const double _rowHeight = 40;

// With the author under the date, which stays level with its dot.
const double _tightRowHeight = 52;
const double _dateTop = 11;
const double _dotSize = 11;
const double _dotColumn = 22;

const double _dotGap = 10;

// The date's column; narrower where none carries a mark.
const double _dateWidth = 180;
const double _managedDateWidth = 154;
const double _dateGap = 20;

// A longer name takes a second line.
const double _authorWidth = 130;
const double _narrowAuthorWidth = 110;
const double _authorGap = 12;

// A longer subject is cut in a row, whole in the open note.
const double _subjectWidth = 280;

// Before the first words, and before the bin that takes their place in an open note.
const double _wordsGap = 14;
const double _binGap = 6;

// Narrower than this, each part's title stands over its words.
const double _besideFrom = 760;

// Narrower than this, a row leaves out the note's first words, and an administrator's open note has its author
// and subject under the date.
const double _wordedFrom = 620;

// Narrower than this, a row has the author under the date.
const double _columnsFrom = 400;

// Narrower than this, a card's pager stands under its title.
const double kNotesPagerBesideFrom = 540;

const double _pagerTextWidth = 118;
const double _pagerMarkOffset = -7;

const double _chevronSize = 22;
const double _toolSize = 32;
const double _toolGap = 12;

const Duration _folding = Duration(milliseconds: 420);

// Opening, the row's words leave, the note makes its room, then fills it; closing goes the other way round.
const Curve _leaveCurve = Interval(0, 0.35, curve: Curves.easeOut);
const Curve _roomCurve = Interval(0, 0.6, curve: Curves.easeInOutCubic);
const Curve _showCurve = Interval(0.4, 1, curve: Curves.easeOut);

// As the other empty values of the lesson's window.
const String _windowEmpty = '—';

TextStyle get _dateStyle => GoogleFonts.plusJakartaSans(
  fontSize: 13.5,
  fontWeight: FontWeight.w800,
  color: AppTheme.trialOceanText,
);

TextStyle get noteAuthorStyle => GoogleFonts.plusJakartaSans(
  fontSize: 12,
  fontWeight: FontWeight.w600,
  color: AppTheme.trialMutedText,
);

TextStyle get _partLabelStyle => GoogleFonts.plusJakartaSans(
  fontSize: 12.5,
  fontWeight: FontWeight.w700,
  color: AppTheme.trialTealDeepText,
);

TextStyle _bodyStyle(bool dense) => dense
    ? noticeTextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, height: 1.45)
    : noticeTextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.45);

TextStyle _firstWordsStyle(bool dense) =>
    noticeTextStyle(fontSize: dense ? 13.5 : 14.5, fontWeight: FontWeight.w500, height: 1.3);

// A note's day, a teacher's note by the day of its lesson.
class NoteDate extends StatelessWidget
{
  final StudentNoteItem note;
  final bool marked;
  final TextStyle? style;

  const NoteDate(this.note, {super.key, this.marked = false, this.style});

  @override
  Widget build(BuildContext context)
  {
    return MarkedText(noteDate(note.lessonDate ?? note.createdAt), style: style ?? _dateStyle, marked: marked);
  }
}

class NoteSubjectChip extends StatelessWidget
{
  static const EdgeInsets _padding = EdgeInsets.symmetric(horizontal: 10, vertical: 3);

  final String subject;
  final int maxLines;

  const NoteSubjectChip(this.subject, {super.key, this.maxLines = 1});

  static TextStyle get _style => GoogleFonts.plusJakartaSans(
    fontSize: 12.5,
    fontWeight: FontWeight.w700,
    color: AppTheme.trialTealDeepText,
  );

  // What [subject] takes on one line, with a pixel against rounding.
  static double widthOf(BuildContext context, String subject)
  {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: subject, style: DefaultTextStyle.of(context).style.merge(_style)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final double width = painter.width.ceilToDouble() + _padding.horizontal + 1;

    painter.dispose();

    return width;
  }

  @override
  Widget build(BuildContext context)
  {
    return Container(
      padding: _padding,
      decoration: BoxDecoration(color: AppTheme.todaySurface, borderRadius: BorderRadius.circular(10)),
      child: Text(subject, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: _style),
    );
  }
}

// The head of a card of notes in the lesson's window.
class NotesHeading extends StatelessWidget
{
  static const double height = 32;

  final String title;
  final bool marked;
  final String? subject;
  final Widget? trailing;

  const NotesHeading({super.key, required this.title, required this.marked, this.subject, this.trailing});

  @override
  Widget build(BuildContext context)
  {
    final Widget heading = MarkedText(
      title.toUpperCase(),
      marked: marked,
      style: GoogleFonts.plusJakartaSans(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 1.4,
        color: AppTheme.trialMutedText,
      ),
    );
    final String? subject = this.subject;

    return SizedBox(
      height: height,
      child: Row(
        children: [
          if (subject == null)
            Expanded(child: Align(alignment: Alignment.centerLeft, child: heading))
          else ...[
            heading,
            const SizedBox(width: 12),
            Expanded(child: Align(alignment: Alignment.centerLeft, child: NoteSubjectChip(subject))),
          ],
          if (trailing case final trailing?) ...[const SizedBox(width: 12), trailing],
        ],
      ),
    );
  }
}

// «Pagina 1 di 4» between two arrows, each marked while its side has notes to open.
class NotesPager extends StatelessWidget
{
  final int page;
  final int pages;
  final bool markedBefore;
  final bool markedAfter;
  final ValueChanged<int> onPage;

  const NotesPager({
    super.key,
    required this.page,
    required this.pages,
    this.markedBefore = false,
    this.markedAfter = false,
    required this.onPage,
  });

  // On the arrow's corner: coming or going, the mark moves nothing.
  Widget _buildArrow(IconData icon, {required int to, required bool marked})
  {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CarouselArrowButton(
          icon: icon,
          size: NotesHeading.height,
          isDisabled: to < 0 || to >= pages,
          onTap: () => onPage(to),
        ),
        if (marked)
          const Positioned(
            top: _pagerMarkOffset,
            right: _pagerMarkOffset,
            child: IgnorePointer(child: AttentionMark()),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildArrow(Icons.chevron_left_rounded, to: page - 1, marked: markedBefore),
        SizedBox(
          width: _pagerTextWidth,
          child: Text(
            notesPage(page + 1, pages),
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.trialInk),
          ),
        ),
        _buildArrow(Icons.chevron_right_rounded, to: page + 1, marked: markedAfter),
      ],
    );
  }
}

class _Tool extends StatelessWidget
{
  final IconData icon;
  final Color color;
  final double iconSize;
  final double? turns;
  final VoidCallback onTap;

  const _Tool({required this.icon, required this.color, required this.iconSize, this.turns, required this.onTap});

  _Tool.edit({required this.onTap})
      : icon = Icons.edit_outlined,
        color = AppTheme.trialTealDeepText,
        iconSize = 18,
        turns = null;

  _Tool.delete({required this.onTap})
      : icon = Icons.delete_outline_rounded,
        color = AppTheme.trialDangerText,
        iconSize = 18,
        turns = null;

  @override
  Widget build(BuildContext context)
  {
    return FadeHoverIconButton(
      icon: icon,
      color: color,
      hoverColor: AppTheme.trialGoldSurface,
      iconSize: iconSize,
      padding: (_toolSize - iconSize) / 2,
      turns: turns,
      onTap: onTap,
    );
  }
}

// The Board's notes, all of them, over the lessons' so that none gets buried.
class BoardNotes extends StatelessWidget
{
  final String taxCode;
  final List<StudentNoteItem> notes;
  final UnreadNotes? unread;

  // For an administrator: the pencil on [editor]'s own, the bin on all.
  final String? editor;
  final ValueChanged<StudentNoteItem>? onEdit;
  final ValueChanged<StudentNoteItem>? onDelete;

  // On the phone, larger and on a sheet of its own colour.
  final bool phone;

  const BoardNotes({
    super.key,
    required this.taxCode,
    required this.notes,
    this.unread,
    this.editor,
    this.onEdit,
    this.onDelete,
    this.phone = false,
  });

  bool get _managed => onDelete != null;

  Widget _buildNote(StudentNoteItem note, {required bool dense})
  {
    final Widget words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StudentNoteText(
          taxCode: taxCode,
          kind: StudentNoteKind.technical,
          note: note,
          style: phone
              ? noticeTextStyle(fontSize: 16, height: 1.45)
              : noticeTextStyle(fontSize: dense ? 14 : 15, fontWeight: FontWeight.w600, height: 1.45),
        ),
        const SizedBox(height: 2),
        MarkedText(
          withAuthor(noteDate(note.createdAt), note.authorName),
          style: noteAuthorStyle,
          marked: unread?.isMarked(StudentNoteKind.technical, note) ?? false,
        ),
      ],
    );

    if (!_managed)
    {
      return words;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: words),
        const SizedBox(width: 12),
        if (note.authorTaxCode == editor) _Tool.edit(onTap: () => onEdit?.call(note)),
        _Tool.delete(onTap: () => onDelete?.call(note)),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final bool dense = AppPageDensity.of(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: AppTheme.todaySurface,
        borderRadius: BorderRadius.circular(phone ? 18 : 14),
        border: phone ? Border.all(color: AppTheme.trialTealDeepText.withValues(alpha: 0.16)) : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.push_pin_rounded, size: 15, color: AppTheme.trialTealDeepText),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  kBoardNotesTitle,
                  style: phone ? _partLabelStyle.copyWith(fontSize: 14.5, fontWeight: FontWeight.w800) : _partLabelStyle,
                ),
              ),
            ],
          ),
          for (final (index, note) in notes.indexed) ...[
            SizedBox(height: index == 0 ? 6 : 14),
            _buildNote(note, dense: dense),
          ],
        ],
      ),
    );
  }
}

// The desktop diary: for a teacher under its heading, for an administrator inside a card that has its own.
class TeachingDiaryView extends StatefulWidget
{
  final String taxCode;
  final TeachingDiary diary;

  // For a teacher: what the diary is about, and what they have not opened yet.
  final String? subject;
  final UnreadNotes? unread;

  // For an administrator: as in [BoardNotes], and the bin on the teachers' notes.
  final String? editor;
  final ValueChanged<StudentNoteItem>? onEdit;
  final void Function(StudentNoteKind kind, StudentNoteItem note)? onDelete;

  const TeachingDiaryView({
    super.key,
    required this.taxCode,
    required this.diary,
    required String this.subject,
    required UnreadNotes this.unread,
  })  : editor = null,
        onEdit = null,
        onDelete = null;

  const TeachingDiaryView.managed({
    super.key,
    required this.taxCode,
    required this.diary,
    required this.editor,
    required ValueChanged<StudentNoteItem> this.onEdit,
    required void Function(StudentNoteKind kind, StudentNoteItem note) this.onDelete,
  })  : subject = null,
        unread = null;

  @override
  State<TeachingDiaryView> createState() => _TeachingDiaryViewState();
}

class _TeachingDiaryViewState extends State<TeachingDiaryView>
{
  int _page = 0;

  // The lessons' notes read whole; none but the latest opens by itself.
  late final Set<int> _open = {?_lessons.firstOrNull?.id};

  bool get _managed => widget.onDelete != null;

  List<StudentNoteItem> get _lessons => widget.diary.lessons;

  int get _pages => (_lessons.length / _perPage).ceil();

  @override
  void initState()
  {
    super.initState();

    _showOpen();
  }

  @override
  void didUpdateWidget(TeachingDiaryView oldWidget)
  {
    super.didUpdateWidget(oldWidget);

    final List<int> before = [for (final note in oldWidget.diary.lessons) note.id];
    final List<int> now = [for (final note in _lessons) note.id];

    if (listEquals(before, now))
    {
      return;
    }

    // One gone: the page stays. A new one: it opens, on the first page.
    if (before.contains(now.firstOrNull))
    {
      _page = math.min(_page, _pages - 1);
    }
    else
    {
      _page = 0;
      _open.addAll(now.take(1));
    }

    _showOpen();
  }

  void _showOpen()
  {
    widget.unread
      ?..show(StudentNoteKind.technical, widget.diary.board)
      ..show(StudentNoteKind.teacher, _lessons.where((note) => _open.contains(note.id)));
  }

  void _toggle(StudentNoteItem note)
  {
    widget.unread?.open(StudentNoteKind.teacher, note);
    setState(() => _open.remove(note.id) || _open.add(note.id));
  }

  bool _isMarked(StudentNoteItem note) => widget.unread?.isMarked(StudentNoteKind.teacher, note) ?? false;

  Widget _buildPager()
  {
    bool marks(Iterable<StudentNoteItem> notes) => notes.any(_isMarked);

    return NotesPager(
      page: _page,
      pages: _pages,
      markedBefore: marks(_lessons.take(_page * _perPage)),
      markedAfter: marks(_lessons.skip((_page + 1) * _perPage)),
      onPage: (page) => setState(() => _page = page),
    );
  }

  Widget _buildLessons(double width)
  {
    final List<StudentNoteItem> shown = _lessons.skip(_page * _perPage).take(_perPage).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, note) in shown.indexed)
          _LessonNote(
            key: ValueKey(note.id),
            note: note,
            open: _open.contains(note.id),
            marked: _isMarked(note),
            last: index == shown.length - 1,
            width: width,
            onToggle: () => _toggle(note),
            onDelete: _managed ? () => widget.onDelete!(StudentNoteKind.teacher, note) : null,
          ),
      ],
    );
  }

  Widget _buildDiary(double width)
  {
    final bool pagerBeside = !_managed && width >= kNotesPagerBesideFrom;
    final Widget? pager = _pages > 1 ? _buildPager() : null;
    final List<StudentNoteItem> board = widget.diary.board;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.subject case final subject?) ...[
          NotesHeading(
            title: kTeachingDiaryTitle,
            marked: widget.unread!.hasMarkedIn(widget.diary),
            subject: subject,
            trailing: pagerBeside ? pager : null,
          ),
          const SizedBox(height: 10),
        ],
        if (widget.diary.isEmpty)
          Text(
            _managed ? missingValue : _windowEmpty,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              height: 1.45,
              color: _managed ? AppTheme.trialInk : AppTheme.trialMutedText,
            ),
          ),
        if (board.isNotEmpty)
          BoardNotes(
            taxCode: widget.taxCode,
            notes: board,
            unread: widget.unread,
            editor: widget.editor,
            onEdit: widget.onEdit,
            onDelete: _managed ? (note) => widget.onDelete!(StudentNoteKind.technical, note) : null,
          ),
        if (board.isNotEmpty && _lessons.isNotEmpty) const SizedBox(height: 10),
        if (!pagerBeside && pager != null) Align(alignment: Alignment.centerRight, child: pager),
        if (_lessons.isNotEmpty) _buildLessons(width),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final UnreadNotes? unread = widget.unread;
    return LayoutBuilder(
      builder: (context, constraints) => unread == null
          ? _buildDiary(constraints.maxWidth)
          : ListenableBuilder(listenable: unread, builder: (context, _) => _buildDiary(constraints.maxWidth)),
    );
  }
}

// A lesson's note: a row, or the whole of it.
class _LessonNote extends StatefulWidget
{
  final StudentNoteItem note;
  final bool open;
  final bool marked;

  // On the page.
  final bool last;

  final double width;
  final VoidCallback onToggle;

  // For an administrator, who also reads what subject it is about.
  final VoidCallback? onDelete;

  const _LessonNote({
    super.key,
    required this.note,
    required this.open,
    required this.marked,
    required this.last,
    required this.width,
    required this.onToggle,
    required this.onDelete,
  });

  @override
  State<_LessonNote> createState() => _LessonNoteState();
}

class _LessonNoteState extends State<_LessonNote> with SingleTickerProviderStateMixin
{
  late final AnimationController _fold = AnimationController(
    vsync: this,
    duration: _folding,
    value: widget.open ? 1 : 0,
  )..addStatusListener(_onStatus);

  late final Animation<double> _leaving = _fold.drive(Tween<double>(begin: 1, end: 0).chain(CurveTween(curve: _leaveCurve)));
  late final Animation<double> _showing = _fold.drive(CurveTween(curve: _showCurve));

  StudentNoteItem get _note => widget.note;

  bool get _managed => widget.onDelete != null;
  bool get _beside => widget.width >= _besideFrom;
  bool get _worded => widget.width >= _wordedFrom;
  bool get _tight => widget.width < _columnsFrom;

  // Date, author and subject keep their line when the note opens.
  bool get _inLine => _managed ? _worded : !_tight;

  double get _room => widget.width - _dotColumn - _dotGap - _toolGap - _toolSize;
  double get _dateSpan => _managed ? _managedDateWidth : _dateWidth;
  double get _authorSpan => _beside ? _authorWidth : _narrowAuthorWidth;

  // Where the subject starts, and the words of each part below it.
  double get _wordsLeft => _dateSpan + _dateGap + _authorSpan + _authorGap;

  String get _subjects => _note.subjects.join(', ');

  @override
  void didUpdateWidget(_LessonNote oldWidget)
  {
    super.didUpdateWidget(oldWidget);

    if (widget.open == oldWidget.open)
    {
      return;
    }

    if (!VisualEffects.on)
    {
      _fold.value = widget.open ? 1 : 0;
    }
    else
    {
      widget.open ? _fold.forward() : _fold.reverse();
    }
  }

  @override
  void dispose()
  {
    _fold.dispose();
    super.dispose();
  }

  // Once still, what has faded out is not built any more.
  void _onStatus(AnimationStatus status)
  {
    if (!status.isAnimating)
    {
      setState(() {});
    }
  }

  // A line runs down to the next note's.
  Widget _buildDot()
  {
    return Column(
      children: [
        const SizedBox(height: (_rowHeight - _dotSize) / 2),
        Container(
          width: _dotSize,
          height: _dotSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AppTheme.surface,
            border: Border.all(color: AppTheme.trialTealDeepText, width: 2),
          ),
        ),
        if (!widget.last)
          Expanded(
            child: Container(width: 2, margin: const EdgeInsets.only(top: 5), color: AppTheme.trialLine),
          ),
      ],
    );
  }

  // Only the parts filled in: the title beside the words, or over them. A note without parts has no title.
  Widget _buildWords(bool dense)
  {
    if (!_note.hasParts)
    {
      return Padding(
        padding: EdgeInsets.only(left: _beside ? _wordsLeft : 0),
        child: Text(_note.text, style: _bodyStyle(dense)),
      );
    }

    final List<Widget> parts = [
      for (final (index, part) in _note.parts.indexed)
        if (part != null)
          if (_beside)
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                SizedBox(
                  width: _wordsLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(right: _wordsGap),
                    child: Text(kDiaryParts[index], style: _partLabelStyle),
                  ),
                ),
                Expanded(child: Text(part, style: _bodyStyle(dense))),
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(kDiaryParts[index], style: _partLabelStyle),
                const SizedBox(height: 2),
                Text(part, style: _bodyStyle(dense)),
              ],
            ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, part) in parts.indexed) ...[
          if (index > 0) SizedBox(height: _beside ? 8 : 10),
          part,
        ],
      ],
    );
  }

  Text _buildFirstWords(bool dense)
  {
    return Text(
      (_note.parts.nonNulls.firstOrNull ?? _note.text).replaceAll(RegExp(r'\s+'), ' '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _firstWordsStyle(dense),
    );
  }

  // A subject cut in the row widens as the note opens; one wider than its line wraps.
  Widget _buildSubject()
  {
    final double beside = _room - _wordsLeft;
    final double closed = math.min(_subjectWidth, beside / 2);
    final double open = beside - _binGap - _toolSize;
    final double need = NoteSubjectChip.widthOf(context, _subjects);

    return AnimatedBuilder(
      animation: _fold,
      builder: (context, child)
      {
        final bool wraps = need > open && !_fold.isDismissed;

        return ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: _rowHeight,
            maxWidth: wraps
                ? open
                : need <= closed
                ? closed
                : lerpDouble(closed, math.min(need, open), _roomCurve.transform(_fold.value))!,
          ),
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            child: NoteSubjectChip(_subjects, maxLines: wraps ? 3 : 1),
          ),
        );
      },
    );
  }

  // The same line for a row and for an open note: only the first words leave, for an administrator's bin.
  Widget _buildLine(bool dense)
  {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: _dateSpan,
          height: _rowHeight,
          child: Align(alignment: Alignment.centerLeft, child: NoteDate(_note, marked: widget.marked)),
        ),
        const SizedBox(width: _dateGap),
        SizedBox(
          width: _authorSpan,
          height: _rowHeight,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _note.authorName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: noteAuthorStyle.copyWith(fontSize: 13, height: 1.2),
            ),
          ),
        ),
        const SizedBox(width: _authorGap),
        if (_managed) _buildSubject(),
        Expanded(
          child: SizedBox(
            height: _rowHeight,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                if (_worded && !_fold.isCompleted)
                  Padding(
                    padding: EdgeInsets.only(left: _managed ? _wordsGap : 0),
                    child: FadeTransition(opacity: _leaving, child: _buildFirstWords(dense)),
                  ),
                if (_managed && !_fold.isDismissed)
                  Padding(
                    padding: const EdgeInsets.only(left: _binGap),
                    // Far from the arrow, beside what tells whose note it is.
                    child: FadeTransition(opacity: _showing, child: _Tool.delete(onTap: widget.onDelete!)),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInLine(bool dense)
  {
    return Padding(
      padding: EdgeInsets.only(bottom: widget.last ? 6 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildLine(dense),
          if (!_fold.isDismissed) ...[
            const SizedBox(height: 3),
            FadeTransition(opacity: _showing, child: _buildWords(dense)),
          ],
        ],
      ),
    );
  }

  // Where the line has no room for it all; the date stays where it is, whether the note is a row or whole.
  Widget _buildWhole(double tightDate, bool dense)
  {
    final Widget date = NoteDate(_note, marked: widget.marked);
    final Widget author = Text(
      _note.authorName,
      maxLines: _tight ? 1 : null,
      overflow: _tight ? TextOverflow.ellipsis : null,
      style: noteAuthorStyle,
    );
    final bool shown = !_fold.isDismissed;

    final Widget who = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_tight) ...[
          SizedBox(
            width: tightDate,
            child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: date),
          ),
          SizedBox(width: tightDate, child: author),
        ]
        else
          date,
        if (shown)
          FadeTransition(
            opacity: _showing,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!_tight) author,
                if (_managed)
                  Row(
                    children: [
                      Flexible(child: NoteSubjectChip(_subjects, maxLines: 3)),
                      const SizedBox(width: _binGap),
                      _Tool.delete(onTap: widget.onDelete!),
                    ],
                  ),
              ],
            ),
          ),
      ],
    );
    final Widget? words = shown ? FadeTransition(opacity: _showing, child: _buildWords(dense)) : null;

    return Padding(
      padding: EdgeInsets.only(top: _dateTop, bottom: widget.last ? 6 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          who,
          if (words != null) ...[const SizedBox(height: 8), words],
        ],
      ),
    );
  }

  // What a row says beside the date.
  Widget _buildRow()
  {
    final Widget subject = NoteSubjectChip(_subjects);

    if (_tight)
    {
      return Align(alignment: Alignment.centerLeft, child: _managed ? subject : null);
    }

    return Row(
      children: [
        SizedBox(
          width: _narrowAuthorWidth,
          child: Text(
            _note.authorName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: noteAuthorStyle.copyWith(fontSize: 13),
          ),
        ),
        const SizedBox(width: _authorGap),
        Flexible(child: subject),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final bool dense = AppPageDensity.of(context);
    final double rowHeight = _tight ? _tightRowHeight : _rowHeight;

    // An administrator's narrow row is half the date's, half the subject's.
    final double tightDate = _managed ? (_room - _toolGap) / 2 : _room;

    return Stack(
      fit: StackFit.passthrough,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: _dotColumn + _dotGap, right: _toolGap + _toolSize),
          child: AnimatedBuilder(
            animation: _fold,
            builder: (context, child) => FoldingBox(
              folded: rowHeight,
              open: _roomCurve.transform(_fold.value),
              child: child,
            ),
            child: _inLine
                ? _buildInLine(dense)
                : Stack(
                    fit: StackFit.passthrough,
                    children: [
                      _buildWhole(tightDate, dense),
                      if (!_fold.isCompleted)
                        Positioned(
                          top: 0,
                          left: _tight ? tightDate + _toolGap : _dateSpan + _dateGap,
                          right: 0,
                          height: rowHeight,
                          child: IgnorePointer(child: FadeTransition(opacity: _leaving, child: _buildRow())),
                        ),
                    ],
                  ),
          ),
        ),
        Positioned(top: 0, bottom: 0, left: 0, width: _dotColumn, child: _buildDot()),
        // The only way in and out, in the same place either way: it stays under the pointer.
        Positioned(
          top: (_rowHeight - _toolSize) / 2,
          right: 0,
          child: _Tool(
            icon: Icons.expand_more_rounded,
            color: AppTheme.trialMutedText,
            iconSize: _chevronSize,
            turns: widget.open ? 0.5 : 0,
            onTap: widget.onToggle,
          ),
        ),
      ],
    );
  }
}
