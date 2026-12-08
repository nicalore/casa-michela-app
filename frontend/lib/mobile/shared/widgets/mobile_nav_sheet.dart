import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_colours.dart';
import '../../../core/utils/role_label_mapper.dart';
import '../../../features/auth/models/me_response.dart';
import '../../../shared/widgets/holiday_lights.dart';
import '../../layout/mobile_breakpoints.dart';
import '../navigation/mobile_destinations.dart';
import '../navigation/mobile_roles.dart';
import 'mobile_avatar.dart';
import 'mobile_glass_panel.dart';
import 'mobile_pill.dart';
import 'mobile_tour.dart';

const double _headTop = 8;
const double _grabberWidth = 38;
const double _grabberHeight = 5;
const double _grabberGap = 6;
const double _headRowHeight = 32;
const double _headBottom = 11;
const double _collapsedHeight = _headTop + _grabberHeight + _grabberGap + _headRowHeight + _headBottom;

// The system inset takes the place of the head's bottom margin rather than adding to it.
double _spareInset(double inset) => math.max(0, inset - _headBottom);

const double _radius = 28;
const double _sidePadding = 20;
const double _bottomPadding = 20;

const double _topClearance = 24;

// Above the top edge for the festive lights and their glow.
const double _lightsRoom = 30;

const Duration _hideDuration = Duration(milliseconds: 260);

const Duration _rollDuration = Duration(milliseconds: 260);

const double _rowHeight = 52;

// A row with something waiting, tinted in a pale gold.
Color get _litRow => ThemeColours.of(0xFFFBF1DE);
const double _litRowRadius = 14;
const double _separatorHeight = 17;
const double _identityHeight = 70;

const double _scrimAlpha = 0.42;

// The lit bar runs past the screen's bottom edge, so only its top corners show.
const EdgeInsets _tourSheetInflate = EdgeInsets.fromLTRB(2, 2, 2, 60);
const EdgeInsets _tourSectionsInflate = EdgeInsets.symmetric(horizontal: -8, vertical: 4);

enum MobileNavAction { changeRole, logout }

// Pages scroll under the sheet and pad their end by collapsedHeightFor.
class MobileNavSheet extends StatefulWidget
{
  final MeResponse user;
  final List<MobileDestination> destinations;
  final List<MobileDestination> userDestinations;

  final String current;

  // Completes once the chosen page is in, ready under the still open sheet.
  final Future<void> Function(String slug) onDestination;
  final ValueChanged<MobileNavAction> onAction;

  // Raised while a contextual sheet is up; set by showMobileSheet.
  static final ValueNotifier<bool> hidden = ValueNotifier<bool>(false);

  // Shared on tablets by the login card and the contextual sheets.
  static const double tabletWidth = 520;

  // 0 closed, 1 open, clamped; the page underneath follows it.
  static ValueListenable<double> get openness => _openness;
  static final ValueNotifier<double> _openness = ValueNotifier<double>(0);

  // A tour stepping back closes it.
  static void close() => _shown?._close();
  static _MobileNavSheetState? _shown;

  // Critically damped: no bounce at the ends. The shell changes section on it with the menu closed.
  static final SpringDescription spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 380,
  );

  // The login card turns into this glass on sign-in.
  static BoxDecoration get glass => BoxDecoration(
    color: MobileGlassPanel.sheetTint.withValues(alpha: MobileGlassPanel.sheetAlpha),
    border: Border(top: BorderSide(color: AppTheme.surfaceEdge.withValues(alpha: 0.7))),
    borderRadius: const BorderRadius.vertical(top: Radius.circular(_radius)),
    boxShadow: MobileGlassPanel.sheetShadow,
  );

  const MobileNavSheet({
    super.key,
    required this.user,
    required this.destinations,
    required this.userDestinations,
    required this.current,
    required this.onDestination,
    required this.onAction,
  });

  // View padding, not the keyboard's: pages behind a typing sheet stay laid out.
  static double collapsedHeightFor(BuildContext context)
  {
    return _collapsedHeight + _spareInset(MediaQuery.viewPaddingOf(context).bottom);
  }

  static Rect collapsedRectFor(BuildContext context, Size size)
  {
    final double width = MobileBreakpoints.of(context).isTablet ? tabletWidth : size.width;
    final double height = collapsedHeightFor(context);

    return Rect.fromLTWH((size.width - width) / 2, size.height - height, width, height);
  }

  @override
  State<MobileNavSheet> createState() => _MobileNavSheetState();
}

