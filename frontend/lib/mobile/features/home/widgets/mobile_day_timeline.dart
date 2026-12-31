import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/language/app_language.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/rome_clock.dart';
import '../../../../core/utils/time_bucket.dart';
import '../../../../core/utils/week_range.dart';
import '../../../../features/home/home_link.dart';
import '../../../../features/lessons/utils/opening_window.dart';
import '../../../../features/lessons/widgets/calendar_lesson_block.dart';
import '../../../shared/mobile_line_breaks.dart';
import '../../../shared/mobile_palette.dart';
import '../../../shared/widgets/mobile_opening_hours.dart';
import '../../../shared/widgets/mobile_pill.dart';
import '../mobile_home_day.dart';
import 'mobile_link.dart';

const double _timeWidth = 44;
const double _railWidth = 18;
const double _railGap = 8;
const double _bodyGap = 8;

const double _railStroke = 3;
const double _stopRadius = 6;
const double _stopStroke = 2.5;
const double _nowRadius = 6;
const double _nowHalo = 4;

// Clears the next stop when a band's own text is taller than its block.
const double _bodyBottom = 28;

// The tile reaches above and below the text, which stays level with its stop.
const EdgeInsets _tilePadding = EdgeInsets.symmetric(horizontal: 12);
const EdgeInsets _tileBleed = EdgeInsets.fromLTRB(0, 10, 0, 12);

const double _endStopHeight = _stopRadius * 2 + _stopStroke;

// Mode icon before a line, level with its first row of text.
const double _iconSize = 17;
const double _iconTop = 2;
const double _iconGap = 7;

const double _sameModeGap = 4;
const double _modeChangeGap = 12;

class MobileDayTimeline extends StatefulWidget
{
  final MobileHomeDay day;

  // Bands are not to scale; each block is at least this tall.
  final double minBandHeight;

  // The last band takes the leftover height, reaching a neighbour-sized column's bottom.
  final bool fill;

  // Null: the bands lead nowhere.
  final ValueChanged<HomeLink>? onLink;

  const MobileDayTimeline({
    super.key,
    required this.day,
    this.minBandHeight = 150,
    this.fill = false,
    this.onLink,
  });

  @override
  State<MobileDayTimeline> createState() => _MobileDayTimelineState();
}

class _MobileDayTimelineState extends State<MobileDayTimeline>
{
  // Only the rails watch it, so the minute ticks without rebuilding the text.
  final ValueNotifier<int?> _nowMinutes = ValueNotifier(null);

  Timer? _timer;

  @override
  void initState()
  {
    super.initState();
    _tick();
  }

  @override
  void didUpdateWidget(MobileDayTimeline oldWidget)
  {
    super.didUpdateWidget(oldWidget);

    if (!isSameDate(widget.day.day, oldWidget.day.day))
    {
      _tick();
    }
  }

  @override
  void dispose()
  {
    _timer?.cancel();
    _nowMinutes.dispose();
    super.dispose();
  }

  // Wakes on the minute, not every 60 s from whenever the page opened.
  void _tick()
  {
    final DateTime now = romeNow();

    _nowMinutes.value = isSameDate(now, widget.day.day) ? now.hour * 60 + now.minute : null;

    _timer?.cancel();
    _timer = Timer(
      Duration(seconds: 60 - now.second, milliseconds: -now.millisecond),
      _tick,
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final List<MobileLineBand> bands = widget.day.bands;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, band) in bands.indexed)
          if (widget.fill && i == bands.length - 1)
            Expanded(child: _buildBand(band, i))
          else
            _buildBand(band, i),
        _Rail(
          label: formatTimeOfDayShort(timeOfDayFromMinutes(bands.last.closesAt)),
          height: _endStopHeight,
          line: false,
        ),
      ],
    );
  }

  Widget _buildBand(MobileLineBand band, int index)
  {
    return _BandBlock(
      band: band,
      endMinutes: widget.day.stretchEnd(index),
      minHeight: widget.minBandHeight,
      nowMinutes: _nowMinutes,
      onLink: widget.onLink,
    );
  }
}

class _BandBlock extends StatelessWidget
{
  final MobileLineBand band;

