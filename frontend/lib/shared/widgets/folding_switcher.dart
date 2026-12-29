import 'dart:math' as math;

import 'package:flutter/widgets.dart';

const Duration _duration = Duration(milliseconds: 220);
const Curve _curve = Curves.easeOutCubic;

// What it shows folds shut as the next opens, by key.
class FoldingSwitcher extends StatelessWidget
{
  // How far the child's shadow falls outside it.
  final EdgeInsets shadowRoom;

  // Keyed; null shows nothing.
  final Widget? child;

  const FoldingSwitcher({super.key, this.shadowRoom = EdgeInsets.zero, required this.child});

  @override
  Widget build(BuildContext context)
  {
    return AnimatedSwitcher(
      duration: _duration,
      switchInCurve: _curve,
      switchOutCurve: _curve.flipped,
      layoutBuilder: (current, previous) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) => AnimatedBuilder(
        animation: animation,
        builder: (context, child) => ClipRect(
          clipper: _FoldClipper(shadowRoom, animation.value),
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: math.max(0, animation.value),
            child: child,
          ),
        ),
        child: child,
      ),
      child: child ?? const SizedBox.shrink(key: ValueKey('nothing')),
    );
  }
}

class _FoldClipper extends CustomClipper<Rect>
{
  final EdgeInsets room;
  final double open;

  const _FoldClipper(this.room, this.open);

  @override
  Rect getClip(Size size)
  {
    return Rect.fromLTRB(-room.left, -room.top, size.width + room.right, size.height + room.bottom * open);
  }

  @override
  bool shouldReclip(_FoldClipper old) => old.room != room || old.open != open;
}
