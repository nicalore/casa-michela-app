import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_message.dart';
import '../../../features/auth/models/me_response.dart';
import '../../../features/notifications/notification_kinds.dart';
import '../../../features/onboarding/legal_documents.dart';
import '../../../features/people/widgets/person_detail_widgets.dart';
import '../../../features/settings/models/session_item.dart';
import '../../../features/settings/settings_jump.dart';
import '../../../features/settings/utils/association_documents.dart';
import '../../../features/settings/utils/settings_strings.dart';
import '../../../services/api_service.dart';
import '../../layout/mobile_breakpoints.dart';
import '../../shared/device_files.dart';
import '../../shared/widgets/mobile_confirm_sheet.dart';
import '../../shared/widgets/mobile_danger_button.dart';
import '../../shared/widgets/mobile_dismiss_button.dart';
import '../../shared/widgets/mobile_empty_card.dart';
import '../../shared/widgets/mobile_gold_button.dart';
import '../../shared/widgets/mobile_load_failed.dart';
import '../../shared/widgets/mobile_load_switcher.dart';
import '../../shared/widgets/mobile_nav_sheet.dart';
import '../../shared/widgets/mobile_notice.dart';
import '../../shared/widgets/mobile_page_strip.dart';
import '../../shared/widgets/mobile_sheet.dart';
import '../../shared/widgets/mobile_swipe_page.dart';
import '../../shared/widgets/mobile_tour.dart';
import '../profile/widgets/mobile_detail_card.dart';
import 'mobile_settings_tour.dart';
import 'widgets/mobile_about.dart';
import 'widgets/mobile_appearance_cards.dart';
import 'widgets/mobile_password_sheet.dart';
import 'widgets/mobile_problem_report_sheet.dart';
import 'widgets/mobile_sessions.dart';
import 'widgets/mobile_tutorial_sheet.dart';

const double _phoneMargin = 20;
const double _tabletMargin = 44;

const double _stripGap = 14;

// Room between the strip's rule and the first card.
const double _topRoom = 16;

// Pages end this far above the sheet they scroll under.
const double _handleClearance = 16;

const double _buttonGap = 22;
const double _reportGap = 20;
const double _creditsGap = 34;

String get _confirmTitle => tr('Confermi?', 'Are you sure?');

// Third of the strip: "Aspetto", "Accesso", "Dispositivi".
const int _devicesPage = 2;
const Duration _pageTurn = Duration(milliseconds: 320);

// Mobile only: the desktop opens the document in a tab instead.
String get _documentSaved => tr('Il documento è stato scaricato.', 'The document has been downloaded.');
String get _documentSaveFailed => tr('Non è stato possibile salvare il documento.', 'The document could not be saved.');

// Page data lives here: the pages are not kept alive.
class MobileSettingsPage extends StatefulWidget
{
  final MeResponse user;

  // The time now; a probe fixes it.
  final DateTime Function() clock;

  const MobileSettingsPage({super.key, required this.user, this.clock = DateTime.now});

  @override
  State<MobileSettingsPage> createState() => _MobileSettingsPageState();
}

class _MobileSettingsPageState extends State<MobileSettingsPage>
{
  final ApiService _apiService = ApiService();
  late final PageController _pages;

  // Null while loading.
  List<SessionItem>? _sessions;
  bool _sessionsFailed = false;
  Object? _sessionsFailure;
  int _sessionsRequest = 0;

  bool _revokingOthers = false;
  AssociationDocument? _saving;

  // Set once the shell has stopped moving the page in.
  bool _settledIn = false;

  @override
  void initState()
  {
    super.initState();

    // Opened from a notification: on the devices, where a sign-in not one's own is ended.
    _pages = PageController(initialPage: SettingsJumps.takeDevices() ? _devicesPage : 0);
    _loadSessions();
    _loadKinds();
    mobileTourChanges.addListener(_tourLater);
    MobileNavSheet.hidden.addListener(_tourLater);
    SettingsJumps.asked.addListener(_showDevices);
  }