class _MobileNavSheetState extends State<MobileNavSheet> with SingleTickerProviderStateMixin
{
  // A spring stops within a tolerance of its target, never exactly on it.
  static const double _epsilon = 0.001;

  static const double _nearlyClosed = 0.01;

  // In sheet travels per second.
  static const double _flickVelocity = 1.2;

  // 0 closed, 1 open.
  late final AnimationController _open = AnimationController.unbounded(vsync: this, value: 0)
    ..addListener(() => MobileNavSheet._openness.value = _open.value.clamp(0.0, 1.0));

  // Pixels between closed and open; set in build, read by the drag.
  double _travel = 0;

  double _closed = 0;

  // Under the closed head row: a swipe up from there is the system's way home.
  double _systemEdge = 0;
  bool _fromSystemEdge = false;

  // Flutter ends a drag the system took over with its velocity, which would fling the sheet open.
  bool _cancelled = false;

  @override
  void initState()
  {
    super.initState();
    MobileNavSheet._shown = this;
  }

  @override
  void dispose()
  {
    if (MobileNavSheet._shown == this)
    {
      MobileNavSheet._shown = null;
    }

    _open.dispose();
    super.dispose();
  }

  bool get _isOpen => _open.value > 0.5;

  bool get _isClosed => _open.value <= _epsilon;

  void _settle(double target, {double velocity = 0})
  {
    _open
        .animateWith(SpringSimulation(MobileNavSheet.spring, _open.value, target, velocity))
        .whenComplete(()
    {
      // Also called when a new drag cancels the spring, which must not snap.
      if (mounted && !_open.isAnimating && (_open.value - target).abs() < 0.01)
      {
        _open.value = target;
      }
    });
  }

  String? _arriving;

  bool get _locked => _arriving != null;

  void _toggle()
  {
    if (!_locked)
    {
      _settle(_isOpen ? 0 : 1);
    }
  }

  void _close()
  {
    if (!_locked)
    {
      _settle(0);
    }
  }

  void _onPointerDown(PointerDownEvent event)
  {
    final double height = _closed + _travel * _open.value.clamp(0.0, 1.0);

    _fromSystemEdge = event.localPosition.dy > height - _systemEdge;
    _cancelled = false;
  }

  void _onDragUpdate(DragUpdateDetails details)
  {
    if (_travel <= 0 || _locked || _fromSystemEdge)
    {
      return;
    }

    _open.value = (_open.value - details.primaryDelta! / _travel).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details)
  {
    if (_travel <= 0 || _locked || _fromSystemEdge)
    {
      return;
    }

    final double velocity = _cancelled ? 0 : -details.primaryVelocity! / _travel;

    final double target = velocity.abs() > _flickVelocity
        ? (velocity > 0 ? 1 : 0)
        : (_open.value > 0.5 ? 1 : 0);

    _settle(target, velocity: velocity);
  }

  List<MobileDestination> get _others
  {
    return [for (final d in widget.destinations) if (d.slug != widget.current) d];
  }

  List<MobileDestination> get _otherUserDestinations
  {
    return [for (final d in widget.userDestinations) if (d.slug != widget.current) d];
  }

  // Must mirror _buildRows.
  double _contentHeight(double inset)
  {
    final int userRows = _otherUserDestinations.length +
        (mobileRolesOf(widget.user).length > 1 ? 1 : 0) +
        1;

    return _collapsedHeight +
        _spareInset(inset) +
        _separatorHeight +
        _others.length * _rowHeight +
        _separatorHeight +
        userRows * _rowHeight +
        _separatorHeight +
        _identityHeight +
        _bottomPadding +
        inset;
  }

  void _choose(VoidCallback act)
  {
    if (_locked)
    {
      return;
    }

    _settle(0);
    act();
  }

