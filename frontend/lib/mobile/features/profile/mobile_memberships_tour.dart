import 'package:flutter/material.dart';

import '../../../core/language/app_language.dart';
import '../../../features/people/memberships_tour_texts.dart';
import '../../../features/people/models/membership_year_fees.dart';
import '../../../features/people/models/person_item.dart';
import '../../../features/people/models/student_payments_item.dart';
import '../../shared/widgets/mobile_sheet.dart';
import '../../shared/widgets/mobile_tour.dart';
import '../payments/mobile_fees_source.dart';

// «Iscrizioni» in the tours of one's own page and of «Figli»: January's «PAGA», the years, then a year's sheet
// opened, turned to its payment and closed. Each page marks its parts apart.
String membershipsTourTarget(String part, {required bool own}) => own ? 'memberships.$part' : 'children.memberships.$part';

const String kMembershipsTourRenewal = 'renewal';
const String kMembershipsTourPay = 'pay';
const String kMembershipsTourYears = 'years';
const String kMembershipsTourYear = 'year';

// The year's sheet, one at a time: its dates' card and its strip.
const String kMembershipsTourSheetDates = 'memberships.sheet.dates';
const String kMembershipsTourSheetPayment = 'memberships.sheet.payment';
String membershipsTourSheetTab(int page) => 'memberships.sheet.tab.$page';

// January's «PAGA»: told in the page's tour, or alone the first time it shows after it; one's own, and a child's.
const (String, int) _renewalSeen = ('memberships.mark.renewal', 1);
const (String, int) _childRenewalSeen = ('memberships.mark.renewal.child', 1);

const Duration _pageBack = Duration(milliseconds: 320);

// A page settles within a tolerance, never exactly on its index.
const double _settled = 0.001;

String get _closeSheet => tr('Tocca la $kMobileTourGlyph per chiudere il menù.', 'Tap the $kMobileTourGlyph to close the menu.');

// A year's sheet up, its page, and the ways to turn it, close it and bring it back when the tour steps back.
class MembershipSheetTourLink extends ChangeNotifier
{
  bool open = false;

  int page = 0;

  void Function(int page)? _turn;
  VoidCallback? _close;
  VoidCallback? _reopen;

  // The year last touched: its sheet comes back when the tour steps back to the ×.
  void touched(VoidCallback reopen) => _reopen = reopen;

  void rise({required void Function(int page) turn, required VoidCallback close})
  {
    _turn = turn;
    _close = close;
    open = true;
    page = 0;
    notifyListeners();
  }

  void turned(int page)
  {
    if (page != this.page)
    {
      this.page = page;
      notifyListeners();
    }
  }

  void fall()
  {
    open = false;
    page = 0;
    _turn = null;
    _close = null;
    notifyListeners();
  }

  void toFirstPage() => _turn?.call(0);

  void toPayment() => _turn?.call(1);

  void close() => _close?.call();

  void reopen()
  {
    if (!open)
    {
      _reopen?.call();
    }
  }
}

final MembershipSheetTourLink membershipYearSheet = MembershipSheetTourLink();

bool _shown(String id) => isMobileTourTargetShown(id);

// Lit only, with the box it renews: paying is the reader's own choice. [due]: known ahead from the fees.
MobileTourStep _renewalStep({required bool own, String? gender, bool Function()? onPage, bool Function()? due})
{
  final String box = membershipsTourTarget(kMembershipsTourRenewal, own: own);

  return MobileTourStep(
    text: membershipsTourRenewal(own: own, gender: gender),
    shown: [box, membershipsTourTarget(kMembershipsTourPay, own: own)],
    reveal: box,
    joined: true,
    present: () => (onPage?.call() ?? true) && _shown(box),
    coming: due,
    seen: own ? _renewalSeen : _childRenewalSeen,
  );
}