  // Where its stretch of the line ends.
  final int endMinutes;

  final double minHeight;
  final ValueListenable<int?> nowMinutes;

  final ValueChanged<HomeLink>? onLink;

  const _BandBlock({
    required this.band,
    required this.endMinutes,
    required this.minHeight,
    required this.nowMinutes,
    this.onLink,
  });

  @override
  Widget build(BuildContext context)
  {
    final ValueChanged<HomeLink>? follow = onLink;

    // The whole row answers the finger, but only the tile fades under it.
    return MobileLink(
      onTap: follow == null ? null : () => follow(homeBandLink(band.band, isPublished: band.isPublished)),
      dims: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Rail(
                label: formatTimeOfDayShort(timeOfDayFromMinutes(band.opensAt)),
                nowMinutes: nowMinutes,
                startMinutes: band.opensAt,
                endMinutes: endMinutes,
              ),
              const SizedBox(width: _bodyGap),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: _bodyBottom),
                  // A column, so the tile hugs the text instead of the band's whole height.
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MobileLinkTile(
                        onSea: true,
                        lit: follow != null,
                        padding: _tilePadding,
                        bleed: _tileBleed,
                        child: _BandBody(band: band),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Time column and line in one painter, so the present aligns without measuring.
class _Rail extends StatelessWidget
{
  final String label;

  // Set on a band's rail, which marks the present when it falls inside its stretch.
  final ValueListenable<int?>? nowMinutes;
  final int? startMinutes;
  final int? endMinutes;

  // A fixed height for the closing stop, which has no body beside it.
  final double? height;
  final bool line;

  const _Rail({
    required this.label,
    this.nowMinutes,
    this.startMinutes,
    this.endMinutes,
    this.height,
    this.line = true,
  });

  Widget _buildPaint(int? minutes)
  {
    final int? start = startMinutes;
    final int? end = endMinutes;

    final bool inside = minutes != null && start != null && end != null &&
        minutes >= start && minutes < end;

    return CustomPaint(
      painter: _RailPainter(
        label: label,
        line: line,
        nowFraction: inside ? (minutes - start) / (end - start) : null,
        nowLabel: inside ? formatTimeOfDayShort(timeOfDayFromMinutes(minutes)) : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final ValueListenable<int?>? listenable = nowMinutes;

    return SizedBox(
      width: _timeWidth + _railGap + _railWidth,
      height: height,
      child: listenable == null
          ? _buildPaint(null)
          : ValueListenableBuilder<int?>(
              valueListenable: listenable,
              builder: (context, minutes, _) => _buildPaint(minutes),
            ),
    );
  }
}

class _RailPainter extends CustomPainter
{
  final String label;
  final bool line;
  final double? nowFraction;
  final String? nowLabel;

  const _RailPainter({
    required this.label,
    required this.line,
    required this.nowFraction,
    required this.nowLabel,
  });

  static final TextStyle _labelStyle = GoogleFonts.plusJakartaSans(
    fontSize: 12,
    fontWeight: FontWeight.w800,
    color: Colors.white.withValues(alpha: 0.85),
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  static final TextStyle _nowStyle = _labelStyle.copyWith(color: Colors.white);

  void _paintLabel(Canvas canvas, String text, TextStyle style, double centerY)
  {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.right,
    )..layout(minWidth: _timeWidth, maxWidth: _timeWidth);

    painter.paint(canvas, Offset(0, centerY - painter.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size)
  {
    final double x = _timeWidth + _railGap + _railWidth / 2;
    final double stopY = _stopRadius + _stopStroke / 2;

    if (line)
    {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.28)
          ..strokeWidth = _railStroke
          ..strokeCap = StrokeCap.round,
      );
    }

    canvas.drawCircle(Offset(x, stopY), _stopRadius, Paint()..color = AppTheme.trialDeepWater);
    canvas.drawCircle(
      Offset(x, stopY),
      _stopRadius,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stopStroke,
    );

    _paintLabel(canvas, label, _labelStyle, stopY);

    final double? fraction = nowFraction;

    if (fraction != null)
    {
      final double y = (size.height * fraction).clamp(stopY + _stopRadius + _nowRadius, size.height);

      canvas.drawCircle(
        Offset(x, y),
        _nowRadius + _nowHalo,
        Paint()..color = Colors.white.withValues(alpha: 0.25),
      );
      canvas.drawCircle(Offset(x, y), _nowRadius, Paint()..color = Colors.white);

      if (nowLabel case final String text)
      {
        _paintLabel(canvas, text, _nowStyle, y);
      }
    }
  }

  @override
  bool shouldRepaint(_RailPainter oldDelegate)
  {
    return label != oldDelegate.label ||
        line != oldDelegate.line ||
        nowFraction != oldDelegate.nowFraction ||
        nowLabel != oldDelegate.nowLabel;
  }
}

class _BandBody extends StatelessWidget
{
  final MobileLineBand band;

  const _BandBody({required this.band});

  @override
  Widget build(BuildContext context)
  {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              bandLabel(band.band).toUpperCase(),
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.3,
                color: Colors.white.withValues(alpha: 0.65),
              ),
            ),
            if (band.showsPublished) MobilePill(tr('Pubblicato', 'Published')),
          ],
        ),
        const SizedBox(height: 4),
        // Lines of one mode sit close; a change of mode opens a gap.
        for (final (i, entry) in band.entries.indexed) ...[
          if (i > 0) SizedBox(height: entry.mode == band.entries[i - 1].mode ? _sameModeGap : _modeChangeGap),
          _Entry(entry),
        ],
        const SizedBox(height: 8),
        _Openings(openings: band.openings),
      ],
    );
  }
}