  // Read on every visit; the first time the page waits, or the Sistema kinds row pops in late.
  void _loadKinds()
  {
    final bool unread = NotificationKinds.instance.choices == null;
    final Future<void> loading = NotificationKinds.instance.load();

    if (unread)
    {
      loading.whenComplete(MobileHoldScope.hold(context));
    }
  }

  // Already open: the devices, read again in full.
  void _showDevices()
  {
    if (!SettingsJumps.takeDevices() || !mounted)
    {
      return;
    }

    if (_pages.hasClients)
    {
      _pages.animateToPage(_devicesPage, duration: _pageTurn, curve: Curves.easeInOutCubic);
    }

    setState(() => _sessions = null);
    _loadSessions();
  }

  @override
  void didChangeDependencies()
  {
    super.didChangeDependencies();

    if (!_settledIn && mobileTourSettled(context))
    {
      _settledIn = true;
      _tourLater();
    }
  }

  @override
  void dispose()
  {
    mobileTourChanges.removeListener(_tourLater);
    MobileNavSheet.hidden.removeListener(_tourLater);
    SettingsJumps.asked.removeListener(_showDevices);
    _pages.dispose();
    super.dispose();
  }

  // Asks for the frame too: the page may be still.
  void _tourLater()
  {
    SchedulerBinding.instance
      ..addPostFrameCallback((_)
      {
        if (mounted && _settledIn && !isMobileTourShown && !MobileNavSheet.hidden.value)
        {
          startMobileTourOnce(taxCode: widget.user.taxCode, tour: settingsTour());
        }
      })
      ..scheduleFrame();
  }

  Future<void> _loadSessions({bool quiet = false}) async
  {
    final int request = ++_sessionsRequest;

    try
    {
      final List<SessionItem> sessions = await _apiService.getSessions();

      if (!mounted || request != _sessionsRequest)
      {
        return;
      }

      setState(()
      {
        _sessions = sessions;
        _sessionsFailed = false;
      });
    }
    catch (e, stackTrace)
    {
      reportCaughtError(e, stackTrace, during: 'il caricamento delle sessioni');

      if (!mounted || request != _sessionsRequest)
      {
        return;
      }

      // A refresh that fails keeps what is shown.
      setState(()
      {
        _sessionsFailed = !quiet || _sessions == null;
        _sessionsFailure = e;
      });
    }
  }

  // The shell rebuilds this page with the identity it reads back.
  Future<void> _refreshAccount() async
  {
    try
    {
      await _apiService.me();
    }
    catch (e, stackTrace)
    {
      reportCaughtError(e, stackTrace, during: "il caricamento dell'account");
    }
  }

  List<SessionItem> _ordered(List<SessionItem> sessions)
  {
    return [
      ...sessions.where((session) => session.isCurrent),
      ...sessions.where((session) => !session.isCurrent),
    ];
  }

  Future<void> _openSession(SessionItem session)
  {
    return showMobileSessionSheet(context: context, session: session, onRevoke: (sheet) => _revoke(sheet, session));
  }

  Future<void> _revoke(BuildContext sheet, SessionItem session) async
  {
    final bool confirmed = await showMobileConfirmSheet(
      context: sheet,
      eyebrow: kSessionEyebrow,
      title: _confirmTitle,
      message: revokeSessionWarning(
        session,
        deviceStyle: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
      ),
      confirmLabel: kRevokeSessionLabel,
      confirmIcon: Icons.logout_rounded,
    );

    if (!confirmed || !mounted)
    {
      return;
    }

    if (sheet.mounted)
    {
      closeMobileSheet(sheet);
    }

    try
    {
      await _apiService.revokeSession(session.sessionId);

      if (!mounted)
      {
        return;
      }

      setState(()
      {
        _sessions = [
          for (final kept in _sessions ?? const <SessionItem>[])
            if (kept.sessionId != session.sessionId) kept,
        ];
      });

      MobileNotice.show(context, kSessionRevoked);
    }
    catch (e)
    {
      if (mounted)
      {
        MobileNotice.show(context, readableApiError(e), error: true);
      }
    }
  }

