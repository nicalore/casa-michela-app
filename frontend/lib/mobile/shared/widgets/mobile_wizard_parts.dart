import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_colours.dart';
import '../../../features/lessons/utils/booking_window.dart';
import '../../../shared/widgets/unfolding_parts.dart';
import '../../../shared/widgets/whole_words.dart';
import '../mobile_line_breaks.dart';
import '../mobile_palette.dart';
import 'mobile_back_button.dart';
import 'mobile_height_reporter.dart';
import 'mobile_notice.dart';
import 'mobile_sheet.dart';

const double _dotWidth = 14;
const double _dotCurrentWidth = 30;
const double _dotHeight = 5;
const double _dotGap = 6;

// How far a swipe pulls past a refused step, as a share of the page, and how stiffly.
const double _pullRoom = 0.1;
const double _pullGive = 0.5;

class MobileWizardDots extends StatelessWidget
{
  final int count;
  final PageController position;
  final int fallback;

  const MobileWizardDots({
    super.key,
    required this.count,
    required this.position,
    required this.fallback,
  });

  static Color get _ahead =>  ThemeColours.fixed(0x29122438);

  @override
  Widget build(BuildContext context)
  {
    return AnimatedBuilder(
      animation: position,
      builder: (context, _)
      {
        final double page = position.hasClients && position.position.haveDimensions
            ? position.page ?? fallback.toDouble()
            : fallback.toDouble();

        return Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Row(
            children: [
              for (var i = 0; i < count; i++) ...[
                if (i > 0) const SizedBox(width: _dotGap),
                _buildDot(i, page),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildDot(int index, double page)
  {
    // 1 on the current step, 0 a step or more away.
    final double near = (1 - (page - index).abs()).clamp(0.0, 1.0);
    final double behind = (page - index).clamp(0.0, 1.0);

    final Color rest = Color.lerp(_ahead, AppTheme.trialTealDeep.withValues(alpha: 0.45), behind)!;

    return Container(
      width: ui.lerpDouble(_dotWidth, _dotCurrentWidth, near),
      height: _dotHeight,
      decoration: BoxDecoration(
        color: Color.lerp(rest, AppTheme.trialGold, near),
        borderRadius: BorderRadius.circular(_dotHeight / 2),
      ),
    );
  }
}

class MobileWizardBackSlot extends StatelessWidget
{
  static const Duration _duration = Duration(milliseconds: 340);
  static const double _gap = 12;

  // The step before; null on the first, which leads back to the page underneath if any.
  final VoidCallback? onBack;
  final bool busy;

  const MobileWizardBackSlot({super.key, required this.onBack, this.busy = false});

  @override
  Widget build(BuildContext context)
  {
    final VoidCallback? onBack = this.onBack ?? (canGoBackInMobileSheet(context) ? () => backMobileSheet(context) : null);

    return AnimatedSize(
      duration: _duration,
      curve: Curves.easeInOutCubic,
      alignment: Alignment.centerLeft,
      child: onBack != null
          ? Padding(
              padding: const EdgeInsets.only(right: _gap),
              child: MobileWizardBackButton(onTap: busy ? null : onBack),
            )
          : const SizedBox(height: MobileWizardBackButton.size),
    );
  }
}

class MobileWizardGuide extends StatelessWidget
{
  final String question;
  final String hint;

  // Words of the question drawn in their own colour, such as a mode.
  final ({String words, Color color})? accent;

  const MobileWizardGuide({super.key, required this.question, required this.hint, this.accent});

  InlineSpan _questionSpan()
  {
    final String shown = withoutOrphans(question);
    final ({String words, Color color})? accent = this.accent;

    if (accent == null)
    {
      return TextSpan(text: shown);
    }

    // withoutOrphans may have made a space of the words unbreakable.
    final RegExp words = RegExp(RegExp.escape(accent.words).replaceAll(' ', '[ \u00A0]'));
    final RegExpMatch? found = words.firstMatch(shown);

    if (found == null)
    {
      return TextSpan(text: shown);
    }

    return TextSpan(
      children: [
        TextSpan(text: shown.substring(0, found.start)),
        TextSpan(text: found[0], style: TextStyle(color: accent.color)),
        TextSpan(text: shown.substring(found.end)),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WholeWords(
          child: Text.rich(
            _questionSpan(),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
              height: 1.2,
              color: AppTheme.trialInk,
            ),
          ),
        ),
        const SizedBox(height: 6),
        WholeWords(
          child: Text(
            withoutOrphans(hint),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              height: 1.45,
              color: MobilePalette.mutedText,
            ),
          ),
        ),
      ],
    );
  }
}

class MobileDaysTag extends StatelessWidget
{
  final List<DateTime> days;

  const MobileDaysTag({super.key, required this.days});

  @override
  Widget build(BuildContext context)
  {
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      // In the dark todaySurface sinks into the card: a tint of the label's own teal instead, with an edge.
      decoration: BoxDecoration(
        color: ThemeColours.isDark ? AppTheme.trialTealDeepText.withValues(alpha: 0.14) : AppTheme.todaySurface,
        borderRadius: BorderRadius.circular(14),
        border: ThemeColours.isDark ? Border.all(color: AppTheme.trialTealDeepText.withValues(alpha: 0.3)) : null,
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${(days.length == 1 ? tr('Giornata', 'Day') : tr('Giornate', 'Days')).toUpperCase()}  ',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
                color: AppTheme.trialTealDeepText,
              ),
            ),
            TextSpan(text: days.map(formatAvailableDayLabel).join(', ')),
          ],
        ),
        style: GoogleFonts.plusJakartaSans(
          fontSize: 13.5,
          fontWeight: FontWeight.w700,
          height: 1.45,
          color: AppTheme.trialInk,
        ),
      ),
    );
  }
}

