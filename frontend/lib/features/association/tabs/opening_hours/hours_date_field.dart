import 'package:flutter/material.dart';

import '../../../../core/language/app_language.dart';
import '../../../../core/utils/refused_date.dart';
import '../../../../shared/widgets/app_text_field.dart';
import '../../../../shared/widgets/date_input_formatters.dart';

// Rejects malformed input, a year not of four digits and impossible days like
// 31/02, which DateTime would silently roll over into the next month.
bool isValidDateString(String value)
{
  final parts = value.split('/');

  if (parts.length != 3 || parts[2].length != 4)
  {
    return false;
  }

  final day = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final year = int.tryParse(parts[2]);

  if (day == null || month == null || year == null)
  {
    return false;
  }

  final parsed = DateTime(year, month, day);

  return parsed.year == year && parsed.month == month && parsed.day == day;
}

// [refusedDate] as a sentence, for a snackbar.
String refusedDateError(String value, String otherwise)
{
  return lacksFourDigitYear(value) ? '$kFourDigitYear.' : otherwise;
}

// Only valid on a string isValidDateString has already accepted.
DateTime parseDateString(String value)
{
  final parts = value.split('/');

  return DateTime(int.parse(parts[2]), int.parse(parts[1]), int.parse(parts[0]));
}

String formatDateString(DateTime date)
{
  return '${date.day.toString().padLeft(2, '0')}/'
      '${date.month.toString().padLeft(2, '0')}/${date.year}';
}

class HoursDateField extends StatelessWidget
{
  final String label;
  final TextEditingController controller;
  final ValueChanged<String>? onChanged;

  const HoursDateField({
    super.key,
    required this.label,
    required this.controller,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context)
  {
    return AppTextField(
      controller: controller,
      label: label,
      hintText: tr('gg/mm/aaaa', 'dd/mm/yyyy'),
      inputFormatters: [DateInputFormatter()],
      onChanged: onChanged,
    );
  }
}
