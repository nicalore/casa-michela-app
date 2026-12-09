import 'package:flutter/material.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/language/app_language.dart';
import '../../core/layout/app_breakpoints.dart';
import '../../core/theme/app_theme.dart';
import '../../routing/app_router.dart';
import '../../services/api_service.dart';
import '../../shared/widgets/app_empty_card.dart';
import '../../shared/widgets/app_load_failed.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_page_container.dart';
import '../../shared/widgets/app_section_rail.dart';
import '../../shared/widgets/app_section_tabs.dart';
import '../../shared/widgets/app_top_bar.dart';
import '../../shared/widgets/corner_glow.dart';
import '../../shared/widgets/desktop_tour.dart';
import '../../shared/widgets/page_density.dart';
import '../../shared/widgets/page_transition.dart';
import '../../shared/widgets/page_watermark.dart';
import '../../shared/widgets/snackbar.dart';
import 'family_payments_tour.dart';
import 'in_app_payments.dart';
import 'models/child_item.dart';
import 'models/person_face.dart';
import 'models/person_item.dart';
import 'models/student_payments_item.dart';
import 'person_jump.dart';
import 'tabs/person_payments_tab.dart';
import 'utils/payments_strings.dart';
import 'widgets/person_detail_header.dart';

const double _childrenMenuWidth = 260;
const double _menuFace = 28;

// A parent's children's payments, or a pupil's own when nobody answers for them; read only.
class FamilyPaymentsPage extends StatefulWidget
{
  final String role;

  const FamilyPaymentsPage({super.key, required this.role});

  @override
  State<FamilyPaymentsPage> createState() => _FamilyPaymentsPageState();
}

class _FamilyPaymentsPageState extends State<FamilyPaymentsPage> with SectionVisits, DestinationRefresh
{
  final ApiService _apiService = ApiService();

  bool _isLoading = true;
  bool _failed = false;
  Object? _loadFailure;

  List<PersonItem> _people = [];

  int _shown = 0;

  // A child asked for by the home, until the children are read; a jump skips that visit's tour.
  String? _asked;
  bool _jumped = false;

  // On show as of the last dependency change: leaving ends a jump's visit.
  bool _onShow = true;

  // The first person's payments as last read: back on the page, a tour turned on again starts.
  StudentPaymentsItem? _firstPayments;

  // Bumped when a payment made in the app ended: the tabs read again.
  int _reloads = 0;

  bool get _parent => widget.role == 'PARENT';

  @override
  void initState()
  {
    super.initState();
    _asked = ChildPaymentsJumps.take();
    _jumped = _asked != null;
    ChildPaymentsJumps.asked.addListener(_onAsked);
    InAppPayments.ended.addListener(_onEnded);
    _load();
  }

  @override
  void didChangeDependencies()
  {
    super.didChangeDependencies();

    if (_onShow && !destinationShown)
    {
      _jumped = false;
    }

    _onShow = destinationShown;
  }

  // The tours are checked again: one turned back on in the settings starts on the way back.
  @override
  void onDestinationShown()
  {
    final StudentPaymentsItem? payments = _firstPayments;

    if (payments != null)
    {
      _onLoaded(payments, back: true);
    }
  }

  @override
  void dispose()
  {
    ChildPaymentsJumps.asked.removeListener(_onAsked);
    InAppPayments.ended.removeListener(_onEnded);
    super.dispose();
  }

  void _tell(InAppOutcome outcome)
  {
    final String? message = inAppOutcomeMessage(outcome, people: _people);

    if (message != null && mounted)
    {
      CustomSnackBar.show(context: context, message: message, isError: outcome.state == 'REFUNDED');
    }
  }

  // A payment followed in the app ended: its child, read again.
  void _onEnded()
  {
    final InAppOutcome? outcome = InAppPayments.ended.value;

    if (outcome == null || !mounted)
    {
      return;
    }

    setState(() => _reloads++);
    ChildPaymentsJumps.request(outcome.taxCode);
    _tell(outcome);
  }

  // Already built: straight to the child.
  void _onAsked()
  {
    final String? asked = ChildPaymentsJumps.take();

    if (asked == null || !mounted)
    {
      return;
    }

    _jumped = true;
    final int child = _people.indexWhere((person) => person.fiscalCode == asked);

    if (_people.isEmpty)
    {
      _asked = asked;
    }
    else if (child >= 0)
    {
      _select(child);
    }
  }

  Future<void> _load() async
  {
    try
    {
      // Back from Stripe on the web: settled on the server before anything is read.
      final InAppOutcome? back = await InAppPayments.takeReturn();

      if (back != null)
      {
        _asked = back.taxCode;
        _jumped = true;
      }

      final me = _apiService.lastKnownIdentity ?? await _apiService.me();
      final PersonItem self = await _apiService.getPerson(me.taxCode);

      final List<PersonItem> people = _parent
          ? await Future.wait([
              for (final child in self.children ?? const <ChildItem>[]) _apiService.getPerson(child.fiscalCode),
            ])
          : [self];

      people.sort(compareByName);

      if (!mounted)
      {
        return;
      }

      final int asked = people.indexWhere((person) => person.fiscalCode == _asked);
      _asked = null;

      setState(()
      {
        _people = people;
        _isLoading = false;
        _failed = false;

        if (asked >= 0)
        {
          _shown = asked;
        }

        visitedSections.add(_shown);
      });

      if (back != null)
      {
        _tell(back);
      }
    }
    catch (e)
    {
      if (!mounted)
      {
        return;
      }

      setState(()
      {
        _isLoading = false;
        _failed = true;
        _loadFailure = e;
      });
    }
  }

  void _select(int index)
  {
    openSection(index, () => _shown = index);
  }

