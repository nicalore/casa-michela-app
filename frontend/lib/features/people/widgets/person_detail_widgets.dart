import 'package:flutter/material.dart';

import '../../../shared/widgets/app_check_mark.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_theme.dart';
import '../../../services/profile_photo_image.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/overflow_tooltip_text.dart';
import '../../../shared/widgets/page_density.dart';
import '../../../shared/widgets/page_transition.dart';
import '../../../shared/widgets/pixel_snap.dart';
import '../../../shared/widgets/shared_components.dart';
import '../../../shared/widgets/whole_words.dart';
import '../models/person_item.dart';

const double _rowGap = 16;
const double _denseRowGap = 9;

const double kPersonCardGap = 24;
const double _denseCardGap = 14;

// Keeps the last row's shadow from being clipped by the scroll view.
const double kPersonGridShadowRoom = 12;
const double kPersonSectionGap = 56;
const double _denseSectionGap = 24;

// Between cards and between a page's parts: tighter on a dense page (AppPageDensity).
double personCardGap(BuildContext context) => AppPageDensity.of(context) ? _denseCardGap : kPersonCardGap;

double personSectionGap(BuildContext context) => AppPageDensity.of(context) ? _denseSectionGap : kPersonSectionGap;

// Centres a round icon button on the box of an AppTextField beside it.
const double kPersonFieldButtonSize = 36;
double personFieldButtonInset(BuildContext context) =>
    AppTextField.labelBlockHeightOf(context) + (AppTextField.boxHeightOf(context) - kPersonFieldButtonSize) / 2;

const double kPersonDialogButtonHeight = 52;
const double kPersonDialogButtonFontSize = 14;

const double _loneButtonHeight = 72;
const double _loneButtonFontSize = 22;
const double _loneButtonRadius = 20;
const double _loneButtonPadding = 48;

// Shared by all wide cards so their value columns align; fits the longest label.
const double kPersonWideCardLabelWidth = 230;

// Fixed length so the mask does not reveal the value's length.
const String kObscuredValue = '••••••••••';

const double kObscuredLetterSpacing = 3;

const String missingValue = '-';

String orDash(String? value)
{
  final trimmed = value?.trim();

  return trimmed == null || trimmed.isEmpty ? missingValue : trimmed;
}

class DetailRowData
{
  final String label;
  final String value;

  final bool isSensitive;

  // Masks with kObscuredValue instead of one bullet per character.
  final bool hidesLength;

  final Widget? valueWidget;

  // Mobile only: the whole row opens what it sums up, marked while part of that was never opened.
  final VoidCallback? onTap;
  final bool isMarked;

  const DetailRowData(
    this.label,
    this.value, {
    this.isSensitive = false,
    this.hidesLength = false,
  }) : valueWidget = null,
       onTap = null,
       isMarked = false;

  const DetailRowData.drawn(this.label, this.valueWidget, {this.onTap, this.isMarked = false})
      : value = '',
        isSensitive = false,
        hidesLength = false;
}

// LayoutBuilder stays outside IntrinsicHeight: intrinsic measurement of one throws.
class PersonDetailCardPair extends StatelessWidget
{
  static const double _breakpoint = 820.0;
  static const double _gap = 24;

  // Smaller cards keep their pair side by side on narrower rows.
  static const double _denseBreakpointShare = 0.75;

  final Widget first;
  final Widget second;

  final double breakpoint;

  const PersonDetailCardPair({
    super.key,
    required this.first,
    required this.second,
    this.breakpoint = _breakpoint,
  });

  @override
  Widget build(BuildContext context)
  {
    final bool dense = AppPageDensity.of(context);
    final double gap = dense ? _denseCardGap : _gap;

    return LayoutBuilder(
      builder: (context, constraints)
      {
        if (constraints.maxWidth < (dense ? breakpoint * _denseBreakpointShare : breakpoint))
        {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              first,
              SizedBox(height: gap),
              second,
            ],
          );
        }

        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: first),
              SizedBox(width: gap),
              Expanded(child: second),
            ],
          ),
        );
      },
    );
  }
}

class PersonDetailCard extends StatelessWidget
{
  final String title;
  final IconData icon;

  // A null entry renders as an invisible row, padding the shorter card of a pair.
  final List<DetailRowData?> rows;

  final double labelWidth;

  // Replaces the badge (the first-access flow puts the editable avatar here).
  final Widget? leading;

  final bool selectable;

  const PersonDetailCard({
    super.key,
    required this.title,
    required this.icon,
    required this.rows,
    this.labelWidth = 160,
    this.leading,
    this.selectable = true,
  });

