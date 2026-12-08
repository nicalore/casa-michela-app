import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_message.dart';
import '../../../core/utils/rome_clock.dart';
import '../../../services/api_service.dart';
import '../../../shared/export/pdf_tab.dart';
import '../../../shared/widgets/app_carousel_frame.dart';
import '../../../shared/widgets/card_scroll_area.dart';
import '../../../shared/widgets/app_dialog_footer.dart';
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../association/models/association_subject_item.dart';
import '../../association/models/course_item.dart';
import '../../association/models/school_item.dart';
import '../../association/models/service_item.dart';
import '../../association/models/standard_tariffs_item.dart';
import '../../association/models/study_program_item.dart';
import '../../notifications/notification_board.dart';
import '../models/person_item.dart';
import '../models/student_payments_item.dart';
import '../../association/tabs/opening_hours/lost_calendars.dart';
import '../widgets/competence_picker.dart';
import '../tabs/person_account_shared.dart';
import '../../../shared/widgets/app_segmented_tabs.dart';
import '../widgets/person_detail_widgets.dart';
import '../widgets/school_enrollment_edit_row.dart' show kSchoolYearsDialogWidth;
import 'person_edit_cards.dart';
import 'person_edit_enrollment_request.dart';
import 'person_edit_form.dart';
import 'person_edit_pages.dart';
import 'person_edit_people_card.dart';
import 'person_edit_report_dialog.dart';
import 'person_edit_validation.dart';
import 'widgets/person_edit_guide.dart';

class PersonEditDialog extends StatefulWidget
{
  // Null when creating a new person.
  final PersonItem? person;

  final PersonEditPurpose purpose;

  final ResidenceOffer? offeredResidence;

  // Tax codes the opener already holds: its own person and the ones created there.
  final Set<String> reservedTaxCodes;

  // The card to open on, as when a notification asks for one of its fields.
  final PersonEditCardId? startCard;

  const PersonEditDialog({super.key, required PersonItem this.person, this.startCard})
      : purpose = PersonEditPurpose.edit,
        offeredResidence = null,
        reservedTaxCodes = const {};

  const PersonEditDialog.create({super.key})
      : person = null,
        purpose = PersonEditPurpose.create,
        offeredResidence = null,
        reservedTaxCodes = const {},
        startCard = null;

  // Hands the payload back to the opener instead of saving it.
  const PersonEditDialog.createParent({
    super.key,
    this.offeredResidence,
    this.reservedTaxCodes = const {},
  })
      : person = null,
        purpose = PersonEditPurpose.createParent,
        startCard = null;

  const PersonEditDialog.createMinor({
    super.key,
    this.offeredResidence,
    this.reservedTaxCodes = const {},
  })
      : person = null,
        purpose = PersonEditPurpose.createMinor,
        startCard = null;

  const PersonEditDialog.reEnroll({super.key, required PersonItem this.person})
      : purpose = PersonEditPurpose.reEnroll,
        offeredResidence = null,
        reservedTaxCodes = const {},
        startCard = null;

  // ISCRIVI: someone on file who is no member yet joins.
  const PersonEditDialog.enroll({super.key, required PersonItem this.person})
      : purpose = PersonEditPurpose.enroll,
        offeredResidence = null,
        reservedTaxCodes = const {},
        startCard = null;

  // The year in course recorded with its fees, then the enrolment forms.
  bool get asksYearInCourse => purpose == PersonEditPurpose.reEnroll || purpose == PersonEditPurpose.enroll;

  // ISCRIVI's words: one on file who joins, or a member with no year at all.
  bool get bringsFirstYear =>
      purpose == PersonEditPurpose.enroll ||
      (purpose == PersonEditPurpose.reEnroll && (person?.memberships?.isEmpty ?? true));

  bool get isCreation => person == null;

  bool get handsBackPayload =>
      purpose == PersonEditPurpose.createParent ||
      purpose == PersonEditPurpose.createMinor;

  @override
  State<PersonEditDialog> createState() => _PersonEditDialogState();
}

class _PersonEditDialogState extends State<PersonEditDialog>
{
  static const double _contentMaxWidth = kSchoolYearsDialogWidth;
  static const double _stackMaxWidth =
      _contentMaxWidth + 2 * (AppCarouselFrame.arrowSize + AppCarouselFrame.gap);

  // Keeps 'GENERA DOCUMENTI DI ISCRIZIONE E CREA PERSONA' on one line.
  static const double _enrollmentFooterWidth = 1100;

  // Keeps 'AGGIUNGI GENITORE', the longest submit label, on one line.
  static const double _submitFooterWidth = 576;

  late final PersonEditForm _form;

  final Map<String, String> _errors = {};

  PersonEditStepId _stepId = PersonEditStepId.type;
  PersonEditCardId? _cardId;
  bool _movingForward = true;

  bool _isLoading = true;
  bool _isSaving = false;

