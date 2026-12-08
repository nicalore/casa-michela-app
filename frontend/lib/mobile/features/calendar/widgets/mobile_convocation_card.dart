import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_colours.dart';
import '../../../../core/utils/week_range.dart';
import '../../../../features/calendar/utils/calendar_strings.dart';
import '../../../../features/calendar/utils/teacher_band_call.dart';
import '../../../../features/lessons/models/calendar_teacher_note_item.dart';
import '../../../../features/lessons/utils/opening_window.dart';
import '../../../../features/lessons/widgets/band_note_parts.dart' show kBandNoteIcon;
import '../../../../features/lessons/widgets/calendar_lesson_block.dart';
import '../../../../shared/widgets/whole_words.dart';
import '../../../shared/mobile_line_breaks.dart';
import '../../../shared/mobile_palette.dart';
import '../../../shared/widgets/mobile_avatar.dart';
import '../../../shared/widgets/mobile_glass_panel.dart';
import '../../../shared/widgets/mobile_pill.dart';

const double _radius = 22;

const double _ruleGap = 13;
const double _figureGap = 12;
const double _chipGap = 8;

// Chips shrink this far before wrapping: a phone card fits a room and "Online".
const double _minChipScale = 0.8;

const EdgeInsets _chipPadding = EdgeInsets.fromLTRB(9, 4, 12, 4);
const double _chipBorder = 1.4;
const double _chipIcon = 17;
const double _chipIconGap = 6;

// Each figure's share of a stretched card.
const double _stretchedFigureWidth = 96;

const EdgeInsets _stretchedPadding = EdgeInsets.fromLTRB(24, 16, 24, 16);

// A divider of the stretched row with its gaps.
const double _stretchedDivider = 24 + 1 + 20;

// Narrower than this the side column breaks words and cuts names, so the card stacks instead.
const double _sideMinWidth = 240;
const double _roomSectionMinWidth = 200;
const double _roomSectionDivider = 20 + 1 + 20;

// Large enough for a photo to be recognised.
const double _phoneFace = 48;
const double _tabletFace = 56;

class MobileConvocationCard extends StatelessWidget
{
  final TeacherBandCall call;
  final bool feminine;
  final bool tablet;
  final bool stretched;

  // The administrators' note for this teacher and band, if any.
  final CalendarTeacherNoteItem? note;

  const MobileConvocationCard({
    super.key,
    required this.call,
    required this.feminine,
    required this.tablet,
    this.stretched = false,
    this.note,
  });

  // The least the side column needs: room sections sit side by side there.
  double _sideNeed(BuildContext context)
  {
    final int sections = call.changesRoom ? call.rooms.length : 1;
    final double need = sections < 2
        ? _sideMinWidth
        : sections * _roomSectionMinWidth + (sections - 1) * _roomSectionDivider;

    return MediaQuery.textScalerOf(context).scale(need);
  }

  @override
  Widget build(BuildContext context)
  {
    if (!stretched)
    {
      return _buildCard(stretched: false);
    }

    // A lying foldable is too narrow for the stretched row.
    return LayoutBuilder(
      builder: (context, constraints)
      {
        final MobileBandCard wide = _buildCard(stretched: true);
        final bool fits = wide.stretchedSideWidth(context, constraints.maxWidth) >= _sideNeed(context);

        return fits ? wide : _buildCard(stretched: false);
      },
    );
  }

  MobileBandCard _buildCard({required bool stretched})
  {
    final hull = call.hull;
    final room = call.room;
    final note = this.note;
    final Set<String> modes = {for (final span in call.byMode) span.mode};

    return MobileBandCard(
      eyebrow: convokedWord(feminine: feminine),
      lead: note == null ? null : MobileConvocationNote(note: note, tablet: tablet),
      hours: hull == null ? '' : formatMinutesRange(hull.$1, hull.$2),
      figures: convocationFigures(call),
      tablet: tablet,
      stretched: stretched,
      // In the building the room speaks for the mode; "In presenza" only while no room is set.
      // Changing room, each room has a section of its own below instead.
      chips: [
        if (!call.changesRoom && room != null)
          _roomChip(room.name, tablet: tablet)
        else if (room == null && modes.contains(kPresenceMode))
          MobileBandChip.mode(kPresenceMode, tablet: tablet),
        if (modes.contains(kOnlineMode)) MobileBandChip.mode(kOnlineMode, tablet: tablet),
      ],
      footer: call.changesRoom
          ? _RoomSections(rooms: call.rooms, tablet: tablet, inline: stretched)
          : switch (call.rooms.firstOrNull?.supervisors)
            {
              final List<RoomSupervisor> supervisors when supervisors.isNotEmpty =>
                _RoomSupervisors(supervisors: supervisors, tablet: tablet, inline: stretched),
              _ => null,
            },
    );
  }
}

