import '../../../core/language/app_language.dart';
import '../../../core/utils/money.dart';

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
String get kRenewalsToCollect => tr('Totale', 'Total');
String get kEveryoneRenewed => tr('Hanno rinnovato tutti', 'Everyone has renewed');
String get kNobodyRenewedYet => tr('Nessuno ha ancora rinnovato', 'Nobody has renewed yet');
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

String renewalCardLine(int membership, int insurance) => tr(
      'Entro il 31 gennaio è necessario pagare iscrizione ${_euros(membership)} '
          'e assicurazione ${_euros(insurance)}.',
      'The enrolment (${_euros(membership)}) and the insurance (${_euros(insurance)}) '
          'must be paid by 31 January.',
    );

// The notice on «Iscrizioni»: a child's names them; the person shown and the reader read the same words.
enum RenewalReader { admin, child, own }

String renewalNotice(int year, RenewalReader reader, {String? name})
{
  return switch (reader)
  {
    RenewalReader.admin || RenewalReader.own => tr(
        'Iscrizione e assicurazione $year da rinnovare entro il 31 gennaio',
        '$year enrolment and insurance to be renewed by 31 January',
      ),
    RenewalReader.child => tr(
        'Iscrizione e assicurazione $year di $name da rinnovare entro il 31 gennaio',
        '$name’s $year enrolment and insurance to be renewed by 31 January',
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
String get kRenewalsPdfYes => tr('Sì', 'Yes');
String get kRenewalsPdfNo => tr('No', 'No');
String get kRenewalsPdfSignature => tr('Firma', 'Signature');

String _slashed(DateTime day) =>
    '${day.day.toString().padLeft(2, '0')}/${day.month.toString().padLeft(2, '0')}/${day.year}';

String renewedOnColumn(DateTime day) => tr('Rinnovo effettuato al ${_slashed(day)}', 'Renewed as of ${_slashed(day)}');
String renewalsPdfTitle(int year) => tr('Rinnovi $year', 'Renewals $year');
String renewalsPdfFile(int year, DateTime day) => tr(
      'Rinnovi $year al ${_slashed(day).replaceAll('/', '-')}.pdf',
      'Renewals $year as of ${_slashed(day).replaceAll('/', '-')}.pdf',
    );
