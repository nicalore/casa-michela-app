import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/layout/app_breakpoints.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_message.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/rome_clock.dart';
import '../../../core/utils/search_terms.dart';
import '../../../core/utils/week_range.dart';
import '../../../services/api_service.dart';
import '../../../shared/widgets/app_empty_card.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/app_load_failed.dart';
import '../../../shared/widgets/app_search_field.dart';
import '../../../shared/widgets/app_segmented_tabs.dart';
import '../../../shared/widgets/app_text_link.dart';
import '../../../shared/widgets/carousel_arrow_button.dart';
import '../../../shared/widgets/hover_gold_frame.dart';
import '../../../shared/widgets/page_heading.dart';
import '../../../shared/widgets/page_transition.dart';
import '../../../shared/widgets/search_reveal.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../association/tabs/tariffs/tariffs_strings.dart' show kInsuranceFee, kMembershipFee;
import '../../people/models/annual_renewal_item.dart';
import '../../people/models/person_item.dart';
import '../../people/models/student_payments_item.dart';
import '../../people/utils/payments_strings.dart'
    show kPaymentMethodLabels, kPaymentsSection, paidOnLine, paymentMethodPhrase;
import '../../people/utils/renewal_strings.dart';
import '../../people/widgets/annual_renewal_dialog.dart';
import '../../people/widgets/student_payment_dialogs.dart' show confirmOverInAppPayment;
import '../accounting_page.dart';
import '../export/accounting_pdf_export.dart';
import '../export/renewals_pdf.dart';
import '../models/renewal_items.dart';
import '../utils/accounting_strings.dart';
import '../widgets/hours_table_parts.dart';
import '../widgets/people_filters.dart';
import '../widgets/summary_search.dart';

const double _radius = 24;
const double _sideInset = 20;
const double _headHeight = 46;
const double _amountWidth = 104;
const double _totalWidth = 120;
const double _buttonWidth = 140;
const double _paidWidth = 190;
const double _methodWidth = 170;
const double _paidGap = 28;

// Below this the fixed columns narrow and the person gives room to the fees.
const double _narrowTable = 900;
const double _narrowAmountWidth = 84;
const double _narrowTotalWidth = 92;
// The button and the room before it: the total is not shown beside it.
const double _narrowButtonWidth = 148;
const double _narrowPaidWidth = 110;
const double _narrowMethodWidth = 130;
const double _narrowPaidGap = 16;

// Minimal windows: blocks on floors (name and total, the two fees, then the payment or «RINNOVA»).
const double _stackedInset = 16;
const double _stackedGap = 12;

typedef _Columns = ({double amount, double total, double button, double paid, double method, double gap});

_Columns _columnsFor(bool narrow)
{
  return narrow
      ? (
          amount: _narrowAmountWidth,
          total: _narrowTotalWidth,
          button: _narrowButtonWidth,
          paid: _narrowPaidWidth,
          method: _narrowMethodWidth,
          gap: _narrowPaidGap,
        )
      : (
          amount: _amountWidth,
          total: _totalWidth,
          button: _buttonWidth,
          paid: _paidWidth,
          method: _methodWidth,
          gap: _paidGap,
        );
}

String _methodWords(RenewalRow row)
{
  final String? method = row.method;

  return method == null ? '—' : kPaymentMethodLabels[method] ?? row.methodOther ?? '—';
}

// Contabilità › «Rinnovi», a year at a time: whoever was enrolled the year before, renewed or not.
// Renewed from here in January, only read afterwards.
class RenewalsTab extends StatefulWidget
{
  // On screen among the page's summaries: shown again, it reads the list anew.
  final bool shown;

  const RenewalsTab({super.key, this.shown = true});

  // Tests start from the filters of an app just opened.
  @visibleForTesting
  static void debugForget() => _RenewalsTabState._forget();

  @override
  State<RenewalsTab> createState() => _RenewalsTabState();
}