MobileBandChip _roomChip(String name, {required bool tablet})
{
  return MobileBandChip(
    icon: Icons.meeting_room_outlined,
    label: name,
    accent: AppTheme.trialTealDeepText,
    surface: AppTheme.presenceBadge,
    tablet: tablet,
  );
}

// One section per room: the room, its hours, then who supervises it meanwhile.
class _RoomSections extends StatelessWidget
{
  final List<RoomStay> rooms;
  final bool tablet;

  // Side by side, as in the stretched card.
  final bool inline;

  const _RoomSections({required this.rooms, required this.tablet, required this.inline});

  Widget _buildSection(RoomStay stay)
  {
    final Widget hours = Text(
      formatMinutesRange(stay.startMinutes, stay.endMinutes),
      maxLines: 1,
      style: GoogleFonts.plusJakartaSans(
        fontSize: tablet ? 17 : 16,
        fontWeight: FontWeight.w800,
        height: 1.2,
        color: AppTheme.trialInk,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    // Side by side the section is narrow: the room and its hours shrink together, never wrap.
    final Widget head = inline
        ? FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [_roomChip(stay.room.name, tablet: tablet), const SizedBox(width: 12), hours],
            ),
          )
        : Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: _roomChip(stay.room.name, tablet: tablet)),
              const SizedBox(width: 12),
              hours,
            ],
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        head,
        if (stay.supervisors.isNotEmpty) ...[
          const SizedBox(height: 12),
          _RoomSupervisors(supervisors: stay.supervisors, tablet: tablet, inline: inline, stacked: inline),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    if (inline)
    {
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, stay) in rooms.indexed) ...[
              if (i > 0) Padding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                child: VerticalDivider(width: 1, thickness: 1, color: _hairline),
              ),
              Flexible(child: _buildSection(stay)),
            ],
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, stay) in rooms.indexed) ...[
          if (i > 0) const _Rule(),
          _buildSection(stay),
        ],
      ],
    );
  }
}

class _RoomSupervisors extends StatelessWidget
{
  final List<RoomSupervisor> supervisors;
  final bool tablet;

  // Side by side, each name above its hours, as in the stretched card.
  final bool inline;

  // Inline, but one under the other: a room section is narrow.
  final bool stacked;

  const _RoomSupervisors({
    required this.supervisors,
    required this.tablet,
    required this.inline,
    this.stacked = false,
  });

