import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/platform/visual_effects.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_message.dart';
import '../../../shared/widgets/app_dialog_footer.dart';
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../models/calendar_generation.dart';

const double _dialogButtonHeight = 52;
const double _dialogButtonFontSize = 14;

const double _dialogWidth = 480;

// Room for its two buttons, each on one line.
const double _pauseWidth = 560;

// The server runs the generation; the window asks how it goes.
class CalendarGenerationCalls
{
  final Future<CalendarGeneration> Function() start;
  final Future<CalendarGeneration> Function(String id) read;

  // A paused generation goes on with the rules that allow more.
  final Future<CalendarGeneration> Function(String id) proceed;
  final Future<CalendarGeneration> Function(String id) cancel;

  // Brings the generated calendar on screen.
  final Future<void> Function() reload;

  const CalendarGenerationCalls({
    required this.start,
    required this.read,
    required this.proceed,
    required this.cancel,
    required this.reload,
  });
}

// How a generation ended: generated, failed with its reason, or neither when cancelled.
class CalendarGenerationEnd
{
  final bool generated;
  final String? failure;

  // Ways to a calendar where none exists, each a few steps.
  final List<List<RemedyStep>> remedies;

  // Stopped to ask whether to go on: not an end yet.
  final CalendarGeneration? _paused;

  const CalendarGenerationEnd.generated()
      : generated = true,
        failure = null,
        remedies = const [],
        _paused = null;

  const CalendarGenerationEnd.cancelled()
      : generated = false,
        failure = null,
        remedies = const [],
        _paused = null;

  const CalendarGenerationEnd.failed(String this.failure, {this.remedies = const []})
      : generated = false,
        _paused = null;

  const CalendarGenerationEnd._paused(CalendarGeneration this._paused)
      : generated = false,
        failure = null,
        remedies = const [];
}

String _unexplainedFailure() => tr('La generazione non è riuscita.', 'The generation failed.');

// Closes by itself when the generation ends. Each time the generation stops to ask whether to go
// on, a window asks it in its place.
Future<CalendarGenerationEnd?> showCalendarGeneration({
  required BuildContext context,
  required CalendarGenerationCalls calls,
}) async
{
  CalendarGeneration? paused;

  while (true)
  {
    final resumed = paused;
    final end = await showBlurredDialog<CalendarGenerationEnd>(
      context: context,
      barrierLabel: 'CalendarGeneration',
      builder: (_) => _GenerationDialog(calls: calls, resumed: resumed),
    );

    paused = end?._paused;

    if (paused == null)
    {
      return end;
    }

    final bool proceeds = context.mounted && await _showPause(context: context, generation: paused);

    if (!proceeds || !context.mounted)
    {
      // Best effort: left paused, the server forgets it by itself.
      unawaited(calls.cancel(paused.id).then<void>((_) {}, onError: (Object _) {}));

      return const CalendarGenerationEnd.cancelled();
    }

    await blurredDialogsGone();

    if (!context.mounted)
    {
      unawaited(calls.cancel(paused.id).then<void>((_) {}, onError: (Object _) {}));

      return const CalendarGenerationEnd.cancelled();
    }
  }
}

TextStyle _font(double size, FontWeight weight, Color color, {double height = 1.45})
{
  return GoogleFonts.plusJakartaSans(fontSize: size, fontWeight: weight, height: height, color: color);
}

// Figures all of a width: a time that changes does not move.
TextStyle _digits(double size, FontWeight weight, Color color)
{
  return _font(size, weight, color, height: 1.1).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

String _modeSaid(String mode) => mode == 'online' ? 'online' : tr('in presenza', 'in person');

// What to do, the person and the discipline in bold; hours follow in chips.
List<InlineSpan> _stepSaid(RemedyStep step)
{
  final TextStyle bold = _font(14.5, FontWeight.w700, AppTheme.trialInk);
  final TextSpan person = TextSpan(text: step.person, style: bold);

  return switch (step.kind)
  {
    RemedyKind.grant => [
        TextSpan(text: tr('Permettere a ', 'Allow ')),
        person,
        TextSpan(text: tr(' di svolgere ', ' to teach ')),
        TextSpan(text: step.subject ?? '', style: bold),
      ],
    RemedyKind.hours => [
        TextSpan(text: tr('Estendere la disponibilità di ', 'Extend the availability of ')),
        person,
      ],
    RemedyKind.call => [
        TextSpan(text: tr('Convocare ', 'Call in ')),
        person,
        TextSpan(text: ' ${_modeSaid(step.mode ?? 'presence')}'),
      ],
    RemedyKind.window => [
        TextSpan(text: tr("Cambiare l'orario di presenza di ", 'Change the attendance hours of ')),
        person,
      ],
  };
}

IconData _stepIcon(RemedyKind kind)
{
  return switch (kind)
  {
    RemedyKind.grant => Icons.school_rounded,
    RemedyKind.hours => Icons.more_time_rounded,
    RemedyKind.call => Icons.person_add_rounded,
    RemedyKind.window => Icons.schedule_rounded,
  };
}

Widget _hoursChip(String hours)
{
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: AppTheme.trialPaper, borderRadius: BorderRadius.circular(99)),
    child: Text(hours, style: _digits(13.5, FontWeight.w700, AppTheme.trialOceanText)),
  );
}

