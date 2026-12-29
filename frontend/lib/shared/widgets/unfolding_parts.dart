import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

const Duration _unfolding = Duration(milliseconds: 420);
const Duration _resizing = Duration(milliseconds: 220);
const Duration _swapping = Duration(milliseconds: 240);

// Not zero: a zero-length AnimatedSize finishes inside its own layout and asserts.
const Duration _instant = Duration(microseconds: 1);

// The room first, then what fills it; shut the other way round.
const Curve _room = Interval(0, 0.55, curve: Curves.easeInOutCubic);
const Curve _show = Interval(0.5, 1, curve: Curves.easeOut);

// Opens and shuts all its UnfoldingParts as one: they make their room together, then appear together.
class UnfoldingGroup extends StatefulWidget
{
  final bool open;
  final bool animated;
  final Widget child;

  const UnfoldingGroup({super.key, required this.open, this.animated = true, required this.child});

  @override
  State<UnfoldingGroup> createState() => _UnfoldingGroupState();
}

class _UnfoldingGroupState extends State<UnfoldingGroup> with SingleTickerProviderStateMixin
{
  late final AnimationController _controller = AnimationController(vsync: this, value: widget.open ? 1 : 0);

  @override
  void didUpdateWidget(UnfoldingGroup oldWidget)
  {
    super.didUpdateWidget(oldWidget);

    if (widget.open == oldWidget.open)
    {
      return;
    }

    _controller.duration = widget.animated ? _unfolding : Duration.zero;
    widget.open ? _controller.forward() : _controller.reverse();
  }

  @override
  void dispose()
  {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context)
  {
    return _GroupScope(controller: _controller, open: widget.open, animated: widget.animated, child: widget.child);
  }
}

class _GroupScope extends InheritedWidget
{
  final AnimationController controller;
  final bool open;
  final bool animated;

  const _GroupScope({required this.controller, required this.open, required this.animated, required super.child});

  @override
  bool updateShouldNotify(_GroupScope old) => old.open != open || old.animated != animated;
}

class UnfoldingPart extends StatefulWidget
{
  // False beside something as tall, where opening it makes nothing longer.
  final bool lengthens;

  final Widget child;

  const UnfoldingPart({super.key, this.lengthens = true, required this.child});

  @override
  State<UnfoldingPart> createState() => _UnfoldingPartState();
}

class _UnfoldingPartState extends State<UnfoldingPart>
{
  // Shutting, it goes away as it was.
  late Widget _shown = widget.child;

  @override
  Widget build(BuildContext context)
  {
    final _GroupScope group = context.dependOnInheritedWidgetOfExactType<_GroupScope>()!;
    final AnimationController controller = group.controller;
    final Map<Object, double>? hidden = context.dependOnInheritedWidgetOfExactType<_RoomScope>()?.hidden;

    if (group.open || controller.isDismissed)
    {
      _shown = widget.child;
    }

    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) => _PartBox(
        room: _room.transform(controller.value),
        opened: group.open,
        hidden: widget.lengthens ? hidden : null,
        child: child,
      ),
      child: ExcludeFocus(
        excluding: !group.open,
        child: FadeTransition(
          opacity: controller.drive(CurveTween(curve: _show)),
          child: AnimatedSize(
            duration: group.animated && controller.isCompleted ? _resizing : _instant,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _shown,
          ),
        ),
      ),
    );
  }
}

class _PartBox extends SingleChildRenderObjectWidget
{
  final double room;
  final bool opened;
  final Map<Object, double>? hidden;

