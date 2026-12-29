import '../../../core/language/app_language.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/week_range.dart';

// January's renewal of the enrolment: Iscrizione and Assicurazione of the new year, paid together.

// The euro sign never wraps away from its figure.
String _euros(int cents) => formatAmount(cents).replaceAll(' ', ' ');

String get kRenewalsEntry => tr('Rinnovi', 'Renewals');
String get kNotRenewedChoice => tr('Non rinnovata', 'Not renewed');
String get kRenewedChoice => tr('Rinnovata', 'Renewed');
String get kRenewalColumn => tr('Rinnovo', 'Renewal');
String get kRenewalPaidColumn => tr('Pagato il', 'Paid on');
String get kRenewalMethodColumn => tr('Modalità', 'Method');
String get kRenewalsCollected => tr('Incassato', 'Collected');
String get kEveryoneRenewed => tr('Hanno rinnovato tutti', 'Everyone has renewed');
String get kNobodyRenewedYet => tr('Nessuno ha ancora rinnovato', 'Nobody has renewed yet');
String get kNobodyRenewed => tr('Nessuno ha rinnovato', 'Nobody renewed');
String get kRenewEnrolmentLabel => tr('RINNOVA', 'RENEW');
String get kRenewalEyebrow => tr('Rinnovo dell’iscrizione', 'Enrolment renewal');
String get kRenewalBlock => tr('Rinnovo dell’iscrizione', 'Enrolment renewal');
String get kRenewalSaved => tr('Iscrizione rinnovata!', 'Enrolment renewed!');

String renewalFeesTitle(int year) => tr('Quote $year', 'Fees $year');
String renewalYearBox(int year) => tr('Iscrizione $year', 'Enrolment $year');
String renewalValidity(int year) =>
    tr('Dal 1° gennaio al 31 dicembre $year', 'From 1 January to 31 December $year');
String renewalValidLine(int year) =>
    tr('Iscrizione valida dal 1° gennaio al 31 dicembre $year', 'Enrolment valid from 1 January to 31 December $year');

// The two fees as one choice: «Iscrizione e assicurazione 2027».
String renewalItemTitle(int year) => tr('Iscrizione e assicurazione $year', '$year enrolment and insurance');

String renewalAmounts(int membership, int insurance) => tr(
      'Iscrizione ${_euros(membership)} e assicurazione ${_euros(insurance)}',
      'Enrolment ${_euros(membership)} and insurance ${_euros(insurance)}',
    );

// «Iscrizioni» with the fees: their column, a year's window and sheet, the year still running.
String get kMembershipFeesColumn => tr('Quote', 'Fees');
String get kMembershipYearEyebrow => tr('Iscrizione', 'Enrolment');
String get kMembershipYearTab => tr('Iscrizione', 'Enrolment');
String get kMembershipPaymentTab => tr('Pagamento', 'Payment');
String get kMembershipRunning => tr('In corso', 'Current');

// Renewed by the secretary with the fees still to pay.
String feesToPayTitle(int year) =>
    tr('Iscrizione e assicurazione $year da pagare', '$year enrolment and insurance to be paid');

// The card on «Iscrizioni», his words.
String renewalCardTitle(int year) =>
    tr('Iscrizione e assicurazione $year da rinnovare', '$year enrolment and insurance to be renewed');

String renewalCardLine(int membership, int insurance, DateTime until) => tr(
      'Entro il ${formatDayMonthFull(until)} è necessario pagare iscrizione ${_euros(membership)} '
          'e assicurazione ${_euros(insurance)}.',
      'The enrolment (${_euros(membership)}) and the insurance (${_euros(insurance)}) '
          'must be paid by ${formatDayMonthFull(until)}.',
    );

// The notice on «Iscrizioni»: a child's names them; the person shown and the reader read the same words.
enum RenewalReader { admin, child, own }

String renewalNotice(int year, DateTime until, RenewalReader reader, {String? name})
{
  return switch (reader)
  {
    RenewalReader.admin || RenewalReader.own => tr(
        'Iscrizione e assicurazione $year da rinnovare entro il ${formatDayMonthFull(until)}',
        '$year enrolment and insurance to be renewed by ${formatDayMonthFull(until)}',
      ),
    RenewalReader.child => tr(
        'Iscrizione e assicurazione $year di $name da rinnovare entro il ${formatDayMonthFull(until)}',
        '$name’s $year enrolment and insurance to be renewed by ${formatDayMonthFull(until)}',
      ),
  };
}

// Back from Stripe with January's fees paid: the child's, or the reader's own.
String inAppRenewed(int year, String? childName) => childName == null
    ? tr(
        'Pagamento ricevuto. La tua iscrizione è stata rinnovata per il $year. Grazie!',
        'Payment received. Your enrolment has been renewed for $year. Thank you!',
      )
    : tr(
        'Pagamento ricevuto. L’iscrizione di $childName è stata rinnovata per il $year. Grazie!',
        'Payment received. $childName’s enrolment has been renewed for $year. Thank you!',
      );

String renewalsCount(int count) => count == 1 ? tr('1 persona', '1 person') : tr('$count persone', '$count people');

// The PDF of «Rinnovi»: everyone, renewed or not on the day it is printed, with room to sign.
String get kRenewalsPdfDate => tr('Data del rinnovo', 'Renewal date');
String get kRenewalsPdfMissed => tr('Non eseguito', 'Not done');
String get kRenewalsPdfSignature => tr('Firma', 'Signature');

String renewalsPdfDay(DateTime day) =>
    '${day.day.toString().padLeft(2, '0')}/${day.month.toString().padLeft(2, '0')}/${day.year}';

// Under the name of whoever did not renew and enrolled anew later that year.
String enrolledAgain(DateTime day) =>
    tr('Nuova iscrizione dal ${renewalsPdfDay(day)}', 'New enrolment from ${renewalsPdfDay(day)}');

String renewalsPdfTitle(int year) => tr('Rinnovi $year', 'Renewals $year');
String renewalsPdfFile(int year, DateTime day) => tr(
      'Rinnovi $year al ${renewalsPdfDay(day).replaceAll('/', '-')}.pdf',
      'Renewals $year as of ${renewalsPdfDay(day).replaceAll('/', '-')}.pdf',
    );