  @override
  void initState()
  {
    super.initState();
    _form = widget.isCreation
        ? PersonEditForm.blank(
            roles: widget.purpose == PersonEditPurpose.createParent
                ? const {'GENITORE'}
                : const {},
            // The involvement step is skipped here, so the answer is preset.
            involvement: widget.handsBackPayload ? 0 : -1,
            reservedTaxCodes: widget.reservedTaxCodes,
          )
        : switch (widget.purpose)
            {
              PersonEditPurpose.reEnroll => PersonEditForm.reEnrollment(widget.person!),
              PersonEditPurpose.enroll => PersonEditForm.enrollment(widget.person!),
              _ => PersonEditForm.fromPerson(widget.person!),
            };

    if (widget.purpose == PersonEditPurpose.reEnroll)
    {
      _stepId = PersonEditStepId.reEnrollment;
    }

    final PersonEditCardId? startCard = widget.startCard;
    final PersonEditStep? start = startCard == null ? null : _stepHolding(startCard);

    if (start != null)
    {
      _stepId = start.id;
      _cardId = startCard;
    }

    _loadCatalogues();
  }

  @override
  void dispose()
  {
    _form.dispose();
    super.dispose();
  }

  Future<void> _loadCatalogues() async
  {
    Object? tariffsError;

    try
    {
      final results = await Future.wait([
        ApiService().getStudyPrograms(),
        ApiService().getSchools(),
        ApiService().getAssociationSubjects(),
        ApiService().getPeople(),
        ApiService().getServices(),
        ApiService().getCourses(),
        ApiService().getStandardTariffs().then<StandardTariffsItem?>(
          (tariffs) => tariffs,
          onError: (Object error)
          {
            tariffsError = error;

            return null;
          },
        ),
      ]);

      if (!mounted)
      {
        return;
      }

      // A pupil re-enrolling with a tariff change already waiting keeps it: none is asked.
      final PersonItem? onFile = widget.person;
      StudentPaymentsItem? payments;

      if (widget.purpose == PersonEditPurpose.reEnroll &&
          onFile != null &&
          onFile.roles.any((role) => role.toUpperCase() == 'STUDENTE'))
      {
        // Not read: a tariff is asked, and the server still keeps the one waiting.
        payments = await ApiService()
            .getStudentPayments(onFile.fiscalCode)
            .then<StudentPaymentsItem?>((read) => read, onError: (_) => null);

        if (!mounted)
        {
          return;
        }
      }

      // A new member or year is asked fees and tariff: without the standard ones the server refuses the save.
      final Object? missing = tariffsError;

      if (missing != null && widget.purpose != PersonEditPurpose.edit)
      {
        CustomSnackBar.show(context: context, message: readableApiError(missing), isError: true);
        Navigator.of(context).pop();

        return;
      }

      setState(()
      {
        _form.applyCatalogues(
          programs: results[0] as List<StudyProgramItem>,
          schools: results[1] as List<SchoolItem>,
          subjects: results[2] as List<AssociationSubjectItem>,
          people: results[3] as List<PersonItem>,
          services: results[4] as List<ServiceItem>,
          courses: results[5] as List<CourseItem>,
        );
        _form.standardTariffs = results[6] as StandardTariffsItem?;
        _form.paymentsOnFile = payments;
        _isLoading = false;
      });
    }
    catch (e)
    {
      if (!mounted)
      {
        return;
      }

      setState(() => _isLoading = false);
      CustomSnackBar.show(context: context, message: readableApiError(e), isError: true);
    }
  }

  List<PersonEditStep> get _steps => buildEditSteps(_form, purpose: widget.purpose);

  // Looked up by id, not index: ticking a role can insert a step in the middle.
  PersonEditStep get _step
  {
    final List<PersonEditStep> steps = _steps;

    return steps.firstWhere((step) => step.id == _stepId, orElse: () => steps.first);
  }

  int get _stepIndex => indexOfStep(_steps, _step.id);

  PersonEditCard get _card
  {
    final List<PersonEditCard> cards = _step.cards;

    return cards.firstWhere((card) => card.id == _cardId, orElse: () => cards.first);
  }

  int get _cardIndex => _step.cards.indexWhere((card) => card.id == _card.id);

  bool _stepIsSound()
  {
    final PersonEditValidation validation = validatePersonEdit(_form);
    final List<PersonEditIssue> mine = validation.issuesOn(_step);

    if (mine.isEmpty)
    {
      return true;
    }

    setState(()
    {
      _errors
        ..clear()
        ..addEntries(mine.map((issue) => MapEntry(issue.field, issue.message)));

      _cardId = mine.first.card;
    });

    CustomSnackBar.show(
      context: context,
      // validation.message describes the first problem overall, not this step's.
      message: validation.firstCard == mine.first.card && validation.message != null
          ? validation.message!
          : tr(
            'Ci sono errori nei dati inseriti. Correggi i campi.',
            'There are errors in the details entered. Correct the fields.',
          ),
      isError: true,
    );

    return false;
  }

  void _goForward(int index)
  {
    if (!_stepIsSound())
    {
      return;
    }

    _goToStep(index + 1);
  }