class _RenewalsTabState extends State<RenewalsTab> with DestinationRefresh
{
  // Kept while the app runs: back from someone's payments, the same year and filters show.
  // No year: the one in course, whichever it is by then.
  static int? _shownYear;
  static String? _shownRole;
  static bool _shownRenewed = false;

  static void _forget()
  {
    _shownYear = null;
    _shownRole = null;
    _shownRenewed = false;
  }

  final ApiService _api = ApiService();

  int? _pastYear = _shownYear;
  String? _role = _shownRole;
  bool _renewed = _shownRenewed;

  Renewals? _data;
  Object? _error;

  int get _year => _pastYear ?? romeNow().year;

  // A later answer drops an earlier one.
  int _request = 0;

  bool _exporting = false;

  // Who is looked for by name: kept across filters.
  final TextEditingController _searchText = TextEditingController();
  final ValueNotifier<SearchTerms?> _search = ValueNotifier(null);

  @override
  void initState()
  {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose()
  {
    _searchText.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(RenewalsTab oldWidget)
  {
    super.didUpdateWidget(oldWidget);

    if (widget.shown && !oldWidget.shown)
    {
      unawaited(_load());
    }
  }

  @override
  void onDestinationShown()
  {
    unawaited(_load());
  }

  Future<void> _load() async
  {
    final int request = ++_request;

    try
    {
      final Renewals data = await _api.getRenewals(_year);

      if (!mounted || request != _request)
      {
        return;
      }

      setState(()
      {
        _data = data;
        _error = null;
      });
    }
    catch (error)
    {
      if (!mounted || request != _request)
      {
        return;
      }

      setState(() => _error = error);
    }
  }

  // Their record, on the payments; its way back leads here.
  void _open(RenewalRow row)
  {
    context.go(
      Uri(
        path: '/people/${row.taxCode}',
        queryParameters: {'from': kAccountingRoute, 'section': kPaymentsSection},
      ).toString(),
    );
  }

  // The person and their payments read afresh: a family on Stripe's page is told about first.
  Future<void> _renew(RenewalRow row) async
  {
    final PersonItem person;
    final StudentPaymentsItem payments;

    try
    {
      (person, payments) = await (_api.getPerson(row.taxCode), _api.getStudentPayments(row.taxCode)).wait;
    }
    on ParallelWaitError<(PersonItem?, StudentPaymentsItem?), (AsyncError?, AsyncError?)> catch (failure)
    {
      if (mounted)
      {
        final Object error = failure.errors.$1?.error ?? failure.errors.$2?.error ?? failure;

        CustomSnackBar.show(context: context, message: readableApiError(error), isError: true);
      }

      return;
    }

    if (!mounted)
    {
      return;
    }

    final StudentPaymentsItem? fresh = await confirmOverInAppPayment(
      context: context,
      person: person,
      payments: payments,
    );

    if (fresh == null || !mounted)
    {
      return;
    }

    final AnnualRenewalItem? renewal = fresh.renewal;

    // Renewed meanwhile, in the app or by someone else: the list says so.
    if (renewal == null)
    {
      unawaited(_load());

      return;
    }

    final StudentPaymentsItem? saved = await showAnnualRenewalDialog(
      context: context,
      taxCode: row.taxCode,
      name: row.fullName,
      renewal: renewal,
    );

    if (!mounted)
    {
      return;
    }

    if (saved != null)
    {
      CustomSnackBar.show(context: context, message: kRenewalSaved);
    }

    unawaited(_load());
  }

  // Everyone, whatever the filters, as they stand at the export: the list is read anew.
  Future<void> _exportPdf(int year) async
  {
    if (_exporting)
    {
      return;
    }

    setState(() => _exporting = true);

    final DateTime now = romeNow();

    await exportAccountingPdf(
      context,
      title: renewalsPdfTitle(year),
      fileName: renewalsPdfFile(year, now),
      bytes: () async => buildRenewalsPdf(await _api.getRenewals(year)),
    );

    if (mounted)
    {
      setState(() => _exporting = false);
    }
  }

  void _pickRole(String? role)
  {
    setState(()
    {
      _role = role;
      _shownRole = role;
    });
  }

  void _pickSide(int index)
  {
    setState(()
    {
      _renewed = index == 1;
      _shownRenewed = _renewed;
    });
  }

  Widget _filters()
  {
    return Wrap(
      spacing: kFilterGap,
      runSpacing: kFilterGap,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        AppSegmentedTabs(
          labels: [kNotRenewedChoice, kRenewedChoice],
          selectedIndex: _renewed ? 1 : 0,
          onSelected: _pickSide,
          padding: EdgeInsets.zero,
          hugContent: true,
        ),
        RoleFilterPill(value: _role, onPicked: _pickRole),
      ],
    );
  }

  void _showYear(int year)
  {
    setState(()
    {
      _pastYear = year == romeNow().year ? null : year;
      _shownYear = _pastYear;
      _data = null;
      _error = null;
    });

    unawaited(_load());
  }

  Widget _years(bool dense)
  {
    final double button = dense ? 36 : CarouselArrowButton.defaultSize;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CarouselArrowButton(
          icon: Icons.chevron_left_rounded,
          isDisabled: _year <= kFirstRenewalsYear,
          size: button,
          onTap: () => _showYear(_year - 1),
        ),
        SizedBox(
          width: dense ? 64 : 76,
          child: Text(
            '$_year',
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              fontSize: dense ? 15 : 16,
              fontWeight: FontWeight.w700,
              color: AppTheme.trialInk,
            ),
          ),
        ),
        CarouselArrowButton(
          icon: Icons.chevron_right_rounded,
          isDisabled: _year >= romeNow().year,
          size: button,
          onTap: () => _showYear(_year + 1),
        ),
      ],
    );
  }

  // How many; renewed, also what was collected, the two fees apart and together.
  Widget _heading(List<RenewalRow> rows, bool dense)
  {
    final double gap = dense ? 18 : 26;
    final TextStyle muted = GoogleFonts.plusJakartaSans(
      fontSize: dense ? 15 : 16,
      fontWeight: FontWeight.w600,
      color: AppTheme.trialMutedText,
    );

    const EdgeInsets margin = EdgeInsets.symmetric(horizontal: 8);
    final Widget count = Text(renewalsCount(rows.length), maxLines: 1, style: muted);

    if (!_renewed)
    {
      return Padding(padding: margin, child: count);
    }

    final Widget fees = Wrap(
      spacing: gap,
      children: [
        _sum(kMembershipFee, rows.fold(0, (sum, row) => sum + row.membershipCents), muted, AppTheme.trialOceanText),
        _sum(kInsuranceFee, rows.fold(0, (sum, row) => sum + row.insuranceCents), muted, AppTheme.trialOceanText),
      ],
    );
    final Widget total = _sum(
      kRenewalsCollected,
      rows.fold(0, (sum, row) => sum + row.totalCents),
      muted,
      AppTheme.trialTealDeepText,
    );

    return Padding(
      padding: margin,
      // Minimal windows: the two fees under the total.
      child: AppBreakpoints.of(context).isMinimal
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(children: [Expanded(child: count), total]),
                const SizedBox(height: 4),
                fees,
              ],
            )
          : Row(children: [Expanded(child: count), fees, SizedBox(width: gap), total]),
    );
  }

  Widget _sum(String label, int cents, TextStyle style, Color color)
  {
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$label  '),
          TextSpan(
            text: formatAmount(cents),
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800, color: color),
          ),
        ],
      ),
      style: style,
    );
  }

  Widget _body(Renewals data, bool dense)
  {
    final List<RenewalRow> side = [for (final row in data.rows) if (row.renewed == _renewed) row];
    final String? role = _role;
    final List<RenewalRow> rows = [for (final row in side) if (role == null || row.roles.contains(role)) row];

    // Renewed: the latest payment first; the rest keep the server's order by surname.
    if (_renewed)
    {
      final DateTime unknown = DateTime(0);

      rows.sort((a, b) => (b.paidOn ?? unknown).compareTo(a.paidOn ?? unknown));
    }

    if (rows.isEmpty)
    {
      return AppEmptyRoom(
        card: AppEmptyCard(
          icon: _renewed ? Icons.hourglass_empty_rounded : Icons.check_circle_outline_rounded,
          message: side.isNotEmpty
              ? kNoDebtorsFiltered
              : (!_renewed ? kEveryoneRenewed : (data.open ? kNobodyRenewedYet : kNobodyRenewed)),
        ),
      );
    }

    // Each block runs in after the one above it, as on the other pages.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageTransitionItem(slot: PageTransitionItem.header, child: _heading(rows, dense)),
        const SizedBox(height: kPageHeadingGap),
        Expanded(
          child: PageTransitionScrollView(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: PageTransitionItem(
                slot: PageTransitionItem.list,
                child: SearchReveal(
                  search: _search,
                  child: _RenewalsTable(
                    year: data.year,
                    rows: rows,
                    dense: dense,
                    renewed: _renewed,
                    open: data.open,
                    stacked: AppBreakpoints.of(context).isMinimal,
                    onOpen: _open,
                    onRenew: _renew,
                    search: _search,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final bool dense = AppBreakpoints.of(context).isDense;
    final Renewals? data = _data;
    final Object? error = _error;

    final Widget body = switch ((data, error))
    {
      (_, final Object failure) when data == null => AppLoadFailedRoom(
          error: failure,
          message: readableApiError(failure),
          onRetry: _load,
        ),
      (final Renewals list, _) => _body(list, dense),
      _ => Center(child: CircularProgressIndicator(color: AppTheme.trialTurquoise)),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageTransitionItem(
          slot: PageTransitionItem.frame,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SummaryToolbar(
                gap: dense ? 16 : 24,
                runGap: dense ? 10 : 14,
                search: AppSearchField(
                  controller: _searchText,
                  hintText: kPersonHint,
                  onChanged: (text) => _search.value = SearchTerms.of(text),
                ),
                controls: _years(dense),
              ),
              SizedBox(height: dense ? 10 : 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _filters()),
                  if (data != null && data.rows.isNotEmpty) ...[
                    SizedBox(width: kFilterGap),
                    AppGradientButton(
                      label: kExportPdf,
                      icon: Icons.picture_as_pdf_outlined,
                      width: AppGradientButton.oneLineWidth(context, kExportPdf, fontSize: 14, icon: true),
                      height: dense ? 40 : 44,
                      fontSize: 14,
                      busy: _exporting,
                      onPressed: () => unawaited(_exportPdf(data.year)),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: dense ? 14 : 18),
        Expanded(child: body),
      ],
    );
  }
}

// One block per person: the name, the two fees between a line, the total; «RINNOVA» or how it was paid.
class _RenewalsTable extends StatelessWidget
{
  final int year;
  final List<RenewalRow> rows;
  final bool dense;
  final bool renewed;

  // Closed, the year is only read: no «RINNOVA».
  final bool open;

  // Minimal windows: blocks on floors, no columns.
  final bool stacked;

  final ValueChanged<RenewalRow> onOpen;
  final ValueChanged<RenewalRow> onRenew;

  // Who is looked for by name.
  final ValueListenable<SearchTerms?> search;

  const _RenewalsTable({
    required this.year,
    required this.rows,
    required this.dense,
    required this.renewed,
    required this.open,
    required this.stacked,
    required this.onOpen,
    required this.onRenew,
    required this.search,
  });

  double get _font => dense ? 13.5 : 14.5;

  double get _rowPad => dense ? 12 : 15;

  int _nameFlex(bool narrow) => narrow ? 2 : 3;

  int _feesFlex(bool narrow) => renewed ? (narrow ? 3 : 4) : (narrow ? 4 : 6);

  TextStyle get _cellStyle => hoursCellStyle().copyWith(fontSize: _font);

  TextStyle get _muted => GoogleFonts.plusJakartaSans(
        fontSize: _font - 1.5,
        fontWeight: FontWeight.w600,
        color: AppTheme.trialMutedText,
      );

  Widget _headText(String text, {bool right = false}) =>
      Text(text, textAlign: right ? TextAlign.right : TextAlign.left, style: hoursHeadStyle);

  // Narrow, «RINNOVA» takes the total's room.
  bool _totalShown(bool narrow) => !narrow || renewed || !open;

  Widget _head(bool narrow)
  {
    final _Columns c = _columnsFor(narrow);

    return Container(
      height: _headHeight,
      padding: const EdgeInsets.symmetric(horizontal: _sideInset),
      decoration: BoxDecoration(
        color: kHoursHeadSurface,
        border: Border(bottom: BorderSide(color: kHoursRowLine)),
      ),
      child: Row(
        children: [
          Expanded(flex: _nameFlex(narrow), child: _headText(kDebtorColumn)),
          Expanded(
            flex: _feesFlex(narrow),
            child: Row(
              children: [
                Expanded(child: _headText(kRenewalColumn)),
                SizedBox(width: c.amount, child: _headText(kOwedAmountColumn, right: true)),
              ],
            ),
          ),
          if (renewed) ...[
            SizedBox(width: c.gap),
            SizedBox(width: c.paid, child: _headText(kRenewalPaidColumn)),
            SizedBox(width: c.method, child: _headText(kRenewalMethodColumn)),
          ],
          if (_totalShown(narrow)) SizedBox(width: c.total, child: _headText(kTotalColumn, right: true)),
          if (!renewed && open) SizedBox(width: c.button),
        ],
      ),
    );
  }

  Widget _name(RenewalRow row)
  {
    final DateTime? again = row.enrolledAgainOn;

    // The line holds the RINNOVA button: only the name opens the record.
    final Widget name = AppTextLink(
      text: row.fullName,
      style: GoogleFonts.plusJakartaSans(
        fontSize: _font + 1,
        fontWeight: FontWeight.w800,
        color: AppTheme.trialOceanText,
      ),
      onTap: () => onOpen(row),
    );

    if (again == null)
    {
      return name;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        name,
        const SizedBox(height: 3),
        Text(enrolledAgain(again), style: _muted),
      ],
    );
  }

  Widget _amount(int cents)
  {
    return Text(
      formatAmount(cents),
      textAlign: TextAlign.right,
      style: _cellStyle.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
    );
  }

  Widget _total(RenewalRow row)
  {
    return Text(
      formatAmount(row.totalCents),
      textAlign: TextAlign.right,
      style: GoogleFonts.plusJakartaSans(
        fontSize: _font + 0.5,
        fontWeight: FontWeight.w800,
        color: renewed || !open ? AppTheme.trialOceanText : AppTheme.modifiedAccent,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }

  Widget _renewButton(RenewalRow row)
  {
    final double height = dense ? 32 : 34;

    return AppGradientButton(
      label: kRenewEnrolmentLabel,
      icon: Icons.autorenew_rounded,
      height: height,
      radius: height / 2,
      fontSize: dense ? 11 : 12,
      horizontalPadding: 14,
      onPressed: () => onRenew(row),
    );
  }

  List<(String, int)> _fees(RenewalRow row) => [
        ('$kMembershipFee $year', row.membershipCents),
        ('$kInsuranceFee $year', row.insuranceCents),
      ];

  // One fee: what and how much; a line above the second.
  Widget _fee(String label, int cents, bool first, double amountWidth, double padding)
  {
    return Container(
      padding: EdgeInsets.symmetric(vertical: padding),
      decoration: BoxDecoration(border: first ? null : Border(top: BorderSide(color: kHoursRowLine))),
      child: Row(
        children: [
          Expanded(child: Text(label, style: _cellStyle)),
          SizedBox(width: amountWidth, child: _amount(cents)),
        ],
      ),
    );
  }

  Widget _row(RenewalRow row, {required bool first, required bool narrow})
  {
    final _Columns c = _columnsFor(narrow);
    final DateTime? paidOn = row.paidOn;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: _sideInset),
      decoration: BoxDecoration(border: first ? null : Border(top: BorderSide(color: kHoursRowLine))),
      child: Row(
        children: [
          Expanded(
            flex: _nameFlex(narrow),
            child: Padding(
              padding: EdgeInsets.fromLTRB(0, _rowPad, 12, _rowPad),
              child: Align(alignment: Alignment.centerLeft, child: _name(row)),
            ),
          ),
          Expanded(
            flex: _feesFlex(narrow),
            child: Column(
              children: [
                for (final (index, (label, cents)) in _fees(row).indexed)
                  _fee(label, cents, index == 0, c.amount, _rowPad),
              ],
            ),
          ),
          if (renewed) ...[
            SizedBox(width: c.gap),
            // Narrow, the weekday goes: «4 gennaio» keeps one line.
            SizedBox(
              width: c.paid,
              child: Text(
                paidOn == null ? '—' : (narrow ? formatDayMonthFull(paidOn) : formatWeekdayColumnLabel(paidOn)),
                style: _cellStyle,
              ),
            ),
            SizedBox(
              width: c.method,
              child: Text(_methodWords(row), style: hoursCellStyle(color: AppTheme.trialMutedText).copyWith(fontSize: _font)),
            ),
          ],
          if (_totalShown(narrow)) SizedBox(width: c.total, child: _total(row)),
          if (!renewed && open)
            SizedBox(
              width: c.button,
              child: Align(alignment: Alignment.centerRight, child: _renewButton(row)),
            ),
        ],
      ),
    );
  }

  // Minimal windows: name and total, the two fees between lines, then how it was paid or «RINNOVA».
  Widget _stackedRow(RenewalRow row, {required bool first})
  {
    final DateTime? paidOn = row.paidOn;

    return Container(
      padding: const EdgeInsets.fromLTRB(_stackedInset, 12, _stackedInset, 12),
      decoration: BoxDecoration(border: first ? null : Border(top: BorderSide(color: kHoursRowLine))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Align(alignment: Alignment.centerLeft, child: _name(row))),
              const SizedBox(width: _stackedGap),
              _total(row),
            ],
          ),
          const SizedBox(height: 6),
          for (final (index, (label, cents)) in _fees(row).indexed)
            _fee(label, cents, index == 0, _narrowAmountWidth, 8),
          if (renewed && paidOn != null) ...[
            const SizedBox(height: 4),
            Text(
              paidOnLine(formatWeekdayColumnLabel(paidOn), paymentMethodPhrase(row.method, row.methodOther)),
              style: _muted,
            ),
          ],
          if (!renewed && open) ...[
            const SizedBox(height: 6),
            Align(alignment: Alignment.centerRight, child: _renewButton(row)),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    return LayoutBuilder(
      builder: (context, constraints)
      {
        final bool narrow = constraints.maxWidth < _narrowTable;

        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(_radius),
            boxShadow: AppTheme.cardShadow,
          ),
          foregroundDecoration: AppTheme.cardEdge(_radius),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!stacked) _head(narrow),
              for (final (index, row) in rows.indexed)
                SummarySearchRow(
                  search: search,
                  name: row.fullName,
                  cardRadius: _radius,
                  atTop: stacked && index == 0,
                  atBottom: index == rows.length - 1,
                  child: HoverGoldFrame(
                    cardRadius: _radius,
                    atTop: stacked && index == 0,
                    atBottom: index == rows.length - 1,
                    child: stacked
                        ? _stackedRow(row, first: index == 0)
                        : _row(row, first: index == 0, narrow: narrow),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