Color _modeColor(String? mode) => switch (mode)
{
  null => Colors.white.withValues(alpha: 0.6),
  kOnlineMode => MobilePalette.onlineOnSea,
  _ => MobilePalette.presenceOnSea,
};

// A line with a mode wears its icon, the detail under the text, not the icon.
class _Entry extends StatelessWidget
{
  final MobileLineEntry entry;

  const _Entry(this.entry);

  @override
  Widget build(BuildContext context)
  {
    final Widget text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StateLine(entry),
        if (entry.detail case final String detail) _Detail(detail),
      ],
    );

    final String? mode = entry.mode;

    if (mode == null)
    {
      return text;
    }

    final TextScaler scaler = MediaQuery.textScalerOf(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: scaler.scale(_iconTop)),
          child: Icon(lessonModeIcon(mode), size: scaler.scale(_iconSize), color: _modeColor(mode)),
        ),
        const SizedBox(width: _iconGap),
        Expanded(child: text),
      ],
    );
  }
}

class _StateLine extends StatelessWidget
{
  final MobileLineEntry entry;

  const _StateLine(this.entry);

  @override
  Widget build(BuildContext context)
  {
    final bool muted = entry.mode == null;

    return Text(
      withoutOrphans(entry.text),
      style: GoogleFonts.plusJakartaSans(
        fontSize: muted ? 15 : 15.5,
        fontWeight: muted ? FontWeight.w600 : FontWeight.w800,
        height: 1.25,
        color: _modeColor(entry.mode),
      ),
    );
  }
}

class _Detail extends StatelessWidget
{
  final String text;

  const _Detail(this.text);

  @override
  Widget build(BuildContext context)
  {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        text,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          height: 1.35,
          color: Colors.white.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}

class _Openings extends StatelessWidget
{
  final List<MobileModeSpan> openings;

  const _Openings({required this.openings});

  @override
  Widget build(BuildContext context)
  {
    return MobileOpeningHours(
      openings: [
        for (final opening in openings)
          (opening.mode, formatMinutesRange(opening.startMinutes, opening.endMinutes)),
      ],
      labelStyle: GoogleFonts.plusJakartaSans(
        fontSize: 10,
        fontWeight: FontWeight.w800,
        letterSpacing: 1,
        color: Colors.white.withValues(alpha: 0.55),
      ),
      hoursStyle: GoogleFonts.plusJakartaSans(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: Colors.white.withValues(alpha: 0.6),
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      iconSize: 16,
      iconColor: Colors.white.withValues(alpha: 0.7),
      iconGap: 5,
      gap: 10,
    );
  }
}