  // The mark rides the name's last line, so a wrapped name keeps it close.
  Widget _buildName(RoomSupervisor supervisor)
  {
    return Text.rich(
      TextSpan(
        text: supervisor.person.fullName,
        children: [
          if (supervisor.isSelf)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: MobilePill(kSelfMark, tone: MobilePillTone.teal),
              ),
            ),
        ],
      ),
      style: GoogleFonts.plusJakartaSans(
        fontSize: tablet ? 16 : 15,
        fontWeight: FontWeight.w800,
        height: 1.25,
        color: AppTheme.trialInk,
      ),
    );
  }

  Widget _buildSupervisor(RoomSupervisor supervisor)
  {
    final String? hours = supervisorHours(supervisor, count: supervisors.length);
    final Widget? hoursText = hours == null
        ? null
        : Text(
            hours,
            style: GoogleFonts.plusJakartaSans(
              fontSize: tablet ? 14 : 13,
              fontWeight: FontWeight.w700,
              height: 1.35,
              color: MobilePalette.mutedText,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          );

    final Widget avatar = MobileAvatar(
      firstName: supervisor.person.firstName,
      lastName: supervisor.person.lastName,
      imageUrl: supervisor.person.profileImageUrl,
      size: tablet ? _tabletFace : _phoneFace,
      gold: false,
    );

    if (inline)
    {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          avatar,
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [_buildName(supervisor), ?hoursText],
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          avatar,
          const SizedBox(width: 12),
          Expanded(child: _buildName(supervisor)),
          if (hoursText != null) ...[
            const SizedBox(width: 10),
            hoursText,
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final Widget heading = Text(
      roomSupervisorsHeading(supervisors.length).toUpperCase(),
      style: GoogleFonts.plusJakartaSans(
        fontSize: tablet ? 12 : 11,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.3,
        color: MobilePalette.mutedText,
      ),
    );

    if (inline)
    {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          heading,
          const SizedBox(height: 10),
          if (stacked)
            for (final (i, supervisor) in supervisors.indexed) ...[
              if (i > 0) const SizedBox(height: 10),
              _buildSupervisor(supervisor),
            ]
          else
            Wrap(
              spacing: 28,
              runSpacing: 10,
              children: [for (final supervisor in supervisors) _buildSupervisor(supervisor)],
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading,
        const SizedBox(height: 4),
        for (final (i, supervisor) in supervisors.indexed) ...[
          if (i > 0) SizedBox(height: 1, child: ColoredBox(color: _hairline)),
          _buildSupervisor(supervisor),
        ],
      ],
    );
  }
}

class MobileBandCard extends StatelessWidget
{
  final String eyebrow;
  final String hours;
  final List<ConvocationFigure> figures;
  final List<MobileBandChip> chips;

  // Under the chips, past a rule of its own.
  final Widget? footer;

  // Right under the hours; under the whole row on a stretched card.
  final Widget? lead;

  final String? name;

  final bool tablet;
  final bool stretched;

  const MobileBandCard({
    super.key,
    required this.eyebrow,
    required this.hours,
    required this.figures,
    required this.chips,
    this.footer,
    this.lead,
    this.name,
    required this.tablet,
    this.stretched = false,
  });

  TextStyle get _nameStyle => GoogleFonts.plusJakartaSans(
        fontSize: tablet ? 20 : 17,
        fontWeight: FontWeight.w800,
        height: 1.2,
        color: AppTheme.trialOceanText,
      );

  TextStyle get _eyebrowStyle => GoogleFonts.plusJakartaSans(
        fontSize: tablet ? 12.5 : 11.5,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.6,
        color: AppTheme.trialTealDeepText,
      );

  TextStyle get _hoursStyle => GoogleFonts.plusJakartaSans(
        fontSize: tablet ? 36 : 31,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.6,
        height: 1.2,
        color: AppTheme.trialInk,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  // What the stretched row leaves the chips and footer at [width]; must match build.
  double stretchedSideWidth(BuildContext context, double width)
  {
    final TextStyle ambient = DefaultTextStyle.of(context).style;
    final TextScaler scaler = MediaQuery.textScalerOf(context);

    double measure(String text, TextStyle style)
    {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: text, style: ambient.merge(style)),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();

      final double measured = painter.width.ceilToDouble();

      painter.dispose();

      return measured;
    }

    final String? name = this.name;
    final double headline = [
      if (name != null) measure(name, _nameStyle),
      measure(eyebrow.toUpperCase(), _eyebrowStyle),
      measure(hours, _hoursStyle),
    ].reduce((a, b) => a > b ? a : b);

    return width -
        _stretchedPadding.horizontal -
        headline -
        2 * _stretchedDivider -
        figures.length * _stretchedFigureWidth;
  }

  Widget _buildHeadline()
  {
    final String? name = this.name;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (name != null) ...[
          Text(name, style: _nameStyle),
          const SizedBox(height: 6),
        ],
        Text(eyebrow.toUpperCase(), style: _eyebrowStyle),
        const SizedBox(height: 2),
        Text(hours, style: _hoursStyle),
      ],
    );
  }

  Widget _buildFigure(ConvocationFigure figure)
  {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            figure.value,
            maxLines: 1,
            style: GoogleFonts.plusJakartaSans(
              fontSize: tablet ? 24 : 21,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              height: 1.15,
              color: AppTheme.trialDeepWaterText,
            ),
          ),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            figure.label,
            maxLines: 1,
            style: GoogleFonts.plusJakartaSans(
              fontSize: tablet ? 12.5 : 11.5,
              fontWeight: FontWeight.w700,
              color: MobilePalette.mutedText,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFigures()
  {
    Widget cell(int i)
    {
      return DecoratedBox(
        decoration: BoxDecoration(
          border: i == 0 ? null : Border(left: BorderSide(color: _hairline)),
        ),
        child: Padding(
          padding: EdgeInsets.only(left: i == 0 ? 0 : _figureGap, right: 4),
          child: _buildFigure(figures[i]),
        ),
      );
    }

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: stretched ? MainAxisSize.min : MainAxisSize.max,
        children: [
          for (var i = 0; i < figures.length; i++)
            if (stretched)
              SizedBox(width: _stretchedFigureWidth, child: cell(i))
            else
              Expanded(child: cell(i)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final Widget? footer = this.footer;
    final Widget? lead = this.lead;
    final Widget chipList = Wrap(
      spacing: _chipGap,
      runSpacing: _chipGap,
      children: chips,
    );

    if (stretched)
    {
      final Widget row = IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: _buildHeadline()),
            const SizedBox(width: 24),
            VerticalDivider(width: 1, thickness: 1, color: _hairline),
            const SizedBox(width: 20),
            Center(child: _buildFigures()),
            if (chips.isEmpty && footer == null)
              const Spacer()
            else ...[
              const SizedBox(width: 24),
              VerticalDivider(width: 1, thickness: 1, color: _hairline),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (chips.isNotEmpty) chipList,
                    if (chips.isNotEmpty && footer != null) const SizedBox(height: 14),
                    ?footer,
                  ],
                ),
              ),
            ],
          ],
        ),
      );

      return MobileGlassPanel(
        padding: _stretchedPadding,
        borderRadius: const BorderRadius.all(Radius.circular(_radius)),
        child: lead == null
            ? row
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [row, const SizedBox(height: 14), lead],
              ),
      );
    }

    return MobileGlassPanel(
      padding: tablet ? const EdgeInsets.fromLTRB(24, 18, 24, 20) : const EdgeInsets.fromLTRB(18, 16, 18, 18),
      borderRadius: const BorderRadius.all(Radius.circular(_radius)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeadline(),
          if (lead != null) ...[
            const SizedBox(height: 14),
            lead,
          ],
          const _Rule(),
          _buildFigures(),
          if (chips.isNotEmpty) ...[
            const _Rule(),
            if (tablet) chipList else _ChipLine(chips: chips),
          ],
          if (footer != null) ...[
            const _Rule(),
            footer,
          ],
        ],
      ),
    );
  }
}

