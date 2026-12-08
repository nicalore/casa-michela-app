import '../../core/language/app_language.dart';

// The «Iscrizioni» tours' sentences, shared by the computer and the phone: one's own page, or «Figli» for the child
// shown ([gender]); [fees] false for a pupil the family answers for, who reads the years alone.

bool _daughter(String? gender) => gender == 'F';

// «di tuo figlio» / «di tua figlia».
String _ofYours(String? gender) => _daughter(gender) ? tr('di tua figlia', "your daughter's") : tr('di tuo figlio', "your son's");

String get kMembershipsTourClick => tr('Clicca «Iscrizioni».', 'Click “Enrolments”.');
String get kMembershipsTourTap => tr('Tocca «Iscrizioni».', 'Tap “Enrolments”.');

// [own]: one's own page; else [gender] is the child's.
String membershipsTourRenewal({required bool own, String? gender})
{
  if (own)
  {
    return tr(
      "Con «PAGA» puoi rinnovare iscrizione e assicurazione direttamente dall'applicazione.",
      'With “Pay” you can renew your enrolment and insurance straight from the app.',
    );
  }

  return isEnglish
      ? 'With “Pay” you can renew ${_ofYours(gender)} enrolment and insurance straight from the app.'
      : "Con «PAGA» puoi rinnovare iscrizione e assicurazione ${_ofYours(gender)} direttamente dall'applicazione.";
}

String membershipsTourCurrent({required bool own, String? gender, bool fees = true})
{
  if (own && !fees)
  {
    return tr(
      "Qui trovi l'iscrizione in corso: quando è iniziata, quando finisce ed entro quando rinnovarla.",
      'Here you find your current enrolment: when it started, when it ends and when to renew it by.',
    );
  }

  if (own)
  {
    return tr(
      "Qui trovi l'iscrizione in corso: quando è iniziata, quando finisce, entro quando rinnovarla e quanto hai "
          'pagato.',
      'Here you find your current enrolment: when it started, when it ends, when to renew it by and how much you paid.',
    );
  }

  return isEnglish
      ? 'Here you find ${_ofYours(gender)} current enrolment: when it started, when it ends, when to renew it by and '
          'how much you paid.'
      : "Qui trovi l'iscrizione in corso ${_ofYours(gender)}: quando è iniziata, quando finisce, entro quando "
          'rinnovarla e quanto hai pagato.';
}

String membershipsTourPast({required bool own, bool fees = true})
{
  if (own && !fees)
  {
    return tr('Qui trovi le iscrizioni degli anni passati.', 'Here you find the enrolments of past years.');
  }

  if (own)
  {
    return tr(
      'Qui trovi le iscrizioni degli anni passati, con le quote che hai pagato per ciascuno.',
      'Here you find the enrolments of past years, with the fees you paid for each.',
    );
  }

  return tr(
    'Qui trovi le iscrizioni degli anni passati, con le quote pagate per ciascuno.',
    'Here you find the enrolments of past years, with the fees paid for each.',
  );
}

// The phone's and tablet's cards, every year at once.
String membershipsTourYears({required bool own, String? gender, bool fees = true})
{
  if (own && !fees)
  {
    return tr('Qui trovi, anno per anno, le tue iscrizioni.', 'Here you find, year by year, your enrolments.');
  }

  if (own)
  {
    return tr(
      'Qui trovi, anno per anno, le tue iscrizioni e le quote che hai pagato.',
      'Here you find, year by year, your enrolments and the fees you paid.',
    );
  }

  return isEnglish
      ? 'Here you find, year by year, ${_ofYours(gender)} enrolments and the fees paid.'
      : 'Qui trovi, anno per anno, le iscrizioni ${_ofYours(gender)} e le quote pagate.';
}

String get kMembershipsTourOpenClick => tr('Clicca un anno per vederne i dettagli.', 'Click a year to see its details.');
String get kMembershipsTourOpenTap => tr('Tocca un anno per vederne i dettagli.', 'Tap a year to see its details.');

// The year's window or sheet; the own sentence is his.
String membershipsTourYear({required bool own, String? gender})
{
  if (own)
  {
    return tr(
      'Qui trovi i dettagli della tua iscrizione, con il pagamento delle quote.',
      'Here you find the details of your enrolment, with the payment of the fees.',
    );
  }

  return isEnglish
      ? 'Here you find the details of ${_ofYours(gender)} enrolment, with the payment of the fees.'
      : "Qui trovi i dettagli dell'iscrizione ${_ofYours(gender)}, con il pagamento delle quote.";
}

String get kMembershipsTourToPayment => tr('Tocca «Pagamento».', 'Tap “Payment”.');

String get kMembershipsTourPayment => tr(
  'Qui trovi le quote, la data e la modalità del pagamento.',
  'Here you find the fees, the date and the method of payment.',
);
