import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../../../core/language/app_language.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/phone_number.dart';
import '../../../core/utils/rome_clock.dart';
import '../../../core/utils/week_range.dart';
import '../../association/models/association_subject_item.dart';
import '../../association/models/course_item.dart';
import '../../association/models/school_item.dart';
import '../../association/models/service_item.dart';
import '../../association/models/standard_tariffs_item.dart';
import '../models/student_payments_item.dart';
import '../utils/payments_strings.dart' show feeItemWords, firstPaymentWords;
import '../../association/models/study_program_item.dart';
import '../models/early_exit_schedule_item.dart';
import '../models/parental_relationship_draft.dart';
import '../models/membership_item.dart';
import '../models/person_item.dart';
import '../models/school_enrollment_item.dart';
import '../models/teacher_subject_item.dart';
import '../widgets/person_row_models.dart';
import 'homework_tariffs.dart';

class PersonRoleOption
{
  final String id;
  final String label;
  final String description;

  final String? feminineLabel;
  final String? feminineDescription;

  const PersonRoleOption({
    required this.id,
    required this.label,
    required this.description,
    this.feminineLabel,
    this.feminineDescription,
  });

  String labelFor({required bool feminine}) => feminine ? feminineLabel ?? label : label;

  String descriptionFor({required bool feminine})
  {
    return feminine ? feminineDescription ?? description : description;
  }
}

// The registry's own code for a birthplace outside Italy.
const String kBornAbroadProvince = 'EE';

const String kBornInItalyNation = 'Italia';

// Keyed by the label in force: the value held while editing is the label, the code is what is sent.
Map<String, String> get kCollaborationTypes => {
  tr('Volontario', 'Volunteer'): 'VOLUNTEER',
  tr('Retribuito', 'Paid'): 'PAID',
  tr('FSL (Ex PCTO)', 'FSL (formerly PCTO)'): 'PCTO',
  tr('Non pagato', 'Unpaid'): 'UNPAID',
};

List<String> get kCollaborationChoices => [
  tr('Volontario', 'Volunteer'),
  tr('Retribuito', 'Paid'),
  tr('FSL (Ex PCTO)', 'FSL (formerly PCTO)'),
];

// Only where the word describes the person; keys and choice lists stay masculine.
String collaborationOf(String label, {required bool feminine})
{
  if (!feminine || isEnglish)
  {
    return label;
  }

  return switch (label)
  {
    'Volontario' => 'Volontaria',
    'Retribuito' => 'Retribuita',
    'Non pagato' => 'Non pagata',
    _ => label,
  };
}

Map<String, String> get kAdminRoles => {
  tr('Presidente', 'President'): 'PRESIDENT',
  tr('Vicepresidente', 'Vice president'): 'VICE_PRESIDENT',
  tr('Tesoriere', 'Treasurer'): 'TREASURER',
  tr('Responsabile IT', 'IT manager'): 'IT_MANAGER',
  tr('Altro', 'Other'): 'OTHER',
};

Map<String, String> get kPaymentMethods => {
  tr('Contanti', 'Cash'): 'CASH',
  tr('Bonifico bancario', 'Bank transfer'): 'BANK_TRANSFER',
  tr('Altro', 'Other'): 'OTHER',
};

Map<String, String> get kCertificationTypes => {
  tr('DSA', 'SLD'): 'DSA',
  tr('BES', 'SEN'): 'BES',
  'ADHD': 'ADHD',
  tr('Altro', 'Other'): 'OTHER',
};

// The label in force of a code of one of the tables above.
String labelOfCode(Map<String, String> table, String code)
{
  return table.entries.firstWhere((entry) => entry.value == code).key;
}

// The server is inconsistent: some fields arrive as labels, others as codes.
String? labelForServerValue(Map<String, String> table, String? value)
{
  if (value == null)
  {
    return null;
  }

  if (table.containsKey(value))
  {
    return value;
  }

  for (final entry in table.entries)
  {
    if (entry.value == value)
    {
      return entry.key;
    }
  }

  return null;
}

List<PersonRoleOption> get kPersonRoleOptions => [
  PersonRoleOption(
    id: 'DOCENTE',
    label: tr('Docente', 'Teacher'),
    description: tr('Svolge attività di supporto didattico e ripetizioni.', 'Gives learning support and tutoring.'),
  ),
  PersonRoleOption(
    id: 'STUDENTE',
    label: tr('Studente', 'Student'),
    feminineLabel: tr('Studentessa', 'Student'),
    description: tr('Riceve supporto didattico e ripetizioni.', 'Receives learning support and tutoring.'),
  ),
  PersonRoleOption(
    id: 'AMMINISTRATORE',
    label: tr('Amministratore', 'Administrator'),
    feminineLabel: tr('Amministratrice', 'Administrator'),
    description: tr(
      'Gestisce le attività amministrative, organizzative e operative dell\'Associazione.',
      'Runs the administrative, organisational and operational work of the Association.',
    ),
  ),
  PersonRoleOption(
    id: 'PSICOLOGO',
    label: tr('Psicologo', 'Psychologist'),
    feminineLabel: tr('Psicologa', 'Psychologist'),
    description: tr(
      'Svolge colloqui psicologici e supporta gli studenti.',
      'Holds psychological interviews and supports the students.',
    ),
  ),
  PersonRoleOption(
    id: 'CORSISTA',
    label: tr('Corsista', 'Course participant'),
    description: tr(
      'Partecipa ai corsi organizzati dall\'Associazione, come yoga o pilates.',
      'Takes part in the courses the Association runs, such as yoga or pilates.',
    ),
  ),
  PersonRoleOption(
    id: 'GENITORE',
    label: tr('Genitore / Tutore', 'Parent / Guardian'),
    description: tr(
      'È il responsabile legale di uno o più iscritti all\'Associazione.',
      'Is legally responsible for one or more members of the Association.',
    ),
    feminineLabel: tr('Genitore / Tutrice', 'Parent / Guardian'),
    feminineDescription: tr(
      'È la responsabile legale di uno o più iscritti all\'Associazione.',
      'Is legally responsible for one or more members of the Association.',
    ),
  ),
];

const Map<String, int> kGradeNumbers = {
  'I': 1,
  'II': 2,
  'III': 3,
  'IV': 4,
  'V': 5,
  'VI': 6,
  'VII': 7,
  'VIII': 8,
};

// Duplicated in school_enrollment_edit_row.dart: the year turns over on 1 September.
int currentSchoolYearStart([DateTime? today])
{
  final DateTime now = today ?? romeNow();

  return now.month < 9 ? now.year - 1 : now.year;
}

class ResidenceOffer
{
  final String label;

  final String streetTypeValue;
  final String addressValue;
  final String streetNumberValue;
  final String cityValue;
  final String provinceCode;
  final String postalCodeValue;

  const ResidenceOffer({
    this.label = '',
    required this.streetTypeValue,
    required this.addressValue,
    required this.streetNumberValue,
    required this.cityValue,
    required this.provinceCode,
    required this.postalCodeValue,
  });

  bool get isEmpty =>
      streetTypeValue.trim().isEmpty &&
      addressValue.trim().isEmpty &&
      streetNumberValue.trim().isEmpty &&
      cityValue.trim().isEmpty &&
      provinceCode.trim().isEmpty &&
      postalCodeValue.trim().isEmpty;
}

class PersonEditForm
{
  final PersonItem? person;

  bool get isCreation => person == null;

  // An existing teacher's subjects change only in the «Discipline» tab.
  bool get asksSubjects =>
      selectedRoles.contains('DOCENTE') &&
      !(person?.roles.any((role) => role.toUpperCase() == 'DOCENTE') ?? false);

  bool isTaxCodeTaken(String taxCode)
  {
    return reservedTaxCodes.contains(taxCode) ||
        allPeople.any((candidate) => candidate.fiscalCode == taxCode);
  }

  Set<String> get taxCodesInHand
  {
    return {
      cfCtrl.text.trim().toUpperCase(),
      for (final pending in pendingPeople) (pending['person'] as PersonItem).fiscalCode,
    }..remove('');
  }

  // The server then erases the health data on file instead of refusing it.
  bool get withdrawsSpecialCategoryDataConsent =>
      (person?.specialCategoryDataConsent ?? false) && !specialCategoryDataConsentValue;

  // What the payload would carry of the health data the consent covers.
  bool get bringsHealthData
  {
    final List<String> roles = activeRoles;

    return allergiesCtrl.text.trim().isNotEmpty ||
        medicationsCtrl.text.trim().isNotEmpty ||
        (isCreation && roles.contains('STUDENTE') && certificationValues.isNotEmpty) ||
        (!roles.contains('PSICOLOGO') && hasPsychologicalSupport);
  }