  Future<void> _revokeOthers() async
  {
    if (_revokingOthers)
    {
      return;
    }

    final bool confirmed = await showMobileConfirmSheet(
      context: context,
      eyebrow: kSessionsEyebrow,
      title: _confirmTitle,
      message: TextSpan(text: kRevokeOthersWarning),
      confirmLabel: kRevokeSessionLabel,
      confirmIcon: Icons.logout_rounded,
    );

    if (!confirmed || !mounted)
    {
      return;
    }

    setState(() => _revokingOthers = true);

    try
    {
      await _apiService.revokeOtherSessions();

      if (!mounted)
      {
        return;
      }

      setState(()
      {
        _sessions = [
          for (final kept in _sessions ?? const <SessionItem>[])
            if (kept.isCurrent) kept,
        ];
      });

      MobileNotice.show(context, kOtherSessionsRevoked);
    }
    catch (e)
    {
      if (mounted)
      {
        MobileNotice.show(context, readableApiError(e), error: true);
      }
    }
    finally
    {
      if (mounted)
      {
        setState(() => _revokingOthers = false);
      }
    }
  }

  Future<void> _saveDocument(AssociationDocument document) async
  {
    if (_saving != null)
    {
      return;
    }

    setState(() => _saving = document);

    try
    {
      final ApiFile file = await _apiService.fetchDocument(document.path, fallbackName: document.title);
      final bool saved = await saveToDevice(file.bytes, fileName: file.fileName);

      if (saved && mounted)
      {
        MobileNotice.show(context, _documentSaved);
      }
    }
    on PlatformException catch (e, stackTrace)
    {
      reportCaughtError(e, stackTrace, during: 'il salvataggio di un documento');

      if (mounted)
      {
        MobileNotice.show(context, _documentSaveFailed, error: true);
      }
    }
    catch (e)
    {
      if (mounted)
      {
        MobileNotice.show(context, readableApiError(e), error: true);
      }
    }
    finally
    {
      if (mounted)
      {
        setState(() => _saving = null);
      }
    }
  }

  @override
  Widget build(BuildContext context)
  {
    final bool tablet = MobileBreakpoints.of(context).isTablet;
    final double margin = tablet ? _tabletMargin : _phoneMargin;
    final double bottom = MobileNavSheet.collapsedHeightFor(context) + _handleClearance;

    final Widget header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(margin, 4, margin, 0),
          child: Text(
            kSettingsTitle,
            style: GoogleFonts.plusJakartaSans(
              fontSize: tablet ? 36 : 30,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              height: 1.05,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: _stripGap),
        MobilePageStrip(
          labels: [kAppearanceSection, kAccessSection, kDevicesSection, kSystemSection, kInfoSection],
          controller: _pages,
          scrollMargin: margin,
        ),
      ],
    );

    Widget page(List<Widget> children, {Future<void> Function()? onRefresh, bool? fill})
    {
      return _SettingsPage(
        margin: margin,
        bottom: bottom,
        onRefresh: onRefresh,
        fill: fill,
        children: children,
      );
    }

