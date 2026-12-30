import 'package:flutter/material.dart';

import '../../../core/utils/week_range.dart';

// Clear of the cell's two sides, for the month and for the state's word under it.
const double kMonthLabelRoom = 2;
const double kMonthWordRoom = 8;

// «Gen», over a month's cell.
String shortMonthLabel(DateTime month)
{
  final String name = formatMonthName(month);

  return '${name[0].toUpperCase()}${name.substring(1, 3)}';
}

// The style at which the longest of the texts takes [room] on one line: the same for all, so none stands out.
TextStyle monthTextStyle(BuildContext context, TextStyle style, Iterable<String> texts, double room)
{
  double widest = 0;

  for (final String text in texts)
  {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();

    widest = painter.width > widest ? painter.width : widest;
    painter.dispose();
  }

  return widest <= room || room <= 0 ? style : style.copyWith(fontSize: style.fontSize! * room / widest);
}