  // No longer enrolled: only personal/contact details show; requiring more blocks saving.
  bool get isPersonalDataOnly
  {
    final PersonItem? person = this.person;

    return person != null && !person.isEnrolled && !reEnrolling && !firstEnrolment;
  }

  // Only a paid collaboration has an hourly rate; the wizard neither asks nor sends one otherwise.
  bool get isPaidCollaboration =>
      kCollaborationTypes[collaborationTypeValue] == 'PAID';

  // Payment is asked only of someone actually enrolled, and what is not asked cannot be required.
  bool get asksPayment => !isOnlyParentNotMember && !isPersonalDataOnly;

  // The method goes with this year's fees, paid or owed (the enrolment form prints it): asked at creation and
  // re-enrolment of whoever is enrolled this year, never in an edit.
  bool get asksPaymentStep => asksPayment && (isCreation || reEnrolling || firstEnrolment) && isEnrolledByRows;

  // A re-enrolling pupil's tariff change already waiting to start: it stays, and none is asked.
  StudentPaymentsItem? paymentsOnFile;

  StudentTariffItem? get keptTariff =>
      reEnrolling && paymentsOnFile?.queued == QueuedPayment.change ? paymentsOnFile?.queuedTariff : null;

  // A member on file taking the pupil's role: the tariff is asked there and then, the rest lives in «Pagamenti».
  bool get becomesPupil =>
      !reEnrolling &&
      asksPayment &&
      activeRoles.contains('STUDENTE') &&
      (person?.roles.every((role) => role.toUpperCase() != 'STUDENTE') ?? false);

  // Asked once a school year says the level, only of someone becoming a pupil enrolled this year.
  bool get asksTariff =>
      (asksPaymentStep || becomesPupil) &&
      activeRoles.contains('STUDENTE') &&
      isEnrolledByRows &&
      levelTariffs != null &&
      keptTariff == null;

  // The payment step also shows for the tariff alone.
  bool get showsPaymentStep => asksPaymentStep || asksTariff;

  // Paid at creation: a package or this month's fee; an hourly tariff has nothing to pay first.
  bool get asksFirstPayment =>
      (isCreation || reEnrolling || firstEnrolment) &&
      asksTariff &&
      tariffKindValue != null &&
      tariffKindValue != kHourlyTariff;

  // Enrolling this year means paying its membership and insurance fees there and then.
  bool get asksFees =>
      (isCreation || reEnrolling || firstEnrolment) && asksPaymentStep && isEnrolledByRows && standardTariffs != null;

  // The newest typed year, the one the fees are for.
  int? get feesYear
  {
    if (reEnrolling || firstEnrolment)
    {
      return int.tryParse(reEnrollYearCtrl.text);
    }

    final Iterable<int> years = membershipRows
        .map((row) => int.tryParse(row.yearCtrl.text.trim()))
        .whereType<int>();

    return years.isEmpty ? null : years.reduce((a, b) => a > b ? a : b);
  }

  // Null when no fee is asked, or one of the amounts is not a number yet.
  Map<String, dynamic>? get feesPayload
  {
    if (!asksFees)
    {
      return null;
    }

    final int? membership = parseAmountCents(membershipFeeCtrl.text);
    final int? insurance = parseAmountCents(insuranceFeeCtrl.text);

    if (membership == null || insurance == null)
    {
      return null;
    }

    return {
      'membership': {'amount_cents': membership, if (!membershipFeePaid) 'paid': false},
      'insurance': {'amount_cents': insurance, if (!insuranceFeePaid) 'paid': false},
    };
  }

  // What enrolling pays now, in the order a part payment covers it: the fees, then the package or this month's fee.
  // Null while an amount is not a number.
  List<({String words, int cents})>? get enrolmentItems
  {
    final List<({String words, int cents})> items = [];

    if (asksFees)
    {
      final int? membership = parseAmountCents(membershipFeeCtrl.text);
      final int? insurance = parseAmountCents(insuranceFeeCtrl.text);

      if (membership == null || insurance == null)
      {
        return null;
      }

      if (membershipFeePaid)
      {
        items.add((words: feeItemWords('MEMBERSHIP_FEE', feesYear), cents: membership));
      }

      if (insuranceFeePaid)
      {
        items.add((words: feeItemWords('INSURANCE_FEE', feesYear), cents: insurance));
      }
    }

    if (asksFirstPayment && firstPaymentPaid)
    {
      final int? cents = parseAmountCents(tariffAmountCtrl(tariffKindValue!).text);

      if (cents == null)
      {
        return null;
      }

      items.add((words: firstPaymentWords(package: tariffKindValue == kPackageTariff, month: romeNow()), cents: cents));
    }

    return items;
  }

  // Null while an amount is not a number.
  int? get enrolmentTotal => enrolmentItems?.fold<int>(0, (sum, item) => sum + item.cents);

  // The fees are paid whole with the enrolment: only a package or this month's fee paid with them may be paid in
  // part.
  bool get asksPartialPayment =>
      (isCreation || reEnrolling || firstEnrolment) && asksPaymentStep && asksFirstPayment && firstPaymentPaid;

  // What the money of a part payment must at least cover: the fees paid now.
  int get enrolmentFeesCents => asksFees
      ? (membershipFeePaid ? parseAmountCents(membershipFeeCtrl.text) ?? 0 : 0) +
          (insuranceFeePaid ? parseAmountCents(insuranceFeeCtrl.text) ?? 0 : 0)
      : 0;

  // The money received in a part payment; null when whole, or not one.
  int? get paidCentsPayload
  {
    if (!asksPartialPayment || !partialPaid)
    {
      return null;
    }

    final int? paid = parseAmountCents(paidNowCtrl.text);

    return paid == null || paid == enrolmentTotal ? null : paid;
  }

  // The standard fees are written in once, when the card first shows them.
  void syncFeeDefaults()
  {
    final AnnualFeesItem? fees = standardTariffs?.fees;

    if (fees == null || _feeDefaultsSet)
    {
      return;
    }

    _feeDefaultsSet = true;
    membershipFeeCtrl.text = formatAmount(fees.membershipCents);
    insuranceFeeCtrl.text = formatAmount(fees.insuranceCents);
  }

  // Null while the figures are the standard ones of the level, or not numbers yet.
  ({int cents, int? hours})? get tariffStandardFigures
  {
    final StandardTariffItem? standard = levelTariffs;
    final String? kind = kTariffKinds[tariffKindValue];

    if (standard == null || kind == null)
    {
      return null;
    }

    final int? cents = parseAmountCents(tariffAmountCtrl(tariffKindValue!).text);
    final int? hours = int.tryParse(tariffPackageHoursCtrl.text.trim());
    final int? standardCents = standard.centsOf(kind);

    if (cents == null || standardCents == null)
    {
      return null;
    }

    final bool same = cents == standardCents && (kind != 'PACKAGE' || hours == standard.packageHours);

    return same ? null : (cents: standardCents, hours: kind == 'PACKAGE' ? standard.packageHours : null);
  }

  // The association's tariffs: null until loaded, or when they could not be.
  StandardTariffsItem? standardTariffs;

  StandardTariffItem? get levelTariffs => standardTariffs?.of(currentSchoolLevel);

  // Same rule as the register, on the typed rows: newest unrevoked one inside its renewal window.
  bool get isEnrolledByRows
  {
    if (reEnrolling || firstEnrolment)
    {
      return true;
    }

    MembershipRowData? latest;
    int? latestYear;

    for (final row in membershipRows)
    {
      final int? year = int.tryParse(row.yearCtrl.text.trim());

      if (year != null && (latestYear == null || year > latestYear))
      {
        latestYear = year;
        latest = row;
      }
    }

    if (latest == null ||
        latestYear == null ||
        latest.revocation != MembershipItem.revocationNone)
    {
      return false;
    }

    // The wizard writes 31 December and the standard window on every row.
    return MembershipItem.isWithinRenewalWindow(
      DateTime(latestYear, 12, 31),
      MembershipItem.defaultRenewalPeriodDays,
    );
  }

  // Null when no tariff is asked, or one of its figures is not a number yet.
  Map<String, dynamic>? get tariffPayload
  {
    final String? kind = kTariffKinds[tariffKindValue];

    if (!asksTariff || kind == null)
    {
      return null;
    }

    final int? cents = parseAmountCents(tariffAmountCtrl(tariffKindValue!).text);
    final int? hours = int.tryParse(tariffPackageHoursCtrl.text.trim());

    if (cents == null || (kind == 'PACKAGE' && hours == null))
    {
      return null;
    }

    return {
      'kind': kind,
      'amount_cents': cents,
      'package_hours': kind == 'PACKAGE' ? hours : null,
      if (asksFirstPayment) 'paid': firstPaymentPaid,
    };
  }