  void _goToStep(int index)
  {
    final List<PersonEditStep> steps = _steps;
    final int clamped = index.clamp(0, steps.length - 1);

    setState(()
    {
      _movingForward = clamped >= _stepIndex;
      _stepId = steps[clamped].id;
      _cardId = steps[clamped].cards.first.id;
    });
  }

  void _goToCard(int index)
  {
    final List<PersonEditCard> cards = _step.cards;

    setState(() => _cardId = cards[index.clamp(0, cards.length - 1)].id);
  }

  PersonEditStep? _stepHolding(PersonEditCardId cardId)
  {
    return _steps.where((step) => step.cards.any((card) => card.id == cardId)).firstOrNull;
  }

  void _jumpTo(PersonEditCardId cardId)
  {
    final PersonEditStep? step = _stepHolding(cardId);

    if (step == null)
    {
      return;
    }

    setState(()
    {
      _movingForward = indexOfStep(_steps, step.id) >= _stepIndex;
      _stepId = step.id;
      _cardId = cardId;
    });
  }

  String get _personName
  {
    final PersonItem? person = widget.person;

    if (person != null)
    {
      return '${person.firstName} ${person.lastName}';
    }

    final String name =
        '${_form.firstNameCtrl.text.trim()} ${_form.lastNameCtrl.text.trim()}'.trim();

    return name.isEmpty ? tr('questa persona', 'this person') : name;
  }

  bool _formIsSound()
  {
    // A choice left unanswered comes first: the steps after it depend on it.
    final List<PersonEditStep> steps = _steps;

    for (var i = 0; i < steps.length; i++)
    {
      final String? reason = stepBlockedReason(steps[i].id, _form);

      if (reason != null)
      {
        _goToStep(i);
        CustomSnackBar.show(context: context, message: reason, isError: true);

        return false;
      }
    }

    final PersonEditValidation validation = validatePersonEdit(_form);

    setState(()
    {
      _errors
        ..clear()
        ..addAll(validation.errors);
    });

    if (validation.isValid)
    {
      return true;
    }

    final PersonEditCardId? card = validation.firstCard;

    if (card != null)
    {
      _jumpTo(card);
    }

    CustomSnackBar.show(
      context: context,
      message: validation.message ?? tr(
        'Ci sono errori nei dati inseriti. Correggi i campi.',
        'There are errors in the details entered. Correct the fields.',
      ),
      isError: true,
    );

    return false;
  }

  // Dialogs that hand their payload back save nothing, so they print nothing.
  bool get _printsEnrollmentForms =>
      widget.purpose == PersonEditPurpose.create && needsEnrollmentForms(_form);

  // Runs before saving; printed=false stops creation, blockedNote says the forms were downloaded.
  Future<({bool printed, String? blockedNote})> _printEnrollmentForms() async
  {
    final List<EnrollmentForm> forms = buildEnrollmentForms(_form);
    final String day = DateFormat('dd-MM-yyyy').format(romeNow());

    // Tabs must open before the first await, or the browser blocks them as popups.
    final List<PdfTabRequest> requests = [
      for (final EnrollmentForm form in forms) ...[
        (
          tab: openPdfTab(title: tr(
            'Modulo di iscrizione – ${form.personName}',
            'Enrolment form – ${form.personName}',
          )),
          label: tr('Modulo di iscrizione – ${form.personName}', 'Enrolment form – ${form.personName}'),
          fileName: 'Modulo di iscrizione ${form.personName} $day.pdf',
          bytes: () => ApiService().generateEnrollmentForm(form.request),
        ),
        if (form.needsEarlyExitForm)
          (
            tab: openPdfTab(
              title: tr('Modulo uscita anticipata – ${form.personName}', 'Early departure form – ${form.personName}'),
            ),
            label: tr('Modulo uscita anticipata – ${form.personName}', 'Early departure form – ${form.personName}'),
            fileName: 'Modulo uscita anticipata ${form.personName} $day.pdf',
            bytes: () => ApiService().generateEarlyExitForm(form.request),
          ),
      ],
    ];

    final bool downloaded;

    try
    {
      downloaded = await presentPdfs(requests);
    }
    catch (e)
    {
      // Tabs that already got their document ignore fail().
      for (final PdfTabRequest request in requests)
      {
        request.tab?.fail(tr('Non è stato possibile generare il modulo.', 'The form could not be generated.'));
      }

      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(e), isError: true);
      }

