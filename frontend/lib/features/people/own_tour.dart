import 'package:flutter/widgets.dart';

import '../../core/language/app_language.dart';
import '../../services/api_service.dart';
import '../../shared/widgets/desktop_tour.dart';
import 'memberships_tour.dart';
import 'memberships_tour_texts.dart';

const String kTourOwnFace = 'profile.face';
const String kTourOwnReport = 'profile.report';
const String kTourOwnToMemberships = 'profile.tab.memberships';
const String kTourOwnToOther = 'profile.tab.other';
const String kTourOwnStudies = 'profile.studies';
const String kTourOwnStudiesEdit = 'profile.studies.edit';
const String kTourOwnToStats = 'profile.tab.stats';
const String kTourOwnStats = 'profile.stats';
const String kTourOwnFilters = 'profile.filters';
const String kTourOwnToObservations = 'profile.tab.observations';
const String kTourOwnObservations = 'profile.observations';
const String kTourOwnCriteria = 'profile.criteria';

const String kTourOwnMode = 'profile.mode';
const String kTourOwnPeriod = 'profile.period';

// The section on show, by name ('info', 'other', 'stats'...): the tour's clicks wait for it.
final ValueNotifier<String?> ownPageSection = ValueNotifier(null);

// The criteria's window is open: the tour's click on the (i) waits for it.
final ValueNotifier<bool> ownCriteriaShown = ValueNotifier(false);

// Bump a version on every change to that tour.
const int _teacherVersion = 9;
const int _studentVersion = 3;
const int _parentVersion = 3;
const int _psychologistVersion = 3;

String get _about => tr(
  'In questo menù puoi consultare tutte le tue informazioni personali.',
  'In this menu you can see all your personal information.',
);
String get _report => tr(
  'Se noti inesattezze o alcune informazioni sono cambiate, ti preghiamo di farcelo sapere.',
  'If you notice any mistakes or some information has changed, please let us know.',
);
String get _faceEdit => tr(
  'Cliccando sulla tua foto profilo puoi modificarla.',
  'Click your profile photo to change it.',
);
String get _filters => tr(
  "Puoi consultare le statistiche delle lezioni in presenza oppure online, e scegliere l'intervallo di tempo che "
      'desideri analizzare.',
  'You can see the statistics of in-person or online lessons, and choose the time range you want to analyse.',
);
String get _observations => tr(
  'Qui trovi le osservazioni che gli amministratori scrivono su di te, derivate sia dai feedback ricevuti da '
      'studenti e genitori sulle tue lezioni, sia da una valutazione del tuo operato in base ad alcuni criteri.',
  'Here you find the observations the administrators write about you, drawn both from the feedback students and '
      'parents give on your lessons and from an assessment of your work against a few criteria.',
);
String get _criteria => tr(
  'Cliccando su questa icona puoi leggere i criteri su cui si basa questa valutazione.',
  'Click this icon to read the criteria this assessment is based on.',
);

const List<DesktopTourSide> _below = [DesktopTourSide.below, DesktopTourSide.above, DesktopTourSide.right];
const List<DesktopTourSide> _over = [DesktopTourSide.above, DesktopTourSide.below];
const List<DesktopTourSide> _beside = [
  DesktopTourSide.right,
  DesktopTourSide.left,
  DesktopTourSide.below,
  DesktopTourSide.above,
];

bool _shown(String id) => isDesktopTourTargetShown(id);

bool _on(String section) => ownPageSection.value == section;

void startOwnTour(BuildContext context, DesktopTour tour)
{
  final String? taxCode = ApiService().lastKnownIdentity?.taxCode;

  if (taxCode == null)
  {
    return;
  }

  WidgetsBinding.instance.addPostFrameCallback((_)
  {
    if (context.mounted)
    {
      startDesktopTourOnce(context, taxCode: taxCode, tour: tour);
    }
  });

  // Asked from another frame's callback, it still needs a frame to come.
  WidgetsBinding.instance.scheduleFrame();
}

Future<bool> ownTourSeen(DesktopTour tour) async
{
  final String? taxCode = ApiService().lastKnownIdentity?.taxCode;

  return taxCode == null || await isDesktopTourSeen(taxCode: taxCode, tour: tour);
}