  TextEditingController tariffAmountCtrl(String choice)
  {
    return switch (kTariffKinds[choice])
    {
      'HOURLY' => tariffHourlyCtrl,
      'PACKAGE' => tariffPackageCostCtrl,
      _ => tariffMonthlyCtrl,
    };
  }

  // Writes the level's figures in whenever the level changes; a kind turned off cannot stay chosen.
  void syncTariffDefaults()
  {
    final String? level = currentSchoolLevel;
    final StandardTariffItem? defaults = levelTariffs;

    if (defaults == null || level == _tariffDefaultsLevel)
    {
      return;
    }

    _tariffDefaultsLevel = level;

    String text(int? cents) => cents == null ? '' : formatAmount(cents);

    tariffHourlyCtrl.text = text(defaults.hourlyCents);
    tariffPackageHoursCtrl.text = defaults.packageHours?.toString() ?? '';
    tariffPackageCostCtrl.text = text(defaults.packageCents);
    tariffMonthlyCtrl.text = text(defaults.monthlyCents);

    final List<String> enabled = [
      for (final String choice in kTariffChoices)
        if (defaults.enabled(kTariffKinds[choice]!)) choice,
    ];

    if (enabled.length == 1)
    {
      tariffKindValue = enabled.single;
    }
    else if (!enabled.contains(tariffKindValue))
    {
      tariffKindValue = null;
    }
  }

  // Drives the "Aiuto Compiti" rate: this year's level if recorded, else the latest earlier one.
  String? get currentSchoolLevel
  {
    final int current = currentSchoolYearStart();

    String? fallbackLevel;
    int? fallbackYear;

    for (final row in schoolRows)
    {
      final int? year = int.tryParse(row.yearCtrl.text.trim());
      final String? level = row.program?.level;

      if (year == null || level == null)
      {
        continue;
      }

      if (year == current)
      {
        return level;
      }

      if (year < current && (fallbackYear == null || year > fallbackYear))
      {
        fallbackYear = year;
        fallbackLevel = level;
      }
    }

    return fallbackLevel;
  }

  // 0 = involved in the activities, 1 = member only, -1 = unanswered.
  int involvementType = -1;

  // Whether the parent joins as well; null until answered.
  bool? parentIsMember;

  bool wasMember = false;

  final Set<String> selectedRoles = {};

  Uint8List? fotoProfilo;

  final TextEditingController firstNameCtrl = TextEditingController();
  final TextEditingController lastNameCtrl = TextEditingController();
  String? genderValue;
  final TextEditingController cfCtrl = TextEditingController();
  final TextEditingController birthDateCtrl = TextEditingController();
  final TextEditingController birthCityCtrl = TextEditingController();
  final TextEditingController birthProvinceCtrl = TextEditingController();
  final TextEditingController birthNationCtrl = TextEditingController();

  // Creation only: abroad fixes the province to EE and frees the city.
  bool bornAbroad = false;

  final TextEditingController streetTypeCtrl = TextEditingController();
  final TextEditingController streetNameCtrl = TextEditingController();
  final TextEditingController streetNumberCtrl = TextEditingController();
  final TextEditingController residenceCityCtrl = TextEditingController();
  final TextEditingController residenceProvinceCtrl = TextEditingController();
  final TextEditingController postalCodeCtrl = TextEditingController();

  bool copiesResidence = false;
  ResidenceOffer? _residenceBeforeCopy;

  final TextEditingController emailCtrl = TextEditingController();
  final TextEditingController phoneCtrl = TextEditingController();

  final List<MembershipRowData> membershipRows = [];
  final List<SchoolEnrollmentRowData> schoolRows = [];

  final TextEditingController certificateExpirationCtrl = TextEditingController();
  final TextEditingController ibanCtrl = TextEditingController();
  final TextEditingController grossCompensationCtrl = TextEditingController();
  String? collaborationTypeValue;
  String? adminRoleValue;
  final TextEditingController otherAdminRoleCtrl = TextEditingController();
  final TextEditingController studiScolasticiCtrl = TextEditingController();
  final TextEditingController studiUniversitariCtrl = TextEditingController();

  // True hides university studies instead of clearing them.
  bool isHighSchoolStudent = false;

  bool uscitaAnticipata = false;

  // False means the authorisation lasts as long as the membership, with both dates left empty.
  bool uscitaAnticipataPeriodoLimitato = false;
  final TextEditingController uscitaAnticipataDalCtrl = TextEditingController();
  final TextEditingController uscitaAnticipataAlCtrl = TextEditingController();

  // The paper form has room for two lines, and so has the register.
  static const int maxEarlyExitRows = 2;
  final List<EarlyExitRowData> earlyExitRows = [];

  String? paymentMethodValue;

  String? tariffKindValue;
  final TextEditingController tariffHourlyCtrl = TextEditingController();
  final TextEditingController tariffPackageHoursCtrl = TextEditingController();
  final TextEditingController tariffPackageCostCtrl = TextEditingController();
  final TextEditingController tariffMonthlyCtrl = TextEditingController();
  String? _tariffDefaultsLevel;
  // The first package or month, paid with the enrolment.
  bool firstPaymentPaid = true;

  final TextEditingController membershipFeeCtrl = TextEditingController();
  final TextEditingController insuranceFeeCtrl = TextEditingController();
  bool _feeDefaultsSet = false;

  // A part payment of what enrolling pays: the fees first, then the package or this month's fee.
  bool partialPaid = false;
  final TextEditingController paidNowCtrl = TextEditingController();

  final TextEditingController otherPaymentMethodCtrl = TextEditingController();

  // Certification labels, asked on creation only; empty means none held.
  final Set<String> certificationValues = {};
  final TextEditingController otherCertificationCtrl = TextEditingController();
  // Required for a DSA certification; the server rejects it without this.
  final TextEditingController dsaCertificationCtrl = TextEditingController();

  final TextEditingController emergencyContactNameCtrl = TextEditingController();
  final TextEditingController emergencyContactPhoneCtrl = TextEditingController();
  final TextEditingController allergiesCtrl = TextEditingController();
  final TextEditingController medicationsCtrl = TextEditingController();

  bool statuteAcknowledged = false;
  bool regulationAcknowledged = false;
  bool videoSurveillanceAcknowledged = false;
  bool specialCategoryDataConsentValue = false;
  bool newsletterConsentValue = false;
  bool founderValue = false;

  bool hasPsychologicalSupport = false;
  final TextEditingController psychologicalSupportStartDateCtrl = TextEditingController();
  bool psychMeetingsAcknowledgedValue = false;

  String? courseTypeValue;

  // People created inside this dialog; they must reach the server first.
  final List<Map<String, dynamic>> pendingPeople = [];

  // Held by the dialog that opened this one: not on the server yet, but taken.
  final Set<String> reservedTaxCodes = {};

  final Map<String, ParentalRelationshipDraft> selectedParents = {};
  final Map<String, ParentalRelationshipDraft> selectedMinors = {};

  final Map<int, bool> subjectToggles = {};
  final Map<int, Set<int>> selectedProgramsForSubject = {};

  final Set<String> selectedServices = {};

  List<SchoolItem> allSchools = [];
  List<StudyProgramItem> allPrograms = [];
  List<AssociationSubjectItem> allSubjects = [];
  List<ServiceItem> allServices = [];
  List<CourseItem> allCourses = [];
  List<PersonItem> allPeople = [];
  List<PersonItem> allAdults = [];
  List<PersonItem> allMinors = [];

  final Map<int, List<StudyProgramItem>> programsBySubjectId = {};

  PersonEditForm._(this.person);

  factory PersonEditForm.fromPerson(PersonItem person)
  {
    final PersonEditForm form = PersonEditForm._(person);
    form._loadExisting();

    return form;
  }

  // The year in course for someone on file: asked like at creation, method included.
  // ISCRIVI: the edit of someone who is no member yet, roles included, who joins with the year in course, the
  // member's consents and the year's fees.
  factory PersonEditForm.enrollment(PersonItem person)
  {
    final PersonEditForm form = PersonEditForm.fromPerson(person);
    form.firstEnrolment = true;
    form.parentIsMember = true;
    form.paymentMethodValue = null;
    form.otherPaymentMethodCtrl.clear();
    form.reEnrollYearCtrl.text = romeNow().year.toString();
    form.reEnrollStartCtrl.text = DateFormat('dd/MM').format(romeNow());

    return form;
  }

  factory PersonEditForm.reEnrollment(PersonItem person)
  {
    final PersonEditForm form = PersonEditForm._(person);
    form._loadExisting();
    form.reEnrolling = true;
    form.paymentMethodValue = null;
    form.otherPaymentMethodCtrl.clear();
    form.reEnrollYearCtrl.text = romeNow().year.toString();
    form.reEnrollStartCtrl.text = DateFormat('dd/MM').format(romeNow());

    return form;
  }

