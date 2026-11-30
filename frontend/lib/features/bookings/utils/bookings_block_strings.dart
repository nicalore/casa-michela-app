import '../../../core/language/app_language.dart';
import '../../../core/utils/week_range.dart';

// Who books for a blocked pupil, as the server says it.
enum BlockBooker { parents, autonomous, alone }

BlockBooker blockBookerOf(String? raw)
{
  return switch (raw)
  {
    'AUTONOMOUS' => BlockBooker.autonomous,
    'ALONE' => BlockBooker.alone,
    _ => BlockBooker.parents,
  };
}

// Who reads the families' notice.
enum BlockReader { parent, alone, autonomous, reader }

String get kBlockBookingsLabel => tr('BLOCCA PRENOTAZIONI', 'BLOCK BOOKINGS');
String get kUnblockBookingsLabel => tr('SBLOCCA PRENOTAZIONI', 'UNBLOCK BOOKINGS');
String get kBlockEyebrow => tr('Prenotazioni', 'Bookings');
String get kBlockConfirm => tr('BLOCCA', 'BLOCK');
String get kUnblockConfirm => tr('SBLOCCA', 'UNBLOCK');
String get kBookingsBlocked => tr('Prenotazioni bloccate.', 'Bookings blocked.');
String get kBookingsUnblocked => tr('Prenotazioni sbloccate.', 'Bookings unblocked.');
String get kBookingsUnblockedByPayment => tr('Le prenotazioni sono state sbloccate.', 'Bookings have been unblocked.');
String get kToPayments => tr('VAI AI PAGAMENTI', 'GO TO PAYMENTS');

String bookingsUnblockedOf(String fullName) => tr(
      'Le prenotazioni di $fullName sono state sbloccate.',
      "$fullName's bookings have been unblocked.",
    );

// After a family's payment in the app; null name: the pupil paid for themself.
String bookAgain(String? firstName) => firstName == null
    ? tr('Puoi di nuovo prenotare.', 'You can book again.')
    : tr('Puoi di nuovo prenotare per $firstName.', 'You can book for $firstName again.');

String blockedSinceLine(DateTime since) => tr(
      'Prenotazioni bloccate da ${weekdayFullName(since.weekday).toLowerCase()} ${formatDayMonthFull(since)}',
      'Bookings blocked since ${weekdayFullName(since.weekday)} ${formatDayMonthFull(since)}',
    );

String _object(String? gender) => switch (gender)
{
  'F' => 'her',
  'M' => 'him',
  _ => 'them',
};

String _possessive(String? gender) => switch (gender)
{
  'F' => 'her',
  'M' => 'his',
  _ => 'their',
};

String _cancelled(int lessons, String? gender)
{
  if (lessons == 0)
  {
    return '';
  }

  if (lessons == 1)
  {
    return tr(
      ', e la sua lezione non ancora iniziata verrà cancellata',
      ', and ${_possessive(gender)} lesson not yet started will be cancelled',
    );
  }

  return tr(
    ', e le sue $lessons lezioni non ancora iniziate verranno cancellate',
    ', and ${_possessive(gender)} $lessons lessons not yet started will be cancelled',
  );
}

// The block confirmation around the bold name: (before, after).
(String, String) blockMessage(BlockBooker booker, {required String? gender, required int lessons})
{
  final String cancelled = _cancelled(lessons, gender);
  final bool she = gender == 'F';

  return switch (booker)
  {
    BlockBooker.alone => (
      '',
      tr(
        ' non potrà più prenotare finché i pagamenti non saranno in regola$cancelled.',
        " won't be able to book until the payments are up to date$cancelled.",
      ),
    ),
    BlockBooker.autonomous => (
      '',
      tr(
        ' e i suoi genitori non potranno più prenotare finché i pagamenti non saranno in regola$cancelled.',
        " and ${_possessive(gender)} parents won't be able to book until the payments are up to date$cancelled.",
      ),
    ),
    BlockBooker.parents => (
      tr('I genitori di ', ''),
      tr(
        ' non potranno più prenotare per ${she ? 'lei' : 'lui'} finché i pagamenti non saranno in regola$cancelled.',
        "'s parents won't be able to book for ${_object(gender)} until the payments are up to date$cancelled.",
      ),
    ),
  };
}

// The unblock confirmation around the bold name; [due] while the payments are still not in order.
(String, String) unblockMessage(BlockBooker booker, {required String? gender, required bool due})
{
  final String still = due
      ? tr(', anche se i pagamenti non sono ancora in regola', ', even though the payments are not up to date yet')
      : '';
  final bool she = gender == 'F';

  return switch (booker)
  {
    BlockBooker.alone => ('', tr(' potrà di nuovo prenotare$still.', ' will be able to book again$still.')),
    BlockBooker.autonomous => (
      '',
      tr(
        ' e i suoi genitori potranno di nuovo prenotare$still.',
        ' and ${_possessive(gender)} parents will be able to book again$still.',
      ),
    ),
    BlockBooker.parents => (
      tr('I genitori di ', ''),
      tr(
        ' potranno di nuovo prenotare per ${she ? 'lei' : 'lui'}$still.',
        "'s parents will be able to book for ${_object(gender)} again$still.",
      ),
    ),
  };
}

String _names(List<String> names)
{
  if (names.length == 1)
  {
    return names.single;
  }

  final String head = names.sublist(0, names.length - 1).join(', ');

  return tr('$head e ${names.last}', '$head and ${names.last}');
}

// What the families read on Prenotazioni: the title, then the sentence, «per lui», «per lei» or «per loro».
(String, String) blockedNotice({required List<({String name, String? gender})> pupils, required BlockReader who})
{
  final String title = tr('Le tue prenotazioni sono bloccate', 'Your bookings are blocked');

  switch (who)
  {
    // A pupil nobody answers for: his wording, without «tue».
    case BlockReader.alone:
      return (
        tr('Le prenotazioni sono bloccate', 'Bookings are blocked'),
        tr(
          'Potrai prenotare di nuovo quando i tuoi pagamenti saranno in regola.',
          'You can book again once your payments are up to date.',
        ),
      );
    case BlockReader.autonomous:
      return (
        title,
        tr(
          'Potrai prenotare di nuovo quando i pagamenti saranno in regola.',
          'You can book again once the payments are up to date.',
        ),
      );
    case BlockReader.reader:
      return (
        title,
        tr(
          'Si potrà prenotare di nuovo per te quando i pagamenti saranno in regola.',
          'Bookings for you can be made again once the payments are up to date.',
        ),
      );
    case BlockReader.parent:
      break;
  }

  final String all = _names([for (final pupil in pupils) pupil.name]);
  final String whom = pupils.length == 1
      ? tr(pupils.single.gender == 'F' ? 'lei' : 'lui', _object(pupils.single.gender))
      : tr('loro', 'them');

  return (
    tr('Le prenotazioni di $all sono bloccate', "$all's bookings are blocked"),
    tr(
      'Potrai prenotare di nuovo per $whom quando i pagamenti saranno in regola.',
      'You can book for $whom again once the payments are up to date.',
    ),
  );
}