  // Closes on the page complete rather than on its wheel.
  Future<void> _chooseDestination(String slug) async
  {
    if (_locked)
    {
      return;
    }

    setState(() => _arriving = slug);
    await widget.onDestination(slug);

    if (!mounted)
    {
      return;
    }

    setState(() => _arriving = null);
    _settle(0);
  }

  // Sign-out turns the bar back into the login card, so wait until nearly closed.
  void _chooseOnceClosed(VoidCallback act)
  {
    if (_locked)
    {
      return;
    }

    _settle(0);

    void check()
    {
      // A drag cancelling the spring still commits the choice.
      if (_open.value <= _nearlyClosed || !_open.isAnimating)
      {
        _open.removeListener(check);
        act();
      }
    }

    _open.addListener(check);
  }

  // The festive string lies on the top edge and rides up with it as the menu opens.
  Widget _buildLights()
  {
    return Positioned(
      left: 0,
      right: 0,
      top: -_lightsRoom,
      height: _lightsRoom + _radius,
      child: LayoutBuilder(
        builder: (context, constraints) => HolidayLights(
          user: widget.user,
          shape: HolidayLightsShape.menu,
          frame: Rect.fromLTWH(0, _lightsRoom, constraints.maxWidth, _radius),
        ),
      ),
    );
  }