      return (printed: false, blockedNote: null);
    }

    if (!downloaded)
    {
      return (printed: true, blockedNote: null);
    }

    return (
      printed: true,
      blockedNote: requests.length == 1
          ? tr(
              'Il browser ha bloccato la scheda: il modulo è stato scaricato.',
              'The browser blocked the tab: the form was downloaded.',
            )
          : tr(
              'Il browser ha bloccato le schede: i moduli sono stati scaricati.',
              'The browser blocked the tabs: the forms were downloaded.',
            ),
    );
  }

  Future<void> _submit() async
  {
    if (_isSaving || !_formIsSound())
    {
      return;
    }

    if (widget.asksYearInCourse)
    {
      await _reEnroll();

      return;
    }

    if (widget.handsBackPayload)
    {
      Navigator.of(context).pop({
        'person': _newPersonItem(),
        'payload': _form.buildCreatePayload(),
        'imageBytes': _form.fotoProfilo,
      });

      return;
    }

    final List<PersonItem> parentsToDelete = _parentsLeftWithoutChildren;

    if (parentsToDelete.isNotEmpty && !await _confirmParentsDeletion(parentsToDelete))
    {
      return;
    }

    if (_form.withdrawsSpecialCategoryDataConsent && !await _confirmHealthDataErasure())
    {
      return;
    }

    setState(() => _isSaving = true);

    String? blockedNote;

    try
    {
      // Print first: tabs must open in the click's own turn or the browser blocks them as popups.
      if (_printsEnrollmentForms)
      {
        final outcome = await _printEnrollmentForms();

        if (!outcome.printed || !mounted)
        {
          return;
        }

        blockedNote = outcome.blockedNote;
      }

      if (widget.isCreation)
      {
        // Pending people first: this person will be tied to them.
        for (final pending in _form.pendingPeople)
        {
          await ApiService().createPersonFromWizard(
            pending['payload'] as Map<String, dynamic>,
            imageBytes: pending['imageBytes'] as Uint8List?,
          );
        }

        final String createdTaxCode = await ApiService().createPersonFromWizard(
          _form.buildCreatePayload(),
          imageBytes: _form.fotoProfilo,
        );

        if (!mounted)
        {
          return;
        }

        CustomSnackBar.show(
          context: context,
          message: blockedNote == null
              ? tr('Persona creata con successo!', 'Person created successfully!')
              : tr('Persona creata con successo! $blockedNote', 'Person created successfully! $blockedNote'),
          isError: false,
        );
        Navigator.of(context).pop(createdTaxCode);

        return;
      }

      final String? newFiscalCode = await _update();

      if (newFiscalCode == null)
      {
        return;
      }

      // A teacher no more: the server took the reminder to rate them away.
      if (!_form.activeRoles.contains('DOCENTE'))
      {
        NotificationBoard.instance.dropRatingReminder(widget.person!.fiscalCode);
      }

      if (!mounted)
      {
        return;
      }

      CustomSnackBar.show(
        context: context,
        message: tr('Anagrafica aggiornata con successo!', 'Personal details updated successfully!'),
        isError: false,
      );
      Navigator.of(context).pop(newFiscalCode);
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

  // Tabs open on the click, the year is saved, then the forms are made from the
  // record: dated at the new start, with the new tariff, fees and method.
  Future<void> _reEnroll() async
  {
    final PersonItem person = widget.person!;
    final String name = '${person.firstName} ${person.lastName}';
    final bool alsoEarlyExit = person.getsEarlyExitForm;
    final String day = DateFormat('dd-MM-yyyy').format(romeNow());
    final PdfTab? enrollmentTab = openPdfTab(title: tr('Modulo di iscrizione – $name', 'Enrolment form – $name'));
    final PdfTab? earlyExitTab = alsoEarlyExit
        ? openPdfTab(title: tr('Modulo uscita anticipata – $name', 'Early departure form – $name'))
        : null;

    // The edit of ISCRIVI may correct the tax code: the forms follow the record.
    String taxCode = person.fiscalCode;

    setState(() => _isSaving = true);

    try
    {
      // ISCRIVI is the person's edit with the year's fees: roles and their data go with it.
      if (widget.purpose == PersonEditPurpose.enroll)
      {
        taxCode = await ApiService().updatePerson(taxCode, _form.buildPayload(), imageBytes: _form.fotoProfilo);
      }
      else
      {
        await ApiService().reEnrollPerson(person.fiscalCode, _form.reEnrollmentPayload);
      }
    }
    catch (e)
    {
      enrollmentTab?.close();
      earlyExitTab?.close();

      if (mounted)
      {
        setState(() => _isSaving = false);
        CustomSnackBar.show(context: context, message: readableApiError(e), isError: true);
      }

      return;
    }

    String message = widget.bringsFirstYear
        ? tr('Iscrizione registrata con successo!', 'Enrolment recorded successfully!')
        : tr('Iscrizione rinnovata con successo!', 'Enrolment renewed successfully!');

    try
    {
      final bool downloaded = await presentPdfs([
        (
          tab: enrollmentTab,
          label: tr('Modulo di iscrizione', 'Enrolment form'),
          fileName: 'Modulo di iscrizione $name $day.pdf',
          bytes: () => ApiService().fetchEnrollmentForm(taxCode),
        ),
        if (alsoEarlyExit)
          (
            tab: earlyExitTab,
            label: tr('Modulo uscita anticipata', 'Early departure form'),
            fileName: 'Modulo uscita anticipata $name $day.pdf',
            bytes: () => ApiService().fetchEarlyExitForm(taxCode),
          ),
      ]);

      if (downloaded)
      {
        message = alsoEarlyExit
            ? tr(
                '$message Il browser ha bloccato le schede: i moduli sono stati scaricati.',
                '$message The browser blocked the tabs: the forms were downloaded.',
              )
            : tr(
                '$message Il browser ha bloccato la scheda: il modulo è stato scaricato.',
                '$message The browser blocked the tab: the form was downloaded.',
              );
      }
    }
    catch (e)
    {
      enrollmentTab?.fail(tr('Non è stato possibile generare il modulo.', 'The form could not be generated.'));
      earlyExitTab?.fail(tr('Non è stato possibile generare il modulo.', 'The form could not be generated.'));
      message = tr(
        '$message I moduli non sono stati generati: usa GENERA DOCUMENTI DI ISCRIZIONE.',
        '$message The forms were not generated: use GENERATE ENROLMENT DOCUMENTS.',
      );
    }

    if (!mounted)
    {
      return;
    }

    CustomSnackBar.show(context: context, message: message, isError: false);
    Navigator.of(context).pop(taxCode);
  }

  // Null when the admin would not lose the owed fees or unpaid hours of the
  // enrolled days taken away.
  Future<String?> _update() async
  {
    final Map<String, dynamic> payload = _form.buildPayload();

    try
    {
      return await ApiService().updatePerson(
        widget.person!.fiscalCode,
        payload,
        imageBytes: _form.fotoProfilo,
      );
    }
    on WriteWouldTakeAway catch (refusal)
    {
      if (!mounted)
      {
        return null;
      }

      // No spinner behind the question: nothing is being saved meanwhile.
      setState(() => _isSaving = false);

      if (!await confirmPersonLosses(context, refusal, eyebrow: tr('Anagrafica', 'Personal details')) || !mounted)
      {
        return null;
      }

      setState(() => _isSaving = true);

      return ApiService().updatePerson(
        widget.person!.fiscalCode,
        {...payload, 'confirm': true},
        imageBytes: _form.fotoProfilo,
      );
    }
  }

  // Stub item: enough to show the new person selected until the next reload.
  PersonItem _newPersonItem()
  {
    final List<String> roles = (_form.buildCreatePayload()['roles'] as List)
        .cast<String>()
        .map((role) => role.substring(0, 1) + role.substring(1).toLowerCase())
        .toList();

    return PersonItem(
      fiscalCode: _form.cfCtrl.text.trim().toUpperCase(),
      firstName: _form.firstNameCtrl.text.trim(),
      lastName: _form.lastNameCtrl.text.trim(),
      roles: roles,
      createdAt: DateTime.now(),
      city: _form.residenceCityCtrl.text.trim(),
      birthDate: PersonEditForm.isValidDate(_form.birthDateCtrl.text.trim())
          ? DateFormat('dd/MM/yyyy').parse(_form.birthDateCtrl.text.trim())
          : null,
    );
  }

  // A teacher's parent held by nothing else is deleted with the teacher's last link.
  List<PersonItem> get _parentsLeftWithoutChildren
  {
    final PersonItem? person = widget.person;

    if (person == null || !_form.isTeacherOnly)
    {
      return const [];
    }

    final Set<String> dropped = {
      for (final parent in person.parents ?? const [])
        if (!_form.selectedParents.containsKey(parent.fiscalCode)) parent.fiscalCode,
    };

    return _form.allAdults
        .where((adult) =>
            dropped.contains(adult.fiscalCode) &&
            adult.isPaperworkOnly &&
            adult.teacherChildrenTaxCodes.every((code) => code == person.fiscalCode))
        .toList();
  }

  Future<bool> _confirmParentsDeletion(List<PersonItem> parents) async
  {
    final String names =
        parents.map((parent) => '${parent.firstName} ${parent.lastName}').join(tr(' e ', ' and '));

    final bool? confirmed = await showBlurredDialog<bool>(
      context: context,
      barrierLabel: 'ConfirmParentsDeletion',
      builder: (confirmContext) => AppDialogStack(
        eyebrow: tr('Genitori', 'Parents'),
        title: tr('Confermi?', 'Confirm?'),
        showClose: false,
        maxWidth: 520,
        footer: AppDialogFooter(
          secondary: AppGradientButton(
            label: tr('ANNULLA', 'CANCEL'),
            icon: Icons.close_rounded,
            gradient: AppTheme.dismissGradient,
            accent: AppTheme.dismissAccent,
            height: kPersonDialogButtonHeight,
            fontSize: kPersonDialogButtonFontSize,
            onPressed: () => Navigator.of(confirmContext).pop(false),
          ),
          primary: AppGradientButton(
            label: tr('ELIMINA', 'DELETE'),
            icon: Icons.delete_outline_rounded,
            gradient: AppTheme.dangerGradient,
            accent: AppTheme.trialDangerText,
            height: kPersonDialogButtonHeight,
            fontSize: kPersonDialogButtonFontSize,
            onPressed: () => Navigator.of(confirmContext).pop(true),
          ),
        ),
        children: [
          AppDialogPill(
            child: Text(
              parents.length == 1
                  ? tr(
                      'Senza altri figli associati, l\'anagrafica di $names verrà eliminata.',
                      'With no other children linked, the personal record of $names will be deleted.',
                    )
                  : tr(
                      'Senza altri figli associati, le anagrafiche di $names verranno eliminate.',
                      'With no other children linked, the personal records of $names will be deleted.',
                    ),
            ),
          ),
        ],
      ),
    );

    return confirmed == true;
  }

  // What the server erases with the consent: only the kinds on file are named.
  Future<bool> _confirmHealthDataErasure() async
  {
    final PersonItem person = _form.person!;
    final List<({String name, bool feminine, bool plural})> kinds = [
      if ((person.allergiesNotes ?? '').trim().isNotEmpty ||
          (person.medicationsNotes ?? '').trim().isNotEmpty)
        (name: tr('allergie e farmaci', 'allergies and medicines'), feminine: false, plural: true),
      if (person.certificationTypes.isNotEmpty)
        (name: tr('certificazioni', 'certifications'), feminine: true, plural: true),
      if (person.psychologicalSupportStartDate != null)
        (name: tr('sostegno psicologico', 'psychological support'), feminine: false, plural: false),
      if ((person.methodologicalNotes ?? const []).isNotEmpty)
        (name: tr('osservazioni metodologiche', 'methodological observations'), feminine: true, plural: true),
    ];

    if (kinds.isEmpty)
    {
      return true;
    }

    final List<String> names = [for (final kind in kinds) kind.name];
    final String listed = names.length == 1
        ? names.single
        : '${names.sublist(0, names.length - 1).join(', ')} ${tr('e', 'and')} ${names.last}';
    final bool feminine = kinds.every((kind) => kind.feminine);
    final String erased = kinds.length == 1 && !kinds.single.plural
        ? (feminine ? 'verrà cancellata' : 'verrà cancellato')
        : (feminine ? 'verranno cancellate' : 'verranno cancellati');

    final bool? confirmed = await showBlurredDialog<bool>(
      context: context,
      barrierLabel: 'ConfirmHealthDataErasure',
      builder: (confirmContext) => AppDialogStack(
        eyebrow: tr('Dati particolari', 'Special category data'),
        title: tr('Confermi?', 'Confirm?'),
        showClose: false,
        maxWidth: 520,
        footer: AppDialogFooter(
          secondary: AppGradientButton(
            label: tr('ANNULLA', 'CANCEL'),
            icon: Icons.close_rounded,
            gradient: AppTheme.dismissGradient,
            accent: AppTheme.dismissAccent,
            height: kPersonDialogButtonHeight,
            fontSize: kPersonDialogButtonFontSize,
            onPressed: () => Navigator.of(confirmContext).pop(false),
          ),
          primary: AppGradientButton(
            label: tr('CANCELLA', 'ERASE'),
            icon: Icons.delete_outline_rounded,
            gradient: AppTheme.dangerGradient,
            accent: AppTheme.trialDangerText,
            height: kPersonDialogButtonHeight,
            fontSize: kPersonDialogButtonFontSize,
            onPressed: () => Navigator.of(confirmContext).pop(true),
          ),
        ),
        children: [
          AppDialogPill(
            child: Text(
              tr(
                'Senza il consenso $erased definitivamente $listed di '
                '${person.firstName} ${person.lastName}.',
                'Without consent, the $listed of ${person.firstName} ${person.lastName} '
                'will be permanently erased.',
              ),
            ),
          ),
        ],
      ),
    );

    return confirmed == true;
  }

  Future<void> _confirmDiscard() async
  {
    // Closing mid-save would leave printed forms for people never created.
    if (_isSaving)
    {
      return;
    }

    final bool? leave = await showBlurredDialog<bool>(
      context: context,
      barrierLabel: 'DiscardEdit',
      builder: (confirmContext) => AppDialogStack(
        eyebrow: tr('Interrompi inserimento', 'Stop entering'),
        title: tr('Confermi?', 'Confirm?'),
        showClose: false,
        maxWidth: 520,
        footer: AppDialogFooter(
          secondary: AppGradientButton(
            label: tr('RIPRENDI', 'RESUME'),
            icon: Icons.close_rounded,
            gradient: AppTheme.dismissGradient,
            accent: AppTheme.dismissAccent,
            height: kPersonDialogButtonHeight,
            fontSize: kPersonDialogButtonFontSize,
            onPressed: () => Navigator.of(confirmContext).pop(false),
          ),
          primary: AppGradientButton(
            label: tr('ESCI SENZA SALVARE', 'LEAVE WITHOUT SAVING'),
            icon: Icons.logout_rounded,
            gradient: AppTheme.dangerGradient,
            accent: AppTheme.trialDangerText,
            height: kPersonDialogButtonHeight,
            fontSize: kPersonDialogButtonFontSize,
            horizontalPadding: 16,
            onPressed: () => Navigator.of(confirmContext).pop(true),
          ),
        ),
        children: [
          AppDialogPill(
            child: Text(tr('Le modifiche non salvate andranno perse.', 'Unsaved changes will be lost.')),
          ),
        ],
      ),
    );

    if (leave == true && mounted)
    {
      Navigator.of(context).pop();
    }
  }

  Future<Map<String, dynamic>?> _createParent() async
  {
    final Map<String, dynamic>? created = await showBlurredDialog<Map<String, dynamic>>(
      context: context,
      barrierLabel: 'ParentCreation',
      builder: (context) => PersonEditDialog.createParent(
        offeredResidence: _form.residenceOffer(
          label: _form.genderValue == 'F'
              ? tr('Stessa residenza della minore', 'Same residence as the minor')
              : tr('Stessa residenza del minore', 'Same residence as the minor'),
        ),
        reservedTaxCodes: _form.taxCodesInHand,
      ),
    );

    if (created != null)
    {
      _form.pendingPeople.add(created);
    }

    return created;
  }

  Future<Map<String, dynamic>?> _createMinor() async
  {
    final Map<String, dynamic>? created = await showBlurredDialog<Map<String, dynamic>>(
      context: context,
      barrierLabel: 'MinorCreation',
      builder: (context) => PersonEditDialog.createMinor(
        offeredResidence: _form.residenceOffer(label: tr(
          'Stessa residenza del genitore',
          'Same residence as the parent',
        )),
        reservedTaxCodes: _form.taxCodesInHand,
      ),
    );

    if (created != null)
    {
      _form.pendingPeople.add(created);
    }

    return created;
  }

  PersonEditCardContext get _ctx => PersonEditCardContext(
        form: _form,
        errors: _errors,
        onChanged: () => setState(() {}),
        offeredResidence: widget.offeredResidence,
      );

  // One button throughout: printing and creating are the same click.
  Widget _buildFooter()
  {
    return AppDialogFooter.single(
      _submitButton(),
      maxWidth: _printsEnrollmentForms || widget.asksYearInCourse ? _enrollmentFooterWidth : _submitFooterWidth,
    );
  }

  AppGradientButton _submitButton()
  {
    return AppGradientButton(
      label: switch (widget.purpose)
      {
        PersonEditPurpose.edit => tr('SALVA MODIFICHE', 'SAVE CHANGES'),
        PersonEditPurpose.create => _printsEnrollmentForms
            ? tr('GENERA DOCUMENTI DI ISCRIZIONE E CREA PERSONA', 'GENERATE ENROLMENT DOCUMENTS AND CREATE PERSON')
            : tr('CREA PERSONA', 'CREATE PERSON'),
        PersonEditPurpose.createParent => tr('AGGIUNGI GENITORE', 'ADD PARENT'),
        PersonEditPurpose.createMinor => tr('AGGIUNGI MINORE', 'ADD MINOR'),
        PersonEditPurpose.reEnroll when !widget.bringsFirstYear => tr(
          'GENERA DOCUMENTI DI ISCRIZIONE E RINNOVA',
          'GENERATE ENROLMENT DOCUMENTS AND RENEW',
        ),
        PersonEditPurpose.reEnroll || PersonEditPurpose.enroll => tr(
          'GENERA DOCUMENTI DI ISCRIZIONE E ISCRIVI',
          'GENERATE ENROLMENT DOCUMENTS AND ENROL',
        ),
      },
      icon: Icons.check_rounded,
      busy: _isSaving,
      height: kPersonDialogButtonHeight,
      fontSize: kPersonDialogButtonFontSize,
      onPressed: _submit,
    );
  }

  Widget _buildCard(PersonEditCardId id)
  {
    return switch (id)
    {
      PersonEditCardId.reEnrollment => ReEnrollmentCard(ctx: _ctx),
      PersonEditCardId.involvement => InvolvementCard(ctx: _ctx),
      PersonEditCardId.roleChoice => RolesCard(
          ctx: _ctx,
          // Parent, psychologist and administrator require being of age.
          only: widget.purpose == PersonEditPurpose.createMinor
              ? const {'DOCENTE', 'STUDENTE', 'CORSISTA'}
              : const {},
        ),
      PersonEditCardId.associationChoice => AssociationCard(ctx: _ctx),
      PersonEditCardId.identity => widget.isCreation
          ? IdentityEditCard(ctx: _ctx)
          : IdentityCard(
              ctx: _ctx,
              onReportError: () => showAnagraphicErrorReportDialog(context, widget.person!),
            ),
      PersonEditCardId.birthData => widget.isCreation
          ? BirthDataEditCard(ctx: _ctx)
          : BirthDataCard(
              ctx: _ctx,
              onReportError: () => showAnagraphicErrorReportDialog(context, widget.person!),
            ),
      PersonEditCardId.consents => ConsentsCard(ctx: _ctx),
      PersonEditCardId.psychologicalSupport => PsychologicalSupportCard(ctx: _ctx),
      PersonEditCardId.residence => ResidenceCard(ctx: _ctx),
      PersonEditCardId.contacts => ContactsCard(ctx: _ctx),
      PersonEditCardId.memberships => MembershipsCard(ctx: _ctx),
      PersonEditCardId.payment => PaymentCard(ctx: _ctx),
      PersonEditCardId.admin => AdminCard(ctx: _ctx),
      PersonEditCardId.teacher => TeacherCard(ctx: _ctx),
      PersonEditCardId.courseParticipant => CourseParticipantCard(ctx: _ctx),
      PersonEditCardId.earlyExit => EarlyExitCard(ctx: _ctx),
      PersonEditCardId.certifications => CertificationsCard(ctx: _ctx),
      PersonEditCardId.schoolEnrollments => SchoolEnrollmentsCard(ctx: _ctx),
      PersonEditCardId.staff => StaffCard(ctx: _ctx),
      PersonEditCardId.minorSafety => MinorSafetyCard(ctx: _ctx),
      PersonEditCardId.parents => PersonEditPeopleCard(
          people: _form.allAdults,
          selected: _form.selectedParents,
          personName: _personName,
          pickingParents: true,
          asksPickup: !_form.isTeacherOnly,
          searchHint: tr('Cerca genitore...', 'Search parent...'),
          emptyMessage: tr('Nessun genitore trovato.', 'No parent found.'),
          onChanged: () => setState(() {}),
          createLabel: tr('NUOVO GENITORE', 'NEW PARENT'),
          onCreateMissing: widget.isCreation ? _createParent : null,
        ),
      PersonEditCardId.minors => PersonEditPeopleCard(
          people: _form.allMinors,
          selected: _form.selectedMinors,
          personName: _personName,
          pickingParents: false,
          searchHint: tr('Cerca minore...', 'Search minor...'),
          emptyMessage: tr('Nessun minore trovato.', 'No minor found.'),
          onChanged: () => setState(() {}),
          createLabel: tr('NUOVO MINORE', 'NEW MINOR'),
          onCreateMissing: widget.isCreation ? _createMinor : null,
        ),
      PersonEditCardId.subjects => CompetenceCatalogue(
          subjects: _form.allSubjects,
          programsBySubjectId: _form.programsBySubjectId,
          isSelected: _form.subjectToggles,
          programsBySubject: _form.selectedProgramsForSubject,
          services: _form.allServices,
          selectedServices: _form.selectedServices,
          isLoading: _isLoading,
          onChanged: () => setState(() {}),
          builder: (context, filters, list) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              filters,
              const SizedBox(height: 24),
              CardScrollArea(child: list),
            ],
          ),
        ),
    };
  }

  Widget _buildStepQuestion()
  {
    final PersonEditStep step = _step;

    return AppDialogPiece(
      index: 1,
      named: false,
      child: AppDialogPill(
        expand: true,
        child: PersonEditGuide(question: step.question, hint: step.hint),
      ),
    );
  }

  Widget _buildStepCard()
  {
    final PersonEditStep step = _step;
    final PersonEditCard card = _card;

    return AppDialogPiece(
      index: 2,
      named: false,
      child: AppDialogPill(
        expand: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (step.cards.length > 1)
              AppSegmentedTabs(
                labels: [
                  for (final card in step.cards) card.label ?? '',
                ],
                selectedIndex: _cardIndex,
                onSelected: _goToCard,
              ),
            _buildCard(card.id),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context)
  {
    final List<PersonEditStep> steps = _steps;
    final int index = _stepIndex;

    return AppDialogStack(
      eyebrow: tr('Passo ${index + 1} di ${steps.length}', 'Step ${index + 1} of ${steps.length}'),
      title: switch (widget.purpose)
      {
        PersonEditPurpose.edit => tr('Modifica anagrafica', 'Edit personal details'),
        PersonEditPurpose.create => tr('Nuova persona', 'New person'),
        PersonEditPurpose.createParent => tr('Nuovo genitore', 'New parent'),
        PersonEditPurpose.createMinor => tr('Nuovo minore', 'New minor'),
        PersonEditPurpose.reEnroll when !widget.bringsFirstYear => tr('Rinnova iscrizione', 'Renew enrolment'),
        PersonEditPurpose.reEnroll || PersonEditPurpose.enroll => tr('Nuova iscrizione', 'New enrolment'),
      },
      onClose: _confirmDiscard,
      maxWidth: _stackMaxWidth,
      footer: _buildFooter(),
      children: [
        AppCarouselFrame(
          index: index,
          movingForward: _movingForward,
          maxContentWidth: _contentMaxWidth,
          canGoBack: index > 0,
          canGoForward: index < steps.length - 1,
          forwardBlockedReason: stepBlockedReason(_step.id, _form),
          onBack: () => _goToStep(index - 1),
          onForward: () => _goForward(index),
          header: _buildStepQuestion(),
          child: _buildStepCard(),
        ),
      ],
    );
  }
}