// The note in a well under the hours: the teacher reads it first.
class MobileConvocationNote extends StatelessWidget
{
  final CalendarTeacherNoteItem note;
  final bool tablet;

  const MobileConvocationNote({super.key, required this.note, required this.tablet});

  @override
  Widget build(BuildContext context)
  {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 13),
      decoration: BoxDecoration(
        color: AppTheme.trialInk.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(kBandNoteIcon, size: tablet ? 20 : 19, color: AppTheme.trialOceanText),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                WholeWords(
                  child: Text(
                    calendarTeacherNoteHeading(note.author?.fullName).toUpperCase(),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: tablet ? 12 : 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.3,
                      height: 1.35,
                      color: MobilePalette.mutedText,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                WholeWords(
                  child: Text(
                    withoutOrphans(note.text),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: tablet ? 16 : 15,
                      fontWeight: FontWeight.w600,
                      height: 1.45,
                      color: AppTheme.trialInk,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Color get _hairline =>  ThemeColours.fixed(0x1A122438);

class _Rule extends StatelessWidget
{
  const _Rule();

  @override
  Widget build(BuildContext context)
  {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: _ruleGap),
      child: SizedBox(height: 1, child: ColoredBox(color: _hairline)),
    );
  }
}

class MobileBandChip extends StatelessWidget
{
  final IconData icon;
  final String label;
  final Color accent;
  final Color? surface;
  final bool filled;
  final bool tablet;

  const MobileBandChip({
    super.key,
    required this.icon,
    required this.label,
    required this.accent,
    this.surface,
    this.filled = false,
    required this.tablet,
  });

  MobileBandChip.mode(String mode, {super.key, required this.tablet})
      : icon = lessonModeIcon(mode),
        label = modeLabel(mode),
        accent = lessonAccent(mode),
        surface = lessonBadgeSurface(mode),
        filled = false;

  TextStyle get _labelStyle => GoogleFonts.plusJakartaSans(
        fontSize: tablet ? 13 : 12.5,
        fontWeight: FontWeight.w800,
        color: filled ? Colors.white : accent,
      );

  // Must match build, in the ambient style the label inherits.
  double naturalWidth(BuildContext context)
  {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: label, style: DefaultTextStyle.of(context).style.merge(_labelStyle)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();

    final double text = painter.width.ceilToDouble();

    painter.dispose();

    return 2 * _chipBorder + _chipPadding.horizontal + _chipIcon + _chipIconGap + text;
  }

  @override
  Widget build(BuildContext context)
  {
    final Color foreground = filled ? Colors.white : accent;

    return Container(
      constraints: BoxConstraints(minHeight: tablet ? 32 : 30),
      padding: _chipPadding,
      decoration: BoxDecoration(
        color: filled ? accent : surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: filled ? accent : accent.withValues(alpha: 0.3), width: _chipBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: _chipIcon, color: foreground),
          const SizedBox(width: _chipIconGap),
          Flexible(child: Text(label, style: _labelStyle)),
        ],
      ),
    );
  }
}

class _ChipLine extends StatelessWidget
{
  final List<MobileBandChip> chips;

  const _ChipLine({required this.chips});

  Widget _buildRow()
  {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, chip) in chips.indexed) ...[
          if (i > 0) const SizedBox(width: _chipGap),
          chip,
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final double natural = chips.fold(0.0, (sum, chip) => sum + chip.naturalWidth(context)) +
        (chips.length - 1) * _chipGap;

    return LayoutBuilder(
      builder: (context, constraints)
      {
        // Shrinks only when it must, so a hair of misjudged width never overflows.
        if (natural * _minChipScale <= constraints.maxWidth)
        {
          return FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: _buildRow());
        }

        return Wrap(spacing: _chipGap, runSpacing: _chipGap, children: chips);
      },
    );
  }
}