  Widget _buildHead()
  {
    final MobileDestination current = [...widget.destinations, ...widget.userDestinations]
        .firstWhere((d) => d.slug == widget.current);

    return MobileTourTarget(
      id: kMobileTourNavHead,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        onVerticalDragUpdate: _onDragUpdate,
        onVerticalDragEnd: _onDragEnd,
        child: MobileNavHead(destination: current, turn: _open),
      ),
    );
  }

  Widget _buildSeparator()
  {
    return Container(
      height: 1,
      margin: const EdgeInsets.symmetric(horizontal: _sidePadding + 12, vertical: (_separatorHeight - 1) / 2),
      color: AppTheme.trialInk.withValues(alpha: 0.12),
    );
  }

  Widget _buildIdentity()
  {
    final MeResponse user = widget.user;

    return SizedBox(
      height: _identityHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: _sidePadding + 4),
        child: Row(
          children: [
            MobileAvatar(
              firstName: user.firstName,
              lastName: user.lastName,
              imageUrl: user.profileImageUrl,
              size: 46,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user.fullName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.trialInk,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    RoleLabelMapper.toLabel(user.activeRole, feminine: user.gender == 'F').toUpperCase(),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1,
                      color: AppTheme.trialInk.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildRows(double inset)
  {
    final MeResponse user = widget.user;

    return [
      // Keeps the system inset under the closed head blank.
      SizedBox(height: _spareInset(inset)),
      _buildSeparator(),
      // Every destination, own page and settings included; role change and logout stay out.
      MobileTourTarget(
        id: kMobileTourNavSections,
        inflate: _tourSectionsInflate,
        child: Column(
          children: [
            for (final destination in _others)
              _SheetRow(
                icon: destination.icon,
                label: destination.label,
                muted: !destination.available,
                trailing: destination.slug == _arriving
                    ? const _RowSpinner()
                    : destination.available
                        ? null
                        : MobilePill(tr('In arrivo', 'Coming soon'), tone: MobilePillTone.teal),
                onTap: destination.available ? () => _chooseDestination(destination.slug) : null,
              ),
            _buildSeparator(),
            for (final destination in _otherUserDestinations)
              _CountedRow(
                count: destination.count,
                builder: (count) => _SheetRow(
                  icon: destination.icon,
                  label: destination.label,
                  lit: count > 0,
                  trailing: destination.slug == _arriving
                      ? const _RowSpinner()
                      : count > 0
                          ? _CountBadge(count)
                          : null,
                  onTap: () => _chooseDestination(destination.slug),
                ),
              ),
          ],
        ),
      ),
      if (mobileRolesOf(user).length > 1)
        _SheetRow(
          icon: Icons.swap_horiz_rounded,
          label: tr('Cambia ruolo', 'Change role'),
          onTap: () => _choose(() => widget.onAction(MobileNavAction.changeRole)),
        ),
      _SheetRow(
        icon: Icons.logout_rounded,
        label: tr('Logout', 'Sign out'),
        danger: true,
        onTap: () => _chooseOnceClosed(() => widget.onAction(MobileNavAction.logout)),
      ),
      _buildSeparator(),
      _buildIdentity(),
      SizedBox(height: _bottomPadding + inset),
    ];
  }

  Widget _buildScrim()
  {
    return AnimatedBuilder(
      animation: _open,
      builder: (context, _)
      {
        final double progress = _open.value.clamp(0.0, 1.0);

        return IgnorePointer(
          ignoring: _isClosed,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _close,
            child: ColoredBox(
              color: AppTheme.trialDeepWater.withValues(alpha: _scrimAlpha * progress),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context)
  {
    // Not the whole MediaQuery: each keyboard frame of a sheet would rebuild the menu.
    final EdgeInsets padding = MediaQuery.viewPaddingOf(context);
    final double inset = padding.bottom;
    final bool tablet = MobileBreakpoints.of(context).isTablet;

    return LayoutBuilder(
      builder: (context, constraints)
      {
        final double closed = _collapsedHeight + _spareInset(inset);
        final double tallest = constraints.maxHeight - padding.top - _topClearance;
        final double open = math.min(_contentHeight(inset), tallest);

        _closed = closed;
        _systemEdge = _headBottom + _spareInset(inset);
        _travel = open - closed;

        return Stack(
          fit: StackFit.expand,
          children: [
            _buildScrim(),
            Align(
              alignment: Alignment.bottomCenter,
              child: ValueListenableBuilder<bool>(
                valueListenable: MobileNavSheet.hidden,
                builder: (context, away, child) => AnimatedSlide(
                  offset: Offset(0, away ? 1 : 0),
                  duration: _hideDuration,
                  curve: Curves.easeOutCubic,
                  child: child,
                ),
                child: SizedBox(
                  width: tablet ? MobileNavSheet.tabletWidth : double.infinity,
                  child: AnimatedBuilder(
                    animation: _open,
                    builder: (context, child) => PopScope(
                      canPop: _isClosed,
                      onPopInvokedWithResult: (didPop, _)
                      {
                        if (!didPop)
                        {
                          _close();
                        }
                      },
                      child: SizedBox(
                        height: closed + _travel * _open.value.clamp(0.0, 1.0),
                        child: MobileTourTarget(
                          id: kMobileTourNavSheet,
                          inflate: _tourSheetInflate,
                          radius: _radius,
                          child: child!,
                        ),
                      ),
                    ),
                    // Sees the pointer before the drags do, the head's included.
                    child: Listener(
                      onPointerDown: _onPointerDown,
                      onPointerCancel: (_) => _cancelled = true,
                      child: GestureDetector(
                        // The list wins the arena when it can scroll.
                        onVerticalDragUpdate: _onDragUpdate,
                        onVerticalDragEnd: _onDragEnd,
                        child: Stack(
                          fit: StackFit.expand,
                          clipBehavior: Clip.none,
                          children: [
                            _Glass(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _buildHead(),
                                  Expanded(
                                    child: ListView(
                                      padding: EdgeInsets.zero,
                                      physics: open < _contentHeight(inset)
                                          ? const ClampingScrollPhysics()
                                          : const NeverScrollableScrollPhysics(),
                                      children: _buildRows(inset),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            _buildLights(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

// Also drawn by the sign-in handover.
class MobileNavHead extends StatelessWidget
{
  final MobileDestination destination;
  final Animation<double> turn;

  const MobileNavHead({super.key, required this.destination, this.turn = kAlwaysDismissedAnimation});

  @override
  Widget build(BuildContext context)
  {
    return Padding(
      padding: const EdgeInsets.fromLTRB(_sidePadding + 2, _headTop, _sidePadding + 2, _headBottom),
      child: Column(
        children: [
          Container(
            width: _grabberWidth,
            height: _grabberHeight,
            decoration: BoxDecoration(
              color: AppTheme.trialOcean.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(_grabberHeight / 2),
            ),
          ),
          const SizedBox(height: _grabberGap),
          SizedBox(
            height: _headRowHeight,
            child: Row(
              children: [
                Expanded(
                  child: ClipRect(
                    child: AnimatedSwitcher(
                      duration: _rollDuration,
                      switchInCurve: Curves.easeOutCubic,
                      // Runs in reverse on the way out, so it eases out too.
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (current, previous) => Stack(
                        fit: StackFit.expand,
                        children: [...previous, ?current],
                      ),
                      transitionBuilder: (child, animation)
                      {
                        final bool incoming = child.key == ValueKey(destination.slug);

                        return SlideTransition(
                          position: Tween<Offset>(
                            begin: Offset(0, incoming ? 1 : -1),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        );
                      },
                      child: Row(
                        key: ValueKey(destination.slug),
                        children: [
                          Icon(destination.icon, size: 24, color: AppTheme.trialTealDeepText),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              destination.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.trialDeepWaterText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                AnimatedBuilder(
                  animation: turn,
                  builder: (context, child) => Transform.rotate(
                    angle: math.pi * turn.value.clamp(0.0, 1.0),
                    child: child,
                  ),
                  child: Icon(
                    Icons.keyboard_arrow_up_rounded,
                    size: 26,
                    color: AppTheme.trialInk.withValues(alpha: 0.5),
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

// No blur: it would run every frame while pages scroll underneath.
class _Glass extends StatelessWidget
{
  final Widget child;

  const _Glass({required this.child});

  @override
  Widget build(BuildContext context)
  {
    return DecoratedBox(
      decoration: MobileNavSheet.glass,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(_radius)),
        child: child,
      ),
    );
  }
}

class _RowSpinner extends StatelessWidget
{
  const _RowSpinner();

  @override
  Widget build(BuildContext context)
  {
    return SizedBox.square(
      dimension: 20,
      child: CircularProgressIndicator(strokeWidth: 2.4, color: AppTheme.trialTealDeepText),
    );
  }
}

class _SheetRow extends StatelessWidget
{
  final IconData icon;
  final String label;

  final bool muted;
  final bool danger;

  final Widget? trailing;
  final VoidCallback? onTap;

  // Tinted gold: something there is waiting.
  final bool lit;

  const _SheetRow({
    required this.icon,
    required this.label,
    this.muted = false,
    this.danger = false,
    this.trailing,
    this.onTap,
    this.lit = false,
  });

  @override
  Widget build(BuildContext context)
  {
    final Color text = danger
        ? AppTheme.trialDangerText
        : muted
            ? AppTheme.trialInk.withValues(alpha: 0.45)
            : AppTheme.trialInk;

    final Color glyph = danger
        ? AppTheme.trialDangerText
        : muted
            ? AppTheme.trialTealDeepText.withValues(alpha: 0.45)
            : AppTheme.trialTealDeepText;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _sidePadding),
      child: Semantics(
        button: onTap != null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            height: _rowHeight,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: lit
                ? BoxDecoration(color: _litRow, borderRadius: BorderRadius.circular(_litRowRadius))
                : null,
            child: Row(
              children: [
                Icon(icon, size: 25, color: glyph),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: text,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// Rebuilds with the count when there is one.
class _CountedRow extends StatelessWidget
{
  final ValueListenable<int>? count;
  final Widget Function(int count) builder;

  const _CountedRow({required this.count, required this.builder});

  @override
  Widget build(BuildContext context)
  {
    final ValueListenable<int>? count = this.count;

    if (count == null)
    {
      return builder(0);
    }

    return ValueListenableBuilder<int>(valueListenable: count, builder: (context, value, _) => builder(value));
  }
}

class _CountBadge extends StatelessWidget
{
  final int count;

  const _CountBadge(this.count);

  @override
  Widget build(BuildContext context)
  {
    return Container(
      constraints: const BoxConstraints(minWidth: 24),
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(color: AppTheme.trialGold, borderRadius: BorderRadius.circular(12)),
      child: Center(
        widthFactor: 1,
        child: Text(
          '$count',
          style: GoogleFonts.plusJakartaSans(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.white),
        ),
      ),
    );
  }
}