  // Set by PersonEditForm.reEnrollment.
  bool reEnrolling = false;

  // Set by PersonEditForm.enrollment: someone on file who is no member yet joins.
  bool firstEnrolment = false;

  // An edit cannot make a member of someone who is none: ISCRIVI does.
  bool get joinsOnlyThroughEnrol =>
      !isCreation &&
      !reEnrolling &&
      !firstEnrolment &&
      !(person?.roles.any((role) => role.toUpperCase() == 'ASSOCIATO') ?? false);

  // RINNOVA ISCRIZIONE in January, the year before still in its window: the fees may stay owed.
  bool get januaryRenewal =>
      reEnrolling && !firstEnrolment && romeNow().month == DateTime.january && (person?.isEnrolled ?? false);

  // Paid now unless left owed in January's renewal.
  bool membershipFeePaid = true;
  bool insuranceFeePaid = true;

  final TextEditingController reEnrollYearCtrl = TextEditingController();
  final TextEditingController reEnrollStartCtrl = TextEditingController();

  // A pupil without the school year in course on file adds it first: the tariff
  // follows its level. Read on the record, so the step stays once it is added.
  bool get asksSchoolYear =>
      reEnrolling &&
      activeRoles.contains('STUDENTE') &&
      !(person?.schoolEnrollments?.any((row) => row.startYear == currentSchoolYearStart()) ?? false);

  Map<String, dynamic> get reEnrollmentPayload
  {
    final List<String> parts = reEnrollStartCtrl.text.trim().split('/');
    final String? method = kPaymentMethods[paymentMethodValue];

    return {
      'start_date': '${reEnrollYearCtrl.text}-${parts[1]}-${parts[0]}',
      'payment_method': method,
      'payment_method_other': method == 'OTHER' ? otherPaymentMethodCtrl.text.trim() : null,
      'fees': feesPayload,
      if (activeRoles.contains('STUDENTE')) 'tariff': tariffPayload,
      if (asksSchoolYear) 'school_enrollments': schoolEnrollmentsPayload,
      'paid_cents': paidCentsPayload,
    };
  }


  List<Map<String, dynamic>> get schoolEnrollmentsPayload => schoolRows
      .map((row) => {
            'start_year': int.parse(row.yearCtrl.text.trim()),
            'school_id': row.school?.id,
            'homeschooling': row.homeschooling,
            'study_program_id': row.program!.id,
            'grade': romanToNumeric(row.grade!),
          })
      .toList();

  factory PersonEditForm.blank({
    Set<String> roles = const {},
    int involvement = -1,
    Set<String> reservedTaxCodes = const {},
  })
  {
    final PersonEditForm form = PersonEditForm._(null);
    final DateTime now = romeNow();

    form.involvementType = involvement;
    form.selectedRoles.addAll(roles);
    form.reservedTaxCodes.addAll(reservedTaxCodes);
    form.setBornAbroad(false);

    form.membershipRows.add(MembershipRowData.empty(
      year: now.year.toString(),
      date: DateFormat('dd/MM').format(now),
    ));

    return form;
  }

  void setBornAbroad(bool value)
  {
    bornAbroad = value;
    birthProvinceCtrl.text = value ? kBornAbroadProvince : '';
    birthNationCtrl.text = value ? '' : kBornInItalyNation;
  }

  void _loadExisting()
  {
    final PersonItem person = this.person!;

    firstNameCtrl.text = person.firstName;
    lastNameCtrl.text = person.lastName;
    genderValue = person.gender;
    cfCtrl.text = person.fiscalCode;

    if (person.birthDate != null)
    {
      birthDateCtrl.text = DateFormat('dd/MM/yyyy').format(person.birthDate!);
    }

    birthCityCtrl.text = person.birthCity ?? '';
    birthProvinceCtrl.text = person.birthProvince ?? '';
    birthNationCtrl.text = person.birthNation ?? '';
    bornAbroad = person.birthProvince == kBornAbroadProvince;

    streetTypeCtrl.text = person.residenceType ?? '';
    streetNameCtrl.text = person.address ?? '';
    streetNumberCtrl.text = person.addressNumber ?? '';
    residenceCityCtrl.text = person.city ?? '';
    residenceProvinceCtrl.text = person.province ?? '';
    postalCodeCtrl.text = person.zipCode ?? '';

    emailCtrl.text = person.email ?? '';
    phoneCtrl.text = formatPhoneNumber(person.phoneNumber);

    final Set<String> roles = person.roles.map((role) => role.toUpperCase()).toSet();
    selectedRoles
      ..clear()
      ..addAll(roles);

    wasMember = roles.contains('ASSOCIATO') || roles.any((role) => role != 'GENITORE');
    involvementType = roles.length == 1 && roles.contains('ASSOCIATO') ? 1 : 0;
    parentIsMember = roles.contains('GENITORE') && roles.contains('ASSOCIATO');

    // MembershipItem carries no id; the server rebuilds the whole list.
    for (final membership in person.memberships ?? const [])
    {
      membershipRows.add(MembershipRowData.empty(
        year: membership.year.toString(),
        date: DateFormat('dd/MM').format(membership.startDate),
        revocation: membership.revocation,
        locked: membership.locked,
        latestStart: membership.latestStart,
      ));
    }

    if (membershipRows.isEmpty)
    {
      final DateTime now = romeNow();
      membershipRows.add(MembershipRowData.empty(
        year: now.year.toString(),
        date: DateFormat('dd/MM').format(now),
      ));
    }

    certificateExpirationCtrl.text = person.medicalCertificateExpiration != null
        ? DateFormat('dd/MM/yyyy').format(person.medicalCertificateExpiration!)
        : '';
    courseTypeValue = person.courseType;
    ibanCtrl.text = person.iban ?? '';
    grossCompensationCtrl.text = formatAmountText(person.grossCompensation) ?? '';

    collaborationTypeValue =
        labelForServerValue(kCollaborationTypes, person.collaborationType);

    final String? adminRole = person.adminRole;

    if (adminRole != null)
    {
      adminRoleValue = labelForServerValue(kAdminRoles, adminRole) ?? labelOfCode(kAdminRoles, 'OTHER');

      if (kAdminRoles[adminRoleValue] == 'OTHER')
      {
        otherAdminRoleCtrl.text = person.adminOtherRole ?? adminRole;
      }
    }

    isHighSchoolStudent = person.isHighSchoolStudent ?? false;
    studiScolasticiCtrl.text = person.schoolEducation ?? '';
    studiUniversitariCtrl.text = person.universityEducation ?? '';

    if (person.earlyExit != null)
    {
      uscitaAnticipata = person.earlyExit!;
    }

    if (person.earlyExitStartDate != null && person.earlyExitEndDate != null)
    {
      uscitaAnticipataPeriodoLimitato = true;
      uscitaAnticipataDalCtrl.text =
          DateFormat('dd/MM/yyyy').format(person.earlyExitStartDate!);
      uscitaAnticipataAlCtrl.text =
          DateFormat('dd/MM/yyyy').format(person.earlyExitEndDate!);
    }

    for (final schedule in person.earlyExitSchedules ?? const <EarlyExitScheduleItem>[])
    {
      earlyExitRows.add(EarlyExitRowData.empty(
        weekdays: schedule.weekdays.toSet(),
        time: formatTimeOfDayShort(schedule.exitTime),
        reason: schedule.reason,
      ));
    }

    specialCategoryDataConsentValue = person.specialCategoryDataConsent ?? false;
    newsletterConsentValue = person.newsletterConsent ?? false;
    founderValue = person.founder ?? false;

    emergencyContactNameCtrl.text = person.emergencyContactName ?? '';
    emergencyContactPhoneCtrl.text = formatPhoneNumber(person.emergencyContactPhone);
    allergiesCtrl.text = person.allergiesNotes ?? '';
    medicationsCtrl.text = person.medicationsNotes ?? '';

    for (final parent in person.parents ?? const [])
    {
      selectedParents[parent.fiscalCode] = ParentalRelationshipDraft(
        taxCode: parent.fiscalCode,
        authorizedPickup: parent.authorizedPickup,
        restrictionReason: parent.pickupRestrictionReason,
      );
    }

    for (final child in person.children ?? const [])
    {
      selectedMinors[child.fiscalCode] = ParentalRelationshipDraft(
        taxCode: child.fiscalCode,
        authorizedPickup: child.authorizedPickup,
        restrictionReason: child.pickupRestrictionReason,
      );
    }

    for (final competence in person.teacherSubjects ?? const <TeacherSubjectItem>[])
    {
      subjectToggles[competence.subjectId] = true;
      selectedProgramsForSubject[competence.subjectId] = competence.studyProgramIds.toSet();
    }

    selectedServices.addAll(person.teacherServices ?? const <String>[]);
  }