Widget _remedyStep(RemedyStep step)
{
  final String? mode = step.kind == RemedyKind.call ? null : step.mode;
  final TextStyle quiet = _font(13, FontWeight.w500, AppTheme.trialMutedText, height: 1.3);

  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: AppTheme.trialPaper, shape: BoxShape.circle),
          child: Icon(_stepIcon(step.kind), size: 18, color: AppTheme.trialTealDeepText),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text.rich(
                  TextSpan(children: _stepSaid(step)),
                  style: _font(14.5, FontWeight.w500, AppTheme.trialInk),
                ),
                if (step.hours.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final hours in step.hours) _hoursChip(hours),
                      if (mode != null) Text(_modeSaid(mode), style: quiet),
                      if (step.before.isNotEmpty) Text(tr('invece di', 'instead of'), style: quiet),
                      for (final hours in step.before)
                        Text(
                          hours,
                          style: _digits(13, FontWeight.w600, AppTheme.trialMutedText).copyWith(
                            decoration: TextDecoration.lineThrough,
                            decorationColor: AppTheme.trialMutedText,
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

// Between two ways to a calendar.
Widget _or()
{
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Expanded(child: Container(height: 1, color: AppTheme.trialLine)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(tr('oppure', 'or'), style: _font(13, FontWeight.w700, AppTheme.trialMutedText, height: 1.3)),
        ),
        Expanded(child: Container(height: 1, color: AppTheme.trialLine)),
      ],
    ),
  );
}

Widget _remedies(List<List<RemedyStep>> ways)
{
  return AppDialogPill(
    expand: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.tips_and_updates_outlined, size: 20, color: AppTheme.trialTealDeepText),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                ways.length == 1
                    ? tr('Sarebbe possibile in questo modo', 'It would be possible this way')
                    : tr('Sarebbe possibile in uno di questi modi', 'It would be possible in one of these ways'),
                style: _font(15, FontWeight.w800, AppTheme.trialOceanText, height: 1.35),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (var way = 0; way < ways.length; way++) ...[
          if (way > 0) _or(),
          for (final step in ways[way]) _remedyStep(step),
        ],
      ],
    ),
  );
}