  List<Widget> _buildRows(bool dense)
  {
    final widgets = <Widget>[];

    for (var i = 0; i < rows.length; i++)
    {
      final rowData = rows[i];

      Widget row;

      if (rowData == null)
      {
        row = Opacity(
          opacity: 0,
          child: AppInfoRow(
            label: missingValue,
            value: missingValue,
            labelWidth: labelWidth,
          ),
        );
      }
      else if (rowData.isSensitive)
      {
        row = _ObscurableDetailRow(
          label: rowData.label,
          value: rowData.value,
          labelWidth: labelWidth,
          hidesLength: rowData.hidesLength,
        );
      }
      else
      {
        row = AppInfoRow(
          label: rowData.label,
          value: rowData.value,
          labelWidth: labelWidth,
          valueWidget: rowData.valueWidget,
        );
      }

      if (i != rows.length - 1)
      {
        row = Padding(padding: EdgeInsets.only(bottom: dense ? _denseRowGap : _rowGap), child: row);
      }

      widgets.add(row);
    }

    return widgets;
  }

  @override
  Widget build(BuildContext context)
  {
    return AppCard(
      title: title,
      leading: leading ?? AppCardBadge(icon: icon),
      selectable: selectable,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: _buildRows(AppPageDensity.of(context)),
      ),
    );
  }
}

// Visibility is per row, so revealing one value does not expose the others.
class _ObscurableDetailRow extends StatefulWidget
{
  final String label;
  final String value;
  final double labelWidth;

  final bool hidesLength;

  const _ObscurableDetailRow({
    required this.label,
    required this.value,
    required this.labelWidth,
    required this.hidesLength,
  });

  @override
  State<_ObscurableDetailRow> createState() => _ObscurableDetailRowState();
}

class _ObscurableDetailRowState extends State<_ObscurableDetailRow>
{
  bool _isVisible = false;

  bool get _hasValue => widget.value.isNotEmpty && widget.value != missingValue;

  String get _maskedValue => widget.hidesLength
      ? kObscuredValue
      : widget.value.replaceAll(RegExp(r'[^\s]'), '•');

  @override
  Widget build(BuildContext context)
  {
    final displayValue = !_hasValue
        ? widget.value
        : (_isVisible ? widget.value : _maskedValue);

    return AppInfoRow(
      label: widget.label,
      value: displayValue,
      labelWidth: widget.labelWidth,
      valueLetterSpacing: (_hasValue && !_isVisible) ? kObscuredLetterSpacing : 0,
      trailing: !_hasValue
          ? null
          : IconButton(
              onPressed: () => setState(() => _isVisible = !_isVisible),
              splashColor: Colors.transparent,
              highlightColor: Colors.transparent,
              hoverColor: Colors.transparent,
              focusColor: Colors.transparent,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              icon: Icon(
                _isVisible ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                size: 22,
                color: AppTheme.trialMutedText,
              ),
            ),
    );
  }
}

class PersonFact
{
  final String label;
  final String value;

  final int flex;

  final bool highlight;

  const PersonFact(this.label, this.value, {this.flex = 1, this.highlight = false});

  double get minWidth => 90 + 30.0 * flex;
}

class PersonFactsRow extends StatelessWidget
{
  static const double _stackedGap = 20;
  static const double _denseStackedGap = 12;

  final List<PersonFact> facts;

  const PersonFactsRow({super.key, required this.facts});

  // [start]: stacked in a dense page, label over value at the left like the rows of the other cards.
  Widget _buildFact(PersonFact fact, bool dense, {bool start = false})
  {
    final TextAlign align = start ? TextAlign.start : TextAlign.center;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: start ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        WholeWords(
          child: Text(
            fact.label,
            textAlign: align,
            style: GoogleFonts.plusJakartaSans(
              fontSize: dense ? 12.5 : 14,
              fontWeight: FontWeight.w600,
              color: AppTheme.trialMutedText,
            ),
          ),
        ),
        SizedBox(height: dense ? 4 : 8),
        WholeWords(
          child: Text(
            fact.value,
            textAlign: align,
            style: GoogleFonts.plusJakartaSans(
              fontSize: dense ? 15 : 18,
              fontWeight: FontWeight.w700,
              color: fact.highlight ? AppTheme.trialDangerText : AppTheme.trialInk,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final bool dense = AppPageDensity.of(context);
    final double needed = facts.fold(0, (sum, fact) => sum + fact.minWidth);

    return LayoutBuilder(
      builder: (context, constraints)
      {
        if (constraints.maxWidth < needed)
        {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: dense ? CrossAxisAlignment.start : CrossAxisAlignment.center,
            children: [
              for (var i = 0; i < facts.length; i++) ...[
                if (i > 0) SizedBox(height: dense ? _denseStackedGap : _stackedGap),
                _buildFact(facts[i], dense, start: dense),
              ],
            ],
          );
        }

        // FlexFit.loose: with a tight fit a short value would push the row off the card.
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (final fact in facts)
              Flexible(
                flex: fact.flex,
                fit: FlexFit.loose,
                child: _buildFact(fact, dense),
              ),
          ],
        );
      },
    );
  }
}


// Fixed height with the actions band always present, or the grid jumps.
class PersonPickerCard extends StatefulWidget
{
  static const double width = 230;
  static const double height = 216;
  static const double _avatarSize = 76;
  static const double _actionsHeight = 36;

