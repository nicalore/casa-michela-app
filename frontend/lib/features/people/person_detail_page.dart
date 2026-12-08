import '../../core/language/app_language.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/layout/app_breakpoints.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/error_message.dart';
import '../../core/utils/rome_clock.dart';
import '../../services/api_service.dart';
import '../../shared/export/pdf_tab.dart';
import '../../shared/widgets/app_load_failed.dart';
import '../../shared/widgets/app_page_container.dart';
import '../../shared/widgets/app_section_rail.dart';
import '../../shared/widgets/app_section_tabs.dart';
import '../../shared/widgets/page_density.dart';
import '../../shared/widgets/page_transition.dart';
import '../../shared/widgets/corner_glow.dart';
import '../../shared/widgets/dialog_components.dart';
import '../../shared/widgets/page_watermark.dart';
import '../../shared/widgets/snackbar.dart';
import '../auth/models/me_response.dart';
import '../notifications/in_app_payments_seen.dart';
import '../notifications/teacher_notes_seen.dart';
import '../settings/utils/settings_strings.dart';
import 'models/person_item.dart';
import 'person_jump.dart';
import 'edit/person_edit_dialog.dart';
import 'tabs/person_account_shared.dart';
import 'tabs/person_account_tab.dart';
import 'tabs/person_booking_history_tab.dart';
import 'tabs/person_children_tab.dart';
import 'tabs/person_compensation_tab.dart';
import 'tabs/person_devices_tab.dart';
import 'tabs/person_info_tab.dart';
import 'tabs/person_memberships_tab.dart';
import 'tabs/person_not_preferred_teachers_tab.dart';
import 'tabs/person_observations_tab.dart';
import 'tabs/person_parents_tab.dart';
import 'tabs/person_payments_tab.dart';
import 'tabs/person_personal_stats_tab.dart';
import 'tabs/person_schools_tab.dart';
import 'tabs/person_subjects_tab.dart';
import 'tabs/person_teacher_parent_tab.dart';
import 'utils/booking_history_strings.dart' show kBookingHistorySection;
import 'utils/compensation_strings.dart';
import 'utils/payments_strings.dart' show kPaymentsSection;
import 'widgets/create_account_dialog.dart';
import 'widgets/person_detail_header.dart';

String get _observationsSection => tr('Osservazioni', 'Observations');

class PersonDetailPage extends StatefulWidget
{
  final String fiscalCode;

  // Route the back button returns to; a record can be opened from several pages.
  final String? origin;

  // The section shown first, by its label, and the month a dated one opens on.
  final String? section;
  final DateTime? month;

  const PersonDetailPage({super.key, required this.fiscalCode, this.origin, this.section, this.month});

  @override
  State<PersonDetailPage> createState() => _PersonDetailPageState();
}

