import '../../../../core/language/app_language.dart';
import '../../../../core/utils/closing_holidays.dart';
import '../../../../core/utils/week_range.dart';
import 'combined_hours.dart';

String get kWeeklyHoursTitle => tr('Orario settimanale', 'Weekly hours');
String get kStandardHoursTitle => tr('Orario standard', 'Standard hours');
String get kUpcomingVariationsTitle => tr('Prossime variazioni', 'Upcoming schedule changes');

String get kNoStandardHours => tr('Nessun orario standard configurato.', 'No standard hours set up.');
String get kNoUpcomingVariations => tr('Nessuna variazione programmata.', 'No schedule changes planned.');

String get kWeekHoursLoadFailed => tr('Impossibile caricare gli orari della settimana.', "Couldn't load the week's hours.");
String get kVariationsLoadFailed => tr('Impossibile caricare le variazioni programmate.', "Couldn't load the planned schedule changes.");

// Holidays close again: they have no standard hours to go back to.
String variationDeletionWarning(CombinedVariation run)
{
  var onHolidays = true;

  for (var day = run.start; onHolidays && !day.isAfter(run.end); day = addDays(day, 1))
  {
    onHolidays = isClosingHoliday(day);
  }

  final days = run.dateLabel;

  if (run.isSingleDay)
  {
    return onHolidays
        ? tr(
            'La variazione di ${days.toLowerCase()} verrà eliminata e il giorno tornerà chiuso per festività.',
            'The schedule change on $days will be deleted and the day will go back to being closed for the holiday.',
          )
        : tr(
            'La variazione di ${days.toLowerCase()} verrà eliminata e il giorno tornerà all\'orario standard.',
            'The schedule change on $days will be deleted and the day will go back to the standard hours.',
          );
  }

  return onHolidays
      ? tr(
          'La variazione "${days.toLowerCase()}" verrà eliminata e i giorni torneranno chiusi per festività.',
          'The schedule change “$days” will be deleted and the days will go back to being closed for the holidays.',
        )
      : tr(
          'La variazione "${days.toLowerCase()}" verrà eliminata e i giorni torneranno all\'orario standard.',
          'The schedule change “$days” will be deleted and the days will go back to the standard hours.',
        );
}
