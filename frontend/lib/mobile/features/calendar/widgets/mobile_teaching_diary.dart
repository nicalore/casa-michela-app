import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../features/association/notices/notice_message_view.dart' show noticeTextStyle;
import '../../../../features/people/models/student_note_item.dart';
import '../../../../features/people/models/teaching_diary.dart';
import '../../../../features/people/utils/student_notes_strings.dart';
import '../../../../features/people/utils/unread_notes.dart';
import '../../../../features/people/widgets/teaching_diary_view.dart' show BoardNotes, NoteDate;
import '../../../../shared/widgets/unfolding_parts.dart';
import '../../../shared/widgets/mobile_sheet.dart';

const double _cardGap = 12;
const double _partGap = 14;
const double _chevronSize = 26;
const Duration _turn = Duration(milliseconds: 260);

const EdgeInsets _cardPadding = EdgeInsets.fromLTRB(16, 12, 16, 12);

// One per part, so the eye finds them on a narrow screen.
const List<IconData> _partIcons = [
  Icons.menu_book_rounded,
  Icons.checklist_rounded,
  Icons.report_problem_outlined,
];

TextStyle get _dateStyle => GoogleFonts.plusJakartaSans(
  fontSize: 16.5,
  fontWeight: FontWeight.w800,
  color: AppTheme.trialOceanText,
);

TextStyle get _authorStyle => GoogleFonts.plusJakartaSans(
  fontSize: 13.5,
  fontWeight: FontWeight.w600,
  color: AppTheme.trialMutedText,
);

TextStyle get _partStyle => GoogleFonts.plusJakartaSans(
  fontSize: 14.5,
  fontWeight: FontWeight.w800,
  height: 1.3,
  color: AppTheme.trialTealDeepText,
);

TextStyle get _bodyStyle => noticeTextStyle(fontSize: 16, height: 1.45);

// The Board's notes, then the lessons': the latest open, the others at a touch.
class MobileTeachingDiary extends StatefulWidget
{
  final String taxCode;
  final TeachingDiary diary;
  final UnreadNotes unread;

  const MobileTeachingDiary({super.key, required this.taxCode, required this.diary, required this.unread});

  @override
  State<MobileTeachingDiary> createState() => _MobileTeachingDiaryState();
}

class _MobileTeachingDiaryState extends State<MobileTeachingDiary>
{
  late final Set<int> _open = {?widget.diary.lessons.firstOrNull?.id};

  @override
  void initState()
  {
    super.initState();

    widget.unread
      ..show(StudentNoteKind.technical, widget.diary.board)
      ..show(StudentNoteKind.teacher, widget.diary.lessons.take(1));
  }

  void _toggle(StudentNoteItem note)
  {
    widget.unread.open(StudentNoteKind.teacher, note);
    setState(() => _open.remove(note.id) || _open.add(note.id));
  }

  @override
  Widget build(BuildContext context)
  {
    final TeachingDiary diary = widget.diary;

    return ListenableBuilder(
      listenable: widget.unread,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (diary.board.isNotEmpty)
            BoardNotes(taxCode: widget.taxCode, notes: diary.board, unread: widget.unread, phone: true),
          for (final (index, note) in diary.lessons.indexed)
            Padding(
              padding: EdgeInsets.only(top: index == 0 && diary.board.isEmpty ? 0 : _cardGap),
              child: _NoteCard(
                note: note,
                open: _open.contains(note.id),
                marked: widget.unread.isMarked(StudentNoteKind.teacher, note),
                onTap: () => _toggle(note),
              ),
            ),
        ],
      ),
    );
  }
}

class _NoteCard extends StatelessWidget
{
  final StudentNoteItem note;
  final bool open;
  final bool marked;
  final VoidCallback onTap;

  const _NoteCard({required this.note, required this.open, required this.marked, required this.onTap});

  Widget _buildHead()
  {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NoteDate(note, marked: marked, style: _dateStyle),
              const SizedBox(height: 1),
              Text(note.authorName, style: _authorStyle),
            ],
          ),
        ),
        const SizedBox(width: 10),
        AnimatedRotation(
          turns: open ? 0.5 : 0,
          duration: _turn,
          curve: Curves.easeOutCubic,
          child: Icon(
            Icons.expand_more_rounded,
            size: _chevronSize,
            color: AppTheme.trialInk.withValues(alpha: 0.4),
          ),
        ),
      ],
    );
  }

  Widget _buildPart(int index, String text)
  {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(_partIcons[index], size: 17, color: AppTheme.trialTealDeepText),
            ),
            const SizedBox(width: 7),
            Expanded(child: Text(kDiaryParts[index], style: _partStyle)),
          ],
        ),
        const SizedBox(height: 3),
        Text(text, style: _bodyStyle),
      ],
    );
  }

  Widget _buildWords()
  {
    final List<Widget> parts = note.hasParts
        ? [for (final (index, part) in note.parts.indexed) if (part != null) _buildPart(index, part)]
        : [Text(note.text, style: _bodyStyle)];

    return Padding(
      padding: EdgeInsets.fromLTRB(_cardPadding.left, 0, _cardPadding.right, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(height: 1, color: AppTheme.trialInk.withValues(alpha: 0.09)),
          for (final (index, part) in parts.indexed)
            Padding(padding: EdgeInsets.only(top: index == 0 ? 11 : _partGap), child: part),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    return UnfoldingGroup(
      open: open,
      child: MobileSheetCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: open,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: Padding(padding: _cardPadding, child: _buildHead()),
              ),
            ),
            UnfoldingPart(child: _buildWords()),
          ],
        ),
      ),
    );
  }
}