  void applyCatalogues({
    required List<StudyProgramItem> programs,
    required List<SchoolItem> schools,
    required List<AssociationSubjectItem> subjects,
    required List<ServiceItem> services,
    required List<CourseItem> courses,
    required List<PersonItem> people,
  })
  {
    allPrograms = programs;
    allSchools = schools;
    allSubjects = subjects;
    allServices = services;
    allCourses = courses;
    allPeople = people;

    // Past creation, a teacher's parents change from the teacher's record only.
    allMinors = people
        .where((candidate) =>
            ((candidate.age != null && candidate.age! < 18) ||
                (person?.children?.any((child) => child.fiscalCode == candidate.fiscalCode) ??
                    false)) &&
            (person == null || !candidate.isTeacherOnly) &&
            candidate.fiscalCode != person?.fiscalCode)
        .toList();

    allAdults = people
        .where((candidate) =>
            (candidate.age == null || candidate.age! >= 18) &&
            candidate.roles.any((role) => role.toUpperCase() == 'GENITORE') &&
            candidate.fiscalCode != person?.fiscalCode)
        .toList();

    programsBySubjectId.clear();

    for (final subject in allSubjects)
    {
      programsBySubjectId[subject.id] = _findProgramsFor(subject);
    }

    if (schoolRows.isEmpty &&
        (person?.roles.any((role) => role.toUpperCase() == 'STUDENTE') ?? false))
    {
      _hydrateSchoolRows();
    }
  }

  void _hydrateSchoolRows()
  {
    final PersonItem person = this.person!;
    final List<SchoolEnrollmentItem> enrollments = person.schoolEnrollments ?? [];

    if (enrollments.isNotEmpty)
    {
      final List<SchoolEnrollmentItem> sorted = List<SchoolEnrollmentItem>.from(enrollments)
        ..sort((a, b) => b.startYear.compareTo(a.startYear));

      for (final enrollment in sorted)
      {
        final SchoolItem? school =
            allSchools.where((item) => item.id == enrollment.schoolId).firstOrNull;
        final StudyProgramItem? program =
            allPrograms.where((item) => item.id == enrollment.studyProgramId).firstOrNull;

        schoolRows.add(SchoolEnrollmentRowData.empty(
          year: enrollment.startYear.toString(),
          school: school,
          homeschooling: enrollment.homeschooling,
          program: program,
          grade: program == null ? null : _gradeLabel(enrollment.grade),
        ));
      }

      return;
    }

    SchoolItem? matchedSchool;
    StudyProgramItem? matchedProgram;

    // School names are not unique; with multiple matches the field is left empty.
    final List<SchoolItem> byName =
        allSchools.where((school) => school.name == person.schoolName).toList();

    if (byName.length == 1)
    {
      matchedSchool = byName.first;
    }

    matchedProgram =
        allPrograms.where((program) => program.fullName == person.studyProgram).firstOrNull;

    schoolRows.add(SchoolEnrollmentRowData.empty(
      year: person.enrollmentYear ?? currentSchoolYearStart().toString(),
      school: matchedSchool,
      program: matchedProgram,
      grade: person.schoolClass,
    ));
  }

  String? _gradeLabel(int grade)
  {
    for (final entry in kGradeNumbers.entries)
    {
      if (entry.value == grade)
      {
        return entry.key;
      }
    }

    return null;
  }

  List<StudyProgramItem> _findProgramsFor(AssociationSubjectItem subject)
  {
    return allPrograms
        .where((program) => program.ministrySubjects.any(
              (ministry) => ministry.associationSubjects.any((assoc) => assoc.id == subject.id),
            ))
        .toList();
  }

  List<StudyProgramItem> programsFor(int subjectId) =>
      programsBySubjectId[subjectId] ?? const [];

  bool get isTeacherOnly =>
      selectedRoles.contains('DOCENTE') && !selectedRoles.contains('STUDENTE');

  bool get isMinor
  {
    if (!isValidDate(birthDateCtrl.text))
    {
      return false;
    }

    final List<String> parts = birthDateCtrl.text.split('/');
    final DateTime birth =
        DateTime(int.parse(parts[2]), int.parse(parts[1]), int.parse(parts[0]));
    final DateTime now = romeNow();

    int age = now.year - birth.year;

    if (now.month < birth.month || (now.month == birth.month && now.day < birth.day))
    {
      age--;
    }

    return age < 18;
  }

  List<String> get activeRoles => selectedRoles.where((role) => role != 'ASSOCIATO').toList();

  bool get isOnlyParentNotMember =>
      activeRoles.length == 1 &&
      activeRoles.contains('GENITORE') &&
      parentIsMember != true;

  static const Set<String> _collaboratingRoles = {'DOCENTE', 'AMMINISTRATORE', 'PSICOLOGO'};

  // A role with a history stays (the server refuses otherwise); with receipts,
  // the last collaborating role too.
  bool isRoleKept(String roleId)
  {
    final PersonItem? person = this.person;

    if (person == null || !selectedRoles.contains(roleId))
    {
      return false;
    }

    if (person.keptRoles.contains(roleId))
    {
      return true;
    }

    return person.keepsStaff &&
        _collaboratingRoles.contains(roleId) &&
        selectedRoles.where(_collaboratingRoles.contains).length == 1;
  }

  // «Solo socio» would take every role away.
  bool get keepsSomeRole => (person?.keptRoles.isNotEmpty ?? false) || (person?.keepsStaff ?? false);

  // ISCRIVI of a parent: the parent's role stays, so neither «Solo socio» nor taking it off.
  bool get keepsParentRole =>
      firstEnrolment && (person?.roles.any((role) => role.toUpperCase() == 'GENITORE') ?? false);

  // Paid periods keep the person a member: a parent cannot stop being one.
  bool get keepsMembership => person?.memberships?.any((membership) => membership.locked) ?? false;

  // President, vice president and treasurer cannot be paid.
  bool get collaborationForcedUnpaid
  {
    return selectedRoles.contains('AMMINISTRATORE') &&
        const {'PRESIDENT', 'VICE_PRESIDENT', 'TREASURER'}.contains(kAdminRoles[adminRoleValue]);
  }

  String? get _savedCollaboration => labelForServerValue(kCollaborationTypes, person?.collaborationType);

  static bool _hasCompensi(String role) => const {'AMMINISTRATORE', 'DOCENTE'}.contains(role.toUpperCase());

  // Saved with the Compensi tab and keeping it: their IBAN changes there.
  bool get ibanInCompensi
  {
    final PersonItem? person = this.person;

    return person != null && selectedRoles.any(_hasCompensi) && person.roles.any(_hasCompensi);
  }

  // So do type and rate, month by month. Asked here only when the record has to settle them:
  // someone without the tab yet, or someone a role makes or stops making unpaid.
  bool get collaborationInCompensi
  {
    if (!ibanInCompensi || collaborationForcedUnpaid)
    {
      return false;
    }

    final String? saved = _savedCollaboration;

    return saved != null && kCollaborationTypes[saved] != 'UNPAID';
  }

  void syncCollaborationWithAdminRole()
  {
    if (collaborationForcedUnpaid)
    {
      collaborationTypeValue = labelOfCode(kCollaborationTypes, 'UNPAID');
    }
    else if (kCollaborationTypes[collaborationTypeValue] == 'UNPAID')
    {
      collaborationTypeValue = collaborationInCompensi ? _savedCollaboration : null;
    }
  }

  bool get asksAssociationQuestion =>
      involvementType == 0 &&
      activeRoles.length == 1 &&
      activeRoles.contains('GENITORE') &&
      !wasMember &&
      !firstEnrolment;

  // Must be called on every role change; a question never shown counts as yes.
  void normaliseAssociationAnswer()
  {
    if (involvementType != 0)
    {
      return;
    }

    if (!asksAssociationQuestion)
    {
      parentIsMember = true;
    }
    else if (isCreation)
    {
      parentIsMember = null;
    }
  }

  void chooseInvolvement(int type)
  {
    involvementType = type;

    if (type == 1)
    {
      selectedRoles.clear();
    }

    normaliseAssociationAnswer();
  }

  void toggleRole(String roleId, bool selected)
  {
    if (selected)
    {
      selectedRoles.add(roleId);
    }
    else
    {
      selectedRoles.remove(roleId);
    }

    normaliseAssociationAnswer();
    syncCollaborationWithAdminRole();
  }

  ResidenceOffer residenceOffer({String label = ''}) => ResidenceOffer(
        label: label,
        streetTypeValue: streetTypeCtrl.text,
        addressValue: streetNameCtrl.text,
        streetNumberValue: streetNumberCtrl.text,
        cityValue: residenceCityCtrl.text,
        provinceCode: residenceProvinceCtrl.text,
        postalCodeValue: postalCodeCtrl.text,
      );

