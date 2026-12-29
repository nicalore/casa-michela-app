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