// [tab] touched turns to page [index], then [person]'s parts, known ahead from the record and the fees loaded with
// the page; stepping back turns to page [back]. [fees]: null for a pupil the family answers for, whose years open
// nothing.
List<MobileTourStep> mobileMembershipsSteps({
  required PageController pages,
  required int index,
  required int back,
  required String tab,
  required bool own,
  required PersonItem person,
  required MobileFeesSource? fees,
})
{
  if (index < 0)
  {
    return const [];
  }

  final String? gender = person.gender;

  bool listed() => person.memberships?.isNotEmpty ?? false;

  bool renewal() => fees?.payments?.renewal != null;

  // A year with its fees on record, which opens.
  bool opens()
  {
    final StudentPaymentsItem? payments = fees?.payments;

    if (payments == null)
    {
      return false;
    }

    final Map<int, MembershipYearFees> years = membershipFeesByYear(payments);

    return person.memberships?.any((membership) => years[membership.year] != null) ?? false;
  }

  final MembershipSheetTourLink sheet = membershipYearSheet;
  final String years = membershipsTourTarget(kMembershipsTourYears, own: own);
  final String year = membershipsTourTarget(kMembershipsTourYear, own: own);

  bool onPage() => pages.hasClients && ((pages.page ?? 0) - index).abs() < _settled;

  // Fees that could not be read have nothing to tell.
  bool read() => fees == null || fees.payments != null;

  bool closed() => !sheet.open;

  return [
    MobileTourStep(
      text: kMembershipsTourTap,
      touched: [tab],
      reveal: tab,
      watch: pages,
      reached: onPage,
      undo: ()
      {
        if (pages.hasClients)
        {
          pages.animateToPage(back, duration: _pageBack, curve: Curves.easeInOutCubic);
        }
      },
      present: read,
      coming: read,
    ),
    if (fees != null) _renewalStep(own: own, gender: gender, onPage: onPage, due: renewal),
    MobileTourStep(
      text: membershipsTourYears(own: own, gender: gender, fees: fees != null),
      shown: [years],
      reveal: years,
      present: () => onPage() && _shown(years),
      coming: () => read() && listed(),
    ),
    // The newest year with its fees opens its sheet, told there; its × brings the page back, a drag too.
    if (fees != null) ...[
      MobileTourStep(
        text: kMembershipsTourOpenTap,
        touched: [year],
        reveal: year,
        watch: sheet,
        reached: () => sheet.open,
        undo: sheet.close,
        present: () => onPage() && _shown(year),
        coming: opens,
      ),
      MobileTourStep(
        text: membershipsTourYear(own: own, gender: gender),
        shown: const [kMembershipsTourSheetDates],
        high: true,
        scrolls: false,
        watch: sheet,
        acted: closed,
        undo: sheet.toFirstPage,
        present: () => sheet.open,
        coming: () => sheet.open || opens(),
      ),
      MobileTourStep(
        text: kMembershipsTourToPayment,
        touched: [membershipsTourSheetTab(1)],
        high: true,
        scrolls: false,
        watch: sheet,
        reached: () => sheet.page == 1,
        acted: closed,
        undo: sheet.toFirstPage,
        present: () => sheet.open,
        coming: () => sheet.open || opens(),
      ),
      // The payment read apart from the touch that turned to it.
      MobileTourStep(
        text: kMembershipsTourPayment,
        shown: const [kMembershipsTourSheetPayment],
        high: true,
        scrolls: false,
        watch: sheet,
        acted: closed,
        undo: sheet.toPayment,
        present: () => sheet.open,
        coming: () => sheet.open || opens(),
      ),
      MobileTourStep(
        text: _closeSheet,
        touched: const [kMobileTourSheetClose],
        glyph: MobileSheetCloseButton.glyph,
        scrolls: false,
        watch: sheet,
        reached: closed,
        // Back to the ×: the year's sheet comes up again.
        undo: sheet.reopen,
        present: () => sheet.open,
        coming: () => sheet.open || opens(),
      ),
    ],
  ];
}

// The page the enrolments leave the tour on: theirs when told, else [before].
int mobileAfterMemberships(int before, int memberships, MobileFeesSource? fees) =>
    memberships >= 0 && (fees == null || fees.payments != null) ? memberships : before;

// On «Iscrizioni» at rest, after the page's tour: January's «PAGA» never told, alone; not due, nothing starts.
Future<void> startMembershipsLateTour({
  required String taxCode,
  required String title,
  required bool own,
  String? gender,
}) async
{
  final MobileTourStep step = _renewalStep(own: own, gender: gender);
  final (String slug, int version) = step.seen!;

  if (!step.isPresent ||
      await isMobileTourSeen(taxCode: taxCode, tour: MobileTour(slug: slug, title: title, version: version, steps: const [])))
  {
    return;
  }

  await startMobileTourOnce(
    taxCode: taxCode,
    tour: MobileTour(slug: slug, title: title, version: version, steps: [step]),
  );
}
