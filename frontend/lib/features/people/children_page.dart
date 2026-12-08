import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/language/app_language.dart';
import '../../core/layout/app_breakpoints.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/error_message.dart';
import '../../routing/app_router.dart';
import '../../services/api_service.dart';
import '../../shared/widgets/app_empty_card.dart';
import '../../shared/widgets/app_gradient_button.dart';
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
import '../../shared/widgets/scroll_edge_fade.dart';
import '../../shared/widgets/snackbar.dart';
import '../onboarding/onboarding_steps.dart';
import 'children_tour.dart';
import 'edit/person_edit_report_dialog.dart';
import 'in_app_payments.dart';
import 'models/child_item.dart';
import 'models/person_face.dart';
import 'models/person_item.dart';
import 'person_jump.dart';
import 'tabs/person_memberships_tab.dart';
import 'tabs/person_personal_stats_tab.dart';
import 'tabs/person_schools_tab.dart';
import 'tabs/statistics/widgets/stats_data.dart';
import 'widgets/person_detail_cards.dart';
import 'widgets/person_detail_header.dart';
import 'widgets/person_detail_widgets.dart';
import 'widgets/profile_avatar.dart';

const String _parentRole = 'PARENT';

String get _module => tr('Figli', 'Children');

const double _cardsWidth = 1200;

// Above the footer on the wide window; denser pages keep their own gap.
const double _footerGap = 48;

const double _childrenMenuWidth = 260;
const double _menuFace = 28;

// One group per child, each with these sections in this order.
List<String> get _entries => [
  tr('Informazioni personali', 'Personal information'),
  tr('Iscrizioni', 'Enrolments'),
  tr('Scuola', 'School'),
  tr('Altre informazioni', 'Other information'),
  tr('Statistiche personali', 'Personal statistics'),
];

const int _infoIndex = 0;
const int _membershipsIndex = 1;
const int _schoolIndex = 2;
const int _otherIndex = 3;
const int _statsIndex = 4;

// The sections by name, as the tour waits for them.
const List<String> _entryNames = ['info', 'memberships', 'school', 'other', 'stats'];

bool _isPupil(PersonItem child) => child.roles.map((role) => role.toUpperCase()).contains('STUDENTE');

// Payments are not on the page, so not reportable.
List<String> childReportableFields(PersonItem child)
{
  final bool isPupil = child.roles.map((role) => role.toUpperCase()).contains('STUDENTE');

  return [
    ...kPersonalReportableFields,
    ...kSchoolReportableFields,
    if (isPupil) tr('Certificazioni', 'Certifications'),
    if (isPupil && !child.isAdult) tr('Uscita anticipata', 'Early departure'),
    if (!child.isAdult) ...[tr('Contatto di emergenza', 'Emergency contact'), tr('Allergie e farmaci', 'Allergies and medicines')],
  ];
}

String childReportEyebrow(PersonItem child)
{
  return tr('Dati di ${child.firstName}', "${child.firstName}'s details");
}

class ParentChildrenPage extends StatefulWidget
{
  const ParentChildrenPage({super.key});

  @override
  State<ParentChildrenPage> createState() => _ParentChildrenPageState();
}