// Radius = the part's corner + half the pad; the hole adds the other half, so it is concentric.
List<DesktopTourStep> _pageSteps({required String face})
{
  return [
    DesktopTourStep(text: _about),
    DesktopTourStep(
      targets: const [kTourOwnReport],
      text: _report,
      sides: _over,
      pad: 6,
      radius: 17,
      reveal: true,
    ),
    DesktopTourStep(
      targets: const [kTourOwnFace],
      text: face,
      sides: _beside,
      pad: 6,
      radius: 51,
    ),
  ];
}

// A click on a rail entry, done once its section is on show.
DesktopTourStep _click(String target, String text, String section, {bool Function()? when})
{
  return DesktopTourStep(
    targets: [target],
    text: text,
    sides: _beside,
    // The entry spans the rail: the hole keeps inside its edges.
    pad: 0,
    radius: 12,
    listen: ownPageSection,
    reached: () => _on(section),
    present: () => _shown(target) && (when?.call() ?? true),
  );
}

// «Iscrizioni» load with the page, their fees with them: their parts are known before the click that shows them.
const List<String> _membershipsTargets = [kTourMembershipsRenewal, kTourMembershipsCurrent, kTourMembershipsPast];

bool get _membershipsTold => _shown(kTourOwnToMemberships) && _membershipsTargets.any(_shown);

// The section on show before «Iscrizioni», or before what follows it when they were told.
String _afterMemberships(String before) => _membershipsTold ? 'memberships' : before;

// «Iscrizioni» clicked, then its parts; a step back returns to [before]. [fees]: none for a pupil the family answers
// for; [current]: a running year, the row the tour opens.
List<DesktopTourStep> _membershipsSteps({
  required ValueChanged<String> show,
  required String before,
  required bool fees,
  required bool current,
})
{
  return [
    _click(kTourOwnToMemberships, kMembershipsTourClick, 'memberships', when: () => _membershipsTold),
    ...membershipsTourSteps(own: true, fees: fees, current: current, back: () => show(before)),
  ];
}

// January's «PAGA» first shown after the page's tour, told alone; null before that tour was seen.
Future<DesktopTour?> ownMembershipsLateTour(DesktopTour pageTour) async
{
  return await ownTourSeen(pageTour) ? membershipsLateTour(title: pageTour.title, own: true) : null;
}

// [fees]: false where the family answers for the pupil.
DesktopTour studentOwnTour({
  required String title,
  required ValueChanged<String> show,
  required bool fees,
  required bool current,
})
{
  return DesktopTour(
    slug: 'profile.student',
    title: title,
    version: _studentVersion,
    steps: [
      ..._pageSteps(face: _faceEdit),
      ..._membershipsSteps(show: show, before: 'info', fees: fees, current: current),
      _click(kTourOwnToStats, tr('Clicca «Statistiche personali».', 'Click “Personal statistics”.'), 'stats'),
      DesktopTourStep(
        targets: const [kTourOwnStats],
        text: tr(
          'Qui puoi vedere le presenze che hai fatto nel tempo, le materie su cui hai svolto più ore di lezione e i '
              'docenti con cui hai lavorato di più.',
          'Here you can see your attendance over time, the subjects with the most lesson hours and the teachers you '
              'worked with the most.',
        ),
        sides: _below,
        pad: 6,
        radius: 43,
        undo: () => show(_afterMemberships('info')),
        // The statistics are read once their section opens: the hole waits for them.
        present: () => _on('stats'),
        coming: () => _shown(kTourOwnToStats),
      ),
      // The mode's and the period's pills as one part: the ranking's one beside them is not told.
      DesktopTourStep(
        targets: const [kTourOwnMode, kTourOwnPeriod],
        text: _filters,
        sides: _below,
        pad: 6,
        radius: 25,
        present: () => _on('stats'),
        coming: () => _shown(kTourOwnToStats),
      ),
    ],
  );
}

