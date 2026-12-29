import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_colours.dart';
import '../../../core/utils/error_message.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/rome_clock.dart';
import '../../../core/utils/week_range.dart' show addDays;
import '../../../services/api_service.dart';
import '../../../shared/widgets/app_field_label.dart';
import '../../../shared/widgets/page_density.dart';
import '../../../shared/widgets/page_transition.dart';
import '../../../shared/widgets/app_add_row_button.dart';
import '../../../shared/widgets/app_dialog_footer.dart';
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/app_tooltip.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/app_load_failed.dart';
import '../../../shared/widgets/desktop_tour.dart';
import '../../../shared/widgets/hover_gold_frame.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/scroll_edge_fade.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../../shared/widgets/card_scroll_area.dart';
import '../../../shared/widgets/whole_words.dart';
import '../../association/tabs/opening_hours/hours_grid.dart' show TodayFrame;
import '../../association/tabs/opening_hours/lost_calendars.dart';
import '../models/annual_renewal_item.dart';
import '../in_app_payments.dart';
import '../memberships_tour.dart';
import '../models/membership_item.dart';
import '../models/membership_year_fees.dart';
import '../models/student_payments_item.dart';
import '../utils/payments_strings.dart' show kPayLabel, kToPayLabel;
import '../utils/renewal_strings.dart';
import '../widgets/annual_renewal_dialog.dart';
import '../widgets/family_pay_dialog.dart';
import '../widgets/membership_year_window.dart';
import '../widgets/student_payment_dialogs.dart' show confirmOverInAppPayment;
import '../models/person_item.dart';
import '../edit/person_edit_dialog.dart';
import '../../../shared/export/pdf_tab.dart';
import '../utils/cessation_form.dart';
import '../widgets/collaboration_badge.dart';
import '../widgets/revoke_membership_dialog.dart';
import 'person_account_shared.dart';
import '../widgets/membership_edit_row.dart';
import '../widgets/person_detail_widgets.dart';

const double _cardsWidth = 1600;

const double _cardPadding = 26;
const double _cardRadius = 32;
const double _headerHeight = 64;
const double _headerGap = 18;
const double _rowRadius = 20;
const double _currentPaddingH = 24;
const double _currentPaddingV = 15;
const double _tableHeadHeight = 38;
const double _tableRowHeight = 46;
const double _tablePaddingH = 24;
const double _tableBorder = 1.5;

// Inside a dense page (AppPageDensity), as the other cards there.
const EdgeInsets _denseCardPadding = EdgeInsets.fromLTRB(20, 16, 20, 18);
const double _denseCardRadius = 24;
const double _denseHeaderHeight = 40;
const double _denseHeaderGap = 12;
const double _denseRuleSpace = 13;
const double _denseRowRadius = 16;
const double _denseCurrentPaddingH = 12;
const double _denseCurrentPaddingV = 10;
const double _denseGridGap = 12;
const double _denseTableHeadHeight = 34;
const double _denseTableRowHeight = 40;
const double _denseTablePaddingH = 12;

Color get _revokedSurface => ThemeColours.fixed(0xFFFBEDEA);
Color get _revokedRowSurface => ThemeColours.fixed(0xFFFDF4F2);
Color get _tableHeadSurface => ThemeColours.of(0xFFF5F8F8);
Color get _tableRule => ThemeColours.of(0xFFEDF2F1);

Map<String, String> get _revocationLabels => {
  MembershipItem.revocationExpulsion: tr('Esclusione', 'Expulsion'),
  MembershipItem.revocationResignation: tr('Dimissioni', 'Resignation'),
};

final DateFormat _dateFormat = DateFormat('dd/MM/yyyy');
final DateFormat _dayMonthFormat = DateFormat('dd/MM');

String get kNoMembershipsMessage => tr('Nessuna iscrizione registrata.', 'No enrolments recorded.');

String membershipStatusLabel({required bool isEnrolled, required bool isFemale})
{
  return isEnrolled
      ? (isFemale ? tr('Iscritta', 'Enrolled') : tr('Iscritto', 'Enrolled'))
      : (isFemale ? tr('Non iscritta', 'Not enrolled') : tr('Non iscritto', 'Not enrolled'));
}

String revokedMembershipLabel(MembershipItem membership)
{
  final String reason = _revocationLabels[membership.revocation] ?? membership.revocation;

  return tr('Iscrizione revocata ($reason)', 'Enrolment revoked ($reason)');
}

TextStyle _labelStyle(double size)
{
  return GoogleFonts.plusJakartaSans(
    fontSize: size,
    fontWeight: FontWeight.w600,
    color: AppTheme.trialMutedText,
  );
}

TextStyle _valueStyle(double size, {bool strong = false, Color? color})
{
  return GoogleFonts.plusJakartaSans(
    fontSize: size,
    fontWeight: strong ? FontWeight.w800 : FontWeight.w700,
    color: color ?? (strong ? AppTheme.trialOceanText : AppTheme.trialInk),
  );
}

// A membership counts as running until the renewal window has passed, not on the end date itself.
class PersonMembershipsTab extends StatelessWidget
{
  final PersonItem person;

  // Null for read-only viewers (e.g. a parent): hides the edit button.
  final VoidCallback? onUpdate;

  // After the collaboration badge changed it; a quiet refresh keeps the badge on screen.
  final VoidCallback? onCollaborationChanged;

  // Revoking your own membership is not allowed, so the button is hidden.
  final bool isOwnProfile;

  // Rendered under the card, inside the scroll.
  final Widget? footer;

  // The reader's own record (own page): January's notice speaks to them.
  final bool readsOwn;

  // A reader's payment ended in the phone app: the record is read again, a renewal adds its year.
  final VoidCallback? onPaid;

  // A reader's parts are marked for the page's tour; on «Figli», the toured child's only.
  final bool toured;

  // The section on show: [lateTour] then tells January's «PAGA» shown for the first time after the page's tour.
  final bool shown;
  final Future<DesktopTour?> Function()? lateTour;

