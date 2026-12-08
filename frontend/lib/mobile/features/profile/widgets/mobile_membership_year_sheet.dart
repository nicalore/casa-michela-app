import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../../../core/language/app_language.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/money.dart';
import '../../../../features/people/edit/homework_tariffs.dart' show insuranceFeeLabel, membershipFeeLabel;
import '../../../../features/people/models/membership_item.dart';
import '../../../../features/people/models/membership_year_fees.dart';
import '../../../../features/people/utils/payments_strings.dart';
import '../../../../features/people/utils/renewal_strings.dart';
import '../../../../features/people/widgets/membership_year_window.dart'
    show membershipPaidByText, membershipPaidOnText;
import '../../../../features/people/widgets/person_detail_widgets.dart' show DetailRowData;
import '../../../shared/widgets/mobile_height_reporter.dart';
import '../../../shared/widgets/mobile_page_strip.dart';
import '../../../shared/widgets/mobile_sheet.dart';
import '../../../shared/widgets/mobile_tour.dart';
import '../mobile_memberships_tour.dart';
import 'mobile_detail_card.dart';

final DateFormat _date = DateFormat('dd/MM/yyyy');

// Before a page has been laid out.
const double _unmeasured = 300;

const Duration _pageTurn = Duration(milliseconds: 320);
const double _settledPage = 0.001;

// The dates' card: its corner plus what the hole grows by.
const EdgeInsets _tourCardInflate = EdgeInsets.all(4);

Future<void> showMobileMembershipYearSheet({
  required BuildContext context,
  required MembershipItem membership,
  required MembershipYearFees fees,
  required bool running,
  required bool renewing,
})
{
  return showMobileSheet<void>(
    context: context,
    builder: (_) => _YearSheet(membership: membership, fees: fees, running: running, renewing: renewing),
  );
}

class _YearSheet extends StatefulWidget
{
  final MembershipItem membership;
  final MembershipYearFees fees;
  final bool running;
  final bool renewing;

  const _YearSheet({required this.membership, required this.fees, required this.running, required this.renewing});

  @override
  State<_YearSheet> createState() => _YearSheetState();
}

// Two pages, as in a lesson's sheet: the enrolment's dates, then the payment of its fees.
class _YearSheetState extends State<_YearSheet>
{
  final PageController _pages = PageController();

  // Null until the page has been laid out.
  final ValueNotifier<List<double?>> _heights = ValueNotifier(const [null, null]);

  @override
  void initState()
  {
    super.initState();
    _pages.addListener(_onPages);
    _riseLater();
  }

  @override
  void dispose()
  {
    // Not while the tree is locked: a tour ends, and redraws, on hearing it.
    SchedulerBinding.instance.addPostFrameCallback((_) => membershipYearSheet.fall());

    _pages.dispose();
    _heights.dispose();
    super.dispose();
  }

  void _riseLater()
  {
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _risen())
      ..scheduleFrame();
  }

  // A tour measures the sheet only once it stands still.
  void _risen()
  {
    if (!mounted)
    {
      return;
    }

    if (isMobileSheetMoving(context))
    {
      _riseLater();

      return;
    }

    membershipYearSheet.rise(
      turn: (page)
      {
        if (_pages.hasClients)
        {
          _pages.animateToPage(page, duration: _pageTurn, curve: Curves.easeInOutCubic);
        }
      },
      close: () => closeMobileSheet(context),
    );
  }

  void _onPages()
  {
    final double page = _page;

    if ((page - page.round()).abs() < _settledPage)
    {
      membershipYearSheet.turned(page.round());
    }
  }

  double get _page => _pages.hasClients && _pages.position.haveDimensions ? _pages.page ?? 0 : 0;

  void _measured(int index, double height)
  {
    final double? known = _heights.value[index];

    if (known != null && (known - height).abs() < 0.5)
    {
      return;
    }

    _heights.value = [for (var i = 0; i < 2; i++) i == index ? height : _heights.value[i]];
  }

  TextStyle _strong(Color colour) => mobileFactValueStyle().copyWith(color: colour, fontWeight: FontWeight.w800);

  Widget _dates()
  {
    final MembershipItem membership = widget.membership;
    final String renewBy = _date.format(membership.renewalDeadline);

    return MobileDetailRows(
      rows: [
        DetailRowData(tr('Data inizio', 'Start date'), _date.format(membership.startDate)),
        DetailRowData(tr('Data fine', 'End date'), _date.format(membership.endDate)),
        if (widget.running)
          widget.renewing
              ? DetailRowData.drawn(tr('Rinnovo entro', 'Renew by'), Text(renewBy, style: _strong(AppTheme.modifiedAccent)))
              : DetailRowData(tr('Rinnovo entro', 'Renew by'), renewBy),
      ],
    );
  }

  // The two fees apart and their total, then the one payment that settled both.
  Widget _payment()
  {
    final int year = widget.membership.year;
    final MembershipYearFees fees = widget.fees;
    final bool paid = !fees.owed && fees.payments.isNotEmpty;

    return MobileDetailRows(
      rows: [
        DetailRowData(membershipFeeLabel(year), formatAmount(fees.membershipCents)),
        DetailRowData(insuranceFeeLabel(year), formatAmount(fees.insuranceCents)),
        DetailRowData.drawn(
          kSettleTotal,
          Text(
            paid ? formatAmount(fees.cents) : kToPayLabel,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: paid ? AppTheme.trialTealDeepText : AppTheme.modifiedAccent,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        if (paid) ...[
          DetailRowData(kPaidOnLabel, membershipPaidOnText(fees)),
          DetailRowData(kPaymentMethodLabel, membershipPaidByText(fees)),
        ],
      ],
    );
  }

  Widget _buildPage(int index, Widget rows, {String? tourId})
  {
    return SingleChildScrollView(
      child: MobileHeightReporter(
        onHeight: (height) => _measured(index, height),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(MobileSheet.sidePadding, 16, MobileSheet.sidePadding, 6),
          child: MobileTourTarget(
            id: tourId,
            inflate: _tourCardInflate,
            radius: MobileSheetCard.radius + 4,
            clipped: true,
            child: MobileSheetCard(child: rows),
          ),
        ),
      ),
    );
  }

  // Height interpolates between pages while swiping.
  Widget _buildPager()
  {
    return AnimatedBuilder(
      animation: Listenable.merge([_pages, _heights]),
      builder: (context, child)
      {
        final double page = _page.clamp(0, 1).toDouble();
        final int low = page.floor();
        final int high = page.ceil();
        final List<double?> heights = _heights.value;
        final double from = heights[low] ?? heights[high] ?? _unmeasured;
        final double to = heights[high] ?? from;

        return SizedBox(height: ui.lerpDouble(from, to, page - low), child: child);
      },
      child: PageView(
        controller: _pages,
        // Keeps the other page laid out, so its height is known before a swipe.
        allowImplicitScrolling: true,
        children: [
          _buildPage(0, _dates(), tourId: kMembershipsTourSheetDates),
          _buildPage(1, _payment(), tourId: kMembershipsTourSheetPayment),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    return MobileSheet(
      eyebrow: kMembershipYearEyebrow,
      title: '${widget.membership.year}',
      subhead: Padding(
        padding: const EdgeInsets.only(top: 18),
        child: MobilePageStrip(
          labels: [kMembershipYearTab, kMembershipPaymentTab],
          controller: _pages,
          onLight: true,
          tourTargets: [membershipsTourSheetTab(0), membershipsTourSheetTab(1)],
        ),
      ),
      content: _buildPager(),
    );
  }
}
