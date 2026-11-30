import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/layout/app_breakpoints.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/week_range.dart';
import '../../../shared/widgets/app_field_label.dart';
import '../../../shared/widgets/app_dialog_footer.dart';
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/app_tooltip.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/overflow_tooltip_text.dart';
import '../../../shared/widgets/tab_layout.dart';
import '../models/availability_group.dart';
import '../models/availability_item.dart';
import '../utils/booking_window.dart';
import '../utils/opening_window.dart';
import 'calendar_lesson_block.dart' show lessonModeIcon;
import 'person_avatar.dart';

const double _dialogButtonHeight = 52;
const double _dialogButtonFontSize = 14;

const double _confirmWidth = 480;

String _timeRangeLabel(AvailabilityItem availability)
{
  return formatTimeRange(availability.startTime, availability.endTime);
}

class AvailabilityCard extends StatefulWidget
{
  static const double height = 172;

  static const double denseHeight = 120;

  final AvailabilityGroup group;

  // Opens the wizard over the details; [onSaved] closes them once the edit is saved.
  // Both absent on a day that can no longer change.
  final void Function(VoidCallback onSaved)? onEditRequested;
  final VoidCallback? onDelete;

  // The name atop the details leads to the teacher's record.
  final VoidCallback? onOpenTeacher;

  const AvailabilityCard({
    super.key,
    required this.group,
    this.onEditRequested,
    this.onDelete,
    this.onOpenTeacher,
  });

  @override
  State<AvailabilityCard> createState() => _AvailabilityCardState();
}

class _AvailabilityCardState extends State<AvailabilityCard>
{
  bool _isHovering = false;