// Page snapping where a swipe forward stops at the first refused step, as "Avanti" does.
class MobileStepPhysics extends PageScrollPhysics
{
  final String? Function(int index) blockedReason;

  // Called as a swipe pulls past a refused step.
  final ValueChanged<String> onRefused;

  const MobileStepPhysics({required this.blockedReason, required this.onRefused, super.parent});

  @override
  MobileStepPhysics applyTo(ScrollPhysics? ancestor)
  {
    return MobileStepPhysics(blockedReason: blockedReason, onRefused: onRefused, parent: buildParent(ancestor));
  }

  // The first refused step from the page in view on; the last page has nothing ahead to refuse.
  (double, String)? _stop(ScrollMetrics position)
  {
    final double width = position.viewportDimension;
    final int last = (position.maxScrollExtent / width).round();

    for (int index = math.max(0, (position.pixels / width).floor()); index < last; index++)
    {
      final String? reason = blockedReason(index);

      if (reason != null)
      {
        return (index * width, reason);
      }
    }

    return null;
  }

  // A negative offset moves forward.
  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset)
  {
    final (double, String)? stop = offset < 0 ? _stop(position) : null;

    if (stop == null)
    {
      return super.applyPhysicsToUserOffset(position, offset);
    }

    final (double limit, String reason) = stop;
    final double free = math.max(0.0, limit - position.pixels);

    if (-offset <= free)
    {
      return super.applyPhysicsToUserOffset(position, offset);
    }

    if (position.pixels <= limit)
    {
      onRefused(reason);
    }

    // Past the step the page follows the finger ever more slowly.
    final double past = math.max(0.0, position.pixels - limit);
    final double give = math.max(0.0, 1 - past / (position.viewportDimension * _pullRoom));

    return -(free + (-offset - free) * _pullGive * give * give);
  }

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity)
  {
    final (double, String)? stop = velocity >= 0 ? _stop(position) : null;

    if (stop != null && position.pixels >= stop.$1)
    {
      return position.pixels == stop.$1
          ? null
          : ScrollSpringSimulation(spring, position.pixels, stop.$1, 0, tolerance: toleranceFor(position));
    }

    return super.createBallisticSimulation(position, velocity);
  }
}

// Its height follows the pages either side of the finger.
class MobileStepPager extends StatefulWidget
{
  final PageController controller;

  // One per page, so a page keeps its measured height when others come and go.
  final List<String> keys;

  final List<Widget> Function(int index) pageBuilder;
  final ValueChanged<int> onPageChanged;

  // As "Avanti": a swipe forward from a refused step gives the reason and springs back.
  final String? Function(int index) blockedReason;

  const MobileStepPager({
    super.key,
    required this.controller,
    required this.keys,
    required this.pageBuilder,
    required this.onPageChanged,
    required this.blockedReason,
  });

  @override
  State<MobileStepPager> createState() => _MobileStepPagerState();
}

class _MobileStepPagerState extends State<MobileStepPager>
{
  // Assumed page height until measured.
  static const double _unmeasured = 360;

  final ValueNotifier<Map<String, double>> _heights = ValueNotifier(const {});

  // Made once: the scrollable keeps its first physics, so it reads the widget at each call.
  late final MobileStepPhysics _physics = MobileStepPhysics(
    blockedReason: (index) => index < widget.keys.length ? widget.blockedReason(index) : null,
    onRefused: (reason) => MobileNotice.show(context, reason, error: true),
  );

  @override
  void dispose()
  {
    _heights.dispose();
    super.dispose();
  }

  void _measured(String key, double height)
  {
    final double? known = _heights.value[key];

    if (known != null && (known - height).abs() < 0.5)
    {
      return;
    }

    _heights.value = {..._heights.value, key: height};
  }

  double get _page
  {
    final PageController controller = widget.controller;

    return controller.hasClients && controller.position.haveDimensions
        ? controller.page ?? controller.initialPage.toDouble()
        : controller.initialPage.toDouble();
  }

  @override
  Widget build(BuildContext context)
  {
    final List<String> keys = widget.keys;

    // A page taller than the sheet's room counts as the room, so the height moves through the whole turn.
    return LayoutBuilder(
      builder: (context, constraints) => AnimatedBuilder(
        animation: Listenable.merge([widget.controller, _heights]),
        builder: (context, child)
        {
          final double page = _page.clamp(0, keys.length - 1).toDouble();
          final int low = page.floor();
          final int high = page.ceil();
          final double room = constraints.maxHeight;

          final Map<String, double> heights = _heights.value;
          final double from = math.min(heights[keys[low]] ?? heights[keys[high]] ?? _unmeasured, room);
          final double to = math.min(heights[keys[high]] ?? from, room);

          return SizedBox(height: ui.lerpDouble(from, to, page - low), child: child);
        },
        child: _buildPages(constraints.maxHeight),
      ),
    );
  }

  Widget _buildPages(double room)
  {
    final List<String> keys = widget.keys;

    return PageView.builder(
      controller: widget.controller,
      // The physics snap to pages themselves.
      pageSnapping: false,
      physics: _physics,
      // Keeps the neighbours laid out, so their height is known before a swipe.
      allowImplicitScrolling: true,
      itemCount: keys.length,
      onPageChanged: (index)
      {
        FocusManager.instance.primaryFocus?.unfocus();
        widget.onPageChanged(index);
      },
      itemBuilder: (context, index) => SingleChildScrollView(
        key: PageStorageKey(keys[index]),
        child: MobileHeightReporter(
          onHeight: (height) => _measured(keys[index], height),
          child: UnfoldingRoom(
            atMost: room,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(MobileSheet.sidePadding, 20, MobileSheet.sidePadding, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.pageBuilder(index),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
