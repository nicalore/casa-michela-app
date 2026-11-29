import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

const double _inset = 3;
const double _radius = 10;
const double _border = 1.5;
const Duration _fade = Duration(milliseconds: 150);

// Under the pointer a table row takes the gold frame; against the card's edge its corners follow the card's.
class HoverGoldFrame extends StatefulWidget
{
  final double cardRadius;
  final bool atTop;
  final bool atBottom;

  // The whole row opens it, with the pointing hand.
  final VoidCallback? onTap;

  // Kept clear on the left, as a mark the row has along its edge.
  final double leadingInset;

  // A row cut where the names stay and the rest scrolls: the frame stays open on the cut side.
  final bool openLeft;
  final bool openRight;

  // The pieces of a cut row light together: the same key under the same HoverGoldRows.
  final Object? rowKey;

  final Widget child;

  const HoverGoldFrame({
    super.key,
    required this.cardRadius,
    required this.child,
    this.atTop = false,
    this.atBottom = false,
    this.onTap,
    this.leadingInset = 0,
    this.openLeft = false,
    this.openRight = false,
    this.rowKey,
  });

  @override
  State<HoverGoldFrame> createState() => _HoverGoldFrameState();
}

class _HoverGoldFrameState extends State<HoverGoldFrame>
{
  bool _hover = false;

  // Shared with the row's other piece, when there is one.
  ValueNotifier<Object?>? _rows;

  @override
  void didChangeDependencies()
  {
    super.didChangeDependencies();

    final ValueNotifier<Object?>? rows = widget.rowKey == null ? null : HoverGoldRows._of(context);

    if (rows != _rows)
    {
      _rows?.removeListener(_relight);
      _rows = rows;
      _rows?.addListener(_relight);
      _hover = rows != null && rows.value == widget.rowKey;
    }
  }

  @override
  void didUpdateWidget(HoverGoldFrame oldWidget)
  {
    super.didUpdateWidget(oldWidget);

    final ValueNotifier<Object?>? rows = _rows;

    if (rows != null && oldWidget.rowKey != widget.rowKey)
    {
      _hover = rows.value == widget.rowKey;
    }
  }

  @override
  void dispose()
  {
    _rows?.removeListener(_relight);
    super.dispose();
  }

  void _relight()
  {
    final bool lit = _rows?.value == widget.rowKey;

    if (mounted && lit != _hover)
    {
      setState(() => _hover = lit);
    }
  }

  void _enter()
  {
    final ValueNotifier<Object?>? rows = _rows;

    if (rows != null)
    {
      rows.value = widget.rowKey;
    }
    else
    {
      setState(() => _hover = true);
    }
  }

  void _exit()
  {
    final ValueNotifier<Object?>? rows = _rows;

    if (rows != null)
    {
      if (rows.value == widget.rowKey)
      {
        rows.value = null;
      }
    }
    else
    {
      setState(() => _hover = false);
    }
  }

  Radius _corner(bool againstTheCard) => Radius.circular(againstTheCard ? widget.cardRadius - _inset : _radius);

  @override
  Widget build(BuildContext context)
  {
    final BorderRadius corners = BorderRadius.vertical(
      top: _corner(widget.atTop),
      bottom: _corner(widget.atBottom),
    );

    // Past the open side its corners fall out of sight: the row's own box clips them.
    final double overhang = math.max(corners.topLeft.x, corners.bottomLeft.x) + _border;

    final VoidCallback? onTap = widget.onTap;

    final Widget framed = Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        Positioned(
          left: widget.openLeft ? -overhang : _inset + widget.leadingInset,
          right: widget.openRight ? -overhang : _inset,
          top: _inset,
          bottom: _inset,
          child: IgnorePointer(
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: _hover ? 1 : 0),
              duration: _fade,
              curve: Curves.easeOut,
              builder: (context, lit, _) => DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: corners,
                  border: Border.all(color: AppTheme.trialGold.withValues(alpha: lit), width: _border),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    return MouseRegion(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => _enter(),
      onExit: (_) => _exit(),
      child: onTap == null ? framed : GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: framed),
    );
  }
}

// Holds which row is under the pointer, for tables whose rows are cut in two pieces.
class HoverGoldRows extends StatefulWidget
{
  final Widget child;

  const HoverGoldRows({super.key, required this.child});

  static ValueNotifier<Object?>? _of(BuildContext context)
  {
    return context.dependOnInheritedWidgetOfExactType<_HoverGoldScope>()?.hovered;
  }

  @override
  State<HoverGoldRows> createState() => _HoverGoldRowsState();
}

class _HoverGoldRowsState extends State<HoverGoldRows>
{
  final ValueNotifier<Object?> _hovered = ValueNotifier<Object?>(null);

  @override
  void dispose()
  {
    _hovered.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _HoverGoldScope(hovered: _hovered, child: widget.child);
}

class _HoverGoldScope extends InheritedWidget
{
  final ValueNotifier<Object?> hovered;

  const _HoverGoldScope({required this.hovered, required super.child});

  @override
  bool updateShouldNotify(_HoverGoldScope oldWidget) => hovered != oldWidget.hovered;
}
