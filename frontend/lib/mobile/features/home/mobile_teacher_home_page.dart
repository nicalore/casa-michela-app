import 'package:flutter/material.dart';

import '../../../core/utils/rome_clock.dart';
import '../../../features/association/models/opening_day_item.dart';
import '../../../features/association/notices/notice_item.dart';
import '../../../features/auth/models/me_response.dart';
import '../../../features/home/home_link.dart';
import '../../../features/home/models/month_summary_items.dart';
import '../../../features/lessons/models/activity_item.dart';
import '../../../features/lessons/models/availability_item.dart';
import '../../../features/lessons/models/calendar_publication_item.dart';
import '../../../features/lessons/models/lesson_item.dart';
import '../../../features/lessons/utils/opening_window.dart';
import '../../../features/notifications/notification_board.dart';
import '../../../services/api_service.dart';
import '../../layout/mobile_breakpoints.dart';
import '../../shared/navigation/mobile_home_return.dart';
import '../../shared/widgets/mobile_load_switcher.dart';
import '../../shared/widgets/mobile_tour.dart';
import '../notifications/mobile_notifications_offer.dart';
import '../updates/mobile_unread_updates.dart';
import 'mobile_home_links.dart';
import 'mobile_home_tour.dart';
import 'mobile_home_view.dart';
import 'mobile_teacher_day.dart';
import 'widgets/mobile_month_figures.dart';
import 'widgets/mobile_notices_list.dart';

// Failures become null so one bad call does not fail the whole day.
Future<T?> _quiet<T>(Future<T> future)
{
  return future.then<T?>((value) => value).catchError((_) => null);
}

const String _teacherRole = 'TEACHER';

class MobileTeacherHomePage extends StatefulWidget
{
  // Kept past sign-out: the shell clears the identity before the page leaves.
  final MeResponse user;

  const MobileTeacherHomePage({super.key, required this.user});

  @override
  State<MobileTeacherHomePage> createState() => _MobileTeacherHomePageState();
}

class _MobileTeacherHomePageState extends State<MobileTeacherHomePage>
{
  final ApiService _apiService = ApiService();
  late final PageController _pageController;

  bool _loadingDay = true;
  MobileTeacherDay? _day;

  bool _loadingMonth = true;
  TeacherMonthSummaryItem? _month;

  MobileHomeNotices _notices = const MobileHomeNotices();

  // Bumped on every fetch so a stale response is dropped.
  int _dayRequest = 0;
  int _monthRequest = 0;
  int _noticesRequest = 0;

  bool _toured = false;

  @override
  void initState()
  {
    super.initState();
    _pageController = mobileHomePageController(context);
    _reload().whenComplete(MobileHoldScope.hold(context));
  }

  @override
  void didChangeDependencies()
  {
    super.didChangeDependencies();

    if (!_toured && mobileTourSettled(context))
    {
      _toured = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _tourOnce());
    }
  }

  @override
  void dispose()
  {
    _pageController.dispose();
    super.dispose();
  }

  // The notifications question comes first, then the updates not yet read, then the tour.
  Future<void> _tourOnce() async
  {
    await offerMobileNotificationsOnce(context);

    if (!mounted)
    {
      return;
    }

    await showMobileUnreadUpdatesOnce(context);

    if (!mounted)
    {
      return;
    }

    startMobileTourOnce(
      taxCode: widget.user.taxCode,
      tour: teacherHomeTour(tablet: MobileBreakpoints.of(context).isTablet, pages: _pageController),
    );
  }

  Future<void> _reload()
  {
    return Future.wait([_loadDay(), _loadMonth(), _loadNotices(), NotificationBoard.instance.load()]);
  }

  Future<void> _loadNotices() async
  {
    final int request = ++_noticesRequest;
    final List<NoticeHeadlineItem>? items = await _quiet(_apiService.getHomeNotices('TEACHER'));

    if (!mounted || request != _noticesRequest)
    {
      return;
    }

    setState(() => _notices = MobileHomeNotices(loading: false, items: items));
  }

  // Any failed reading leaves _day null ("unknown"), distinct from a closed day.
  Future<void> _loadDay() async
  {
    final int request = ++_dayRequest;

    final DateTime now = romeNow();
    final DateTime today = DateTime(now.year, now.month, now.day);

    final Future<List<OpeningDayItem>?> inBuildingFuture =
        _quiet(_apiService.getOpeningDays(dateFrom: today, dateTo: today, mode: kPresenceMode));
    final Future<List<OpeningDayItem>?> onScreenFuture =
        _quiet(_apiService.getOpeningDays(dateFrom: today, dateTo: today, mode: kOnlineMode));
    final Future<List<CalendarPublicationItem>?> publicationsFuture =
        _quiet(_apiService.getCalendarPublications(dateFrom: today, dateTo: today));
    final Future<List<AvailabilityItem>?> availabilitiesFuture =
        _quiet(_apiService.getAvailabilities(dateFrom: today, dateTo: today));
    final Future<List<LessonItem>?> lessonsFuture =
        _quiet(_apiService.getLessons(dateFrom: today, dateTo: today));
    final Future<List<ActivityItem>?> activitiesFuture =
        _quiet(_apiService.getCalendarActivities(dateFrom: today, dateTo: today));

    final inBuilding = await inBuildingFuture;
    final onScreen = await onScreenFuture;
    final publications = await publicationsFuture;
    final availabilities = await availabilitiesFuture;
    final lessons = await lessonsFuture;
    final activities = await activitiesFuture;

    if (!mounted || request != _dayRequest)
    {
      return;
    }

    MobileTeacherDay? day;

    if (inBuilding != null &&
        onScreen != null &&
        publications != null &&
        availabilities != null &&
        lessons != null &&
        activities != null)
    {
      day = teacherDayFrom(
        day: today,
        openingDays: [...inBuilding, ...onScreen],
        publications: publications,
        availabilities: availabilities,
        lessons: lessons,
        activities: activities,
        teacherTaxCode: widget.user.taxCode,
      );
    }

    setState(()
    {
      _day = day;
      _loadingDay = false;
    });
  }

  Future<void> _loadMonth() async
  {
    final int request = ++_monthRequest;

    final TeacherMonthSummaryItem? month = await _quiet(_apiService.getTeacherMonth());

    if (!mounted || request != _monthRequest)
    {
      return;
    }

    setState(()
    {
      _month = month;
      _loadingMonth = false;
    });
  }

  void _follow(HomeLink link)
  {
    followMobileHomeLink(link, role: _teacherRole);
  }

  @override
  Widget build(BuildContext context)
  {
    final MeResponse user = widget.user;
    final MobileTeacherDay? day = _day;
    final TeacherMonthSummaryItem? month = _month;

    return MobileHomeView(
      role: _teacherRole,
      firstName: user.firstName,
      birthDate: user.birthDate,
      loadingDay: _loadingDay,
      day: day == null ? null : teacherHomeDay(day, feminine: user.gender == 'F'),
      loadingMonth: _loadingMonth,
      month: month == null ? null : MobileMonthFigures(month: month, onLink: _follow),
      onRefresh: _reload,
      pageController: _pageController,
      notices: _notices,
      onLink: _follow,
    );
  }
}

