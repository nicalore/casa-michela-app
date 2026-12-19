// Mirrors app/core/holidays.py: the days the association is closed unless a special opening says otherwise.
const Set<(int, int)> _fixedHolidays = {
  (1, 1),
  (1, 6),
  (4, 25),
  (5, 1),
  (6, 2),
  (8, 15),
  (11, 1),
  (12, 8),
  (12, 24),
  (12, 25),
  (12, 26),
  (12, 31),
};

// Gregorian Easter Sunday, via Gauss' algorithm.
DateTime easterOf(int year)
{
  final a = year % 19;
  final b = year % 4;
  final c = year % 7;
  final k = year ~/ 100;
  final p = (13 + 8 * k) ~/ 25;
  final q = k ~/ 4;
  final m = (15 - p + k - q) % 30;
  final n = (4 + k - q) % 7;
  final d = (19 * a + m) % 30;
  final e = (2 * b + 4 * c + 6 * d + n) % 7;

  if (d == 29 && e == 6)
  {
    return DateTime(year, 4, 19);
  }

  if (d == 28 && e == 6 && (11 * m + 11) % 30 < 19)
  {
    return DateTime(year, 4, 18);
  }

  return DateTime(year, 3, 22 + d + e);
}

bool isClosingHoliday(DateTime day)
{
  if (_fixedHolidays.contains((day.month, day.day)))
  {
    return true;
  }

  final easter = easterOf(day.year);
  final date = DateTime(day.year, day.month, day.day);

  return date == easter || date == DateTime(easter.year, easter.month, easter.day + 1);
}