DesktopTour parentOwnTour({required String title, required ValueChanged<String> show, required bool current})
{
  return DesktopTour(
    slug: 'profile.parent',
    title: title,
    version: _parentVersion,
    steps: [
      ..._pageSteps(face: _faceEdit),
      ..._membershipsSteps(show: show, before: 'info', fees: true, current: current),
    ],
  );
}

DesktopTour psychologistOwnTour({required String title, required ValueChanged<String> show, required bool current})
{
  return DesktopTour(
    slug: 'profile.psychologist',
    title: title,
    version: _psychologistVersion,
    steps: [
      ..._pageSteps(face: _faceEdit),
      ..._membershipsSteps(show: show, before: 'info', fees: true, current: current),
    ],
  );
}

// [noted]: the Osservazioni hold a card of notes, not the empty one.
DesktopTour teacherOwnTour({
  required String title,
  required ValueChanged<String> show,
  required bool noted,
  required bool current,
})
{
  return DesktopTour(
    slug: 'profile.teacher',
    title: title,
    version: _teacherVersion,
    steps: [
      ..._pageSteps(
        face: tr(
          '$_faceEdit Sarà visibile a studenti e genitori, pertanto scegline una in cui sia presente solo tu e in '
              'cui ti si veda bene in volto.',
          '$_faceEdit Students and parents will see it, so choose one where only you appear and your face is clearly '
              'visible.',
        ),
      ),
      ..._membershipsSteps(show: show, before: 'info', fees: true, current: current),
      _click(kTourOwnToOther, tr('Clicca «Altre informazioni».', 'Click “Other information”.'), 'other'),
      DesktopTourStep(
        targets: const [kTourOwnStudies, kTourOwnStudiesEdit],
        apart: true,
        text: tr(
          'Puoi modificare in qualsiasi momento le informazioni relative ai tuoi studi. Poiché saranno visibili a '
              'studenti e genitori, ti chiediamo di mantenerle sempre accurate e aggiornate.',
          'You can change the information about your studies at any time. Since students and parents will see it, '
              'please always keep it accurate and up to date.',
        ),
        sides: _beside,
        pad: 6,
        radius: 17,
        // The card's corner, then the button's.
        radii: [43, 17],
        reveal: true,
        revealing: kTourOwnStudiesEdit,
        undo: () => show(_afterMemberships('info')),
        present: () => _on('other') && _shown(kTourOwnStudies),
        coming: () => true,
      ),
      _click(kTourOwnToStats, tr('Clicca «Statistiche personali».', 'Click “Personal statistics”.'), 'stats'),
      DesktopTourStep(
        targets: const [kTourOwnStats],
        text: tr(
          'Qui puoi vedere le disponibilità che hai dato nel tempo, le discipline che hai insegnato e gli studenti '
              'che hai seguito.',
          'Here you can see the availability you have given over time, the disciplines you have taught and the '
              'students you have followed.',
        ),
        sides: _below,
        pad: 6,
        radius: 43,
        undo: () => show('other'),
        present: () => _on('stats'),
        coming: () => _shown(kTourOwnToStats),
      ),
      DesktopTourStep(
        targets: const [kTourOwnFilters],
        text: _filters,
        sides: _below,
        pad: 6,
        radius: 25,
        present: () => _on('stats'),
        coming: () => _shown(kTourOwnToStats),
      ),
      _click(kTourOwnToObservations, tr('Clicca «Osservazioni».', 'Click “Observations”.'), 'observations'),
      DesktopTourStep(
        targets: const [kTourOwnObservations],
        text: _observations,
        sides: _below,
        pad: 6,
        radius: noted ? 35 : 31,
        undo: () => show('stats'),
        present: () => _on('observations'),
        coming: () => _shown(kTourOwnToObservations),
      ),
      // Ended by the click that opens the criteria, or by FINE.
      DesktopTourStep(
        targets: const [kTourOwnCriteria],
        text: _criteria,
        sides: const [DesktopTourSide.below, DesktopTourSide.left, DesktopTourSide.above],
        pad: 6,
        radius: 26,
        listen: ownCriteriaShown,
        reached: () => ownCriteriaShown.value,
        interactive: true,
        present: () => _on('observations'),
        coming: () => _shown(kTourOwnToObservations),
      ),
    ],
  );
}
