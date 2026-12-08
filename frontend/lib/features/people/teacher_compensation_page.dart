import 'package:flutter/material.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/layout/app_breakpoints.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/error_message.dart';
import '../../routing/app_router.dart';
import '../../services/api_service.dart';
import '../../shared/widgets/app_load_failed.dart';
import '../../shared/widgets/app_page_container.dart';
import '../../shared/widgets/app_top_bar.dart';
import '../../shared/widgets/corner_glow.dart';
import '../../shared/widgets/page_transition.dart';
import '../../shared/widgets/page_watermark.dart';
import 'models/person_item.dart';
import 'person_jump.dart';
import 'tabs/person_compensation_tab.dart';
import 'utils/compensation_strings.dart';

const String _teacherRole = 'TEACHER';

// The teacher's Compensi: their pay month by month, read only.
class TeacherCompensationPage extends StatefulWidget
{
  const TeacherCompensationPage({super.key});

  @override
  State<TeacherCompensationPage> createState() => _TeacherCompensationPageState();
}

class _TeacherCompensationPageState extends State<TeacherCompensationPage> with DestinationRefresh
{
  final ApiService _apiService = ApiService();

  bool _isLoading = true;
  bool _failed = false;
  Object? _loadFailure;

  PersonItem? _person;

  // Sent here by a notification about that month.
  DateTime? _month = CompensationJumps.take();

  @override
  void initState()
  {
    super.initState();
    CompensationJumps.asked.addListener(_onJump);
    _load();
  }

  @override
  void dispose()
  {
    CompensationJumps.asked.removeListener(_onJump);
    super.dispose();
  }

  // A link or a notification asks for the pay, maybe on a month.
  void _onJump()
  {
    final DateTime? month = CompensationJumps.take();

    if (!mounted)
    {
      return;
    }

    if (month != null)
    {
      setState(() => _month = month);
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
      final me = _apiService.lastKnownIdentity ?? await _apiService.me();
      final person = await _apiService.getPerson(me.taxCode);

      if (!mounted)
      {
        return;
      }

      setState(()
      {
        _person = person;
        _isLoading = false;
        _failed = false;
      });
    }
    catch (e, stackTrace)
    {
      reportCaughtError(e, stackTrace, during: 'il caricamento dei compensi');

      if (!mounted)
      {
        return;
      }

      // A refresh that fails keeps what is shown.
      setState(()
      {
        _isLoading = false;
        _failed = !quiet || _person == null;
        _loadFailure = e;
      });
    }
  }

  Widget _buildBody()
  {
    if (_isLoading)
    {
      return Center(child: CircularProgressIndicator(color: AppTheme.trialTurquoise));
    }

    final PersonItem? person = _person;

    if (_failed || person == null)
    {
      return AppLoadFailedRoom(error: _loadFailure, message: kCompensationLoadFailed, onRetry: _load);
    }

    return PersonCompensationTab(person: person, month: _month, readOnly: true, onUpdate: () => _load(quiet: true));
  }

  @override
  Widget build(BuildContext context)
  {
    return Scaffold(
      body: AppPageContainer(
        minWidth: AppDimensions.minDashboardWidth,
        // Below the wide window the page is the window: the cards scroll, not the page.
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
                    child: _buildBody(),
                  ),
                ),
                // Last in the stack so the bar and its menu stay above the page.
                AppTopBar(currentRoute: '${homeForRole(_teacherRole)}/compensation'),
              ],
            ),
          );
        },
      ),
    );
  }
}