class _PersonDetailPageState extends State<PersonDetailPage>
    with SectionVisits
{
  int _selectedSection = 0;
  bool _isLoading = true;
  bool _isGeneratingForm = false;
  Object? _loadFailure;
  PersonItem? _person;
  MeResponse? _currentUser;

  // Shared by "Accesso" and "Dispositivi"; recreated on each reload of the record.
  PersonAccountController? _accountController;

  late String _currentFiscalCode;

  // Asked by a notification: the Osservazioni or the Pagamenti, by label, once the record is read.
  String? _jumpAsked;

  // Bumped by a notification of a payment in the app: the Pagamenti read again, loader first.
  int _paymentsRead = 0;

  // Asked by the page that opened the record; turned to once, when it first shows.
  late String? _sectionAsked = widget.section;

  @override
  void initState()
  {
    super.initState();
    _currentFiscalCode = widget.fiscalCode;
    _jumpAsked = _jumpTaken();
    visitedSections.add(_selectedSection);
    PersonJumps.asked.addListener(_onJumpAsked);
    _fetchPersonData();
    _fetchCurrentUser();
  }

  @override
  void dispose()
  {
    PersonJumps.asked.removeListener(_onJumpAsked);
    _accountController?.dispose();
    super.dispose();
  }

  // The section a notification asked for, spent only by the record it is for.
  String? _jumpTaken()
  {
    if (PersonJumps.takePayments(_currentFiscalCode))
    {
      return kPaymentsSection;
    }

    return PersonJumps.takeObservations(_currentFiscalCode) ? _observationsSection : null;
  }

  // Read again first: what was announced may be newer than the record shown.
  void _onJumpAsked()
  {
    final String? section = mounted ? _jumpTaken() : null;

    if (section == null)
    {
      return;
    }

    _jumpAsked = section;

    if (section == kPaymentsSection)
    {
      setState(() => _paymentsRead++);
    }

    _fetchPersonData(quiet: true);
  }

  // Straight on it when the record first shows; a record already shown turns to it.
  void _showSection(String label, {required bool turn})
  {
    final int index = _sections.indexWhere((section) => section.label == label);

    if (index < 0)
    {
      return;
    }

    if (turn)
    {
      _selectSection(index);

      return;
    }

    setState(()
    {
      _selectedSection = index;
      visitedSections.add(index);
    });
    _sectionSeen(index);
  }

  // Failure is silent: _isOwnProfile just stays false.
  Future<void> _fetchCurrentUser() async
  {
    try
    {
      final me = ApiService().lastKnownIdentity ?? await ApiService().me();

      if (mounted)
      {
        setState(() => _currentUser = me);
      }
    }
    catch (_) {}
  }

  // Hides actions an account must not perform on itself (e.g. revocation).
  bool get _isOwnProfile
  {
    if (_currentUser == null || _person == null)
    {
      return false;
    }

    return _currentUser!.taxCode.toUpperCase() == _person!.fiscalCode.toUpperCase();
  }

  // Quiet: the page stays as it is until the record arrives, and a failure keeps it.
  Future<void> _fetchPersonData({bool quiet = false}) async
  {
    if (!quiet)
    {
      setState(()
      {
        _isLoading = true;
        _loadFailure = null;
      });
    }

    try
    {
      final person = await ApiService().getPerson(_currentFiscalCode);

      if (mounted)
      {
        int askedIndex = -1;

        setState(()
        {
          _person = person;
          _accountController?.dispose();
          _accountController =
              person.hasAccount ? PersonAccountController(person.fiscalCode) : null;
          _isLoading = false;
          _loadFailure = null;

          // A refresh can drop the selected section; fall back to the first.
          if (_selectedSection >= _sections.length)
          {
            _selectedSection = 0;
          }

          final String? asked = _sectionAsked;
          _sectionAsked = null;

          askedIndex = asked == null ? -1 : _sections.indexWhere((section) => section.label == asked);

          if (askedIndex >= 0)
          {
            _selectedSection = askedIndex;
            visitedSections.add(askedIndex);
          }
        });

        final String? jump = _jumpAsked;

        if (jump != null)
        {
          _jumpAsked = null;
          _showSection(jump, turn: quiet);
        }
        else if (askedIndex >= 0)
        {
          _sectionSeen(askedIndex);
        }
      }
    }
    catch (e)
    {
      if (mounted && (!quiet || _person == null))
      {
        setState(()
        {
          _isLoading = false;
          _loadFailure = e;
        });
      }
    }
  }

  // The "Genitori" section disappears after removal, so jump back to the first one.
  void _onParentalResponsibilityRemoved()
  {
    setState(() => _selectedSection = 0);
    _fetchPersonData();
  }

  bool get _isRevoked
  {
    if (_person == null || _person!.memberships == null || _person!.memberships!.isEmpty)
    {
      return false;
    }

    final memberships = _person!.memberships!.toList();
    memberships.sort((a, b) => b.year.compareTo(a.year));

    return memberships.first.revocation != 'NO';
  }

  List<PersonSection> get _sections
  {
    if (_person == null)
    {
      return [
        PersonSection(label: tr('Informazioni personali', 'Personal information'), view: const SizedBox.shrink()),
      ];
    }

    final person = _person!;
    final roles = person.shownRoles.map((role) => role.toUpperCase()).toSet();
    final isRevoked = _isRevoked;

    final sections = <PersonSection>[
      PersonSection(
        label: tr('Informazioni personali', 'Personal information'),
        view: PersonInfoTab(
          person: person,
          onEdit: _openEditDialog,
          // Someone on file who is no member joins here, never through an edit; so does
          // a member with no year at all.
          onEnroll: _isOwnProfile || (roles.contains('ASSOCIATO') && person.latestMembership != null)
              ? null
              : _openEnrollDialog,
          // Whoever is no longer enrolled gets the form of their last enrolment, dated then.
          onGenerateForm:
              roles.contains('ASSOCIATO') && person.latestMembership != null ? _generateEnrollmentForm : null,
          isGeneratingForm: _isGeneratingForm,
        ),
      ),
    ];

    if (roles.contains('ASSOCIATO'))
    {
      sections.add(PersonSection(
        label: tr('Iscrizioni', 'Enrolments'),
        view: PersonMembershipsTab(
          person: person,
          onUpdate: _fetchPersonData,
          onCollaborationChanged: () => _fetchPersonData(quiet: true),
          isOwnProfile: _isOwnProfile,
        ),
      ));
    }

    if (roles.contains('STUDENTE') && !isRevoked)
    {
      sections.add(PersonSection(
        label: tr('Scuola', 'School'),
        view: PersonSchoolsTab(
          person: person,
          onUpdate: _fetchPersonData,
          showRepeating: true,
        ),
      ));
    }

    final bool isMinor = person.age != null && person.age! < 18;

    if (isMinor || (person.parents?.isNotEmpty ?? false))
    {
      if (person.isTeacherOnly)
      {
        sections.addAll(_teacherParentSections(person));
      }
      else
      {
        sections.add(PersonSection(
          label: tr('Genitori', 'Parents'),
          view: PersonParentsTab(
            person: person,
            onUpdate: _fetchPersonData,
            onResponsibilityRemoved: _onParentalResponsibilityRemoved,
            onOpenPerson: _openRelative,
          ),
        ));
      }
    }

    if (roles.contains('GENITORE'))
    {
      sections.add(PersonSection(
        label: tr('Figli', 'Children'),
        view: PersonChildrenTab(
          person: person,
          onUpdate: _fetchPersonData,
          onOpenPerson: _openRelative,
        ),
      ));
    }

    if (roles.contains('DOCENTE') && !isRevoked)
    {
      sections.add(PersonSection(
        label: tr('Discipline', 'Disciplines'),
        view: PersonSubjectsTab(person: person, onUpdate: _fetchPersonData),
      ));
    }

    final bool isPupil = roles.contains('STUDENTE') && !isRevoked;
    final bool isTeacher = roles.contains('DOCENTE') && !isRevoked;

    if (isPupil)
    {
      sections.add(PersonSection(
        label: tr('Docenti non graditi', 'Teachers to avoid'),
        view: PersonNotPreferredTeachersTab(person: person, onUpdate: _fetchPersonData),
      ));
    }

    // One tab for a teacher who is also a pupil.
    if (isPupil || isTeacher)
    {
      sections.add(PersonSection(
        label: _observationsSection,
        view: PersonObservationsTab(
          person: person,
          onUpdate: _fetchPersonData,
          pupil: isPupil,
          teacher: isTeacher,
        ),
      ));
    }

    // Past pay stays readable whatever became of the membership.
    if (roles.contains('DOCENTE') || roles.contains('AMMINISTRATORE'))
    {
      sections.add(PersonSection(
        label: kCompensationSection,
        view: PersonCompensationTab(
          person: person,
          month: widget.month,
          onUpdate: () => _fetchPersonData(quiet: true),
        ),
      ));
    }

    // Every member pays the annual fees; a pupil's tab, below, adds the tariff.
    if (roles.contains('ASSOCIATO') && !roles.contains('STUDENTE'))
    {
      sections.add(PersonSection(
        label: kPaymentsSection,
        view: PersonPaymentsTab(key: ValueKey<int>(_paymentsRead), person: person),
      ));
    }

    // Past bookings and what is owed stay readable whatever became of the membership.
    if (roles.contains('STUDENTE'))
    {
      sections.add(PersonSection(
        label: kBookingHistorySection,
        view: PersonBookingHistoryTab(person: person),
      ));
      sections.add(PersonSection(
        label: kPaymentsSection,
        view: PersonPaymentsTab(key: ValueKey<int>(_paymentsRead), person: person),
      ));
    }

    if ((roles.contains('DOCENTE') || roles.contains('STUDENTE')) && !isRevoked)
    {
      sections.add(PersonSection(
        label: tr('Statistiche personali', 'Personal statistics'),
        view: PersonPersonalStatsTab(person: person),
      ));
    }

    final PersonAccountController? account = _accountController;

    if (account != null)
    {
      sections.addAll([
        PersonSection(
          group: kAccountGroup,
          label: kAccessSection,
          view: PersonAccountTab(
            person: person,
            controller: account,
            isOwnProfile: _isOwnProfile,
            onAccountCreated: _fetchPersonData,
          ),
        ),
        PersonSection(
          group: kAccountGroup,
          label: kDevicesSection,
          view: PersonDevicesTab(
            person: person,
            controller: account,
            isOwnProfile: _isOwnProfile,
          ),
        ),
      ]);
    }
    else if (mayOpenAccount(person))
    {
      sections.add(PersonSection(
        label: kAccountGroup,
        view: PersonAccountTab(
          person: person,
          controller: null,
          isOwnProfile: _isOwnProfile,
          onAccountCreated: _fetchPersonData,
        ),
      ));
    }

    return sections;
  }

  List<PersonSection> _teacherParentSections(PersonItem person)
  {
    final parents = person.parents ?? [];

    return [
      for (final parent in parents)
        PersonSection(
          group: tr('Genitori', 'Parents'),
          label: '${parent.firstName} ${parent.lastName}',
          view: PersonTeacherParentTab(parent: parent, onUpdate: _fetchPersonData),
        ),
    ];
  }

  Future<void> _generateEnrollmentForm() async
  {
    final PersonItem? person = _person;

    if (_isGeneratingForm || person == null)
    {
      return;
    }

    final String name = '${person.firstName} ${person.lastName}';
    final bool alsoEarlyExit = person.getsEarlyExitForm;
    final String day = DateFormat('dd-MM-yyyy').format(romeNow());
    final String enrollmentTitle = tr('Modulo di iscrizione – $name', 'Enrolment form – $name');
    final String earlyExitTitle = tr('Modulo uscita anticipata – $name', 'Early departure form – $name');

    // Tabs must open before the first await, or the browser blocks them as popups.
    final PdfTab? enrollmentTab = openPdfTab(title: enrollmentTitle);
    final PdfTab? earlyExitTab = alsoEarlyExit ? openPdfTab(title: earlyExitTitle) : null;

    setState(() => _isGeneratingForm = true);

    try
    {
      final bool downloaded = await presentPdfs([
        (
          tab: enrollmentTab,
          label: tr('Modulo di iscrizione', 'Enrolment form'),
          fileName: tr('Modulo di iscrizione $name $day.pdf', 'Enrolment form $name $day.pdf'),
          bytes: () => ApiService().fetchEnrollmentForm(person.fiscalCode),
        ),
        if (alsoEarlyExit)
          (
            tab: earlyExitTab,
            label: tr('Modulo uscita anticipata', 'Early departure form'),
            fileName: tr('Modulo uscita anticipata $name $day.pdf', 'Early departure form $name $day.pdf'),
            bytes: () => ApiService().fetchEarlyExitForm(person.fiscalCode),
          ),
      ]);

      if (downloaded && mounted)
      {
        CustomSnackBar.show(
          context: context,
          message: alsoEarlyExit
              ? tr(
                'Il browser ha bloccato le schede: i moduli sono stati scaricati.',
                'The browser blocked the tabs: the forms were downloaded.',
              )
              : tr(
                'Il browser ha bloccato la scheda: il modulo è stato scaricato.',
                'The browser blocked the tab: the form was downloaded.',
              ),
          isError: false,
        );
      }
    }
    catch (e)
    {
      enrollmentTab?.fail(tr('Non è stato possibile generare il modulo.', "Couldn't create the form."));
      earlyExitTab?.fail(tr('Non è stato possibile generare il modulo.', "Couldn't create the form."));

      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(e), isError: true);
      }
    }
    finally
    {
      if (mounted)
      {
        setState(() => _isGeneratingForm = false);
      }
    }
  }

  void _openEditDialog() async
  {
    if (_person == null)
    {
      return;
    }

    final String? newFiscalCode = await showBlurredDialog<String>(
      context: context,
      barrierLabel: 'PersonEdit',
      builder: (context) => PersonEditDialog(person: _person!),
    );

    if (newFiscalCode != null && mounted)
    {
      if (newFiscalCode != _currentFiscalCode)
      {
        context.go(Uri(path: '/people/$newFiscalCode', queryParameters: {'from': _origin}).toString());
      }
      else
      {
        _fetchPersonData();
      }
    }
  }

  // ISCRIVI: the edit with roles, consents, the year in course and its fees; the page reads itself again.
  Future<void> _openEnrollDialog() async
  {
    final PersonItem? person = _person;

    if (person == null)
    {
      return;
    }

    // A member with no year has roles and consents on file: only the year in course.
    final bool member = person.shownRoles.any((role) => role.toUpperCase() == 'ASSOCIATO');

    final String? saved = await showBlurredDialog<String>(
      context: context,
      barrierLabel: 'EnrollPerson',
      builder: (context) => member ? PersonEditDialog.reEnroll(person: person) : PersonEditDialog.enroll(person: person),
    );

    if (saved == null || !mounted)
    {
      return;
    }

    // The edit may have corrected the tax code: the page follows the record.
    if (saved != _currentFiscalCode)
    {
      context.go(Uri(path: '/people/$saved', queryParameters: {'from': _origin}).toString());
    }
    else
    {
      _fetchPersonData();
    }
  }

  // Only in-app paths are accepted; anything else falls back to /people.
  String get _origin
  {
    final String? origin = widget.origin;

    return origin != null && origin.startsWith('/') ? origin : '/people';
  }

  // Opened from another page (the calendar, the accounting), the way back is not the list.
  String get _backTooltip
  {
    return Uri.parse(_origin).path == '/people'
        ? tr('Torna alle anagrafiche', 'Back to people')
        : tr('Torna indietro', 'Go back');
  }

  // The relative inherits this record's way back: one tap leaves the whole chain.
  void _openRelative(String fiscalCode)
  {
    context.go(Uri(path: '/people/$fiscalCode', queryParameters: {'from': _origin}).toString());
  }

  Widget _buildBody(AppWindowSize size, List<PersonSection> sections)
  {
    if (_isLoading)
    {
      return Center(child: CircularProgressIndicator(color: AppTheme.trialTurquoise));
    }

    if (_loadFailure != null || _person == null)
    {
      return AppLoadFailedRoom(
        error: _loadFailure,
        message: tr('Errore durante il caricamento. Riprova più tardi.', 'Error while loading. Please try again later.'),
        onRetry: () => _fetchPersonData(quiet: true),
      );
    }

    // Sections animate their own transitions; wrapping here would animate them as one block.
    // Only sections opened so far are mounted: each loads its own data on mount.
    final PersonHeading heading = PersonHeading(
      person: _person!,
      imageVersion: '${ApiService().profileImageVersion}',
      backTooltip: _backTooltip,
      onBack: () => context.go(_origin),
    );

    final Widget content = PageSections(
      index: _selectedSection,
      children: [
        for (var i = 0; i < sections.length; i++)
          visitedSections.contains(i) ? sections[i].view : const SizedBox.shrink(),
      ],
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (size.hasRail) ...[
          Align(
            alignment: Alignment.topLeft,
            child: AppSectionRail(
              title: tr('Persone', 'People'),
              groups: personRailGroups(sections),
              selectedIndex: _selectedSection,
              onSelected: _selectSection,
            ),
          ),
          const SizedBox(width: AppSectionRail.gap),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!size.hasRail) ...[
                AppSectionTabs(
                  title: heading.name,
                  titleSize: kPersonHeadingNameSize,
                  leading: heading.leading(context),
                  leadingWidth: heading.leadingWidth,
                  titleTrailing: heading.roles(),
                  titleTrailingWidthOf: heading.rolesWidth,
                  groups: personRailGroups(sections),
                  selectedIndex: _selectedSection,
                  onSelected: _selectSection,
                ),
                const SizedBox(height: kSectionTabsGap),
              ],
              Expanded(key: const ValueKey('person-sections'), child: content),
            ],
          ),
        ),
      ],
    );
  }

  void _selectSection(int index)
  {
    openSection(index, () => _selectedSection = index);
    _sectionSeen(index);
  }

  // A section on screen: the news it answers goes, a pupil's teachers' new notes on the Osservazioni, a member's
  // payments in the app on the Pagamenti.
  void _sectionSeen(int index)
  {
    final PersonItem? person = _person;

    if (person == null)
    {
      return;
    }

    final String label = _sections[index].label;

    if (label == _observationsSection && person.shownRoles.any((role) => role.toUpperCase() == 'STUDENTE'))
    {
      unawaited(markTeacherNotesSeen(person.fiscalCode));
    }

    if (label == kPaymentsSection)
    {
      unawaited(markInAppPaymentsSeen(person.fiscalCode));
    }
  }

  @override
  Widget build(BuildContext context)
  {
    final sections = _sections;

    return Scaffold(
      body: AppPageContainer(
        minWidth: AppDimensions.minDashboardWidth,
        // Below the wide window the page is the window: its sections scroll, not the page.
        minHeight: AppBreakpoints.of(context).isDense ? 0 : AppDimensions.minDashboardHeight,
        builder: (context, width, height)
        {
          final size = AppBreakpoints.of(context);
          final margin = AppBreakpoints.pageMargin(size);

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
                      top: size.isDense ? 16 : 24,
                      bottom: 24,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Below the wide window back, face and name share the line of the tabs.
                        if (!size.isDense || _person == null) ...[
                          PersonDetailHeader(
                            person: size.isDense ? null : _person,
                            imageVersion: '${ApiService().profileImageVersion}',
                            backTooltip: _backTooltip,
                            onBack: () => context.go(_origin),
                          ),
                          SizedBox(height: size.isDense ? 16 : 24),
                        ],
                        Expanded(
                          child: AppPageDensity(dense: size.isDense, child: _buildBody(size, sections)),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// Consecutive sections sharing a heading merge; entry order must match the IndexedStack.
List<RailGroup> personRailGroups(List<PersonSection> sections)
{
  final groups = <RailGroup>[];

  for (final section in sections)
  {
    if (groups.isNotEmpty && groups.last.title == section.group)
    {
      groups[groups.length - 1] = RailGroup(
        title: section.group,
        entries: [...groups.last.entries, section.label],
      );

      continue;
    }

    groups.add(RailGroup(title: section.group, entries: [section.label]));
  }

  return groups;
}

class PersonSection
{
  final String label;
  final String? group;
  final Widget view;

  const PersonSection({required this.label, required this.view, this.group});
}