  final PersonItem person;
  final bool isSelected;
  final VoidCallback onTap;

  final VoidCallback? onEdit;
  final VoidCallback? onRemove;

  const PersonPickerCard({
    super.key,
    required this.person,
    required this.isSelected,
    required this.onTap,
    this.onEdit,
    this.onRemove,
  });

  @override
  State<PersonPickerCard> createState() => _PersonPickerCardState();
}

class _PersonPickerCardState extends State<PersonPickerCard>
{
  bool _hover = false;

  Widget _buildAvatar()
  {
    final String initials =
        '${widget.person.firstName[0]}${widget.person.lastName[0]}'.toUpperCase();

    final Widget fallback = Center(
      child: WholeWords(
        child: Text(
          initials,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: AppTheme.trialTealDeepText,
          ),
        ),
      ),
    );

    final ProfilePhotoImage? photo = ProfilePhotoImage.of(
      widget.person.profileImageUrl,
      // Drawn inside the 2 px ring.
      cacheWidth: ((PersonPickerCard._avatarSize - 4) * MediaQuery.devicePixelRatioOf(context)).round(),
    );

    return Container(
      width: PersonPickerCard._avatarSize,
      height: PersonPickerCard._avatarSize,
      decoration: BoxDecoration(
        color: AppTheme.trialTurquoise.withValues(alpha: 0.12),
        shape: BoxShape.circle,
        border: Border.all(color: AppTheme.trialTurquoise, width: 2),
      ),
      child: PixelSnap(
        child: ClipOval(
          child: photo != null
              ? Image(
                  image: photo,
                  fit: BoxFit.cover,
                  filterQuality: ProfilePhotoImage.filterQuality,
                  errorBuilder: (context, error, stackTrace) => fallback,
                )
              : fallback,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    // A card with its own action buttons is not tappable as a whole.
    final bool hasActions =
        widget.isSelected && (widget.onEdit != null || widget.onRemove != null);

    return MouseRegion(
      cursor: hasActions ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: hasActions ? null : widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          width: PersonPickerCard.width,
          height: PersonPickerCard.height,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          decoration: BoxDecoration(
            color: widget.isSelected ? kPickedSurface : AppTheme.surface,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(
              color: _hover
                  ? AppTheme.trialGold
                  : AppTheme.trialGold.withValues(alpha: 0),
              width: 2,
            ),
            boxShadow: AppTheme.cardShadow,
          ),
          foregroundDecoration: _hover ? null : AppTheme.cardEdge(30),
          child: Column(
            children: [
              _buildAvatar(),
              const SizedBox(height: 12),
              Expanded(
                child: Center(
                  child: OverflowTooltipText(
                    text: '${widget.person.firstName} ${widget.person.lastName}',
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.trialOceanText,
                      height: 1.2,
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: PersonPickerCard._actionsHeight,
                child: hasActions
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (widget.onEdit != null)
                            FadeHoverIconButton(
                              icon: Icons.edit_outlined,
                              color: AppTheme.trialTealDeepText,
                              hoverColor: AppTheme.trialGoldSurface,
                              onTap: widget.onEdit!,
                            ),
                          if (widget.onRemove != null)
                            FadeHoverIconButton(
                              icon: Icons.delete_outline_rounded,
                              color: AppTheme.trialDangerText,
                              hoverColor: AppTheme.trialGoldSurface,
                              onTap: widget.onRemove!,
                            ),
                        ],
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PersonEditRow extends StatelessWidget
{
  final Widget child;

  const PersonEditRow({super.key, required this.child});

  @override
  Widget build(BuildContext context)
  {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      decoration: BoxDecoration(
        color: AppTheme.trialPaper,
        borderRadius: BorderRadius.circular(18),
      ),
      child: child,
    );
  }
}

class PersonLoneButton extends StatelessWidget
{
  final String label;
  final IconData icon;
  final bool busy;
  final VoidCallback onPressed;

  const PersonLoneButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context)
  {
    return AppGradientButton(
      label: label,
      icon: icon,
      height: _loneButtonHeight,
      fontSize: _loneButtonFontSize,
      radius: _loneButtonRadius,
      horizontalPadding: _loneButtonPadding,
      busy: busy,
      onPressed: onPressed,
    );
  }
}

class PersonEmptyState extends StatelessWidget
{
  final String message;
  final Widget? action;

  // Off where a PageTransitionItem already holds it.
  final bool rises;

  const PersonEmptyState({super.key, required this.message, this.action, this.rises = false});

  @override
  Widget build(BuildContext context)
  {
    final List<Widget> blocks = [
      Text(
        message,
        textAlign: TextAlign.center,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: AppTheme.trialMutedText,
        ),
      ),
      if (action != null) ...[
        const SizedBox(height: 24),
        action!,
      ],
    ];

    return Center(
      child: Padding(
        padding: const EdgeInsets.only(top: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: rises ? pageTransitionBlocks(blocks) : blocks,
        ),
      ),
    );
  }
}
