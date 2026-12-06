import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/platform/visual_effects.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/week_range.dart';
import '../../../shared/widgets/app_field_label.dart';
import '../../association/models/ministry_subject_item.dart';
import '../../calendar/widgets/own_lesson_dialog.dart' show studentCertificationsOf;
import '../../people/models/person_item.dart';
import '../../people/models/school_enrollment_item.dart';
import '../models/booking_summary_item.dart';
import '../utils/booking_wizard_strings.dart' show kDurationLabel, kLessonKindLabel, kTeacherNotesLabel, preferredTeachersLabel;
import 'band_note_parts.dart';
import 'booking_fields_section.dart';
import 'subject_request_tile.dart';

// The pointer held this long on a card or a lesson, without moving, opens its details.
const Duration kRequestDetailsWait = Duration(milliseconds: 1500);

const double _width = 380;
const double _gap = 12;
const double _margin = 8;

// Movement smaller than this still counts as holding still.
const double _stillness = 4;

// From the card to the details: long enough to cross the gap between them.
const Duration _leaveGrace = Duration(milliseconds: 180);

// A fade out that has not ended by then (its ticker muted) ends at once.
const Duration _fadeLimit = Duration(milliseconds: 400);

const String _empty = '—';

// The pupil's school above the fields of the day page's request details, with its labels;
// the card already says whose and when. A lesson holds one pupil and one discipline.
class CalendarRequestDetails extends StatelessWidget
{
  final BookingSummaryItem booking;
  final PersonItem? student;
  final List<MinistrySubjectItem> ministrySubjects;
  final Map<String, String> teacherNames;

  // The band's note, first: what the board is told about the whole band.
  final String? note;

  const CalendarRequestDetails({
    super.key,
    required this.booking,
    this.student,
    required this.ministrySubjects,
    this.teacherNames = const {},
    this.note,
  });

  String _said(String? value) => value == null || value.trim().isEmpty ? _empty : value.trim();

  Widget _buildVoice(String label, String value)
  {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppFieldLabel(label),
        const SizedBox(height: 4),
        Text(
          value,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            height: 1.4,
            color: value == _empty ? AppTheme.trialMutedText : AppTheme.trialInk,
          ),
        ),
      ],
    );
  }

  Widget _buildPair(Widget first, Widget second)
  {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: first),
        const SizedBox(width: 22),
        Expanded(child: second),
      ],
    );
  }

  // One voice per row: school, programme and certifications run long.
  List<Widget> _buildStudent(PersonItem student)
  {
    final String? program = student.studyProgram;

    return [
      _buildVoice(tr('Scuola', 'School'), _said(student.schoolName)),
      const SizedBox(height: 14),
      _buildVoice(tr('Percorso di studi', 'Study programme'), _said(program == null ? null : studyProgramNameOnlyOf(program))),
      const SizedBox(height: 14),
      _buildVoice(tr('Classe', 'Class'), _said(student.schoolClass)),
      const SizedBox(height: 14),
      _buildVoice(tr('Certificazioni', 'Certifications'), studentCertificationsOf(student)),
      Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Divider(height: 1, thickness: 1, color: AppTheme.trialLine),
      ),
    ];
  }

  @override
  Widget build(BuildContext context)
  {
    final PersonItem? student = this.student;
    final String preferred = [
      for (final code in booking.preferredTeacherTaxCodes) ?teacherNames[code],
    ].join(', ');

    final String? lone = booking.kind == BookingRequestKind.associationSubject ? booking.associationSubject?.name : null;
    final String subject = lone != null
        ? _empty
        : booking.serviceName ?? ministrySubjectName(ministrySubjects, booking.ministrySubjectId);
    final String? discipline = lone ??
        (booking.serviceName == null
            ? subjectDisciplineName(ministrySubjects, booking.ministrySubjectId, booking.associationSubjects.map((option) => option.id))
            : null);

    return Container(
      width: _width,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(color: Color(0x3D0B3350), blurRadius: 48, offset: Offset(0, 18)),
          BoxShadow(color: Color(0x140B3350), blurRadius: 8, offset: Offset(0, 2)),
        ],
      ),
      // Taller than the window: cut at the bottom, never scrolled.
      child: UnconstrainedBox(
        constrainedAxis: Axis.horizontal,
        alignment: Alignment.topLeft,
        clipBehavior: Clip.hardEdge,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (note case final String note) ...[
              BandNoteWell(note: note),
              const SizedBox(height: 18),
            ],
            if (student != null) ..._buildStudent(student),
            AppEyebrow(tr('Disciplina richiesta', 'Discipline requested')),
            const SizedBox(height: 2),
            Text(
              discipline ?? subject,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                height: 1.3,
                color: AppTheme.trialOceanText,
              ),
            ),
            const SizedBox(height: 14),
            // As the day page: the subject said apart when a discipline is named, a dash when there is none.
            if (discipline != null) ...[
              _buildVoice(tr('Materia', 'Subject'), subject),
              const SizedBox(height: 14),
            ],
            _buildPair(
              _buildVoice(kDurationLabel, formatMinutes(booking.duration)),
              _buildVoice(kLessonKindLabel, _said(bookingTagLabels(booking.tags).join(', '))),
            ),
            const SizedBox(height: 14),
            _buildVoice(tr('Argomento', 'Topic'), _said(booking.topic)),
            const SizedBox(height: 14),
            _buildVoice(preferredTeachersLabel(student?.gender), _said(preferred)),
            const SizedBox(height: 14),
            _buildVoice(kTeacherNotesLabel, _said(booking.notes)),
          ],
        ),
      ),
    );
  }
}