Widget _noted({required IconData icon, required Color color, required String sentence})
{
  return AppDialogPill(
    expand: true,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            sentence,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 15,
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

// True to go on with the rules that allow more.
Future<bool> _showPause({
  required BuildContext context,
  required CalendarGeneration generation,
}) async
{
  // The window before is still leaving: its last frames would stay under this one's blur.
  await blurredDialogsGone();

  if (!context.mounted)
  {
    return false;
  }

  final reason = generation.reason;
  final prospect = generation.prospect;

  final proceeds = await showBlurredDialog<bool>(
    context: context,
    barrierLabel: 'CalendarGenerationPause',
    builder: (dialogContext) => AppDialogStack(
      eyebrow: tr('Generazione automatica', 'Automatic generation'),
      title: tr('Generazione in pausa', 'Generation paused'),
      showClose: false,
      maxWidth: _pauseWidth,
      footer: AppDialogFooter(
        maxWidth: _pauseWidth,
        secondary: AppGradientButton(
          label: tr('ANNULLA', 'CANCEL'),
          icon: Icons.close_rounded,
          gradient: AppTheme.dismissGradient,
          accent: AppTheme.dismissAccent,
          height: _dialogButtonHeight,
          fontSize: _dialogButtonFontSize,
          onPressed: () => Navigator.pop(dialogContext, false),
        ),
        primary: AppGradientButton(
          label: tr('PROSEGUI', 'CONTINUE'),
          icon: Icons.arrow_forward_rounded,
          height: _dialogButtonHeight,
          fontSize: _dialogButtonFontSize,
          onPressed: () => Navigator.pop(dialogContext, true),
        ),
      ),
      children: [
        if (reason != null)
          _noted(icon: Icons.pause_circle_outline_rounded, color: AppTheme.trialOceanText, sentence: reason),
        if (generation.remedies.isNotEmpty) _remedies(generation.remedies),
        if (prospect != null)
          _noted(icon: Icons.arrow_forward_rounded, color: AppTheme.trialOceanText, sentence: prospect),
      ],
    ),
  );

  return proceeds ?? false;
}

Future<void> showCalendarGenerationFailure({
  required BuildContext context,
  required String reason,
  List<List<RemedyStep>> remedies = const [],
}) async
{
  // The window before is still leaving: its last frames would stay under this one's blur.
  await blurredDialogsGone();

  if (!context.mounted)
  {
    return;
  }

  await showBlurredDialog<void>(
    context: context,
    barrierLabel: 'CalendarGenerationFailure',
    builder: (dialogContext) => AppDialogStack(
      eyebrow: tr('Generazione automatica', 'Automatic generation'),
      title: tr('Generazione non riuscita', 'Generation failed'),
      showClose: false,
      // The remedies' rows want the room of the pause.
      maxWidth: remedies.isEmpty ? _dialogWidth : _pauseWidth,
      footer: AppDialogFooter.single(
        AppGradientButton(
          label: tr('CHIUDI', 'CLOSE'),
          icon: Icons.close_rounded,
          gradient: AppTheme.dismissGradient,
          accent: AppTheme.dismissAccent,
          height: _dialogButtonHeight,
          fontSize: _dialogButtonFontSize,
          onPressed: () => Navigator.pop(dialogContext),
        ),
      ),
      children: [
        _noted(icon: Icons.error_outline_rounded, color: AppTheme.trialDangerText, sentence: reason),
        if (remedies.isNotEmpty) _remedies(remedies),
      ],
    ),
  );
}

// A title followed by three dots that light up one after the other, still when effects are off. Only
// the dots are drawn again, and only while the window is open.
class _RunningTitle extends StatefulWidget
{
  final String text;
  final TextStyle style;

  const _RunningTitle({required this.text, required this.style});

  @override
  State<_RunningTitle> createState() => _RunningTitleState();
}

class _RunningTitleState extends State<_RunningTitle> with TickerProviderStateMixin
{
  static const Duration _cycle = Duration(milliseconds: 1500);

  static const int _dots = 3;

  // Each dot this share of the cycle behind the one before.
  static const double _behind = 1 / 6;

  // Lit over this share of the cycle, then dim until its turn comes again.
  static const double _lit = 0.7;
  static const double _dim = 0.2;

  AnimationController? _breath;

  @override
  void didChangeDependencies()
  {
    super.didChangeDependencies();

    final bool moving = VisualEffects.of(context);

    if (moving == (_breath != null))
    {
      return;
    }

    _breath?.dispose();
    _breath = moving ? (AnimationController(vsync: this, duration: _cycle)..repeat()) : null;
  }

  @override
  void dispose()
  {
    _breath?.dispose();
    super.dispose();
  }

  double _alpha(double time, int dot)
  {
    final double at = (time - dot * _behind) % 1;

    if (at >= _lit)
    {
      return _dim;
    }

    final double half = _lit / 2;
    final double rise = at < half ? at / half : (_lit - at) / half;

    return _dim + (1 - _dim) * Curves.easeInOut.transform(rise);
  }

  Widget _title(double? time)
  {
    final Color colour = widget.style.color ?? AppTheme.trialOceanText;

    return Text.rich(
      TextSpan(
        text: widget.text,
        children: [
          for (var dot = 0; dot < _dots; dot++)
            TextSpan(
              text: '.',
              style: time == null ? null : TextStyle(color: colour.withValues(alpha: colour.a * _alpha(time, dot))),
            ),
        ],
      ),
      maxLines: 1,
      softWrap: false,
      style: widget.style,
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final AnimationController? breath = _breath;

    // Without effects the three stand still.
    if (breath == null)
    {
      return _title(null);
    }

    return RepaintBoundary(
      child: AnimatedBuilder(animation: breath, builder: (context, _) => _title(breath.value)),
    );
  }
}

String _elapsedSaid(Duration elapsed)
{
  final int seconds = elapsed.inSeconds;

  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class _RingPainter extends CustomPainter
{
  static const double _stroke = 7;

  final double share;
  final Color track;
  final List<Color> colours;

  const _RingPainter({required this.share, required this.track, required this.colours});

  @override
  void paint(Canvas canvas, Size size)
  {
    final Rect rect = (Offset.zero & size).deflate(_stroke / 2);

    canvas.drawCircle(
      rect.center,
      rect.width / 2,
      Paint()
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke,
    );

    if (share <= 0)
    {
      return;
    }

    final double sweep = 2 * math.pi * share;

    // The round caps reach past both ends of the arc: the colours start and end with them, or the cap
    // at the start would take the last colour. Measured at the inner edge, a pixel to spare.
    final double cap = (_stroke / 2 + 1) / (rect.width / 2 - _stroke / 2);
    final double start = -math.pi / 2 - cap;

    canvas.drawArc(
      rect,
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..shader = SweepGradient(
          colors: colours,
          endAngle: math.min(2 * math.pi, sweep + 2 * cap),
          transform: GradientRotation(start),
        ).createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = _stroke,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.share != share || old.track != track || old.colours != colours;
}

// The time since the window opened, inside a ring that fills up to the solver's limit. Once a second.
class _Clock extends StatefulWidget
{
  final int seconds;

  const _Clock({required this.seconds});

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock>
{
  static const double _size = 96;

  final Stopwatch _watch = Stopwatch()..start();
  late final Timer _tick;

  @override
  void initState()
  {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose()
  {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context)
  {
    final Duration elapsed = _watch.elapsed;
    final double share = widget.seconds <= 0 ? 1 : math.min(1, elapsed.inSeconds / widget.seconds);

    return RepaintBoundary(
      child: SizedBox(
        width: _size,
        height: _size,
        child: CustomPaint(
          painter: _RingPainter(
            share: share,
            track: AppTheme.trialLine,
            colours: [AppTheme.trialTealDeep, AppTheme.trialTurquoise],
          ),
          child: Center(
            child: Text(_elapsedSaid(elapsed), style: _digits(22, FontWeight.w800, AppTheme.trialOceanText)),
          ),
        ),
      ),
    );
  }
}

// Every step there is a sentence for; null is reading what there is.
const List<String?> _runningSteps = [
  null,
  'teachers',
  'unwanted',
  'gaps',
  'together',
  'split',
  'matching',
  'paid',
  'balance',
  'remedies',
  'writing',
];

String _runningStepSaid(String? step)
{
  return switch (step)
  {
    'teachers' => tr('Sto scegliendo quali docenti convocare', 'Choosing which teachers to call in'),
    'unwanted' => tr('Sto evitando i docenti non graditi', 'Avoiding teachers students would rather not have'),
    'gaps' => tr("Sto riducendo i buchi d'orario dei docenti", "Cutting gaps in teachers' timetables"),
    'together' => tr('Sto riducendo le sovrapposizioni', 'Cutting overlaps'),
    'split' => tr('Sto evitando di spezzare le lezioni', 'Avoiding splitting lessons'),
    'matching' => tr(
        'Sto abbinando ogni studente al docente più adatto',
        'Matching each student with the best teacher',
      ),
    'paid' => tr('Sto contenendo le ore dei docenti retribuiti', "Keeping paid teachers' hours down"),
    'balance' => tr('Sto bilanciando le ore tra i docenti', 'Balancing hours among teachers'),
    'remedies' => tr('Sto cercando soluzioni alternative', 'Looking for alternative solutions'),
    'writing' => tr('Sto scrivendo le lezioni nel calendario', 'Writing the lessons into the calendar'),
    _ => tr('Sto leggendo prenotazioni e disponibilità', 'Reading bookings and availability'),
  };
}

// What the solver is at. A sentence stays a while before the next takes its place, so quick steps do
// not flicker.
class _StepLine extends StatefulWidget
{
  final String? step;

  const _StepLine({required this.step});

  @override
  State<_StepLine> createState() => _StepLineState();
}

class _StepLineState extends State<_StepLine>
{
  static const Duration _hold = Duration(seconds: 2);
  static const Duration _fade = Duration(milliseconds: 220);

  late String? _shown = widget.step;

  // While it runs, the sentence shown stays.
  Timer? _held;

  @override
  void initState()
  {
    super.initState();
    _holdOn();
  }

  @override
  void didUpdateWidget(_StepLine old)
  {
    super.didUpdateWidget(old);
    _offer();
  }

  @override
  void dispose()
  {
    _held?.cancel();
    super.dispose();
  }

  void _holdOn()
  {
    _held = Timer(_hold, ()
    {
      _held = null;

      if (mounted)
      {
        _offer();
      }
    });
  }

  // The latest step, once the one shown has had its time.
  void _offer()
  {
    if (widget.step == _shown || _held != null)
    {
      return;
    }

    setState(() => _shown = widget.step);
    _holdOn();
  }

  // The height of the longest sentence at this width, so the words above and the ring beside stay put
  // whether the one shown takes one line or more.
  double _room(BuildContext context, TextStyle style, double width)
  {
    final TextStyle said = DefaultTextStyle.of(context).style.merge(style);
    double tallest = 0;

    for (final String? step in _runningSteps)
    {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: _runningStepSaid(step), style: said),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: width);

      tallest = math.max(tallest, painter.height);
      painter.dispose();
    }

    return tallest;
  }

  @override
  Widget build(BuildContext context)
  {
    final String? shown = _shown;
    final TextStyle style = _font(16, FontWeight.w700, AppTheme.trialOceanText, height: 1.4);

    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        height: _room(context, style, constraints.maxWidth),
        child: AnimatedSwitcher(
          duration: VisualEffects.of(context) ? _fade : Duration.zero,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topLeft,
            children: [...previous, ?current],
          ),
          child: Text(_runningStepSaid(shown), key: ValueKey(shown), style: style),
        ),
      ),
    );
  }
}

String _limitSaid(int seconds)
{
  final int minutes = math.max(1, (seconds / 60).round());

  return minutes == 1
      ? tr('La creazione può durare fino a 1 minuto.', 'Generation can take up to 1 minute.')
      : tr('La creazione può durare fino a $minutes minuti.', 'Generation can take up to $minutes minutes.');
}

// How long it may take, how long it has taken, what it is at.
Widget _progress({required int seconds, required String? step})
{
  return AppDialogPill(
    expand: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.hourglass_top_rounded, size: 18, color: AppTheme.trialMutedText),
            const SizedBox(width: 8),
            Expanded(
              child: Text(_limitSaid(seconds), style: _font(14, FontWeight.w500, AppTheme.trialMutedText, height: 1.4)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Container(height: 1, color: AppTheme.trialLine),
        const SizedBox(height: 20),
        Row(
          children: [
            _Clock(seconds: seconds),
            const SizedBox(width: 22),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tr('In questo momento', 'Right now').toUpperCase(),
                    style: _font(11.5, FontWeight.w800, AppTheme.trialMutedText, height: 1.3)
                        .copyWith(letterSpacing: 1.1),
                  ),
                  const SizedBox(height: 6),
                  _StepLine(step: step),
                ],
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _GenerationDialog extends StatefulWidget
{
  final CalendarGenerationCalls calls;

  // The paused generation to go on with, in place of a new one.
  final CalendarGeneration? resumed;

  const _GenerationDialog({required this.calls, this.resumed});

  @override
  State<_GenerationDialog> createState() => _GenerationDialogState();
}

class _GenerationDialogState extends State<_GenerationDialog>
{
  static const Duration _every = Duration(seconds: 1);

  // Answers missed in a row before the window gives up: the server goes on without it, so it is told to stop.
  static const int _patience = 8;

  String? _id;
  Timer? _timer;

  // What the solver is at, and the time it is given.
  String? _step;
  late int _seconds = widget.resumed?.seconds ?? CalendarGeneration.defaultSeconds;
  bool _isAsking = false;
  bool _isCancelling = false;
  bool _hasEnded = false;
  int _missed = 0;

  @override
  void initState()
  {
    super.initState();
    _id = widget.resumed?.id;
    unawaited(_start());
  }

  @override
  void dispose()
  {
    _timer?.cancel();

    final id = _id;

    // Left without an end: nothing of it must reach the calendar.
    if (!_hasEnded && id != null)
    {
      unawaited(widget.calls.cancel(id).then<void>((_) {}, onError: (Object _) {}));
    }

    super.dispose();
  }

  Future<void> _start() async
  {
    final resumed = widget.resumed;

    try
    {
      final generation = resumed == null ? await widget.calls.start() : await widget.calls.proceed(resumed.id);

      _id = generation.id;

      if (!mounted)
      {
        return;
      }

      if (_isCancelling)
      {
        await _askToCancel(generation.id);

        return;
      }

      await _take(generation);
    }
    catch (e)
    {
      // Refused to go on: it must not stay there waiting for an answer.
      if (resumed != null)
      {
        unawaited(widget.calls.cancel(resumed.id).then<void>((_) {}, onError: (Object _) {}));
      }

      _end(CalendarGenerationEnd.failed(readableApiError(e)));
    }
  }

  Future<void> _take(CalendarGeneration generation) async
  {
    if (_hasEnded)
    {
      return;
    }

    switch (generation.state)
    {
      case CalendarGenerationState.running:
        _timer ??= Timer.periodic(_every, (_) => unawaited(_ask()));

        if (generation.step != _step || generation.seconds != _seconds)
        {
          setState(()
          {
            _step = generation.step;
            _seconds = generation.seconds;
          });
        }

      case CalendarGenerationState.paused:
        _end(CalendarGenerationEnd._paused(generation));

      case CalendarGenerationState.done:
        _timer?.cancel();
        await widget.calls.reload();
        _end(const CalendarGenerationEnd.generated());

      case CalendarGenerationState.failed:
        _end(
          CalendarGenerationEnd.failed(
            generation.reason ?? _unexplainedFailure(),
            remedies: generation.remedies,
          ),
        );

      case CalendarGenerationState.cancelled:
        _end(
          _isCancelling ? const CalendarGenerationEnd.cancelled() : CalendarGenerationEnd.failed(_unexplainedFailure()),
        );
    }
  }

  Future<void> _ask() async
  {
    final id = _id;

    if (id == null || _isAsking || _isCancelling || _hasEnded)
    {
      return;
    }

    _isAsking = true;

    try
    {
      final generation = await widget.calls.read(id);

      _missed = 0;

      if (mounted && !_isCancelling)
      {
        await _take(generation);
      }
    }
    catch (e)
    {
      // No answer: asked again at the next tick, a few times.
      if (isConnectionFailure(e))
      {
        _missed += 1;
      }

      if (!isConnectionFailure(e) || _missed >= _patience)
      {
        // Best effort: nothing of a generation called failed must reach the calendar.
        unawaited(widget.calls.cancel(id).then<void>((_) {}, onError: (Object _) {}));
        _end(CalendarGenerationEnd.failed(readableApiError(e)));
      }
    }
    finally
    {
      _isAsking = false;
    }
  }

  Future<void> _cancel() async
  {
    if (_isCancelling || _hasEnded)
    {
      return;
    }

    setState(() => _isCancelling = true);
    _timer?.cancel();

    final id = _id;

    // Still starting: _start cancels it as soon as it has a name.
    if (id != null)
    {
      await _askToCancel(id);
    }
  }

  Future<void> _askToCancel(String id) async
  {
    try
    {
      final generation = await widget.calls.cancel(id);

      if (mounted)
      {
        await _take(generation);
      }
    }
    catch (e)
    {
      _end(CalendarGenerationEnd.failed(readableApiError(e)));
    }
  }

  void _end(CalendarGenerationEnd end)
  {
    if (_hasEnded || !mounted)
    {
      return;
    }

    _hasEnded = true;
    _timer?.cancel();
    Navigator.pop(context, end);
  }

  @override
  Widget build(BuildContext context)
  {
    return AppDialogStack(
      eyebrow: tr('Generazione automatica', 'Automatic generation'),
      titleBuilder: (style) => _RunningTitle(
        text: tr('Generazione in corso', 'Generation in progress'),
        style: style,
      ),
      showClose: false,
      maxWidth: _dialogWidth,
      footer: AppDialogFooter.single(
        AppGradientButton(
          label: tr('ANNULLA', 'CANCEL'),
          icon: Icons.close_rounded,
          gradient: AppTheme.dismissGradient,
          accent: AppTheme.dismissAccent,
          busy: _isCancelling,
          height: _dialogButtonHeight,
          fontSize: _dialogButtonFontSize,
          onPressed: _cancel,
        ),
      ),
      children: [_progress(seconds: _seconds, step: _step)],
    );
  }
}