  void _writeResidence(ResidenceOffer residence)
  {
    streetTypeCtrl.text = residence.streetTypeValue;
    streetNameCtrl.text = residence.addressValue;
    streetNumberCtrl.text = residence.streetNumberValue;
    residenceCityCtrl.text = residence.cityValue;
    residenceProvinceCtrl.text = residence.provinceCode;
    postalCodeCtrl.text = residence.postalCodeValue;
  }

  void takeResidence(ResidenceOffer offered)
  {
    _residenceBeforeCopy = residenceOffer();
    _writeResidence(offered);
    copiesResidence = true;
  }

  void giveBackResidence()
  {
    final ResidenceOffer? before = _residenceBeforeCopy;

    if (before != null)
    {
      _writeResidence(before);
    }

    _residenceBeforeCopy = null;
    copiesResidence = false;
  }

  void residenceEditedByHand()
  {
    _residenceBeforeCopy = null;
    copiesResidence = false;
  }

  Map<String, dynamic> earlyExitPayload({required bool authorized})
  {
    final bool limited = authorized && uscitaAnticipataPeriodoLimitato;

    return {
      'early_exit_start_date':
          limited ? toIsoDate(uscitaAnticipataDalCtrl.text.trim()) : null,
      'early_exit_end_date':
          limited ? toIsoDate(uscitaAnticipataAlCtrl.text.trim()) : null,
      'early_exit_schedules': authorized
          ? [
              for (final row in earlyExitRows)
                if (!row.isBlank)
                  {
                    'weekdays': row.weekdays.toList()..sort(),
                    'exit_time': '${row.timeCtrl.text.trim()}:00',
                    'reason': row.reasonCtrl.text.trim(),
                  },
            ]
          : const <Map<String, dynamic>>[],
    };
  }

  static String? toIsoDate(String? itaDate)
  {
    if (itaDate == null || itaDate.isEmpty)
    {
      return null;
    }

    final List<String> parts = itaDate.split('/');

    if (parts.length != 3)
    {
      return null;
    }

    return '${parts[2]}-${parts[1]}-${parts[0]}';
  }

  static bool isValidDate(String dateStr)
  {
    try
    {
      final List<String> parts = dateStr.split('/');

      if (parts.length != 3)
      {
        return false;
      }

      final int day = int.parse(parts[0]);
      final int month = int.parse(parts[1]);
      final int year = int.parse(parts[2]);
      final DateTime date = DateTime(year, month, day);

      return date.year == year && date.month == month && date.day == day;
    }
    catch (_)
    {
      return false;
    }
  }

  static bool isValidDayMonthYear(String dayMonth, String yearStr)
  {
    try
    {
      final List<String> parts = dayMonth.split('/');

      if (parts.length != 2)
      {
        return false;
      }

      final int day = int.parse(parts[0]);
      final int month = int.parse(parts[1]);
      final int year = int.parse(yearStr);
      final DateTime date = DateTime(year, month, day);

      return date.year == year && date.month == month && date.day == day;
    }
    catch (_)
    {
      return false;
    }
  }

  static int romanToNumeric(String roman) => kGradeNumbers[roman] ?? 1;

  // `expected_updated_at` keys are omitted (not null) when unknown; absent keys are left untouched.
  Map<String, dynamic> buildPayload()
  {
    final Set<String> finalRolesSet = selectedRoles.where((role) => role != 'ASSOCIATO').toSet();

    if (involvementType == 1)
    {
      finalRolesSet
        ..clear()
        ..add('ASSOCIATO');
    }
    else if (finalRolesSet.any((role) => role != 'GENITORE') || parentIsMember == true)
    {
      finalRolesSet.add('ASSOCIATO');
    }

    final List<String> finalRoles = finalRolesSet.toList();
    final bool onlyParentNotMember =
        finalRoles.length == 1 &&
            finalRoles.contains('GENITORE') &&
            parentIsMember != true;

    final List<Map<String, dynamic>> membershipsData = [];

    // ISCRIVI: only the year in course, from the day it starts.
    if (!onlyParentNotMember && firstEnrolment)
    {
      final List<String> parts = reEnrollStartCtrl.text.trim().split('/');
      final String year = reEnrollYearCtrl.text;

      membershipsData.add({
        'year': int.parse(year),
        'start_date': '$year-${parts[1]}-${parts[0]}',
        'end_date': '$year-12-31',
        'renewal_period_days': MembershipItem.defaultRenewalPeriodDays,
        'revocation': MembershipItem.revocationNone,
      });
    }
    else if (!onlyParentNotMember)
    {
      for (final row in membershipRows)
      {
        final List<String> parts = row.dateCtrl.text.trim().split('/');
        final String year = row.yearCtrl.text.trim();

        membershipsData.add({
          'year': int.parse(year),
          'start_date': '$year-${parts[1]}-${parts[0]}',
          'end_date': '$year-12-31',
          'renewal_period_days': MembershipItem.defaultRenewalPeriodDays,
          // Keep the stored revocation: writing 'NO' would readmit expelled people.
          'revocation': row.revocation,
          if (row.id != null) 'id': row.id,
        });
      }
    }

    // Joining declarations are omitted entirely: absent keys keep their value.
    Map<String, dynamic>? memberData;

    if (!onlyParentNotMember && membershipsData.isNotEmpty)
    {
      final bool minor = isMinor;

      memberData = {
        'memberships': membershipsData,
        'emergency_contact_name': minor && emergencyContactNameCtrl.text.isNotEmpty
            ? emergencyContactNameCtrl.text.trim()
            : null,
        'emergency_contact_phone': minor && emergencyContactPhoneCtrl.text.isNotEmpty
            ? barePhoneNumber(emergencyContactPhoneCtrl.text)
            : null,
        'allergies_notes':
            minor && allergiesCtrl.text.isNotEmpty ? allergiesCtrl.text.trim() : null,
        'medications_notes':
            minor && medicationsCtrl.text.isNotEmpty ? medicationsCtrl.text.trim() : null,
        'special_category_data_consent': specialCategoryDataConsentValue,
        'newsletter_consent': newsletterConsentValue,
        'founder': founderValue,
        if (person?.memberUpdatedAt != null)
          'expected_updated_at': person!.memberUpdatedAt!.toIso8601String(),
        // ISCRIVI: the joining declarations and the way of paying the fees.
        if (firstEnrolment) ...{
          'statute_acknowledged': statuteAcknowledged,
          'regulation_acknowledged': regulationAcknowledged,
          'video_surveillance_acknowledged': videoSurveillanceAcknowledged,
          'payment_method': kPaymentMethods[paymentMethodValue],
          'payment_method_other':
              kPaymentMethods[paymentMethodValue] == 'OTHER' ? otherPaymentMethodCtrl.text.trim() : null,
        },
      };
    }

    Map<String, dynamic>? staffData;
    Map<String, dynamic>? adminData;
    Map<String, dynamic>? teacherData;
    Map<String, dynamic>? courseParticipantData;
    Map<String, dynamic>? studentData;

    final bool isStaff = finalRoles.contains('AMMINISTRATORE') ||
        finalRoles.contains('DOCENTE') ||
        finalRoles.contains('PSICOLOGO');

    if (isStaff)
    {
      staffData = {
        'collaboration_type':
            collaborationInCompensi ? null : kCollaborationTypes[collaborationTypeValue] ?? 'VOLUNTEER',
        if (!ibanInCompensi)
          'iban': ibanCtrl.text.isNotEmpty ? ibanCtrl.text.trim().toUpperCase() : null,
        'gross_compensation':
            isPaidCollaboration ? amountPayloadOf(grossCompensationCtrl.text) : null,
      };
    }

    if (finalRoles.contains('AMMINISTRATORE'))
    {
      final String adminRole = kAdminRoles[adminRoleValue] ?? 'OTHER';

      adminData = {
        'role': adminRole,
        'other_role': adminRole == 'OTHER' ? otherAdminRoleCtrl.text.trim() : null,
      };
    }

    if (finalRoles.contains('DOCENTE'))
    {
      teacherData = {
        'is_high_school_student': isHighSchoolStudent,
        'school_education':
            studiScolasticiCtrl.text.isNotEmpty ? studiScolasticiCtrl.text.trim() : null,
        // The server rejects university education for a high-school student.
        'university_education': !isHighSchoolStudent && studiUniversitariCtrl.text.isNotEmpty
            ? studiUniversitariCtrl.text.trim()
            : null,
        // Left out, the server keeps the subjects and services as they are.
        if (asksSubjects) ...{
          'competences': subjectToggles.entries
              .where((entry) => entry.value)
              .map((entry) => {
                    'subject_id': entry.key,
                    'study_program_ids': selectedProgramsForSubject[entry.key]?.toList() ?? [],
                  })
              .toList(),
          'service_names': selectedServices.toList(),
        },
        if (person?.teacherUpdatedAt != null)
          'expected_updated_at': person!.teacherUpdatedAt!.toIso8601String(),
      };
    }

    if (finalRoles.contains('CORSISTA'))
    {
      courseParticipantData = {
        'medical_certificate_expiration': certificateExpirationCtrl.text.isNotEmpty
            ? certificateExpirationCtrl.text.trim().split('/').reversed.join('-')
            : null,
        'course_type': courseTypeValue,
      };
    }

    // No certifications: an edit leaves them to the pupil's «Osservazioni».
    if (finalRoles.contains('STUDENTE'))
    {
      // Enrollments go in the same body: one transaction, one concurrency check.
      // Only a minor is authorised to leave early: an adult just leaves.
      final bool earlyExitAuthorized = isMinor && uscitaAnticipata;

      studentData = {
        'authorized_early_exit': earlyExitAuthorized,
        ...earlyExitPayload(authorized: earlyExitAuthorized),
        // Read by the server only for someone becoming a pupil.
        'tariff': tariffPayload,
        'school_enrollments': schoolEnrollmentsPayload,
        if (person?.studentUpdatedAt != null)
          'expected_updated_at': person!.studentUpdatedAt!.toIso8601String(),
      };
    }

    return {
      'general_data': {
        'first_name': firstNameCtrl.text.trim(),
        'last_name': lastNameCtrl.text.trim(),
        'tax_code': cfCtrl.text.trim().toUpperCase(),
        'gender': genderValue,
        'birth_date': toIsoDate(birthDateCtrl.text.trim()),
        'birth_city': birthCityCtrl.text.isNotEmpty ? birthCityCtrl.text.trim() : null,
        'birth_province': birthProvinceCtrl.text.trim().toUpperCase(),
        'birth_nation': birthNationCtrl.text.trim(),
        'residence_type': streetTypeCtrl.text.trim(),
        'residence_address': streetNameCtrl.text.trim(),
        'residence_street_number': streetNumberCtrl.text.trim(),
        'residence_city': residenceCityCtrl.text.trim(),
        'residence_province': residenceProvinceCtrl.text.trim().toUpperCase(),
        'postal_code': postalCodeCtrl.text.trim(),
        'email': emailCtrl.text.trim(),
        'phone': barePhoneNumber(phoneCtrl.text),
      },
      'roles': finalRoles,
      'member_data': memberData,
      'staff_data': staffData,
      'admin_data': adminData,
      'teacher_data': teacherData,
      'course_participant_data': courseParticipantData,
      'student_data': studentData,
      'relationships': {
        'minors_tax_codes': selectedMinors.values.map((draft) => draft.toJson()).toList(),
        'parents_tax_codes': selectedParents.values.map((draft) => draft.toJson()).toList(),
      },
      if (firstEnrolment)
        'joining': {
          'fees': feesPayload,
          'first_paid': asksFirstPayment && firstPaymentPaid,
          'paid_cents': paidCentsPayload,
        },
    };
  }