  const PersonMembershipsTab({
    super.key,
    required this.person,
    this.onUpdate,
    this.onCollaborationChanged,
    this.isOwnProfile = false,
    this.footer,
    this.readsOwn = false,
    this.onPaid,
    this.toured = false,
    this.shown = false,
    this.lateTour,
  });

  String? _tourId(String id) => toured && onUpdate == null ? membershipsTourTarget(id, own: readsOwn) : null;

  // A pupil answered for reads their own years without the fees: the family pays them.
  bool get _answeredFor => readsOwn && (ApiService().lastKnownIdentity?.hasParentalResponsibility ?? false);

  // January: the new year's fees, by the administrator in their window; a reader pays them on top of the tab.
  Future<void> _renewYear(BuildContext context) async
  {
    final StudentPaymentsItem payments;

    try
    {
      payments = await ApiService().getStudentPayments(person.fiscalCode);
    }
    catch (error)
    {
      if (context.mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(error), isError: true);
      }

      return;
    }

    if (!context.mounted)
    {
      return;
    }

    final StudentPaymentsItem? fresh = await confirmOverInAppPayment(
      context: context,
      person: person,
      payments: payments,
    );

    if (fresh == null || !context.mounted)
    {
      return;
    }

    final AnnualRenewalItem? renewal = fresh.renewal;

    // Renewed meanwhile: the record says so.
    if (renewal == null)
    {
      onUpdate!();

      return;
    }

    final StudentPaymentsItem? saved = await showAnnualRenewalDialog(
      context: context,
      taxCode: person.fiscalCode,
      name: '${person.firstName} ${person.lastName}',
      renewal: renewal,
      method: fresh.paymentMethod,
    );

