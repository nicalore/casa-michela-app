import '../language/app_language.dart';

String get kFourDigitYear => tr('Scrivi l\'anno con quattro cifre', 'Enter the year with four digits');

// As in 05/01/26: a day and a month, but a year not of four digits.
bool lacksFourDigitYear(String date) => RegExp(r'^\d{1,2}/\d{1,2}/(\d{0,3}|\d{5,})$').hasMatch(date);

// What a refused date says: a year not of four digits is named, anything else reads [otherwise].
String refusedDate(String date, String otherwise) => lacksFourDigitYear(date) ? kFourDigitYear : otherwise;