  // Unlike buildPayload: consents signed now, Roman-numeral grade, no expected_updated_at.
  Map<String, dynamic> buildCreatePayload()
  {
    final Set<String> finalRolesSet = selectedRoles.where((role) => role != 'ASSOCIATO').toSet();

    if (involvementType == 1)
    {
      finalRolesSet
        ..clear()
        ..add('ASSOCIATO');
    }
    else if (finalRolesSet.any((role) => role != 'GENITORE') || parentIsMember == true)
    {
      finalRolesSet.add('ASSOCIATO');
    }

    final List<String> finalRoles = finalRolesSet.toList();
    final bool onlyParentNotMember =
        finalRoles.length == 1 &&
            finalRoles.contains('GENITORE') &&
            parentIsMember != true;

    final List<Map<String, dynamic>> membershipsData = [];

    if (!onlyParentNotMember)
    {
      for (final row in membershipRows)
      {
        final List<String> parts = row.dateCtrl.text.trim().split('/');
        final String year = row.yearCtrl.text.trim();

        membershipsData.add({
          'year': int.parse(year),
          'start_date': '$year-${parts[1]}-${parts[0]}',
          'end_date': '$year-12-31',
          'renewal_period_days': MembershipItem.defaultRenewalPeriodDays,
          'revocation': 'NO',
        });
      }
    }

    Map<String, dynamic>? memberData;

    if (!onlyParentNotMember && membershipsData.isNotEmpty)
    {
      // A method picked before the rows said another year stays behind.
      final String? paymentMethod = asksPaymentStep ? kPaymentMethods[paymentMethodValue] : null;

      memberData = {
        'memberships': membershipsData,
        'fees': feesPayload,
        'paid_cents': paidCentsPayload,
        'payment_method': paymentMethod,
        'payment_method_other':
            paymentMethod == 'OTHER' ? otherPaymentMethodCtrl.text.trim() : null,
        'statute_acknowledged': statuteAcknowledged,
        'regulation_acknowledged': regulationAcknowledged,
        'video_surveillance_acknowledged': videoSurveillanceAcknowledged,
        'special_category_data_consent': specialCategoryDataConsentValue,
        'newsletter_consent': newsletterConsentValue,
        'founder': founderValue,
        'consents_signed_at': romeNow().toIso8601String().split('T').first,
        'emergency_contact_name': emergencyContactNameCtrl.text.isNotEmpty
            ? emergencyContactNameCtrl.text.trim()
            : null,
        'emergency_contact_phone': emergencyContactPhoneCtrl.text.isNotEmpty
            ? barePhoneNumber(emergencyContactPhoneCtrl.text)
            : null,
        'allergies_notes': allergiesCtrl.text.isNotEmpty ? allergiesCtrl.text.trim() : null,
        'medications_notes': medicationsCtrl.text.isNotEmpty ? medicationsCtrl.text.trim() : null,
      };
    }

    Map<String, dynamic>? staffData;
    Map<String, dynamic>? adminData;
    Map<String, dynamic>? teacherData;
    Map<String, dynamic>? courseParticipantData;
    Map<String, dynamic>? psychologicalSupportData;
    Map<String, dynamic>? studentData;

    final bool isStaff = finalRoles.contains('AMMINISTRATORE') ||
        finalRoles.contains('DOCENTE') ||
        finalRoles.contains('PSICOLOGO');

    if (isStaff)
    {
      staffData = {
        'collaboration_type':
            collaborationInCompensi ? null : kCollaborationTypes[collaborationTypeValue] ?? 'VOLUNTEER',
        if (!ibanInCompensi)
          'iban': ibanCtrl.text.isNotEmpty ? ibanCtrl.text.trim().toUpperCase() : null,
        'gross_compensation':
            isPaidCollaboration ? amountPayloadOf(grossCompensationCtrl.text) : null,
      };
    }

    if (finalRoles.contains('AMMINISTRATORE'))
    {
      final String adminRole = kAdminRoles[adminRoleValue] ?? 'OTHER';

      adminData = {
        'role': adminRole,
        'other_role': adminRole == 'OTHER' ? otherAdminRoleCtrl.text.trim() : null,
      };
    }

    if (finalRoles.contains('DOCENTE'))
    {
      teacherData = {
        'is_high_school_student': isHighSchoolStudent,
        'school_education':
            studiScolasticiCtrl.text.isNotEmpty ? studiScolasticiCtrl.text.trim() : null,
        'university_education': !isHighSchoolStudent && studiUniversitariCtrl.text.isNotEmpty
            ? studiUniversitariCtrl.text.trim()
            : null,
        'competences': subjectToggles.entries
            .where((entry) => entry.value)
            .map((entry) => {
                  'subject_id': entry.key,
                  'study_program_ids': selectedProgramsForSubject[entry.key]?.toList() ?? [],
                })
            .toList(),
        'service_names': selectedServices.toList(),
      };
    }

    if (finalRoles.contains('CORSISTA'))
    {
      courseParticipantData = {
        'medical_certificate_expiration': certificateExpirationCtrl.text.isNotEmpty
            ? certificateExpirationCtrl.text.trim().split('/').reversed.join('-')
            : null,
        'course_type': courseTypeValue,
      };
    }

    // Open to any member except psychologists themselves.
    if (!onlyParentNotMember &&
        !finalRoles.contains('PSICOLOGO') &&
        hasPsychologicalSupport)
    {
      psychologicalSupportData = {
        'start_date':
            psychologicalSupportStartDateCtrl.text.trim().split('/').reversed.join('-'),
      };
    }

    if (finalRoles.contains('STUDENTE'))
    {
      final List<String> certificationTypes = certificationValues
          .map((label) => kCertificationTypes[label])
          .whereType<String>()
          .toList();

      final bool earlyExitAuthorized = isMinor && uscitaAnticipata;

      studentData = {
        'authorized_early_exit': earlyExitAuthorized,
        ...earlyExitPayload(authorized: earlyExitAuthorized),
        'certification_types': certificationTypes,
        'certification_other_detail': certificationTypes.contains('OTHER')
            ? otherCertificationCtrl.text.trim()
            : null,
        'certification_dsa_detail': certificationTypes.contains('DSA')
            ? dsaCertificationCtrl.text.trim()
            : null,
        'mandatory_psych_meetings_acknowledged':
            certificationTypes.isNotEmpty ? psychMeetingsAcknowledgedValue : false,
        'tariff': tariffPayload,
        'school_enrollments': schoolRows
            .map((row) => {
                  'start_year': int.parse(row.yearCtrl.text.trim()),
                  'school_id': row.school?.id,
                  'homeschooling': row.homeschooling,
                  'study_program_id': row.program!.id,
                  'school_class': row.grade!,
                })
            .toList(),
      };
    }

    return {
      'general_data': {
        'first_name': firstNameCtrl.text.trim(),
        'last_name': lastNameCtrl.text.trim(),
        'tax_code': cfCtrl.text.trim().toUpperCase(),
        'gender': genderValue,
        'birth_date': toIsoDate(birthDateCtrl.text.trim()),
        'birth_city': birthCityCtrl.text.isNotEmpty ? birthCityCtrl.text.trim() : null,
        'birth_nation': birthNationCtrl.text.trim(),
        'birth_province': birthProvinceCtrl.text.trim().toUpperCase(),
        'residence_type': streetTypeCtrl.text.trim(),
        'residence_address': streetNameCtrl.text.trim(),
        'residence_street_number': streetNumberCtrl.text.trim(),
        'residence_city': residenceCityCtrl.text.trim(),
        'residence_province': residenceProvinceCtrl.text.trim().toUpperCase(),
        'postal_code': postalCodeCtrl.text.trim(),
        'email': emailCtrl.text.trim(),
        'phone': barePhoneNumber(phoneCtrl.text),
      },
      'roles': finalRoles,
      'member_data': memberData,
      'staff_data': staffData,
      'admin_data': adminData,
      'teacher_data': teacherData,
      'course_participant_data': courseParticipantData,
      'psychological_support_data': psychologicalSupportData,
      'student_data': studentData,
      'relationships': {
        'minors_tax_codes': selectedMinors.values.map((draft) => draft.toJson()).toList(),
        'parents_tax_codes': selectedParents.values.map((draft) => draft.toJson()).toList(),
      },
    };
  }