class _ParentChildrenPageState extends State<ParentChildrenPage>
    with SectionVisits, DestinationRefresh
{
  final ApiService _apiService = ApiService();

  bool _isLoading = true;
  bool _failed = false;
  Object? _loadFailure;

  List<PersonItem> _children = [];

  int _selectedSection = 0;

  // Asked by a figure of the home: this child's statistics, once the children are read.
  String? _statsAsked;

  // Asked by the renewal's notification, or back from paying: this child's enrolments, once the children are read.
  String? _membershipsAsked;

  // How many times each child was asked for: their tab starts anew on the month, whatever it was left on.
  final Map<String, int> _statsVisits = {};

  // A tour would take the page back to its start: it waits for the next visit.
  bool _tourHeld = false;

  List<RailGroup> get _sections => [
    for (final child in _children)
      RailGroup(title: child.firstName, entries: _entries),
  ];

  // The child the tour follows: the first with statistics, else the first.
  int get _toured
  {
    final int pupil = _children.indexWhere(_isPupil);

    return pupil < 0 ? 0 : pupil;
  }

  @override
  void initState()
  {
    super.initState();

    childrenPageSection.value = null;
    visitedSections.add(_selectedSection);
    _statsAsked = ChildStatsJumps.take();
    _membershipsAsked = ChildMembershipsJumps.take();
    _tourHeld = _statsAsked != null || _membershipsAsked != null || InAppPayments.returning;
    ChildStatsJumps.asked.addListener(_onStatsAsked);
    ChildMembershipsJumps.asked.addListener(_onMembershipsAsked);
    _load();
  }

  @override
  void dispose()
  {
    ChildStatsJumps.asked.removeListener(_onStatsAsked);
    ChildMembershipsJumps.asked.removeListener(_onMembershipsAsked);
    super.dispose();
  }

  void _onMembershipsAsked()
  {
    final String? asked = ChildMembershipsJumps.take();

    if (asked == null || !mounted)
    {
      return;
    }

    _membershipsAsked = asked;
    _tourHeld = true;

    // Read again: a renewal or a payment announced is newer than the fees shown; the child is shown once read.
    if (_children.isNotEmpty)
    {
      unawaited(_load(quiet: true));
    }
  }

  void _showMemberships()
  {
    final String? asked = _membershipsAsked;
    final int child = _children.indexWhere((each) => each.fiscalCode == asked);

    _membershipsAsked = null;

    if (child >= 0)
    {
      _selectSection(child * _entries.length + _membershipsIndex);
    }
  }

  // Back from Stripe: how the payment ended.
  void _tell(InAppOutcome outcome)
  {
    final String? message = inAppOutcomeMessage(outcome, people: _children);

    if (message != null && mounted)
    {
      CustomSnackBar.show(context: context, message: message, isError: outcome.state == 'REFUNDED');
    }
  }

  // Already built: straight there, before the page comes back in view.
  void _onStatsAsked()
  {
    final String? asked = ChildStatsJumps.take();

    if (asked == null || !mounted)
    {
      return;
    }

    _statsAsked = asked;
    _tourHeld = true;

    if (_children.isNotEmpty)
    {
      _showStats();
    }
  }

  void _showStats()
  {
    final String? asked = _statsAsked;
    final int child = _children.indexWhere((each) => each.fiscalCode == asked);

    _statsAsked = null;

    if (asked != null && child >= 0)
    {
      _statsVisits.update(asked, (visits) => visits + 1, ifAbsent: () => 1);
      _selectSection(child * _entries.length + _statsIndex);
    }
  }

  // Told after the frame: a tour waiting for it redraws itself, which a build in progress forbids.
  void _tellSection()
  {
    WidgetsBinding.instance.addPostFrameCallback((_)
    {
      if (!mounted || _children.isEmpty)
      {
        return;
      }

      final int child = _selectedSection ~/ _entries.length;

      childrenPageSection.value = child == _toured ? _entryNames[_selectedSection % _entries.length] : null;
    });
  }

  // Turns the followed child's sections by name, when the tour steps back.
  void _show(String name)
  {
    final int entry = _entryNames.indexOf(name);

    if (entry >= 0 && _children.isNotEmpty)
    {
      _selectSection(_toured * _entries.length + entry);
    }
  }

  DesktopTour get _tour
  {
    final PersonItem followed = _children[_toured];

    return childrenTour(
      genders: [for (final child in _children) child.gender],
      followed: followed.gender,
      pupil: _isPupil(followed),
      current: followed.isEnrolled,
      show: _show,
    );
  }

  // Begun on the followed child's personal information.
  Future<void> _startTour() async
  {
    if (_tourHeld)
    {
      _tourHeld = false;

      return;
    }

    if (_children.isEmpty || isDesktopTourShown)
    {
      return;
    }

    final DesktopTour tour = _tour;

    if (!await childrenTourSeen(tour) && mounted)
    {
      final int first = _toured * _entries.length;

      if (_selectedSection != first)
      {
        _selectSection(first);
      }

      startChildrenTour(context, tour);
    }
  }

  @override
  void onDestinationShown()
  {
    _load(quiet: true);
  }

  Future<void> _load({bool quiet = false}) async
  {
    try
    {
      // Back from Stripe on the web: settled on the server before anything is read, then the child paid for.
      final InAppOutcome? back = await InAppPayments.takeReturn();

      if (back != null)
      {
        _membershipsAsked = back.taxCode;
      }

      final me = _apiService.lastKnownIdentity ?? await _apiService.me();
      final parent = await _apiService.getPerson(me.taxCode);

      final children = await Future.wait([
        for (final child in parent.children ?? const <ChildItem>[])
          _apiService.getPerson(child.fiscalCode),
      ]);

      children.sort(compareByName);

      if (!mounted)
      {
        return;
      }

      setState(()
      {
        _children = children;
        _isLoading = false;
        _failed = false;

        // A child dropped from the register takes their sections with them.
        if (_selectedSection >= children.length * _entries.length)
        {
          _selectedSection = 0;
          visitedSections.add(0);
        }

        // The followed child's enrolments load with the page, their fees with them: the tour knows their parts.
        if (children.isNotEmpty)
        {
          visitedSections.add(_toured * _entries.length + _membershipsIndex);
        }
      });

      _tellSection();

      if (_statsAsked != null)
      {
        _showStats();
      }
      else if (_membershipsAsked != null)
      {
        _showMemberships();
      }

      if (back != null)
      {
        _tell(back);
      }

      _startTour();
    }
    catch (e, stackTrace)
    {
      reportCaughtError(e, stackTrace, during: 'il caricamento dei figli');

      if (!mounted)
      {
        return;
      }

      // A refresh that fails keeps what is shown.
      setState(()
      {
        _isLoading = false;
        _failed = !quiet || _children.isEmpty;
        _loadFailure = e;
      });
    }
  }

  void _selectSection(int index)
  {
    openSection(index, () => _selectedSection = index);
    _tellSection();
  }

  Widget _buildSection(PersonItem child, int entry)
  {
    final bool toured = _children.indexOf(child) == _toured;
    final int? visits = _statsVisits[child.fiscalCode];

    final Widget report = Center(
      child: DesktopTourTarget(
        id: toured && entry == _infoIndex ? kTourChildrenReport : null,
        child: _buildReportButton(child),
      ),
    );

    return switch (entry)
    {
      _infoIndex => _ChildInfoTab(person: child, footer: report),
      _membershipsIndex => PersonMembershipsTab(
          person: child,
          footer: report,
          onPaid: () => _load(quiet: true),
          toured: toured,
          shown: toured && _selectedSection == _toured * _entries.length + _membershipsIndex,
          lateTour: () => childrenMembershipsLateTour(_tour, gender: child.gender),
        ),
      _schoolIndex => PersonSchoolsTab(person: child, footer: report),
      _otherIndex => _ChildOtherInfoTab(person: child, footer: report),
      _ => PersonPersonalStatsTab(
          key: visits == null ? null : ValueKey(visits),
          person: child,
          footer: report,
          childTour: toured,
          pupilOnly: true,
          period: visits == null ? defaultStatsPeriod : kThisMonthStatsPeriod,
        ),
    };
  }

  void _report(PersonItem child)
  {
    showAnagraphicErrorReportDialog(
      context,
      child,
      fields: childReportableFields(child),
      eyebrow: childReportEyebrow(child),
    );
  }

  Widget _buildReportButton(PersonItem child)
  {
    return AppGradientButton(
      label: tr('SEGNALA DATO MANCANTE / ERRATO', 'REPORT MISSING / WRONG DETAILS'),
      icon: Icons.flag_rounded,
      gradient: AppTheme.dismissGradient,
      accent: AppTheme.dismissAccent,
      onPressed: () => _report(child),
    );
  }

  // Below the wide window one child at a time: their face and name open the others, their sections beside.
  Widget _buildHeading()
  {
    final int child = _selectedSection ~/ _entries.length;
    final int entry = _selectedSection % _entries.length;
    final PersonItem shown = _children[child];

    return AppSectionTabs(
      title: '${shown.firstName} ${shown.lastName}',
      titleSize: kPersonHeadingNameSize,
      leading: Padding(
        padding: const EdgeInsets.only(right: kPersonHeadingFaceGap),
        child: personHeadingFace(context, shown),
      ),
      leadingWidth: kPersonHeadingFace + kPersonHeadingFaceGap,
      titleMenu: _children.length > 1 ? (context, close) => _buildChildrenMenu(child, entry, close) : null,
      groups: [RailGroup(entries: _entries)],
      selectedIndex: entry,
      onSelected: (index) => _selectSection(child * _entries.length + index),
      tours: child == _toured
          ? const {_membershipsIndex: kTourChildrenToMemberships, _statsIndex: kTourChildrenToStats}
          : const {},
    );
  }

  // Another child opens on the same section.
  Widget _buildChildrenMenu(int shown, int entry, VoidCallback close)
  {
    return AppMenuCard(
      width: _childrenMenuWidth,
      children: [
        const SizedBox(height: 6),
        for (final (index, child) in _children.indexed)
          AppMenuItem(
            leading: personHeadingFace(context, child, size: _menuFace),
            text: '${child.firstName} ${child.lastName}',
            current: index == shown,
            dense: true,
            onTap: ()
            {
              close();
              _selectSection(index * _entries.length + entry);
            },
          ),
        const SizedBox(height: 6),
      ],
    );
  }

  // Visited sections stay mounted so each keeps its fetches and filters.
  Widget _buildSectionContent()
  {
    return PageSections(
      index: _selectedSection,
      children: [
        for (var c = 0; c < _children.length; c++)
          for (var e = 0; e < _entries.length; e++)
            visitedSections.contains(c * _entries.length + e)
                ? _buildSection(_children[c], e)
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
      return AppLoadFailedRoom(
        error: _loadFailure,
        message: tr('Non è stato possibile caricare i dati dei figli.', "Couldn't load your children's details."),
        onRetry: _load,
      );
    }

    if (_children.isEmpty)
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

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (size.hasRail) ...[
          Align(
            alignment: Alignment.topLeft,
            child: PageTransitionItem(
              slot: PageTransitionItem.frame,
              child: AppSectionRail(
                title: _module,
                groups: _sections,
                selectedIndex: _selectedSection,
                onSelected: _selectSection,
                tours: {
                  _toured * _entries.length + _membershipsIndex: kTourChildrenToMemberships,
                  _toured * _entries.length + _statsIndex: kTourChildrenToStats,
                },
              ),
            ),
          ),
          const SizedBox(width: AppSectionRail.gap),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!size.hasRail) ...[
                PageTransitionItem(slot: PageTransitionItem.frame, child: _buildHeading()),
                const SizedBox(height: kSectionTabsGap),
              ],
              Expanded(key: const ValueKey('children-sections'), child: _buildSectionContent()),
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
        // Below the wide window the page is the window: its sections scroll, not the page.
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
                    // Top inset clears the bar overlaid on the content.
                    padding: EdgeInsets.only(
                      left: margin,
                      right: margin,
                      top: AppTopBar.contentTopInsetFor(size),
                      bottom: 24,
                    ),
                    child: AppPageDensity(dense: size.isDense, child: _buildBody(size)),
                  ),
                ),
                // Last in the stack so the bar and its menu stay above the page.
                AppTopBar(currentRoute: '${homeForRole(_parentRole)}/children'),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ChildInfoTab extends StatelessWidget
{
  final PersonItem person;

  // Rendered under the cards, inside the scroll.
  final Widget footer;

  const _ChildInfoTab({required this.person, required this.footer});

  @override
  Widget build(BuildContext context)
  {
    // Below the wide window the face is in the heading.
    final bool dense = AppPageDensity.of(context);
    final Widget face = ProfileAvatar(
      profileImageUrl: person.profileImageUrl,
      firstName: person.firstName,
      lastName: person.lastName,
      canEdit: false,
      onImageUpdated: () {},
    );

    return ScrollEdgeFade(
      child: TransitionScrollView(
        padding: const EdgeInsets.only(top: 16, bottom: 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _cardsWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: pageTransitionBlocks([
                PersonDetailCardPair(
                  first: identityCard(person, leading: dense ? null : face),
                  second: residenceCard(person),
                ),
                SizedBox(height: personCardGap(context)),
                PersonDetailCardPair(
                  first: birthCard(person),
                  second: contactsCard(person),
                ),
                SizedBox(height: dense ? personSectionGap(context) : _footerGap),
                footer,
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChildOtherInfoTab extends StatelessWidget
{
  final PersonItem person;

  // Rendered under the cards, inside the scroll.
  final Widget footer;

  const _ChildOtherInfoTab({required this.person, required this.footer});

  @override
  Widget build(BuildContext context)
  {
    final List<PersonDetailCard> cards = [
      ...pupilDetailCards(person),
      if (!person.isAdult) minorSafetyCard(person),
    ];

    final bool dense = AppPageDensity.of(context);

    if (cards.isEmpty)
    {
      return AppEmptyRoom(
        card: AppEmptyCard(
          icon: Icons.info_outline_rounded,
          message: tr('Nessuna informazione aggiuntiva.', 'No additional information.'),
        ),
        gap: dense ? personSectionGap(context) : _footerGap,
        below: [footer],
      );
    }

    return ScrollEdgeFade(
      child: TransitionScrollView(
        padding: const EdgeInsets.only(top: 16, bottom: 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _cardsWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: pageTransitionBlocks([
                for (var i = 0; i < cards.length; i++) ...[
                  if (i > 0) SizedBox(height: personCardGap(context)),
                  cards[i],
                ],
                SizedBox(height: dense ? personSectionGap(context) : _footerGap),
                footer,
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