  // The first person's payments read: the page's tour, or the parts it never told.
  // [back]: on the page again, another person shown gives way to the first.
  Future<void> _onLoaded(StudentPaymentsItem payments, {bool back = false}) async
  {
    _firstPayments = payments;

    if (isDesktopTourShown || !mounted || _jumped || _people.isEmpty)
    {
      return;
    }

    final PersonItem shown = _people[0];
    final PaymentHistoryRow? toured = familyTouredRow(payments.history);

    final DesktopTour? tour = await familyPaymentsPageTour(
          genders: [for (final child in _people) child.gender],
          gender: shown.gender,
          tariff: payments.shownTariff,
          row: toured,
        ) ??
        await familyPaymentsLateTour(gender: shown.gender, tariff: payments.shownTariff);

    if (tour == null || !mounted || _jumped || (_shown != 0 && !back))
    {
      return;
    }

    // The tour follows the first person.
    if (_shown != 0)
    {
      _select(0);
    }

    startFamilyPaymentsTour(context, tour);
  }

  bool get _several => _parent && _people.length > 1;

  // Below the rail's width: the child's face and name, the others in its menu.
  Widget _buildHeading()
  {
    final PersonItem shown = _people[_shown];

    return AppSectionTabs(
      title: '${shown.firstName} ${shown.lastName}',
      titleSize: kPersonHeadingNameSize,
      leading: Padding(
        padding: const EdgeInsets.only(right: kPersonHeadingFaceGap),
        child: personHeadingFace(context, shown),
      ),
      leadingWidth: kPersonHeadingFace + kPersonHeadingFaceGap,
      titleMenu: _several ? (context, close) => _buildChildrenMenu(close) : null,
      groups: const [RailGroup(entries: [])],
      selectedIndex: 0,
      onSelected: (_) {},
    );
  }

  Widget _buildChildrenMenu(VoidCallback close)
  {
    return AppMenuCard(
      width: _childrenMenuWidth,
      children: [
        const SizedBox(height: 6),
        for (final (index, child) in _people.indexed)
          AppMenuItem(
            leading: personHeadingFace(context, child, size: _menuFace),
            text: '${child.firstName} ${child.lastName}',
            current: index == _shown,
            dense: true,
            onTap: ()
            {
              close();
              _select(index);
            },
          ),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _buildContent()
  {
    return PageSections(
      index: _shown,
      children: [
        for (final (index, person) in _people.indexed)
          visitedSections.contains(index)
              ? PersonPaymentsTab(
                  key: ValueKey('${person.fiscalCode}/$_reloads'),
                  person: person,
                  family: true,
                  // The tour follows the first person.
                  tour: index == 0 ? FamilyTabTour.child : FamilyTabTour.none,
                  onLoaded: index == 0 ? _onLoaded : null,
                )
              : const SizedBox.shrink(),
      ],
    );
  }

  Widget _buildBody(AppWindowSize size)
  {
    if (_isLoading)
    {
      return Center(child: CircularProgressIndicator(color: AppTheme.trialTurquoise));
    }

    if (_failed)
    {
      return AppLoadFailedRoom(error: _loadFailure, message: kPaymentsLoadFailed, onRetry: _load);
    }

    if (_people.isEmpty)
    {
      return Center(
        child: PageTransitionItem(
          slot: PageTransitionItem.list,
          child: AppEmptyCard(
            icon: Icons.family_restroom_rounded,
            message: tr('Nessun figlio collegato al tuo profilo.', 'No children linked to your profile.'),
          ),
        ),
      );
    }

    // In the rail: the children by first name. Below its width: the child's heading.
    final bool rail = _several && size.hasRail;
    final bool heading = !rail && _several;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (rail) ...[
          Align(
            alignment: Alignment.topLeft,
            child: PageTransitionItem(
              slot: PageTransitionItem.frame,
              child: DesktopTourTarget(
                id: kTourFamilyChildren,
                child: AppSectionRail(
                  title: kPaymentsSection,
                  groups: [RailGroup(entries: [for (final child in _people) child.firstName])],
                  selectedIndex: _shown,
                  onSelected: _select,
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSectionRail.gap),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (heading) ...[
                PageTransitionItem(
                  slot: PageTransitionItem.frame,
                  child: DesktopTourTarget(id: kTourFamilyChildren, child: _buildHeading()),
                ),
                const SizedBox(height: kSectionTabsGap),
              ],
              Expanded(child: _buildContent()),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context)
  {
    return Scaffold(
      body: AppPageContainer(
        minWidth: AppDimensions.minDashboardWidth,
        minHeight: AppBreakpoints.of(context).isDense ? 0 : AppDimensions.minDashboardHeight,
        builder: (context, width, height)
        {
          final AppWindowSize size = AppBreakpoints.of(context);
          final double margin = AppBreakpoints.pageMargin(size);

          return Container(
            width: width,
            height: height,
            color: AppTheme.pagePaper,
            child: Stack(
              children: [
                const CornerGlow(
                  corner: GlowCorner.topRight,
                  tint: AppTheme.trialDeepWater,
                  edgeTint: AppTheme.trialOcean,
                  intensity: 1.25,
                ),
                CornerGlow(
                  corner: GlowCorner.bottomLeft,
                  tint: AppTheme.trialSeaGreen,
                  edgeTint: AppTheme.trialTealDeep,
                ),
                const PageWatermark(),
                SafeArea(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: margin,
                      right: margin,
                      top: AppTopBar.contentTopInsetFor(size),
                      bottom: 28,
                    ),
                    child: AppPageDensity(dense: size.isDense, child: _buildBody(size)),
                  ),
                ),
                AppTopBar(currentRoute: '${homeForRole(widget.role)}/payments'),
              ],
            ),
          );
        },
      ),
    );
  }
}
