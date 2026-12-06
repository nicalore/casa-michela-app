import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_colours.dart';

const Duration _enterDuration = Duration(milliseconds: 450);
const Duration _exitDuration = Duration(milliseconds: 250);
const Duration _defaultVisibleDuration = Duration(seconds: 5);

// Longer, so there is time to reach the button.
const Duration _withButtonVisibleDuration = Duration(seconds: 10);

const Duration kUntilDismissed = Duration(days: 1);

const Offset _enterOffset = Offset(0, 1.5);

const double _bottomMargin = 24;

// Also the button's height: no taller than the icon, offering it never grows the bar.
const double _iconSize = 28;
const double _horizontalMargin = 20;

enum SnackBarTone
{
  info,
  warning,
  error,
}

class _SnackBarStyle
{
  final Color background;
  final Color border;
  final Color iconColor;
  final Color textColor;
  final IconData icon;

  const _SnackBarStyle({
    required this.background,
    required this.border,
    required this.iconColor,
    required this.textColor,
    required this.icon,
  });

  // In the dark the reds light up, as the info text does, or they sink into the dark box.
  static _SnackBarStyle get error => _SnackBarStyle(
    background: ThemeColours.fixed(0xFFFFEBEE),
    border: ThemeColours.fixed(0xFFFFCDD2),
    iconColor: ThemeColours.isDark ? const Color(0xFFFC7B71) : const Color(0xFFD32F2F),
    textColor: ThemeColours.isDark ? const Color(0xFFF6C3BD) : const Color(0xFFC62828),
    icon: Icons.error_rounded,
  );

  static _SnackBarStyle get info => _SnackBarStyle(
    background: ThemeColours.fixed(0xFFE3F2FD),
    border: AppTheme.primaryText.withValues(alpha: 0.2),
    iconColor: AppTheme.primaryText,
    textColor: ThemeColours.fixedLit(0xFF002244),
    icon: Icons.check_circle_rounded,
  );

  static _SnackBarStyle get warning => _SnackBarStyle(
    background: AppTheme.modifiedAccentSurface,
    border: AppTheme.modifiedAccent.withValues(alpha: 0.25),
    iconColor: AppTheme.modifiedAccent,
    textColor: AppTheme.modifiedAccent,
    icon: Icons.warning_amber_rounded,
  );

  static _SnackBarStyle of(SnackBarTone tone)
  {
    return switch (tone)
    {
      SnackBarTone.info => info,
      SnackBarTone.warning => warning,
      SnackBarTone.error => error,
    };
  }
}

// Over every page and dialog, outside what a dialog snapshots and blurs behind it: a banner
// caught in that picture would stay there, blurred, after leaving.
final GlobalKey<OverlayState> _bannerOverlay = GlobalKey<OverlayState>(debugLabel: 'banners');

class BannerLayer extends StatelessWidget
{
  const BannerLayer({super.key});

  @override
  Widget build(BuildContext context) => Overlay(key: _bannerOverlay);
}

// The banners' layer where the app has one, else the root overlay: over the dialogs either way.
OverlayState bannerOverlayOf(BuildContext context)
{
  return _bannerOverlay.currentState ?? Overlay.of(context, rootOverlay: true);
}

class SnackBarButton
{
  final String label;
  final VoidCallback onPressed;

  const SnackBarButton({required this.label, required this.onPressed});
}

abstract final class CustomSnackBar
{
  static OverlayEntry? _currentOverlayEntry;

  static GlobalKey<_SnackBarAnimationWidgetState>? _currentKey;

  // [tone] wins where given; otherwise [isError] picks the tone.
  // [above]: room from the window's bottom the bar keeps clear (a page's buttons pinned there).
  static void show({
    required BuildContext context,
    required String message,
    bool isError = false,
    SnackBarTone? tone,
    Duration? duration,
    SnackBarButton? button,
    double above = 0,
  })
  {
    dismiss();

    // Not a page's overlay: that puts the banner under a dialog, blurred by its backdrop.
    final overlay = bannerOverlayOf(context);
    late OverlayEntry entry;

    final key = GlobalKey<_SnackBarAnimationWidgetState>();

    entry = OverlayEntry(
      builder: (context) => _SnackBarAnimationWidget(
        key: key,
        message: message,
        tone: tone ?? (isError ? SnackBarTone.error : SnackBarTone.info),
        duration: duration ?? _visibleDurationWith(button),
        button: button,
        above: above,
        // A newer snackbar may have replaced this fading entry: it must not be removed twice.
        onDismissed: ()
        {
          if (_currentOverlayEntry == entry)
          {
            entry.remove();
            _currentOverlayEntry = null;
            _currentKey = null;
          }
        },
      ),
    );

    _currentOverlayEntry = entry;
    _currentKey = key;
    overlay.insert(entry);
  }