// Places the details beside what opened them where there is room, above it near the bottom of
// the window, below as a last resort; always inside the window.
class _DetailsPlace extends SingleChildLayoutDelegate
{
  final Rect anchor;

  const _DetailsPlace(this.anchor);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints)
  {
    return BoxConstraints.loose(constraints.biggest).deflate(const EdgeInsets.all(_margin));
  }

  @override
  Offset getPositionForChild(Size room, Size child)
  {
    final bool roomLeft = anchor.left - _gap - child.width >= _margin;
    final bool roomRight = anchor.right + _gap + child.width <= room.width - _margin;
    final bool roomAbove = anchor.top - _gap - child.height >= _margin;
    final bool low = anchor.center.dy > room.height * 2 / 3;
    final bool upper = anchor.center.dy < room.height / 2;
    final bool leftHalf = anchor.center.dx < room.width / 2;

    final double alignedX = leftHalf ? anchor.left : anchor.right - child.width;
    final Offset at;

    if (low && roomAbove)
    {
      at = Offset(alignedX, anchor.top - _gap - child.height);
    }
    else if (roomLeft || roomRight)
    {
      final bool left = roomLeft && (!roomRight || !leftHalf);

      at = Offset(
        left ? anchor.left - _gap - child.width : anchor.right + _gap,
        upper ? anchor.top : anchor.bottom - child.height,
      );
    }
    else if (roomAbove)
    {
      at = Offset(alignedX, anchor.top - _gap - child.height);
    }
    else
    {
      at = Offset(alignedX, anchor.bottom + _gap);
    }

    return Offset(
      at.dx.clamp(_margin, math.max(_margin, room.width - _margin - child.width)),
      at.dy.clamp(_margin, math.max(_margin, room.height - _margin - child.height)),
    );
  }

  @override
  bool shouldRelayout(_DetailsPlace oldDelegate) => oldDelegate.anchor != anchor;
}

// Opens [details] beside [child] once the pointer has rested on it for [kRequestDetailsWait];
// leaving both, or pressing to drag, closes them. One at a time on the page.
class CalendarDetailsHover extends StatefulWidget
{
  final WidgetBuilder details;
  final Widget child;

  const CalendarDetailsHover({super.key, required this.details, required this.child});

  @override
  State<CalendarDetailsHover> createState() => _CalendarDetailsHoverState();
}

class _CalendarDetailsHoverState extends State<CalendarDetailsHover> with SingleTickerProviderStateMixin
{
  // The one whose details are open.
  static _CalendarDetailsHoverState? _open;

  final OverlayPortalController _portal = OverlayPortalController();

  final GlobalKey _detailsKey = GlobalKey();

  late final AnimationController _fade;

  Timer? _wait;
  Timer? _grace;
  Timer? _fadeOut;
  Offset? _restingAt;

  // Every pointer event while waiting or open: a missed exit must not leave the details behind.
  bool _following = false;
  Offset? _pointer;

  @override
  void initState()
  {
    super.initState();

    _fade = AnimationController(vsync: this, duration: VisualEffects.plainFade);
  }