  void _showDetailsDialog()
  {
    showBlurredDialog(
      context: context,
      barrierLabel: 'AvailabilityDetails',
      builder: (dialogContext) => _AvailabilityDetailsDialogContent(
        group: widget.group,
        // Over the details, which stay put: a close and reopen would replay their entrance.
        onEditRequested: widget.onEditRequested == null
            ? null
            : () => widget.onEditRequested!(() => Navigator.of(dialogContext).pop()),
        onDelete: widget.onDelete,
        onOpenTeacher: widget.onOpenTeacher,
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final group = widget.group;
    final presence = group.slotsFor(kPresenceMode);
    final online = group.slotsFor(kOnlineMode);

    final bothWays = presence.isNotEmpty && online.isNotEmpty;
    final bool dense = AppBreakpoints.of(context).isDense;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovering = true),
      onExit: (_) => setState(() => _isHovering = false),
      child: GestureDetector(
        onTap: _showDetailsDialog,
        child: SizedBox(
          width: EntityCardGrid.preferredWidth,
          height: dense ? AvailabilityCard.denseHeight : AvailabilityCard.height,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(dense ? 20 : 30),
              border: Border.all(
                color: _isHovering
                    ? AppTheme.trialGold
                    : AppTheme.trialGold.withValues(alpha: 0),
                width: 2,
              ),
              boxShadow: AppTheme.cardShadow,
            ),
            foregroundDecoration: _isHovering ? null : AppTheme.cardEdge(dense ? 20 : 30),
            child: Padding(
              padding: dense ? const EdgeInsets.fromLTRB(14, 12, 14, 12) : const EdgeInsets.fromLTRB(24, 20, 24, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OverflowTooltipText(
                    text: group.teacher.fullName,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: dense ? 15 : 19,
                      fontWeight: FontWeight.w700,
                      height: 1.15,
                      color: AppTheme.trialOceanText,
                    ),
                  ),
                  SizedBox(height: dense ? 8 : 12),
                  Expanded(
                    child: Center(
                      child: bothWays
                          ? IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(child: _ModeColumn(mode: kPresenceMode, slots: presence, dense: dense)),
                                  Container(
                                    width: 1,
                                    margin: const EdgeInsets.symmetric(horizontal: 14),
                                    color: AppTheme.trialLine,
                                  ),
                                  Expanded(child: _ModeColumn(mode: kOnlineMode, slots: online, dense: dense)),
                                ],
                              ),
                            )
                          : _ModeColumn(
                              mode: presence.isNotEmpty ? kPresenceMode : kOnlineMode,
                              slots: presence.isNotEmpty ? presence : online,
                              dense: dense,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeColumn extends StatelessWidget
{
  static const int _maxLines = 3;

  static const int _denseMaxLines = 2;

  final String mode;
  final List<AvailabilityItem> slots;

  final bool dense;

  const _ModeColumn({required this.mode, required this.slots, this.dense = false});

  @override
  Widget build(BuildContext context)
  {
    final online = mode == kOnlineMode;
    final accent = online ? AppTheme.modifiedAccent : AppTheme.presenceAccentText;

    final int maxLines = dense ? _denseMaxLines : _maxLines;
    final fits = slots.length <= maxLines;
    final shown = fits ? slots : slots.take(maxLines - 1).toList();
    final hidden = fits ? const <AvailabilityItem>[] : slots.sublist(maxLines - 1);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              lessonModeIcon(mode),
              size: dense ? 14 : 15,
              color: AppTheme.trialMutedText,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                modeLabel(mode).toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: dense ? 9.5 : 10,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                  color: AppTheme.trialMutedText,
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: dense ? 5 : 7),
        for (final slot in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                _timeRangeLabel(slot),
                maxLines: 1,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: dense ? 14 : 15,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
            ),
          ),
        if (hidden.isNotEmpty)
          AppTooltip(
            message: hidden.map(_timeRangeLabel).join('\n'),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  hidden.length == 1 ? tr('+1 orario', '+1 time') : tr('+${hidden.length} orari', '+${hidden.length} times'),
                  maxLines: 1,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: dense ? 13 : 14,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.trialMutedText,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _TimeSlotLabel extends StatelessWidget
{
  final String label;
  final bool online;

  const _TimeSlotLabel({required this.label, required this.online});

  @override
  Widget build(BuildContext context)
  {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: online ? AppTheme.modifiedAccentSurface : AppTheme.presenceBadge,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: online ? AppTheme.modifiedAccent : AppTheme.presenceAccentText,
        ),
      ),
    );
  }
}

class _AvailabilityDetailsDialogContent extends StatelessWidget
{
  final AvailabilityGroup group;
  final VoidCallback? onEditRequested;
  final VoidCallback? onDelete;
  final VoidCallback? onOpenTeacher;

  const _AvailabilityDetailsDialogContent({
    required this.group,
    this.onEditRequested,
    this.onDelete,
    this.onOpenTeacher,
  });

  void _showDeleteConfirmation(BuildContext context)
  {
    showBlurredDialog<void>(
      context: context,
      barrierLabel: 'ConfirmAvailabilityDeletion',
      builder: (confirmContext) => AppDialogStack(
        eyebrow: '${formatAvailableDayLabel(group.date)}, ${group.teacher.fullName}',
        title: tr('Confermi?', 'Confirm?'),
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
              Navigator.pop(context);
              onDelete?.call();
            },
          ),
        ),
        children: [
          AppDialogPill(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: tr('La disponibilità di ', '')),
                  TextSpan(
                    text: group.teacher.fullName,
                    style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(
                    text: tr(
                      ' di ${formatAvailableDayInSentence(group.date)} verrà eliminata definitivamente.',
                      "'s availability on ${formatAvailableDayInSentence(group.date)} will be permanently deleted.",
                    ),
                  ),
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

  Widget _buildFieldLabel(String text, {bool first = false})
  {
    return Padding(
      padding: EdgeInsets.only(bottom: 8, top: first ? 0 : 20),
      child: AppFieldLabel(text),
    );
  }

  Widget _buildModeLabel(String text, {bool first = false})
  {
    return Padding(
      padding: EdgeInsets.only(bottom: 8, top: first ? 0 : 20),
      child: AppEyebrow(text),
    );
  }

  TextStyle get _valueStyle => GoogleFonts.plusJakartaSans(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: AppTheme.trialInk,
      );

  @override
  Widget build(BuildContext context)
  {
    final open = onOpenTeacher;

    return AppDialogStack(
      eyebrow: tr('Disponibilità', 'Availability'),
      title: group.teacher.fullName,
      leading: PersonAvatar(person: group.teacher, size: PersonAvatar.titleSize),
      onTitleTap: open == null
          ? null
          : ()
            {
              Navigator.of(context).pop();
              open();
            },
      maxWidth: 560,
      footer: onEditRequested == null || onDelete == null
          ? null
          : AppDialogFooter(
              secondary: AppGradientButton(
                label: tr('ELIMINA', 'DELETE'),
                icon: Icons.delete_outline_rounded,
                gradient: AppTheme.dangerGradient,
                accent: AppTheme.trialDangerText,
                height: _dialogButtonHeight,
                fontSize: _dialogButtonFontSize,
                onPressed: () => _showDeleteConfirmation(context),
              ),
              primary: AppGradientButton(
                label: tr('MODIFICA', 'EDIT'),
                icon: Icons.edit_outlined,
                height: _dialogButtonHeight,
                fontSize: _dialogButtonFontSize,
                onPressed: onEditRequested!,
              ),
            ),
      children: [
        AppDialogPill(
          expand: true,
          child: SelectionArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildFieldLabel(tr('Giornata', 'Day'), first: true),
                Text(formatAvailableDayLabel(group.date), style: _valueStyle),
              ],
            ),
          ),
        ),
        AppDialogPill(
          expand: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final mode in const [kPresenceMode, kOnlineMode]) ...[
                _buildModeLabel(modeLabel(mode), first: mode == kPresenceMode),
                if (group.slotsFor(mode).isEmpty)
                  Center(
                    child: Text(
                      tr('Nessuna disponibilità.', 'No availability.'),
                      textAlign: TextAlign.center,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.trialMutedText,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final slot in group.slotsFor(mode))
                          _TimeSlotLabel(label: _timeRangeLabel(slot), online: mode == kOnlineMode),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
