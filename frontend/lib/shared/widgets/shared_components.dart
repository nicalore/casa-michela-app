import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/platform/visual_effects.dart';

const Duration _iconTurn = Duration(milliseconds: 260);

class AnimatedActionButton extends StatefulWidget
{
  final String text;
  final IconData icon;
  final Color baseColor;
  final Color hoverColor;
  final VoidCallback onPressed;

  final double height;

  const AnimatedActionButton({
    super.key,
    required this.text,
    required this.icon,
    required this.baseColor,
    required this.hoverColor,
    required this.onPressed,
    this.height = 56,
  });

  @override
  State<AnimatedActionButton> createState() => _AnimatedActionButtonState();
}

class _AnimatedActionButtonState extends State<AnimatedActionButton>
{
  static const Duration _animationDuration = Duration(milliseconds: 250);

  bool _isHovered = false;
  bool _isPressed = false;

  @override
  Widget build(BuildContext context)
  {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _isPressed = true),
        onTapUp: (_)
        {
          setState(() => _isPressed = false);
          widget.onPressed();
        },
        onTapCancel: () => setState(() => _isPressed = false),
        child: AnimatedScale(
          scale: _isPressed ? 0.95 : 1.0,
          duration: _animationDuration,
          curve: Curves.easeOutQuint,
          child: AnimatedContainer(
            duration: _animationDuration,
            curve: Curves.easeOutQuint,
            height: widget.height,
            decoration: BoxDecoration(
              color: _isHovered ? widget.hoverColor : widget.baseColor,
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: widget.baseColor.withValues(alpha: _isHovered ? 0.4 : 0.2),
                  offset: Offset(0, _isHovered ? 8 : 4),
                  blurRadius: _isHovered ? 16 : 8,
                ),
              ],
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(widget.icon, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                Text(
                  widget.text,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    letterSpacing: 1.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class FadeHoverIconButton extends StatefulWidget
{
  final IconData icon;
  final Color color;
  final Color hoverColor;
  final VoidCallback onTap;

  final double iconSize;
  final double padding;

  // How far round the icon is, an arrow's that opens and closes; it turns there little by little.
  final double? turns;

  const FadeHoverIconButton({
    super.key,
    required this.icon,
    required this.color,
    required this.hoverColor,
    required this.onTap,
    this.iconSize = 24,
    this.padding = 6,
    this.turns,
  });

  @override
  State<FadeHoverIconButton> createState() => _FadeHoverIconButtonState();
}

class _FadeHoverIconButtonState extends State<FadeHoverIconButton>
{
  bool _isHovered = false;

  @override
  Widget build(BuildContext context)
  {
    final Widget icon = Icon(widget.icon, color: widget.color, size: widget.iconSize);
    final double? turns = widget.turns;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: EdgeInsets.all(widget.padding),
          decoration: BoxDecoration(
            color: _isHovered ? widget.hoverColor : widget.hoverColor.withValues(alpha: 0.0),
            borderRadius: BorderRadius.circular(10),
          ),
          child: turns == null
              ? icon
              : AnimatedRotation(
                  turns: turns,
                  duration: VisualEffects.on ? _iconTurn : Duration.zero,
                  curve: Curves.easeOutCubic,
                  child: icon,
                ),
        ),
      ),
    );
  }
}

// Transitional alias: migrate call sites to FadeHoverIconButton, then delete it.
typedef StaticHoverIconButton = FadeHoverIconButton;