  static bool isFiscalCodeValid(String cf)
  {
    if (!RegExp(r'^[A-Z]{6}\d{2}[A-Z]\d{2}[A-Z]\d{3}[A-Z]$').hasMatch(cf))
    {
      return false;
    }

    const Map<String, int> odd = {
      '0': 1, '1': 0, '2': 5, '3': 7, '4': 9, '5': 13, '6': 15, '7': 17, '8': 19, '9': 21,
      'A': 1, 'B': 0, 'C': 5, 'D': 7, 'E': 9, 'F': 13, 'G': 15, 'H': 17, 'I': 19, 'J': 21,
      'K': 2, 'L': 4, 'M': 18, 'N': 20, 'O': 11, 'P': 3, 'Q': 6, 'R': 8, 'S': 12, 'T': 14,
      'U': 16, 'V': 10, 'W': 22, 'X': 25, 'Y': 24, 'Z': 23,
    };

    const Map<String, int> even = {
      '0': 0, '1': 1, '2': 2, '3': 3, '4': 4, '5': 5, '6': 6, '7': 7, '8': 8, '9': 9,
      'A': 0, 'B': 1, 'C': 2, 'D': 3, 'E': 4, 'F': 5, 'G': 6, 'H': 7, 'I': 8, 'J': 9,
      'K': 10, 'L': 11, 'M': 12, 'N': 13, 'O': 14, 'P': 15, 'Q': 16, 'R': 17, 'S': 18, 'T': 19,
      'U': 20, 'V': 21, 'W': 22, 'X': 23, 'Y': 24, 'Z': 25,
    };

    int sum = 0;

    for (var i = 0; i < 15; i++)
    {
      final String char = cf[i];
      sum += (i + 1) % 2 != 0 ? odd[char]! : even[char]!;
    }

    return cf[15] == String.fromCharCode((sum % 26) + 65);
  }

  // The tax code encodes year, month letter, and day, with 40 added for women.
  static bool fiscalCodeMatchesData(String cf, String dateStr, String gender)
  {
    if (cf.length != 16)
    {
      return false;
    }

    final List<String> parts = dateStr.split('/');

    if (parts.length != 3)
    {
      return false;
    }

    if (cf.substring(6, 8) != parts[2].substring(2, 4))
    {
      return false;
    }

    const Map<String, String> monthCodes = {
      '01': 'A', '02': 'B', '03': 'C', '04': 'D', '05': 'E', '06': 'H',
      '07': 'L', '08': 'M', '09': 'P', '10': 'R', '11': 'S', '12': 'T',
    };

    if (cf.substring(8, 9) != monthCodes[parts[1]])
    {
      return false;
    }

    final int day = int.parse(parts[0]) + (gender == 'F' ? 40 : 0);

    return cf.substring(9, 11) == day.toString().padLeft(2, '0');
  }

  // Positions 1-3 come from the surname, 4-6 from the first name.
  static bool fiscalCodeMatchesName(String cf, String firstName, String lastName)
  {
    if (cf.length != 16)
    {
      return false;
    }

    return cf.substring(0, 3) == _nameCode(lastName, isFirstName: false) &&
        cf.substring(3, 6) == _nameCode(firstName, isFirstName: true);
  }

  static String _nameCode(String name, {required bool isFirstName})
  {
    const Map<String, String> accents = {
      'À': 'A', 'Á': 'A', 'Â': 'A', 'Ä': 'A',
      'È': 'E', 'É': 'E', 'Ê': 'E', 'Ë': 'E',
      'Ì': 'I', 'Í': 'I', 'Î': 'I', 'Ï': 'I',
      'Ò': 'O', 'Ó': 'O', 'Ô': 'O', 'Ö': 'O',
      'Ù': 'U', 'Ú': 'U', 'Û': 'U', 'Ü': 'U',
    };

    final List<String> consonants = [];
    final List<String> vowels = [];

    for (final String raw in name.toUpperCase().split(''))
    {
      final String char = accents[raw] ?? raw;

      if (!RegExp(r'^[A-Z]$').hasMatch(char))
      {
        continue;
      }

      ('AEIOU'.contains(char) ? vowels : consonants).add(char);
    }

    // A first name with four or more consonants skips the second one.
    if (isFirstName && consonants.length >= 4)
    {
      consonants.removeAt(1);
    }

    return [...consonants, ...vowels].take(3).join().padRight(3, 'X');
  }

  void dispose()
  {
    reEnrollYearCtrl.dispose();
    reEnrollStartCtrl.dispose();
    firstNameCtrl.dispose();
    lastNameCtrl.dispose();
    cfCtrl.dispose();
    birthDateCtrl.dispose();
    birthCityCtrl.dispose();
    birthProvinceCtrl.dispose();
    birthNationCtrl.dispose();
    streetTypeCtrl.dispose();
    streetNameCtrl.dispose();
    streetNumberCtrl.dispose();
    residenceCityCtrl.dispose();
    residenceProvinceCtrl.dispose();
    postalCodeCtrl.dispose();
    emailCtrl.dispose();
    phoneCtrl.dispose();
    certificateExpirationCtrl.dispose();
    ibanCtrl.dispose();
    grossCompensationCtrl.dispose();
    otherAdminRoleCtrl.dispose();
    studiScolasticiCtrl.dispose();
    studiUniversitariCtrl.dispose();
    otherPaymentMethodCtrl.dispose();
    tariffHourlyCtrl.dispose();
    tariffPackageHoursCtrl.dispose();
    tariffPackageCostCtrl.dispose();
    tariffMonthlyCtrl.dispose();
    membershipFeeCtrl.dispose();
    insuranceFeeCtrl.dispose();
    paidNowCtrl.dispose();
    otherCertificationCtrl.dispose();
    dsaCertificationCtrl.dispose();
    psychologicalSupportStartDateCtrl.dispose();
    emergencyContactNameCtrl.dispose();
    emergencyContactPhoneCtrl.dispose();
    allergiesCtrl.dispose();
    medicationsCtrl.dispose();
    uscitaAnticipataDalCtrl.dispose();
    uscitaAnticipataAlCtrl.dispose();

    for (final row in membershipRows)
    {
      row.dispose();
    }

    for (final row in schoolRows)
    {
      row.dispose();
    }

    for (final row in earlyExitRows)
    {
      row.dispose();
    }
  }
}