    if (saved != null && context.mounted)
    {
      CustomSnackBar.show(context: context, message: kRenewalSaved);
      onUpdate!();
    }
  }

  void _showEditDialog(BuildContext context)
  {
    showBlurredDialog(
      context: context,
      barrierLabel: 'EditMemberships',
      builder: (context) => _EditMembershipsDialog(person: person, onUpdate: onUpdate!),
    );
  }

  Future<void> _showReEnrollDialog(BuildContext context) async
  {
    // In January's window the year is renewed by its fees alone.
    if (renewalYearOf(person) != null)
    {
      await _renewYear(context);

      return;
    }

    final String? saved = await showBlurredDialog<String>(
      context: context,
      barrierLabel: 'ReEnrollPerson',
      builder: (context) => PersonEditDialog.reEnroll(person: person),
    );

    if (saved != null)
    {
      onUpdate!();
    }
  }

  void _showRevokeDialog(BuildContext context)
  {
    showBlurredDialog(
      context: context,
      barrierLabel: 'RevokeMembership',
      builder: (context) => RevokeMembershipDialog(person: person, onUpdate: onUpdate!),
    );
  }

  // Null when there is nothing to act on: a revoked membership is frozen.
  Widget? _buildActions(BuildContext context, {required bool isRevoked, required bool hasAny})
  {
    // The revoked record offers its cessation form again, to the administrator only.
    if (onUpdate != null && isRevoked)
    {
      return _CessationFormButton(person: person);
    }

    if (onUpdate == null || isRevoked)
    {
      return null;
    }

    // A member with no year at all, as older records may be, enrols like one who lapsed.
    if (!hasAny)
    {
      return AppGradientButton(
        label: tr('ISCRIVI', 'ENROL'),
        icon: Icons.how_to_reg_rounded,
        onPressed: () => _showReEnrollDialog(context),
      );
    }

    final Widget edit = AppGradientButton(
      label: tr('MODIFICA ISCRIZIONI', 'EDIT ENROLMENTS'),
      icon: Icons.edit_rounded,
      onPressed: () => _showEditDialog(context),
    );

    // The year in course is missing: lapsed, or still in January's renewal window.
    final int year = romeNow().year;
    final bool renewable = !(person.memberships ?? const <MembershipItem>[])
        .any((membership) => membership.year >= year);

    // Only a running membership can be revoked.
    final bool revocable = !isOwnProfile && person.isEnrolled;

    // Past the deadline, not renewed: the form of cause B (decadenza).
    final bool lapsed = !person.isEnrolled;

    if (!renewable && !revocable && !lapsed)
    {
      return edit;
    }

    return Wrap(
      spacing: 16,
      runSpacing: 12,
      alignment: WrapAlignment.center,
      children: [
        if (renewable)
          AppGradientButton(
            label: tr('RINNOVA ISCRIZIONE', 'RENEW ENROLMENT'),
            icon: Icons.autorenew_rounded,
            onPressed: () => _showReEnrollDialog(context),
          ),
        edit,
        if (lapsed) _CessationFormButton(person: person),
        if (revocable)
          AppGradientButton(
            label: tr('REVOCA ISCRIZIONE', 'REVOKE ENROLMENT'),
            icon: Icons.gavel_rounded,
            gradient: AppTheme.dangerGradient,
            accent: AppTheme.trialDangerText,
            onPressed: () => _showRevokeDialog(context),
          ),
      ],
    );
  }

  Widget _buildStatus({required bool isEnrolled, required bool isFemale, required bool dense})
  {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          isEnrolled ? Icons.check_circle_rounded : Icons.cancel_rounded,
          color: isEnrolled ? AppTheme.trialSeaGreen : AppTheme.trialDangerText,
          size: dense ? 24 : 30,
        ),
        SizedBox(width: dense ? 10 : 12),
        Flexible(
          child: Text(
            membershipStatusLabel(isEnrolled: isEnrolled, isFemale: isFemale),
            style: GoogleFonts.plusJakartaSans(
              fontSize: dense ? 19 : 24,
              fontWeight: FontWeight.w800,
              color: AppTheme.trialOceanText,
            ),
          ),
        ),
      ],
    );
  }

  // Only the administrator's editable view shows the collaboration.
  Widget? _buildBadge({required bool isEnrolled, required bool isRevoked, required bool isFemale})
  {
    if (onUpdate == null)
    {
      return null;
    }

    final bool locked = isRevoked || !isEnrolled;

    return SelectionContainer.disabled(
      child: CollaborationBadge(
        person: person,
        // Collaboration only counts while the membership is running.
        isActive: isEnrolled && (person.isActiveCollaborator ?? false),
        lockedTip: locked
            ? collaborationLockedTip(isRevoked: isRevoked, isFemale: isFemale)
            : null,
        onChanged: onCollaborationChanged ?? onUpdate,
      ),
    );
  }

  // Without buttons the status sits in the middle of the card.
  Widget _buildHeader(BuildContext context, MembershipItem? latest)
  {
    final bool isRevoked = latest != null && latest.isRevoked;
    final bool isEnrolled = person.isEnrolled;
    final bool isFemale = person.gender == 'F';
    final bool dense = AppPageDensity.of(context);
    final double height = dense ? _denseHeaderHeight : _headerHeight;
    final double gap = dense ? _denseHeaderGap : _headerGap;

    final List<Widget> status = [
      _buildStatus(isEnrolled: isEnrolled, isFemale: isFemale, dense: dense),
      ?_buildBadge(isEnrolled: isEnrolled, isRevoked: isRevoked, isFemale: isFemale),
      if (latest != null && latest.isRevoked) _RevokedNotice(text: revokedMembershipLabel(latest)),
    ];

    final Widget? actions = _buildActions(context, isRevoked: isRevoked, hasAny: latest != null);

    if (actions == null)
    {
      return ConstrainedBox(
        constraints: BoxConstraints(minHeight: height),
        child: Center(
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: gap,
            runSpacing: 12,
            children: status,
          ),
        ),
      );
    }

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: gap,
        runSpacing: 16,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: gap,
            runSpacing: 12,
            children: status,
          ),
          SelectionContainer.disabled(child: actions),
        ],
      ),
    );
  }

  Widget _buildEyebrow(String text, bool dense)
  {
    return Padding(
      padding: EdgeInsets.only(bottom: dense ? 8 : 10),
      child: Text(
        text.toUpperCase(),
        style: GoogleFonts.plusJakartaSans(
          fontSize: dense ? 11 : 12,
          fontWeight: FontWeight.w700,
          letterSpacing: dense ? 1.5 : 1.6,
          color: AppTheme.trialMutedText,
        ),
      ),
    );
  }

  // January, the year not renewed yet, under the administrator's current row: they renew by the button on top.
  Widget _buildRenewalNotice(int year, DateTime until, bool dense)
  {
    final double size = dense ? 13.5 : 15;

    final Widget words = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.autorenew_rounded, size: size + 6, color: AppTheme.trialGold),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            renewalNotice(year, until, RenewalReader.admin),
            style: GoogleFonts.plusJakartaSans(
              fontSize: size,
              fontWeight: FontWeight.w700,
              height: 1.4,
              color: AppTheme.modifiedAccent,
            ),
          ),
        ),
      ],
    );

    return Container(
      margin: EdgeInsets.only(top: dense ? 12 : 16),
      padding: EdgeInsets.fromLTRB(dense ? 14 : 18, dense ? 12 : 14, dense ? 14 : 18, dense ? 12 : 14),
      decoration: BoxDecoration(
        color: AppTheme.trialGoldSurface,
        borderRadius: BorderRadius.circular(dense ? 14 : 18),
      ),
      child: words,
    );
  }

  // On top of a reader's years: January's renewal, or fees the secretary left to pay; with «PAGA» where they are
  // paid here.
  Widget? _buildReaderBox(_FeesView? fees, bool dense)
  {
    final int? renewing = renewalYearOf(person);
    final AnnualRenewalItem? renewal = fees?.payments.renewal;
    final MembershipYearFees? owed = fees?.owed;
    final VoidCallback? onPay = fees?.onPay;

    final String title;
    String? line;

    if (renewing != null)
    {
      if (onPay != null && renewal != null)
      {
        title = renewalCardTitle(renewal.year);
        line = renewalCardLine(renewal.membershipCents, renewal.insuranceCents, renewal.until);
      }
      else
      {
        title = renewalNotice(
          renewing,
          person.latestMembership!.renewalDeadline,
          readsOwn ? RenewalReader.own : RenewalReader.child,
          name: person.firstName,
        );
      }
    }
    else if (owed != null)
    {
      title = feesToPayTitle(owed.year);
      line = renewalAmounts(owed.membershipCents, owed.insuranceCents);
    }
    else
    {
      return null;
    }

    final double badge = dense ? 38 : 46;

    final Widget words = Row(
      children: [
        Container(
          width: badge,
          height: badge,
          decoration: BoxDecoration(shape: BoxShape.circle, gradient: AppTheme.goldGradient),
          child: Icon(Icons.autorenew_rounded, size: dense ? 21 : 25, color: Colors.white),
        ),
        SizedBox(width: dense ? 12 : 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: dense ? 16.5 : 19,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.modifiedAccent,
                ),
              ),
              if (line != null) ...[
                const SizedBox(height: 4),
                Text(
                  line,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: dense ? 13 : 14,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.trialMutedText,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );

    final Widget? pay = onPay == null
        ? null
        : SelectionContainer.disabled(
            child: AppGradientButton(
              label: kPayLabel,
              icon: Icons.payments_outlined,
              height: dense ? 42 : 48,
              fontSize: dense ? 13.5 : 14.5,
              busy: fees?.paying ?? false,
              onPressed: onPay,
            ),
          );

    final double paddingH = dense ? 16 : 20;
    final double paddingV = (dense ? 12 : 16) + (line == null ? 2 : 0);

    final Widget box = Container(
      padding: EdgeInsets.fromLTRB(paddingH, paddingV, paddingH, paddingV),
      decoration: BoxDecoration(
        color: AppTheme.trialGoldSurface,
        borderRadius: BorderRadius.circular(dense ? 14 : 18),
      ),
      child: pay == null
          ? words
          : LayoutBuilder(
              builder: (context, constraints)
              {
                // Narrow: «PAGA» under the words, on the right.
                if (constraints.maxWidth < 560)
                {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [words, SizedBox(height: dense ? 10 : 14), pay],
                  );
                }

                return Row(children: [Expanded(child: words), const SizedBox(width: 18), pay]);
              },
            ),
    );

    // Told only where January's renewal is paid here.
    return Padding(
      padding: EdgeInsets.only(bottom: dense ? 18 : 24),
      child: DesktopTourTarget(
        id: renewing != null && pay != null && renewal != null ? _tourId(kTourMembershipsRenewal) : null,
        child: box,
      ),
    );
  }

  // A year's fees in its column: paid in teal, owed in gold, a dash for a year without them on record.
  (String, Color?) _feesCell(MembershipYearFees? fees)
  {
    if (fees == null)
    {
      return ('—', AppTheme.trialMutedText);
    }

    if (fees.owed)
    {
      return (kToPayLabel, AppTheme.modifiedAccent);
    }

    return (formatAmount(fees.cents), AppTheme.trialTealDeepText);
  }

  Widget _rowArrow(bool shown) => SizedBox(
        width: 26,
        child: shown ? Icon(Icons.chevron_right_rounded, size: 26, color: AppTheme.trialTealDeepText) : null,
      );

  void _openYear(BuildContext context, MembershipItem membership, MembershipYearFees fees, {required bool running})
  {
    unawaited(
      showMembershipYearWindow(
        context: context,
        membership: membership,
        fees: fees,
        running: running,
        renewing: renewalYearOf(person) != null,
      ),
    );
  }

  // [fees]: a reader's, the year's in a column and the row opening its window; [opens]: the one the tour clicks.
  Widget _buildCurrent(
    BuildContext context,
    MembershipItem membership,
    bool dense, {
    _FeesView? fees,
    bool opens = false,
  })
  {
    final bool renewing = renewalYearOf(person) != null;
    final MembershipYearFees? yearFees = fees?.years[membership.year];
    final (String, Color?)? feesCell = fees == null ? null : _feesCell(yearFees);

    // Name, value, strong, colour.
    final List<(String, String, bool, Color?)> facts = [
      (tr('Anno', 'Year'), '${membership.year}', true, null),
      (tr('Data inizio', 'Start date'), _dateFormat.format(membership.startDate), false, null),
      (tr('Data fine', 'End date'), _dateFormat.format(membership.endDate), false, null),
      // In January the deadline is the one that matters.
      (
        tr('Rinnovo entro', 'Renew by'),
        _dateFormat.format(membership.renewalDeadline),
        false,
        renewing ? AppTheme.modifiedAccent : null,
      ),
      if (feesCell case (final String text, final Color? colour)) (kMembershipFeesColumn, text, false, colour),
    ];

    TextStyle label() => _labelStyle(dense ? 12.5 : 14);

    TextStyle value(bool strong, Color? colour)
    {
      final TextStyle style = _valueStyle(dense ? (strong ? 17 : 15.5) : (strong ? 20 : 18), strong: strong);

      if (colour == null)
      {
        return style;
      }

      return style.copyWith(
        color: colour,
        fontWeight: colour == AppTheme.trialMutedText ? null : FontWeight.w800,
      );
    }

    Widget fact((String, String, bool, Color?) item)
    {
      final (String name, String text, bool strong, Color? colour) = item;

      return Expanded(
        child: Column(
          children: [
            WholeWords(child: Text(name, textAlign: TextAlign.center, style: label())),
            SizedBox(height: dense ? 3 : 5),
            WholeWords(child: Text(text, textAlign: TextAlign.center, style: value(strong, colour))),
          ],
        ),
      );
    }

    Widget row(List<(String, String, bool, Color?)> items)
    {
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final item in items) fact(item)]);
    }

    final double paddingH = dense ? _denseCurrentPaddingH : _currentPaddingH;
    final double paddingV = dense ? _denseCurrentPaddingV : _currentPaddingV;

    final Widget content = !dense
        ? row(facts)
        : LayoutBuilder(
            builder: (context, constraints)
            {
              // In two rows where a date would break in its share of the row.
              double widest = 0;

              for (final (name, text, strong, colour) in facts)
              {
                widest = [
                  widest,
                  _textWidth(context, name, label()),
                  _textWidth(context, text, value(strong, colour)),
                ].reduce((a, b) => a > b ? a : b);
              }

              if (constraints.maxWidth >= facts.length * (widest + _denseCurrentPaddingH))
              {
                return row(facts);
              }

              final int half = (facts.length + 1) ~/ 2;

              return Column(
                children: [
                  row(facts.sublist(0, half)),
                  const SizedBox(height: _denseGridGap),
                  row(facts.sublist(half)),
                ],
              );
            },
          );

    final VoidCallback? open =
        yearFees == null ? null : () => _openYear(context, membership, yearFees, running: true);
    final double radius = dense ? _denseRowRadius : _rowRadius;

    final Widget frame = TodayFrame(
      radius: radius,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          paddingH - TodayFrame.rim,
          paddingV - TodayFrame.rim,
          // The arrow brings its own room; never below none, on a dense row.
          math.max(0, paddingH - TodayFrame.rim - (fees == null ? 0 : 12)),
          paddingV - TodayFrame.rim,
        ),
        child: fees == null ? content : Row(children: [Expanded(child: content), _rowArrow(open != null)]),
      ),
    );

    if (open == null)
    {
      return DesktopTourTarget(id: _tourId(kTourMembershipsCurrent), child: frame);
    }

    return DesktopTourTarget(
      id: _tourId(kTourMembershipsCurrent),
      child: DesktopTourTarget(
        id: opens ? _tourId(kTourMembershipsOpen) : null,
        child: SelectionContainer.disabled(
          child: HoverGoldFrame(cardRadius: radius, atTop: true, atBottom: true, onTap: open, child: frame),
        ),
      ),
    );
  }

  double _textWidth(BuildContext context, String text, TextStyle style)
  {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();

    final double width = painter.width;
    painter.dispose();

    return width;
  }

  // [fees]: a reader's, each year's in a column and each row with fees opening its window; [opens]: the year the
  // tour clicks.
  Widget _buildPastTable(BuildContext context, List<MembershipItem> past, bool dense, {_FeesView? fees, int? opens})
  {
    final double radius = dense ? _denseRowRadius : _rowRadius;
    final double paddingH = dense ? _denseTablePaddingH : _tablePaddingH;
    final double value = dense ? 14.5 : 17;
    final TextStyle head = _labelStyle(dense ? 12 : 13);

    // The arrow brings its own room; never below none, on a dense row.
    final EdgeInsets padding = EdgeInsets.only(
      left: paddingH - _tableBorder,
      right: math.max(0, paddingH - _tableBorder - (fees == null ? 0 : 12)),
    );

    Widget cell(Widget child) => Expanded(child: Center(child: child));

    Widget row(MembershipItem membership, {required bool first, required bool last})
    {
      final bool revoked = membership.isRevoked;
      final Color? tint = revoked ? AppTheme.trialDangerText : null;
      final MembershipYearFees? yearFees = fees?.years[membership.year];
      final VoidCallback? open =
          yearFees == null ? null : () => _openYear(context, membership, yearFees, running: false);
      final (String feesText, Color? feesColour) = _feesCell(yearFees);

      final Widget line = Container(
        height: dense ? _denseTableRowHeight : _tableRowHeight,
        color: revoked ? _revokedRowSurface : null,
        padding: padding,
        child: Stack(
          children: [
            if (!first)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: Divider(height: 1, thickness: 1, color: _tableRule),
              ),
            Row(
              children: [
                cell(
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (revoked) ...[
                        AppTooltip(
                          message: revokedMembershipLabel(membership),
                          child: Icon(Icons.gavel_rounded, size: dense ? 15 : 17, color: AppTheme.trialDangerText),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text('${membership.year}', style: _valueStyle(value, strong: true, color: tint)),
                      ),
                    ],
                  ),
                ),
                cell(WholeWords(child: Text(_dateFormat.format(membership.startDate), style: _valueStyle(value, color: tint)))),
                cell(WholeWords(child: Text(_dateFormat.format(membership.endDate), style: _valueStyle(value, color: tint)))),
                if (fees != null) ...[
                  cell(
                    WholeWords(
                      child: Text(feesText, style: _valueStyle(value, strong: yearFees != null, color: feesColour)),
                    ),
                  ),
                  _rowArrow(open != null),
                ],
              ],
            ),
          ],
        ),
      );

      if (open == null)
      {
        return line;
      }

      return DesktopTourTarget(
        id: membership.year == opens ? _tourId(kTourMembershipsOpen) : null,
        child: SelectionContainer.disabled(
          child: HoverGoldFrame(cardRadius: radius - _tableBorder, atBottom: last, onTap: open, child: line),
        ),
      );
    }

    final Widget table = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: AppTheme.trialLine, width: _tableBorder),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - _tableBorder),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: dense ? _denseTableHeadHeight : _tableHeadHeight,
              padding: padding,
              decoration: BoxDecoration(
                color: _tableHeadSurface,
                border: Border(bottom: BorderSide(color: AppTheme.trialLine)),
              ),
              child: Row(
                children: [
                  cell(Text(tr('Anno', 'Year'), style: head)),
                  cell(Text(tr('Data inizio', 'Start date'), style: head)),
                  cell(Text(tr('Data fine', 'End date'), style: head)),
                  if (fees != null) ...[
                    cell(Text(kMembershipFeesColumn, style: head)),
                    _rowArrow(false),
                  ],
                ],
              ),
            ),
            for (var i = 0; i < past.length; i++) row(past[i], first: i == 0, last: i == past.length - 1),
          ],
        ),
      ),
    );

    return DesktopTourTarget(id: _tourId(kTourMembershipsPast), child: table);
  }

  @override
  Widget build(BuildContext context)
  {
    // A reader reads each year's fees with it, unless the family answers for them.
    if (onUpdate == null && !_answeredFor)
    {
      return _ReaderMemberships(tab: this);
    }

    return _buildPage(context);
  }

  Widget _buildPage(BuildContext context, {_FeesView? fees})
  {
    final memberships = [...?person.memberships];
    memberships.sort((a, b) => b.year.compareTo(a.year));

    final latest = memberships.isNotEmpty ? memberships.first : null;

    // Only the most recent membership can be the running one.
    final currentMembership = person.isEnrolled ? latest : null;
    final pastMemberships = person.isEnrolled ? memberships.skip(1).toList() : memberships;

    final bool dense = AppPageDensity.of(context);
    final bool reader = onUpdate == null;

    // The tour opens the newest year with its fees on record.
    final int? opens = fees == null
        ? null
        : [
            ?currentMembership,
            ...pastMemberships,
          ].where((membership) => fees.years[membership.year] != null).firstOrNull?.year;

    final Widget card = Container(
      padding: dense ? _denseCardPadding : const EdgeInsets.all(_cardPadding),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(dense ? _denseCardRadius : _cardRadius),
        boxShadow: AppTheme.cardShadow,
      ),
      foregroundDecoration: AppTheme.cardEdge(dense ? _denseCardRadius : _cardRadius),
      child: SelectionArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context, latest),
            Padding(
              padding: EdgeInsets.symmetric(vertical: dense ? _denseRuleSpace : 20),
              child: Divider(height: 1, thickness: 1, color: AppTheme.trialLine),
            ),
            if (reader && latest != null) ?_buildReaderBox(fees, dense),
            if (currentMembership != null) ...[
              _buildEyebrow(tr('Iscrizione attuale', 'Current enrolment'), dense),
              _buildCurrent(context, currentMembership, dense, fees: fees, opens: opens == currentMembership.year),
              if (!reader)
                if (renewalYearOf(person) case final int year)
                  _buildRenewalNotice(year, currentMembership.renewalDeadline, dense),
              if (pastMemberships.isNotEmpty) SizedBox(height: dense ? 18 : 24),
            ],
            if (pastMemberships.isNotEmpty) ...[
              _buildEyebrow(tr('Iscrizioni passate', 'Past enrolments'), dense),
              _buildPastTable(context, pastMemberships, dense, fees: fees, opens: opens),
            ],
            if (latest == null) PersonEmptyState(message: kNoMembershipsMessage),
          ],
        ),
      ),
    );

    return ScrollEdgeFade(
      child: TransitionScrollView(
        padding: const EdgeInsets.only(bottom: 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _cardsWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: pageTransitionBlocks([
                card,
                if (footer != null) ...[
                  SizedBox(height: personSectionGap(context)),
                  footer!,
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

// What a reader's «Iscrizioni» knows of the fees: each year's, and the way to pay what is due here.
class _FeesView
{
  final StudentPaymentsItem payments;
  final Map<int, MembershipYearFees> years;

  // Null where nothing is paid here.
  final VoidCallback? onPay;
  final bool paying;

  const _FeesView({required this.payments, required this.years, this.onPay, this.paying = false});

  MembershipYearFees? get owed => owedMembershipYear(years);
}

// A reader's «Iscrizioni»: the fees read with the years; January's renewal, and fees the secretary left to pay, paid
// from here.
class _ReaderMemberships extends StatefulWidget
{
  final PersonMembershipsTab tab;

  const _ReaderMemberships({required this.tab});

  @override
  State<_ReaderMemberships> createState() => _ReaderMembershipsState();
}

class _ReaderMembershipsState extends State<_ReaderMemberships>
{
  StudentPaymentsItem? _payments;
  Object? _error;
  bool _paying = false;

  // The latest reading asked: an older answer, or another person's, is dropped.
  int _asked = 0;

  PersonItem get _person => widget.tab.person;

  bool get _family => membershipFeesFamily(own: widget.tab.readsOwn);

  @override
  void initState()
  {
    super.initState();

    InAppPayments.ended.addListener(_onEnded);
    _load();
  }

  @override
  void dispose()
  {
    InAppPayments.ended.removeListener(_onEnded);
    super.dispose();
  }

  // The page reads its person again after a change: the fees follow.
  @override
  void didUpdateWidget(_ReaderMemberships oldWidget)
  {
    super.didUpdateWidget(oldWidget);

    if (!identical(widget.tab.person, oldWidget.tab.person))
    {
      // Another child on this place of the page: never the fees of the one before.
      if (widget.tab.person.fiscalCode != oldWidget.tab.person.fiscalCode)
      {
        _payments = null;
        _error = null;
      }

      unawaited(_load());
    }

    if (widget.tab.shown && !oldWidget.tab.shown)
    {
      unawaited(_startLateTour());
    }
  }

  // January's «PAGA» on show for the first time after the page's tour: told alone.
  Future<void> _startLateTour() async
  {
    await WidgetsBinding.instance.endOfFrame;

    final Future<DesktopTour?> Function()? lateTour = widget.tab.lateTour;

    if (!mounted || lateTour == null || !widget.tab.shown || isDesktopTourShown || _payments?.renewal == null)
    {
      return;
    }

    final DesktopTour? tour = await lateTour();

    if (tour != null && mounted && widget.tab.shown)
    {
      startMembershipsTour(context, tour);
    }
  }

  Future<void> _load() async
  {
    final int asked = ++_asked;

    try
    {
      final StudentPaymentsItem payments = await ApiService().getStudentPayments(_person.fiscalCode, feesOnly: true);

      if (mounted && asked == _asked)
      {
        setState(()
        {
          _payments = payments;
          _error = null;
        });

        unawaited(_startLateTour());
      }
    }
    catch (error)
    {
      if (mounted && asked == _asked)
      {
        setState(() => _error = error);
      }
    }
  }

  // A payment followed in the phone app ended: told, and the record and its fees read again.
  void _onEnded()
  {
    final InAppOutcome? outcome = InAppPayments.ended.value;

    if (outcome == null || outcome.taxCode != _person.fiscalCode || !mounted)
    {
      return;
    }

    final String? message = inAppOutcomeMessage(outcome, people: [_person]);

    if (message != null)
    {
      CustomSnackBar.show(context: context, message: message, isError: outcome.state == 'REFUNDED');
    }

    widget.tab.onPaid?.call();
    unawaited(_load());
  }

  bool _canPay(StudentPaymentsItem payments) => membershipFeesPayable(payments, family: _family);

  // The page this tab is on, for Stripe to come back to; only plain paths are taken.
  String? get _returnPath
  {
    final String path = GoRouterState.of(context).uri.path;

    return RegExp(r'^(/[a-z]+){1,2}$').hasMatch(path) ? path : null;
  }

  // Read again first: paid meanwhile elsewhere, there is nothing left to pay.
  Future<void> _pay() async
  {
    if (_paying)
    {
      return;
    }

    setState(() => _paying = true);

    // Older readings give way to this one.
    _asked++;

    final String code = _person.fiscalCode;

    try
    {
      final StudentPaymentsItem fresh = await ApiService().getStudentPayments(code, feesOnly: true);

      if (!mounted)
      {
        return;
      }

      // Another child shown meanwhile: nothing opens over it.
      if (code != _person.fiscalCode)
      {
        setState(() => _paying = false);

        return;
      }

      setState(()
      {
        _payments = fresh;
        _paying = false;
      });

      if (!_canPay(fresh))
      {
        return;
      }

      await showFamilyPayDialog(
        context: context,
        person: _person,
        payments: fresh,
        returnPath: _returnPath,
        renewing: fresh.renewal != null,
        owedFees: _family,
        fromMemberships: true,
      );
    }
    catch (error)
    {
      if (mounted)
      {
        setState(() => _paying = false);
        CustomSnackBar.show(context: context, message: readableApiError(error), isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context)
  {
    final StudentPaymentsItem? payments = _payments;
    final Object? error = _error;

    if (payments == null && error != null)
    {
      return AppLoadFailedRoom(error: error, message: readableApiError(error), onRetry: _load);
    }

    if (payments == null)
    {
      return Padding(
        padding: const EdgeInsets.only(top: 60),
        child: Align(
          alignment: Alignment.topCenter,
          child: CircularProgressIndicator(color: AppTheme.trialTurquoise),
        ),
      );
    }

    return widget.tab._buildPage(
      context,
      fees: _FeesView(
        payments: payments,
        years: membershipFeesByYear(payments),
        onPay: _canPay(payments) ? _pay : null,
        paying: _paying,
      ),
    );
  }
}

class _RevokedNotice extends StatelessWidget
{
  final String text;

  const _RevokedNotice({required this.text});

  @override
  Widget build(BuildContext context)
  {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: _revokedSurface,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.gavel_rounded, size: 18, color: AppTheme.trialDangerText),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              text,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppTheme.trialDangerText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}



class _CessationFormButton extends StatefulWidget
{
  final PersonItem person;

  const _CessationFormButton({required this.person});

  @override
  State<_CessationFormButton> createState() => _CessationFormButtonState();
}

class _CessationFormButtonState extends State<_CessationFormButton>
{
  bool _isGenerating = false;

  Future<void> _open() async
  {
    if (_isGenerating)
    {
      return;
    }

    final PersonItem person = widget.person;
    final PdfTab? tab = openCessationFormTab(person);

    setState(() => _isGenerating = true);

    try
    {
      // Dated as the revocation, the day the membership ended; or as the lapse, the day after its deadline.
      final MembershipItem? latest = person.latestMembership;
      final DateTime day = switch (latest)
      {
        null => romeNow(),
        final MembershipItem row when row.isRevoked => row.endDate,
        final MembershipItem row => addDays(row.renewalDeadline, 1),
      };

      if (await presentCessationForm(person, tab, day: day) && mounted)
      {
        CustomSnackBar.show(context: context, message: kCessationFormBlocked, isError: false);
      }
    }
    catch (e)
    {
      tab?.fail(kCessationFormFailed);

      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(e), isError: true);
      }
    }
    finally
    {
      if (mounted)
      {
        setState(() => _isGenerating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context)
  {
    return AppGradientButton(
      label: tr('MODULO DI CESSAZIONE', 'LEAVING FORM'),
      icon: Icons.picture_as_pdf_outlined,
      busy: _isGenerating,
      onPressed: _open,
    );
  }
}

class _MembershipRowData
{
  final TextEditingController yearController;
  final TextEditingController dayMonthController;

  // Carried through untouched: only the dedicated revoke dialog can change it.
  final String revocation;

  // Preserved so saving does not silently reset it.
  final int renewalPeriodDays;

  // Held by payments: see MembershipItem.
  final bool locked;
  final DateTime? latestStart;

  _MembershipRowData({
    required this.yearController,
    required this.dayMonthController,
    required this.revocation,
    required this.renewalPeriodDays,
    this.locked = false,
    this.latestStart,
  });

  void dispose()
  {
    yearController.dispose();
    dayMonthController.dispose();
  }
}

class _EditMembershipsDialog extends StatefulWidget
{
  final PersonItem person;
  final VoidCallback onUpdate;

  const _EditMembershipsDialog({required this.person, required this.onUpdate});

  @override
  State<_EditMembershipsDialog> createState() => _EditMembershipsDialogState();
}

class _EditMembershipsDialogState extends State<_EditMembershipsDialog>
{
  final ApiService _apiService = ApiService();
  final List<_MembershipRowData> _rows = [];
  final Map<String, String> _errors = {};

  bool _isSaving = false;

  // A newer year comes only through «RINNOVA ISCRIZIONE».
  int? get _newestSaved => newestMembershipYear(widget.person);

  @override
  void initState()
  {
    super.initState();

    for (final membership in widget.person.memberships ?? <MembershipItem>[])
    {
      _rows.add(_MembershipRowData(
        yearController: TextEditingController(text: membership.year.toString()),
        dayMonthController:
            TextEditingController(text: _dayMonthFormat.format(membership.startDate)),
        revocation: membership.revocation,
        renewalPeriodDays: membership.renewalPeriodDays,
        locked: membership.locked,
        latestStart: membership.latestStart,
      ));
    }
  }

  @override
  void dispose()
  {
    for (final row in _rows)
    {
      row.dispose();
    }

    super.dispose();
  }

  void _addEmptyRow()
  {
    int? earliestYear;

    for (final row in _rows)
    {
      final year = int.tryParse(row.yearController.text.trim());

      if (year != null && (earliestYear == null || year < earliestYear))
      {
        earliestYear = year;
      }
    }

    setState(()
    {
      // New rows go back in time: the year before the oldest already written.
      final int year = earliestYear == null ? romeNow().year : earliestYear - 1;

      _rows.add(_MembershipRowData(
        yearController: TextEditingController(text: year.toString()),
        dayMonthController: TextEditingController(),
        revocation: MembershipItem.revocationNone,
        // The dialog has no field for it, so new rows get the standard.
        renewalPeriodDays: MembershipItem.defaultRenewalPeriodDays,
      ));
    });
  }

  void _removeRow(int index)
  {
    setState(() => _rows.removeAt(index).dispose());
  }

  bool _isRealDate(String dayMonth, String year)
  {
    final parts = dayMonth.split('/');

    if (parts.length != 2)
    {
      return false;
    }

    final day = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final parsedYear = int.tryParse(year);

    if (day == null || month == null || parsedYear == null)
    {
      return false;
    }

    // DateTime rolls over invalid values (31/02 becomes 02/03), so compare the components back.
    final date = DateTime(parsedYear, month, day);

    return date.year == parsedYear && date.month == month && date.day == day;
  }

  // Each row is checked independently so one bad year does not hide the rest.
  bool _validateRows()
  {
    _errors.clear();

    final seenYears = <int>{};

    for (var i = 0; i < _rows.length; i++)
    {
      final row = _rows[i];
      final yearText = row.yearController.text.trim();
      final dayMonthText = row.dayMonthController.text.trim();

      var isYearValid = false;

      if (!RegExp(r'^\d{4}$').hasMatch(yearText))
      {
        _errors['year_$i'] = tr('Anno non valido', 'Invalid year');
      }
      else if (!seenYears.add(int.parse(yearText)))
      {
        _errors['year_$i'] = tr('Anno già inserito', 'Year already entered');
      }
      else if (_newestSaved != null && int.parse(yearText) > _newestSaved!)
      {
        _errors['year_$i'] = kNewYearError;
      }
      else
      {
        isYearValid = true;
      }

      if (dayMonthText.isEmpty)
      {
        _errors['start_$i'] = tr('Campo obbligatorio', 'Required field');
      }
      else if (isYearValid && !_isRealDate(dayMonthText, yearText))
      {
        _errors['start_$i'] = tr('Data non valida', 'Invalid date');
      }
      else if (!isYearValid && !RegExp(r'^\d{2}/\d{2}$').hasMatch(dayMonthText))
      {
        _errors['start_$i'] = tr('Formato gg/mm', 'Format dd/mm');
      }
      else if (isYearValid)
      {
        final String? pastPayments =
            MembershipEditRow.startPastPayments(row.latestStart, dayMonthText, yearText);

        if (pastPayments != null)
        {
          _errors['start_$i'] = pastPayments;
        }
      }
    }

    return _errors.isEmpty;
  }

  // A membership always ends on the last day of its own year.
  List<Map<String, dynamic>> _buildPayload()
  {
    final payload = _rows.map((row)
    {
      final year = row.yearController.text.trim();
      final parts = row.dayMonthController.text.trim().split('/');

      return <String, dynamic>{
        'year': int.parse(year),
        'start_date': '$year-${parts[1]}-${parts[0]}',
        'end_date': '$year-12-31',
        'renewal_period_days': row.renewalPeriodDays,
        'revocation': row.revocation,
      };
    }).toList();

    payload.sort((a, b) => (b['year'] as int).compareTo(a['year'] as int));

    return payload;
  }

  Future<void> _save() async
  {
    if (_rows.isEmpty)
    {
      CustomSnackBar.show(
        context: context,
        message: tr("Deve esserci almeno un'iscrizione.", 'There must be at least one enrolment.'),
        isError: true,
      );

      return;
    }

    if (!_validateRows())
    {
      setState(() {});
      CustomSnackBar.show(
        context: context,
        message: tr('Correggi gli errori prima di salvare.', 'Fix the errors before saving.'),
        isError: true,
      );

      return;
    }

    final payload = _buildPayload();

    setState(() => _isSaving = true);

    try
    {
      try
      {
        await _apiService.updatePersonMemberships(
          widget.person.fiscalCode,
          payload,
          widget.person.memberUpdatedAt,
        );
      }
      on WriteWouldTakeAway catch (refusal)
      {
        if (!mounted)
        {
          return;
        }

        // No spinner behind the question: nothing is being saved meanwhile.
        setState(() => _isSaving = false);

        if (!await confirmPersonLosses(context, refusal, eyebrow: tr('Iscrizioni', 'Enrolments')) || !mounted)
        {
          return;
        }

        setState(() => _isSaving = true);

        await _apiService.updatePersonMemberships(
          widget.person.fiscalCode,
          payload,
          widget.person.memberUpdatedAt,
          confirm: true,
        );
      }

      if (mounted)
      {
        CustomSnackBar.show(
          context: context,
          message: tr('Iscrizioni aggiornate con successo!', 'Enrolments updated successfully!'),
          isError: false,
        );

        Navigator.of(context).pop();
        widget.onUpdate();
      }
    }
    catch (e)
    {
      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(e), isError: true);
      }
    }
    finally
    {
      if (mounted)
      {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context)
  {
    return AppDialogStack(
      eyebrow: tr('Iscrizioni', 'Enrolments'),
      title: tr('Modifica iscrizioni', 'Edit enrolments'),
      maxWidth: 720,
      footer: AppDialogFooter.single(
        AppGradientButton(
          label: tr('SALVA', 'SAVE'),
          icon: Icons.check_rounded,
          busy: _isSaving,
          height: kPersonDialogButtonHeight,
          fontSize: kPersonDialogButtonFontSize,
          onPressed: _save,
        ),
      ),
      children: [
        AppDialogPill(
          expand: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppFieldLabel(tr('Storico iscrizioni', 'Enrolment history')),
              const SizedBox(height: 12),
              CardScrollArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < _rows.length; i++)
                      MembershipEditRow(
                        yearController: _rows[i].yearController,
                        dayMonthController: _rows[i].dayMonthController,
                        yearError: _errors['year_$i'],
                        startError: _errors['start_$i'],
                        onYearChanged: (_) => setState(() => _errors.remove('year_$i')),
                        onDayMonthChanged: (_) =>
                            setState(() => _errors.remove('start_$i')),
                        onRemove: () => _removeRow(i),
                        locked: _rows[i].locked,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              AppAddRowButton(label: tr('AGGIUNGI ISCRIZIONE', 'ADD ENROLMENT'), onTap: _addEmptyRow),
            ],
          ),
        ),
      ],
    );
  }
}
