import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

// An exclamation mark beside a section that asks for attention for a while.
class AttentionMark extends StatelessWidget
{
  static const double size = 18;

  // Between the name and the mark.
  static const double gap = 7;

  const AttentionMark({super.key});

  @override
  Widget build(BuildContext context)
  {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: AppTheme.modifiedAccentSurface, shape: BoxShape.circle),
      child: Icon(Icons.priority_high_rounded, size: 13, color: AppTheme.modifiedAccent),
    );
  }
}

// A name with the mark beside it while there is something to open.
class MarkedText extends StatelessWidget
{
  // Less than any line of text: coming or going, the mark moves nothing below.
  static const double _markHeight = 12;

  final String text;
  final TextStyle style;
  final bool marked;

  const MarkedText(this.text, {super.key, required this.style, required this.marked});

  @override
  Widget build(BuildContext context)
  {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(text, style: style)),
        if (marked) ...const [
          SizedBox(width: AttentionMark.gap),
          SizedBox(
            width: AttentionMark.size,
            height: _markHeight,
            child: OverflowBox(maxHeight: AttentionMark.size, child: AttentionMark()),
          ),
        ],
      ],
    );
  }
}