  @override
  void dispose()
  {
    _follow(false);
    _wait?.cancel();
    _grace?.cancel();
    _fadeOut?.cancel();

    if (_open == this)
    {
      _open = null;
    }

    _fade.dispose();
    super.dispose();
  }

  void _follow(bool on)
  {
    if (on == _following)
    {
      return;
    }

    _following = on;

    final router = GestureBinding.instance.pointerRouter;

    if (on)
    {
      router.addGlobalRoute(_onPointer);
    }
    else
    {
      router.removeGlobalRoute(_onPointer);
      _pointer = null;
    }
  }

  static Rect? _rectOf(RenderObject? box)
  {
    if (box is! RenderBox || !box.attached || !box.hasSize)
    {
      return null;
    }

    return box.localToGlobal(Offset.zero) & box.size;
  }

  bool _covers(Offset position)
  {
    final Rect? anchor = mounted ? _rectOf(context.findRenderObject()) : null;
    final Rect? details = _rectOf(_detailsKey.currentContext?.findRenderObject());

    return (anchor?.contains(position) ?? false) || (details?.contains(position) ?? false);
  }

  void _onPointer(PointerEvent event)
  {
    if (event is PointerRemovedEvent)
    {
      _leave();

      return;
    }

    if (event is! PointerHoverEvent && event is! PointerMoveEvent)
    {
      return;
    }

    _pointer = event.position;

    // Only ever closes: opening stays with the regions, which know what lies on top.
    if (!_covers(event.position) && !(_grace?.isActive ?? false))
    {
      _leave();
    }
  }

  void _rest(Offset position)
  {
    _grace?.cancel();

    if (_portal.isShowing && !_fade.isAnimating)
    {
      return;
    }

    final Offset? restingAt = _restingAt;

    if (restingAt != null && (position - restingAt).distance <= _stillness)
    {
      return;
    }

    _restingAt = position;
    _wait?.cancel();
    _wait = Timer(kRequestDetailsWait, _show);
    _follow(true);
  }

  void _show()
  {
    final Offset? pointer = _pointer;

    if (!mounted || (pointer != null && !_covers(pointer)))
    {
      _leave();

      return;
    }

    final other = _open;

    if (other != null && other != this)
    {
      other._close();
    }

    _open = this;
    _fadeOut?.cancel();
    _follow(true);
    _portal.show();

    if (VisualEffects.on)
    {
      _fade.forward();
    }
    else
    {
      _fade.value = 1;
    }
  }

  void _leave()
  {
    _wait?.cancel();
    _restingAt = null;

    if (_portal.isShowing)
    {
      _grace?.cancel();
      _grace = Timer(_leaveGrace, _hide);
    }
    else
    {
      _follow(false);
    }
  }

  void _stay() => _grace?.cancel();

  void _hide()
  {
    _wait?.cancel();
    _grace?.cancel();
    _restingAt = null;

    if (!_portal.isShowing)
    {
      _follow(false);

      return;
    }

    if (!VisualEffects.on)
    {
      _close();

      return;
    }

    _fade.reverse().whenComplete(()
    {
      if (mounted && _fade.isDismissed)
      {
        _close();
      }
    });

    _fadeOut?.cancel();
    _fadeOut = Timer(_fadeLimit, ()
    {
      if (mounted && (_fade.status == AnimationStatus.reverse || _fade.isDismissed))
      {
        _close();
      }
    });
  }

  // At once, without fading.
  void _close()
  {
    _wait?.cancel();
    _grace?.cancel();
    _fadeOut?.cancel();
    _restingAt = null;
    _follow(false);

    if (_open == this)
    {
      _open = null;
    }

    if (!mounted)
    {
      return;
    }

    _fade.value = 0;

    if (_portal.isShowing)
    {
      _portal.hide();
    }
  }

  @override
  Widget build(BuildContext context)
  {
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: (context, info) => CustomSingleChildLayout(
        delegate: _DetailsPlace(MatrixUtils.transformRect(info.childPaintTransform, Offset.zero & info.childSize)),
        child: MouseRegion(
          key: _detailsKey,
          onEnter: (_) => _stay(),
          onExit: (_) => _leave(),
          child: FadeTransition(opacity: _fade, child: widget.details(context)),
        ),
      ),
      child: Listener(
        onPointerDown: (_) => _hide(),
        child: MouseRegion(
          onHover: (event) => _rest(event.position),
          onExit: (_) => _leave(),
          child: widget.child,
        ),
      ),
    );
  }
}