  static bool keepShowing({SnackBarButton? button})
  {
    final state = _currentKey?.currentState;

    if (state == null)
    {
      return false;
    }

    state.keepFor(_visibleDurationWith(button), button: button);

    return true;
  }

  static Duration _visibleDurationWith(SnackBarButton? button)
  {
    return button == null ? _defaultVisibleDuration : _withButtonVisibleDuration;
  }

  static void dismiss()
  {
    _currentOverlayEntry?.remove();
    _currentOverlayEntry = null;
    _currentKey = null;
  }
}

class _SnackBarAnimationWidget extends StatefulWidget
{
  final String message;
  final SnackBarTone tone;
  final Duration duration;
  final SnackBarButton? button;
  final VoidCallback onDismissed;
  final double above;

  const _SnackBarAnimationWidget({
    super.key,
    required this.message,
    required this.tone,
    required this.duration,
    required this.onDismissed,
    this.button,
    this.above = 0,
  });

  @override
  State<_SnackBarAnimationWidget> createState() => _SnackBarAnimationWidgetState();
}

class _SnackBarAnimationWidgetState extends State<_SnackBarAnimationWidget>
    with SingleTickerProviderStateMixin
{
  late final AnimationController _animationController;
  late final Animation<double> _opacityAnimation;
  late final Animation<Offset> _slideAnimation;

  Timer? _dismissTimer;

  late SnackBarButton? _button = widget.button;

  bool _isLeaving = false;

  @override
  void initState()
  {
    super.initState();

    _animationController = AnimationController(
      vsync: this,
      duration: _enterDuration,
    );

    _opacityAnimation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.linear,
    );

    _slideAnimation = Tween<Offset>(
      begin: _enterOffset,
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: Curves.easeOutBack,
      ),
    );

    _animationController.forward();
    _dismissTimer = Timer(widget.duration, _startExitAnimation);
  }

  void keepFor(Duration duration, {SnackBarButton? button})
  {
    _dismissTimer?.cancel();
    _dismissTimer = Timer(duration, _startExitAnimation);

    if (button != null)
    {
      setState(() => _button = button);
    }
  }

  // Leaves before acting, and only once: a second click must not repeat the action.
  void _press(SnackBarButton button)
  {
    if (_isLeaving)
    {
      return;
    }

    _dismissTimer?.cancel();
    _startExitAnimation();
    button.onPressed();
  }

  @override
  void dispose()
  {
    _dismissTimer?.cancel();
    _animationController.dispose();
    super.dispose();
  }

  void _startExitAnimation()
  {
    if (!mounted)
    {
      return;
    }

    _isLeaving = true;

    _animationController
        .animateTo(0.0, duration: _exitDuration, curve: Curves.easeIn)
        .then((_) => widget.onDismissed());
  }

  @override
  Widget build(BuildContext context)
  {
    final style = _SnackBarStyle.of(widget.tone);
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Positioned(
      bottom: bottomPadding + (widget.above > 0 ? widget.above : _bottomMargin),
      left: _horizontalMargin,
      right: _horizontalMargin,
      child: Material(
        color: Colors.transparent,
        child: SlideTransition(
          position: _slideAnimation,
          child: FadeTransition(
            opacity: _opacityAnimation,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                color: style.background,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: style.border, width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    offset: const Offset(0, 6),
                    blurRadius: 20,
                  ),
                ],
              ),
              child: Row(
                children: [
                  Icon(style.icon, color: style.iconColor, size: _iconSize),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      widget.message,
                      // google_fonts uses its own family name; 'Plus Jakarta Sans' falls back.
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: style.textColor,
                        height: 1.3,
                      ),
                    ),
                  ),
                  if (_button case final button?) ...[
                    const SizedBox(width: 16),
                    _SnackBarButtonView(
                      label: button.label,
                      style: style,
                      onTap: () => _press(button),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SnackBarButtonView extends StatefulWidget
{
  final String label;
  final _SnackBarStyle style;
  final VoidCallback onTap;

  const _SnackBarButtonView({
    required this.label,
    required this.style,
    required this.onTap,
  });

  @override
  State<_SnackBarButtonView> createState() => _SnackBarButtonViewState();
}

class _SnackBarButtonViewState extends State<_SnackBarButtonView>
{
  bool _hover = false;

  @override
  Widget build(BuildContext context)
  {
    final style = widget.style;

    // Opaque both ways: lerping a translucent white into a translucent red dips darker midway.
    Color over(Color color) => Color.alphaBlend(color, style.background);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          height: _iconSize,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: over(_hover ? style.iconColor.withValues(alpha: 0.1) : AppTheme.surface.withValues(alpha: 0.6)),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: over(style.iconColor.withValues(alpha: _hover ? 0.7 : 0.4)), width: 1.5),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: style.textColor,
            ),
          ),
        ),
      ),
    );
  }
}