    return SafeArea(
      bottom: false,
      child: NestedScrollView(
        headerSliverBuilder: (context, _) => [SliverToBoxAdapter(child: header)],
        body: PageView(
          controller: _pages,
          // Not kept alive: every mounted scroll view answers the header's scroll.
          children: [
            page([MobileAppearanceCards(tablet: tablet)]),
            page(_buildAccess(tablet: tablet), onRefresh: _refreshAccount),
            page(
              _buildDevices(tablet: tablet),
              onRefresh: () => _loadSessions(quiet: true),
              fill: _sessions == null && _sessionsFailed,
            ),
            page([MobileSystemCard(onTutorial: () => showMobileTutorialSheet(context: context, user: widget.user))]),
            page(_buildInfo(tablet: tablet)),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildAccess({required bool tablet})
  {
    final MeResponse user = widget.user;

    return [
      MobileDetailCard(
        icon: Icons.manage_accounts_rounded,
        title: kAccessSection,
        rows: [
          DetailRowData(kUsernameLabel, user.username),
          DetailRowData(kLastLoginLabel, formatLastLogin(user.lastLogin)),
        ],
      ),
      const SizedBox(height: _buttonGap),
      _ButtonWidth(
        tablet: tablet,
        child: MobileGoldButton(
          label: kChangePasswordLabel,
          icon: Icons.key_rounded,
          onPressed: () => showMobilePasswordSheet(context),
        ),
      ),
      const SizedBox(height: _buttonGap),
      _ButtonWidth(
        tablet: tablet,
        child: MobileDismissButton(
          label: kDeleteAccountTitle,
          icon: Icons.open_in_new_rounded,
          onPressed: openCancellationPage,
        ),
      ),
    ];
  }

  List<Widget> _buildDevices({required bool tablet})
  {
    final List<SessionItem>? sessions = _sessions;

    return [
      MobileLoadSwitcher(
        child: sessions == null
            ? (_sessionsFailed
                ? Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: MobileNavSheet.tabletWidth),
                      child: MobileLoadFailed(
                        error: _sessionsFailure,
                        message: kSessionsLoadFailed,
                        onRetry: _loadSessions,
                        tablet: tablet,
                      ),
                    ),
                  )
                : const MobileWaiting())
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MobileSessionList(sessions: _ordered(sessions), onOpen: _openSession),
                  if (sessions.any((session) => !session.isCurrent)) ...[
                    const SizedBox(height: _buttonGap),
                    _ButtonWidth(
                      tablet: tablet,
                      child: MobileDangerButton(
                        label: kRevokeOthersLabel,
                        icon: Icons.logout_rounded,
                        onPressed: _revokeOthers,
                      ),
                    ),
                  ],
                ],
              ),
      ),
    ];
  }

  List<Widget> _buildInfo({required bool tablet})
  {
    return [
      MobileDocumentsCard(onDocument: _saveDocument, busy: _saving),
      const SizedBox(height: _reportGap),
      _ButtonWidth(
        tablet: tablet,
        child: MobileDismissButton(
          label: kReportProblemLabel,
          icon: Icons.flag_rounded,
          onPressed: () => showMobileProblemReportSheet(context),
        ),
      ),
      const SizedBox(height: _creditsGap),
      MobileAppCredits(year: widget.clock().year),
    ];
  }
}

// Margin inside the scroll view so card shadows are not clipped while paging.
class _SettingsPage extends StatelessWidget
{
  final double margin;
  final double bottom;
  final Future<void> Function()? onRefresh;
  final List<Widget> children;

  // Set on a page of one child, which fills the room left when true.
  final bool? fill;

  const _SettingsPage({
    required this.margin,
    required this.bottom,
    required this.onRefresh,
    required this.children,
    this.fill,
  });

  @override
  Widget build(BuildContext context)
  {
    final EdgeInsets padding = EdgeInsets.fromLTRB(margin, _topRoom, margin, bottom);
    final bool? fill = this.fill;

    final Widget list = fill == null
        ? ListView(
            clipBehavior: Clip.none,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: padding,
            children: children,
          )
        : MobileEmptyScroll(padding: padding, body: children.single, fill: fill);

    final Future<void> Function()? onRefresh = this.onRefresh;

    return MobileSwipePage(
      child: onRefresh == null
          ? list
          : RefreshIndicator(
              color: AppTheme.trialGold,
              backgroundColor: AppTheme.trialDeepWater,
              onRefresh: onRefresh,
              child: list,
            ),
    );
  }
}

class _ButtonWidth extends StatelessWidget
{
  final bool tablet;
  final Widget child;

  const _ButtonWidth({required this.tablet, required this.child});

  @override
  Widget build(BuildContext context)
  {
    return tablet ? Center(child: SizedBox(width: MobileNavSheet.tabletWidth, child: child)) : child;
  }
}
