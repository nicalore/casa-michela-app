import 'package:flutter/widgets.dart';

import '../../services/api_service.dart';
import '../../shared/widgets/desktop_tour.dart';
import 'memberships_tour_texts.dart';
import 'payments_tour_texts.dart' show kPaymentsTourCloseClick;

// «Iscrizioni» in the tours of one's own page and of «Figli»: January's «PAGA», the current year, the past ones, then
// a year's window opened and closed.
const String kTourMembershipsRenewal = 'memberships.renewal';
const String kTourMembershipsCurrent = 'memberships.current';
const String kTourMembershipsPast = 'memberships.past';
const String kTourMembershipsOpen = 'memberships.open';
const String kTourMembershipYear = 'memberships.window';
const String kTourMembershipYearPayment = 'memberships.window.payment';
const String kTourMembershipYearClose = 'memberships.window.close';

// One's own page and «Figli» may both be kept behind: each marks its parts apart. The window is one at a time.
String membershipsTourTarget(String id, {required bool own}) => own ? id : 'children.$id';

// A year's window open, and the way to close it when the tour steps back.
final ValueNotifier<bool> membershipYearWindow = ValueNotifier(false);
VoidCallback? membershipYearWindowCloser;

// January's «PAGA»: told in the page's tour, or alone the first time it shows after it; one's own, and a child's.
const (String, int) _renewalSeen = ('memberships.mark.renewal', 1);
const (String, int) _childRenewalSeen = ('memberships.mark.renewal.child', 1);

const List<DesktopTourSide> _below = [DesktopTourSide.below, DesktopTourSide.above, DesktopTourSide.right];
const List<DesktopTourSide> _over = [DesktopTourSide.above, DesktopTourSide.below];
const List<DesktopTourSide> _beside = [
  DesktopTourSide.right,
  DesktopTourSide.left,
  DesktopTourSide.below,
  DesktopTourSide.above,
];
const List<DesktopTourSide> _belowOrLeft = [DesktopTourSide.below, DesktopTourSide.left];

bool _shown(String id) => isDesktopTourTargetShown(id);

bool get _windowOpen => membershipYearWindow.value;

void _closeWindow() => membershipYearWindowCloser?.call();

// Lit only: paying is the reader's own choice. Radius = the part's corner + half the pad.
DesktopTourStep _renewalStep({required bool own, String? gender, VoidCallback? undo}) => DesktopTourStep(
  targets: [membershipsTourTarget(kTourMembershipsRenewal, own: own)],
  text: membershipsTourRenewal(own: own, gender: gender),
  sides: _below,
  pad: 8,
  radius: 22,
  reveal: true,
  undo: undo,
  present: () => _shown(membershipsTourTarget(kTourMembershipsRenewal, own: own)),
  seen: own ? _renewalSeen : _childRenewalSeen,
);

// After the click on its entry. [back]: brings back the section before the click, from the first part told.
// [current]: a running year is shown, whose row the tour opens; [fees]: none for a pupil the family answers for.
List<DesktopTourStep> membershipsTourSteps({
  required bool own,
  String? gender,
  required bool fees,
  required bool current,
  required VoidCallback back,
})
{
  String target(String id) => membershipsTourTarget(id, own: own);

  VoidCallback firstBack(List<String> before)
  {
    return ()
    {
      if (!before.map(target).any(_shown))
      {
        back();
      }
    };
  }

  // The window's steps wait for a year that opens: none, and they are not counted.
  bool opens() => _windowOpen || _shown(target(kTourMembershipsOpen));

  return [
    _renewalStep(own: own, gender: gender, undo: back),
    DesktopTourStep(
      targets: [target(kTourMembershipsCurrent)],
      text: membershipsTourCurrent(own: own, gender: gender, fees: fees),
      sides: _below,
      pad: 8,
      radius: 24,
      reveal: true,
      undo: firstBack(const [kTourMembershipsRenewal]),
      present: () => _shown(target(kTourMembershipsCurrent)),
    ),
    DesktopTourStep(
      targets: [target(kTourMembershipsPast)],
      text: membershipsTourPast(own: own, fees: fees),
      sides: _over,
      pad: 8,
      radius: 24,
      reveal: true,
      undo: firstBack(const [kTourMembershipsRenewal, kTourMembershipsCurrent]),
      present: () => _shown(target(kTourMembershipsPast)),
    ),
    if (fees) ...[
      DesktopTourStep(
        targets: [target(kTourMembershipsOpen)],
        text: kMembershipsTourOpenClick,
        sides: _below,
        pad: 4,
        // The current row's corner, or a past row's frame.
        radius: current ? 22 : 12,
        reveal: true,
        listen: membershipYearWindow,
        reached: () => _windowOpen,
        present: () => _shown(target(kTourMembershipsOpen)),
      ),
      DesktopTourStep(
        // The dates' pill and the payment's, as one part.
        targets: const [kTourMembershipYear, kTourMembershipYearPayment],
        text: membershipsTourYear(own: own, gender: gender),
        sides: _beside,
        pad: 6,
        radius: 31,
        listen: membershipYearWindow,
        gone: () => !_windowOpen,
        undo: _closeWindow,
        present: () => _windowOpen && _shown(kTourMembershipYear),
        coming: opens,
      ),
      DesktopTourStep(
        targets: const [kTourMembershipYearClose],
        text: kPaymentsTourCloseClick,
        sides: _belowOrLeft,
        // The round × (44, dense 40): half its side + half the pad.
        pad: 4,
        radius: 24,
        listen: membershipYearWindow,
        reached: () => !_windowOpen,
        present: () => _windowOpen && _shown(kTourMembershipYearClose),
        coming: opens,
      ),
    ],
  ];
}

// January's «PAGA» first shown after the page's tour, told alone; null when it was told already.
Future<DesktopTour?> membershipsLateTour({required String title, required bool own, String? gender}) async
{
  final String? taxCode = ApiService().lastKnownIdentity?.taxCode;

  if (taxCode == null)
  {
    return null;
  }

  return dueDesktopTour(taxCode: taxCode, title: title, steps: [_renewalStep(own: own, gender: gender)]);
}

void startMembershipsTour(BuildContext context, DesktopTour tour)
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