  const _PartBox({required this.room, required this.opened, required this.hidden, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPart(room, opened, hidden);

  @override
  void updateRenderObject(BuildContext context, _RenderPart renderObject) => renderObject.update(room, opened, hidden);

  @override
  SingleChildRenderObjectElement createElement() => _PartElement(this);
}

class _PartElement extends SingleChildRenderObjectElement
{
  _PartElement(_PartBox super.widget);

  @override
  void debugVisitOnstageChildren(ElementVisitor visitor)
  {
    if ((widget as _PartBox).room > 0)
    {
      super.debugVisitOnstageChildren(visitor);
    }
  }
}

class _RenderPart extends RenderShiftedBox
{
  double _open;
  bool _opened;
  Map<Object, double>? _hidden;

  // Its whole height when last shut: what opens may be taller, and the difference comes little by little.
  double? _shut;

  _RenderPart(this._open, this._opened, this._hidden) : super(null);

  void update(double open, bool opened, Map<Object, double>? hidden)
  {
    if (hidden != _hidden)
    {
      _hidden?.remove(this);
      _hidden = hidden;
      markNeedsLayout();
    }

    _opened = opened;

    if (open != _open)
    {
      _open = open;
      markNeedsLayout();
      markNeedsSemanticsUpdate();
    }
  }

  static BoxConstraints _loose(BoxConstraints constraints)
  {
    return BoxConstraints(minWidth: constraints.minWidth, maxWidth: constraints.maxWidth);
  }

  @override
  double computeMinIntrinsicHeight(double width) => super.computeMinIntrinsicHeight(width) * _open;

  @override
  double computeMaxIntrinsicHeight(double width) => super.computeMaxIntrinsicHeight(width) * _open;

  @override
  Size computeDryLayout(BoxConstraints constraints)
  {
    final Size full = child!.getDryLayout(_loose(constraints));

    return constraints.constrain(Size(full.width, full.height * _open));
  }

  @override
  void performLayout()
  {
    child!.layout(_loose(constraints), parentUsesSize: true);

    final double full = child!.size.height;

    if (_shut == null || (!_opened && _open == 0))
    {
      _shut = full;
    }

    size = constraints.constrain(Size(child!.size.width, full * _open));
    _hidden?[this] = ui.lerpDouble(_shut, full, _open)! - full * _open;
  }

  @override
  void detach()
  {
    _hidden?.remove(this);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset)
  {
    if (_open == 1)
    {
      super.paint(context, offset);
    }
    else if (_open > 0)
    {
      context.pushClipRect(needsCompositing, offset, Offset.zero & size, super.paint);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position})
  {
    return _open == 1 && super.hitTestChildren(result, position: position);
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor)
  {
    if (_open > 0)
    {
      super.visitChildrenForSemantics(visitor);
    }
  }
}

// Leaves blank, under its child, the height the UnfoldingParts inside still hide: the window around it
// stays still as they open. Never so much that the blank would have to be scrolled.
class UnfoldingRoom extends StatefulWidget
{
  // Null: what the scroll view around it leaves.
  final double? atMost;

  final Widget child;

  const UnfoldingRoom({super.key, this.atMost, required this.child});

  @override
  State<UnfoldingRoom> createState() => _UnfoldingRoomState();
}

class _UnfoldingRoomState extends State<UnfoldingRoom>
{
  final Map<Object, double> _hidden = Map.identity();

  @override
  Widget build(BuildContext context)
  {
    return _RoomScope(
      hidden: _hidden,
      child: _RoomBox(
        hidden: _hidden,
        atMost: widget.atMost,
        window: widget.atMost == null ? MediaQuery.sizeOf(context) : null,
        child: widget.child,
      ),
    );
  }
}

class _RoomScope extends InheritedWidget
{
  final Map<Object, double> hidden;

  const _RoomScope({required this.hidden, required super.child});

  @override
  bool updateShouldNotify(_RoomScope old) => old.hidden != hidden;
}

class _RoomBox extends SingleChildRenderObjectWidget
{
  final Map<Object, double> hidden;
  final double? atMost;

  // Another size leaves another room.
  final Size? window;

  const _RoomBox({required this.hidden, required this.atMost, required this.window, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderRoom(hidden, atMost, window);

  @override
  void updateRenderObject(BuildContext context, _RenderRoom renderObject) => renderObject.update(atMost, window);
}

class _RenderRoom extends RenderShiftedBox
{
  final Map<Object, double> hidden;

  double? _atMost;
  Size? _window;
  double _tallest = 0;

  // What the scroll view around it leaves, known once all of it is laid out.
  double _left = double.infinity;

  _RenderRoom(this.hidden, this._atMost, this._window) : super(null);

  void update(double? atMost, Size? window)
  {
    if (atMost != _atMost || window != _window)
    {
      _atMost = atMost;
      _window = window;
      markNeedsLayout();
    }
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => child!.getDryLayout(constraints);

  @override
  void performLayout()
  {
    child!.layout(constraints, parentUsesSize: true);

    final Size own = child!.size;

    if (hidden.isEmpty)
    {
      _tallest = 0;
      size = own;

      return;
    }

    _tallest = math.max(_tallest, hidden.values.fold(own.height, (sum, height) => sum + height));
    size = constraints.constrain(Size(own.width, math.max(own.height, math.min(_tallest, _atMost ?? _left))));

    if (_atMost == null)
    {
      SchedulerBinding.instance.addPostFrameCallback((_) => _measureLeft());
    }
  }

  void _measureLeft()
  {
    if (!attached || !hasSize)
    {
      return;
    }

    RenderBox inner = this;
    RenderObject? outer = inner.parent;
    double around = 0;

    while (outer is RenderBox && outer is! RenderAbstractViewport)
    {
      // Still on its way to the new size, it says nothing of what lies around.
      if (outer is! RenderAnimatedSize)
      {
        around += outer.size.height - inner.size.height;
      }

      inner = outer;
      outer = inner.parent;
    }

    if (outer is! RenderBox)
    {
      return;
    }

    final double left = outer.constraints.maxHeight - around;

    final bool counts = (math.min(_tallest, left) - math.min(_tallest, _left)).abs() > 0.5;
    _left = left;

    // At the next frame: what else runs after this one may still look at the layout.
    if (counts)
    {
      SchedulerBinding.instance.scheduleFrameCallback((_)
      {
        if (attached)
        {
          markNeedsLayout();
        }
      });
    }
  }
}

// Swaps what it shows on the spot, the old gone before the new comes, in the room of the largest of [sizes].
class SteadySwitcher extends StatelessWidget
{
  final bool animated;
  final AlignmentGeometry alignment;

  // Never seen.
  final List<Widget> sizes;

  // Keyed; null shows nothing.
  final Widget? child;

  const SteadySwitcher({
    super.key,
    this.animated = true,
    this.alignment = AlignmentDirectional.topStart,
    required this.sizes,
    required this.child,
  });

  @override
  Widget build(BuildContext context)
  {
    return Stack(
      alignment: alignment,
      children: [
        IndexedStack(index: null, children: sizes),
        AnimatedSwitcher(
          duration: animated ? _swapping : Duration.zero,
          switchInCurve: const Interval(0.5, 1),
          switchOutCurve: const Interval(0.5, 1),
          layoutBuilder: (current, previous) => Stack(alignment: alignment, children: [...previous, ?current]),
          child: child ?? const SizedBox.shrink(),
        ),
      ],
    );
  }
}
