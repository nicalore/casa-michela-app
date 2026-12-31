import 'dart:ui' show lerpDouble;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

// From [folded] tall to its child's own height, as [open] goes from 0 to 1. It follows the child at once when
// the window reflows it, which an AnimatedSize would do late.
class FoldingBox extends SingleChildRenderObjectWidget
{
  final double folded;
  final double open;

  const FoldingBox({super.key, required this.folded, required this.open, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFolding(folded, open);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject)
  {
    (renderObject as _RenderFolding).update(folded, open);
  }
}

class _RenderFolding extends RenderShiftedBox
{
  double _folded;
  double _open;

  _RenderFolding(this._folded, this._open) : super(null);

  void update(double folded, double open)
  {
    if (folded != _folded || open != _open)
    {
      _folded = folded;
      _open = open;
      markNeedsLayout();
    }
  }

  @override
  void performLayout()
  {
    child!.layout(constraints.copyWith(minHeight: 0, maxHeight: double.infinity), parentUsesSize: true);
    size = constraints.constrain(Size(child!.size.width, lerpDouble(_folded, child!.size.height, _open)!));
  }

  @override
  void paint(PaintingContext context, Offset offset)
  {
    if (_open > 0 && _open < 1)
    {
      context.pushClipRect(needsCompositing, offset, Offset.zero & size, super.paint);
    }
    else
    {
      super.paint(context, offset);
    }
  }
}
