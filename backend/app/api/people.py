from collections.abc import Collection, Sequence
from datetime import UTC, date, datetime
from html import escape
from typing import Annotated, Any, Final

from fastapi import (
    APIRouter,
    BackgroundTasks,
    Depends,
    File,
    HTTPException,
    Response,
    UploadFile,
    status,
)
from pydantic import StringConstraints
from sqlalchemy import and_, delete, exists, func, or_, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import (
    InstrumentedAttribute,
    aliased,
    joinedload,
    selectinload,
)
from sqlalchemy.sql.base import ExecutableOption
from sqlalchemy.sql.elements import ColumnElement

from app.api.dependencies import DbSession
from app.api.rbac import CurrentIdentity, IdentityContext, require_role
from app.core import field_lengths
from app.core.birthdays import age_on, is_birthday
from app.core.booking_window import now_in_rome, today_in_rome
from app.core.downloads import inline_disposition
from app.core.fake_today import server_today
from app.core.i18n import tr
from app.core.labels import (
    roman_numeral,
    translate_collaboration_type,
    translate_education_level,
)
from app.core.optimistic_concurrency import assert_not_stale
from app.core.person_refs import guessed_tax_codes
from app.core.storage import discard_profile_image, store_profile_image
from app.models.account import Account, AccountStatusEnum
from app.models.administrator import Administrator, AdministratorRoleEnum
from app.models.administrator_note import AdministratorNote
from app.models.booking import Booking
from app.models.booking_preferred_teacher import BookingPreferredTeacher
from app.models.course_participant import CourseParticipant
from app.models.early_exit_schedule import EarlyExitSchedule
from app.models.member import Member, PaymentMethodEnum
from app.models.membership import Membership, MembershipRevocationEnum
from app.models.membership_revocation import MembershipRevocation
from app.models.methodological_note import MethodologicalNote
from app.models.parent import Parent
from app.models.parental_responsibility import ParentalResponsibility
from app.models.person import GenderEnum, Person
from app.models.presence import Presence
from app.models.psychological_support import PsychologicalSupport
from app.models.psychologist import Psychologist
from app.models.report import ReportKindEnum
from app.models.school_enrollment import SchoolEnrollment
from app.models.school_study_program import SchoolStudyProgram
from app.models.service import Service
from app.models.staff import CollaborationTypeEnum, Staff
from app.models.student import CertificationTypeEnum, Student
from app.models.student_not_preferred_teacher import StudentNotPreferredTeacher
from app.models.student_payment import StudentPayment
from app.models.student_tariff import TariffKindEnum
from app.models.teacher import Teacher
from app.models.teacher_note import TeacherNote, TeacherNoteSubject
from app.models.teacher_service import TeacherService
from app.models.teaching_competence import TeachingCompetence
from app.models.technical_note import TechnicalNote
from app.repositories.lesson_repository import LessonRepository
from app.repositories.refresh_token_repository import RefreshTokenRepository
from app.schemas.contacts import ContactsUpdate
from app.schemas.enrollment_form import EnrollmentFormRequest
from app.schemas.membership_fees import JoiningData
from app.schemas.person import (
    AdminUpdateData,
    ChildInfoResponse,
    CourseParticipantUpdateData,
    EarlyExitScheduleResponse,
    GeneralDataUpdate,
    MembershipResponse,
    MembershipUpdateItem,
    OwnEducationData,
    ParentInfoResponse,
    ParentUpdatePayload,
    PersonMembershipsEdit,
    PersonMembershipsUpdate,
    PersonNotPreferredTeachersUpdate,
    PersonOption,
    PersonResponse,
    PersonSchoolEnrollmentsUpdate,
    PersonTeacherCompetencesUpdate,
    PersonUpdatePayload,
    PsychologicalSupportUpdateData,
    RelationshipsUpdate,
    RevokeMembershipPayload,
    SchoolEnrollmentResponse,
    SchoolEnrollmentUpdateItem,
    StaffUpdateData,
    StudentCertificationsUpdate,
    StudentUpdateData,
    TeacherCompetenceUpdateItem,
    TeacherProgramResponse,
    TeacherSubjectResponse,
    TeacherUpdateData,
    health_data_without_consent_error,
    university_education_at_high_school_error,
)
from app.schemas.person_wizard import PersonWizardPayload
from app.schemas.student_note import StudentNoteResponse, TeacherNoteResponse
from app.schemas.student_payments import PaymentData, RenewalData, StudentTariffData
from app.services import bookings_block, email_service, push
from app.services.bilingual import Bilingual
from app.services.cessation import is_minor_on, revocation_details
from app.services.cessation_form import (
    build_cessation_form,
    build_lapse_form,
    cessation_form_file_name,
    lapse_of,
)
from app.services.collaboration import is_collaborating, stop_collaboration
from app.services.compensation import set_terms
from app.services.early_exit_form import (
    build_early_exit_form,
    early_exit_form_file_name,
    needs_early_exit_form,
)
from app.services.enrollment_form import (
    build_enrollment_form,
    enrollment_form_file_name,
    request_for_person,
)
from app.services.health_data import erase_health_data
from app.services.membership_fees import (
    FEES_NOW_ERROR,
    enrolled_year,
    first_fees,
    member_fees,
)
from app.services.membership_locks import guard_lost_enrollment, year_locks
from app.services.membership_window import lapse_day, lapse_day_column
from app.services.methodological_notes import followed_student
from app.services.payment_balances import pay_enrolment
from app.services.person_wizard_service import (
    assert_course_exists,
    create_person_from_wizard,
    level_has_tariffs,
)
from app.services.president import president_tax_code
from app.services.pupil_lock import lock_pupil
from app.services.rating_reminders import rating_updated
from app.services.reports import (
    ReportNotSentError,
    deliver_rest,
    record_report,
    send_to_readers,
)
from app.services.role_removal import (
    end_learning,
    end_staff,
    end_teaching,
    kept_roles,
)
from app.services.role_service import RoleService
from app.services.student_notes import (
    is_followed,
    note_response,
    taught_subjects,
)
from app.services.student_payments import first_tariffs, renew
from app.services.teacher_evaluation import ordered_criteria
from app.services.teacher_evaluation import teacher_rating as teacher_rating_of
from app.services.teacher_notes import teacher_note_response
from app.services.teaching_competence import (
    replace_competences,
    replace_services,
)
from app.services.teaching_diary import diary_of_subjects, mark_unread
from app.services.write_losses import Losses

router = APIRouter(prefix="/people", tags=["people"])

_ROLE_PARENT: Final[str] = "Genitore"
_ROLE_MEMBER: Final[str] = "Associato"
_ROLE_COURSE_PARTICIPANT: Final[str] = "Corsista"
_ROLE_STUDENT: Final[str] = "Studente"
_ROLE_ADMIN: Final[str] = "Amministratore"
_ROLE_TEACHER: Final[str] = "Docente"
_ROLE_PSYCHOLOGIST: Final[str] = "Psicologo"

_ROLE_CODE_PARENT: Final[str] = _ROLE_PARENT.upper()
_ROLE_CODE_MEMBER: Final[str] = _ROLE_MEMBER.upper()
_ROLE_CODE_COURSE_PARTICIPANT: Final[str] = _ROLE_COURSE_PARTICIPANT.upper()
_ROLE_CODE_STUDENT: Final[str] = _ROLE_STUDENT.upper()
_ROLE_CODE_ADMIN: Final[str] = _ROLE_ADMIN.upper()
_ROLE_CODE_TEACHER: Final[str] = _ROLE_TEACHER.upper()
_ROLE_CODE_PSYCHOLOGIST: Final[str] = _ROLE_PSYCHOLOGIST.upper()

_MEMBER_ROLE_CODES: Final[frozenset[str]] = frozenset(
    {
        _ROLE_CODE_MEMBER,
        _ROLE_CODE_STUDENT,
        _ROLE_CODE_COURSE_PARTICIPANT,
        _ROLE_CODE_TEACHER,
        _ROLE_CODE_ADMIN,
        _ROLE_CODE_PSYCHOLOGIST,
    }
)

_STAFF_ROLE_CODES: Final[frozenset[str]] = frozenset(
    {
        _ROLE_CODE_TEACHER,
        _ROLE_CODE_ADMIN,
        _ROLE_CODE_PSYCHOLOGIST,
    }
)

_MEMBER_OPTIONAL_FIELDS: Final[tuple[str, ...]] = (
    "statute_acknowledged",
    "regulation_acknowledged",
    "video_surveillance_acknowledged",
    "special_category_data_consent",
    "newsletter_consent",
    "founder",
    "consents_signed_at",
    "emergency_contact_name",
    "emergency_contact_phone",
    "allergies_notes",
    "medications_notes",
)

_HEALTH_MEMBER_FIELDS: Final[frozenset[str]] = frozenset(
    {"allergies_notes", "medications_notes"}
)

_MEMBERSHIPS_LABEL: Final[tuple[str, str]] = (
    "Le iscrizioni",
    "the enrolments",
)
_SCHOOL_ENROLLMENTS_LABEL: Final[tuple[str, str]] = (
    "Le iscrizioni scolastiche",
    "the school enrolments",
)
_TEACHING_SUBJECTS_LABEL: Final[tuple[str, str]] = (
    "Le discipline insegnate",
    "the disciplines taught",
)
_NOT_PREFERRED_TEACHERS_LABEL: Final[tuple[str, str]] = (
    "I docenti non graditi",
    "the teachers to avoid",
)
_TEACHER_DATA_LABEL: Final[tuple[str, str]] = (
    "I dati del docente",
    "the teacher's details",
)

_ENROLLMENT_FORM_ERROR: Final[tuple[str, str]] = (
    "Non è stato possibile generare il modulo di iscrizione: {error}",
    "Couldn't generate the enrolment form: {error}",
)

_EARLY_EXIT_FORM_ERROR: Final[tuple[str, str]] = (
    "Non è stato possibile generare il modulo di uscita anticipata: {error}",
    "Couldn't generate the early departure form: {error}",
)

_NO_EARLY_EXIT_ERROR: Final[tuple[str, str]] = (
    "La persona non ha un'uscita anticipata autorizzata.",
    "This person has no authorised early departure.",
)

_CESSATION_FORM_ERROR: Final[tuple[str, str]] = (
    "Non è stato possibile generare il modulo di cessazione: {error}",
    "Couldn't generate the leaving form: {error}",
)

_NOT_REVOKED_ERROR: Final[tuple[str, str]] = (
    "La persona non ha un'iscrizione revocata o decaduta.",
    "This person has no revoked or lapsed enrolment.",
)
_PERSON_NOT_FOUND_ERROR: Final[tuple[str, str]] = (
    "Persona non trovata",
    "Person not found",
)
_MISSING_COLLABORATION_ERROR: Final[tuple[str, str]] = (
    "Indica il tipo di collaborazione.",
    "Specify the type of collaboration.",
)
_PERSON_FORBIDDEN_ERROR: Final[tuple[str, str]] = (
    "Non hai accesso ai dati di questa persona.",
    "You don't have access to this person's data.",
)

# Outside the household a person shows an age, never the birth date, sex or roles.
_WHO_FIELDS: Final[frozenset[str]] = frozenset(
    {
        "fiscal_code",
        "first_name",
        "last_name",
        "created_at",
        "profile_image_url",
        "age",
    },
)

# Teachers see identity, schooling and health notes; nothing of the household.
_TEACHER_VIEW_FIELDS: Final[frozenset[str]] = _WHO_FIELDS | {
    "education_level",
    "school_name",
    "school_class",
    "study_program",
    "school_enrollments",
    "certification_types",
    "certification_other_detail",
    "certification_dsa_detail",
    "allergies_notes",
    "medications_notes",
    "methodological_notes",
    "technical_notes",
    "teacher_notes",
    "birthday_today",
}

_PSYCHOLOGIST_VIEW_FIELDS: Final[frozenset[str]] = _TEACHER_VIEW_FIELDS - {
    "technical_notes",
    "teacher_notes",
} | {
    "roles",
    "gender",
    "birth_date",
    "birth_city",
    "birth_nation",
    "city",
    "is_active_collaborator",
    "enrollment_year",
    "student_updated_at",
}

# What a pupil, or their parent, is told about a teacher who teaches them.
# The sex only sets the wording of sentences about the teacher.
_PUPIL_VIEW_FIELDS: Final[frozenset[str]] = _WHO_FIELDS | {
    "gender",
    "school_education",
    "university_education",
    "taught_subjects",
    "teacher_subjects",
}
_TAX_CODE_IMMUTABLE_ERROR: Final[tuple[str, str]] = (
    "La modifica del Codice Fiscale non è consentita per preservare l'integrità dei "
    "dati storici.",
    "The tax code can't be changed, to keep past records consistent.",
)
_PSYCHOLOGIST_SUPPORT_ERROR: Final[tuple[str, str]] = (
    "Uno Psicologo non può essere iscritto al servizio di sostegno psicologico.",
    "A psychologist can't be enrolled in the psychological support service.",
)
_EMPTY_SCHOOL_HISTORY_ERROR: Final[tuple[str, str]] = (
    "Impossibile salvare lo storico scolastico vuoto. È necessaria almeno "
    "un'iscrizione.",
    "Can't save an empty school history. At least one enrolment is needed.",
)
_NO_TARIFF_ERROR: Final[tuple[str, str]] = (
    "Manca la tariffa.",
    "The rate is missing.",
)
_DUPLICATE_ENROLLMENT_YEAR_ERROR: Final[tuple[str, str]] = (
    "Non è possibile registrare più di un'iscrizione scolastica per lo stesso anno.",
    "You can't record more than one school enrolment for the same year.",
)
_DUPLICATE_CONTACT_ERROR: Final[tuple[str, str]] = (
    "L'email o il numero di telefono risultano già associati a un'altra anagrafica "
    "nel sistema.",
    "The email or phone number is already linked to another person in the system.",
)
_CONSTRAINT_ERROR: Final[tuple[str, str]] = (
    "Errore di validazione dei vincoli del database.",
    "The data doesn't meet the database constraints.",
)
_INTERNAL_ERROR: Final[tuple[str, str]] = (
    "Errore interno del server durante l'aggiornamento: {error}",
    "Internal server error while updating: {error}",
)
_UPDATE_SUCCESS_MESSAGE: Final[tuple[str, str]] = (
    "Anagrafica aggiornata con successo",
    "Personal details updated successfully",
)

_MAX_PARENTS: Final[int] = 2

_ADULT_AGE: Final[int] = 18

_NO_STUDENT_PROFILE_ERROR: Final[tuple[str, str]] = (
    "L'utente non possiede un profilo da studente.",
    "This user has no student profile.",
)
_NO_MEMBER_PROFILE_ERROR: Final[tuple[str, str]] = (
    "L'utente non possiede un profilo da associato.",
    "This user has no member profile.",
)
_ENROL_FIRST_ERROR: Final[tuple[str, str]] = (
    "Per iscrivere questa persona usa ISCRIVI.",
    "To enrol this person use ENROL.",
)
_ALREADY_MEMBER_ERROR: Final[tuple[str, str]] = (
    "Questa persona è già iscritta all'Associazione.",
    "This person is already a member of the Association.",
)
_JOIN_CONSENTS_ERROR: Final[tuple[str, str]] = (
    "Statuto, regolamento e videosorveglianza sono obbligatori.",
    "Statute, rules and video surveillance are required.",
)
_JOIN_YEAR_ERROR: Final[tuple[str, str]] = (
    "L'iscrizione deve essere dell'anno in corso.",
    "The enrolment must be of the year in course.",
)
_JOIN_METHOD_ERROR: Final[tuple[str, str]] = (
    "Manca la modalità di pagamento.",
    "The payment method is missing.",
)
_NEW_YEAR_ERROR: Final[tuple[str, str]] = (
    "Per un anno nuovo usa RINNOVA ISCRIZIONE.",
    "For a new year use RENEW ENROLMENT.",
)
_NO_TEACHER_PROFILE_ERROR: Final[tuple[str, str]] = (
    "L'utente non possiede un profilo da docente.",
    "This user has no teacher profile.",
)
_NO_PARENT_PROFILE_ERROR: Final[tuple[str, str]] = (
    "Il soggetto selezionato non ha un profilo genitore.",
    "The selected person has no parent profile.",
)
_NEW_PARENT_NO_PROFILE_ERROR: Final[tuple[str, str]] = (
    "Il nuovo soggetto selezionato non ha un profilo genitore.",
    "The newly selected person has no parent profile.",
)
_PARENT_ALREADY_LINKED_ERROR: Final[tuple[str, str]] = (
    "Questo genitore è già associato a questa persona.",
    "This parent is already linked to this person.",
)
_NEW_PARENT_ALREADY_LINKED_ERROR: Final[tuple[str, str]] = (
    "Il nuovo genitore è già associato a questa persona.",
    "The new parent is already linked to this person.",
)
_MAX_PARENTS_ERROR: Final[tuple[str, str]] = (
    "Numero massimo di genitori (2) già raggiunto.",
    "Maximum number of parents (2) already reached.",
)
_PARENTAL_LINK_NOT_FOUND_ERROR: Final[tuple[str, str]] = (
    "Associazione genitoriale non trovata.",
    "Parent link not found.",
)
_TEACHER_PARENTS_LOCKED_ERROR: Final[tuple[str, str]] = (
    "È possibile modificare i genitori di un docente solo all'interno dell'anagrafica "
    "del docente stesso.",
    "A teacher's parents can only be changed from the teacher's own personal details.",
)
_ADULT_TEACHER_PARENTS_ERROR: Final[tuple[str, str]] = (
    "I genitori di un docente maggiorenne non possono essere modificati.",
    "The parents of an adult teacher can't be changed.",
)
_EMPTY_MEMBERSHIPS_ERROR: Final[tuple[str, str]] = (
    "Impossibile salvare lo storico iscrizioni vuoto. È necessaria almeno "
    "un'iscrizione.",
    "Can't save an empty enrolment history. At least one enrolment is needed.",
)
_DUPLICATE_MEMBERSHIP_YEAR_ERROR: Final[tuple[str, str]] = (
    "Non è possibile registrare più di un'iscrizione per lo stesso anno.",
    "You can't record more than one enrolment for the same year.",
)
_NO_MEMBERSHIP_TO_REVOKE_ERROR: Final[tuple[str, str]] = (
    "Nessuna iscrizione trovata da revocare.",
    "No enrolment found to revoke.",
)
_MEMBERSHIP_NOT_STARTED_ERROR: Final[tuple[str, str]] = (
    "L'iscrizione non è ancora iniziata: si potrà revocare dal giorno in cui inizia.",
    "The enrolment has not started yet: it can be revoked from the day it starts.",
)
_MEMBERSHIP_ALREADY_REVOKED_ERROR: Final[tuple[str, str]] = (
    "L'iscrizione per l'anno corrente risulta già revocata.",
    "This year's enrolment has already been revoked.",
)
_EMPTY_COMPETENCES_ERROR: Final[tuple[str, str]] = (
    "Un docente deve insegnare almeno una disciplina o un servizio.",
    "A teacher must teach at least one discipline or service.",
)
_UNKNOWN_SERVICES_ERROR: Final[tuple[str, str]] = (
    "Alcuni servizi indicati non esistono: {names}.",
    "Some of the services given don't exist: {names}.",
)

_GENERIC_COMMIT_ERROR: Final[tuple[str, str]] = (
    "Errore: {error}",
    "Error: {error}",
)
_RAW_COMMIT_ERROR: Final[str] = "{error}"
_REVOKE_COMMIT_ERROR: Final[tuple[str, str]] = (
    "Errore durante la revoca dell'iscrizione: {error}",
    "Error while revoking the enrolment: {error}",
)
_WIZARD_CREATE_ERROR: Final[tuple[str, str]] = (
    "Errore durante la creazione della persona: {error}",
    "Error while creating the person: {error}",
)
_REPORT_EMAIL_ERROR: Final[tuple[str, str]] = (
    "Impossibile inviare la mail tramite Resend: {error}",
    "Couldn't send the email through Resend: {error}",
)

_SCHOOL_YEARS_UPDATED_MESSAGE: Final[tuple[str, str]] = (
    "Anni scolastici aggiornati con successo!",
    "School years updated successfully!",
)
_PARENT_ADDED_MESSAGE: Final[tuple[str, str]] = (
    "Genitore aggiunto con successo",
    "Parent added successfully",
)
_PICKUP_UPDATED_MESSAGE: Final[tuple[str, str]] = (
    "Autorizzazione al ritiro aggiornata con successo",
    "Pickup authorisation updated successfully",
)
_PARENT_UPDATED_MESSAGE: Final[tuple[str, str]] = (
    "Genitore aggiornato con successo",
    "Parent updated successfully",
)
_LINK_REMOVED_MESSAGE: Final[tuple[str, str]] = (
    "Associazione rimossa con successo",
    "Link removed successfully",
)
_REPORT_SENT_MESSAGE: Final[tuple[str, str]] = (
    "Segnalazione inviata correttamente",
    "Report sent successfully",
)
_PERSON_CREATED_MESSAGE: Final[tuple[str, str]] = (
    "Persona creata con successo",
    "Person created successfully",
)
_MEMBERSHIPS_UPDATED_MESSAGE: Final[tuple[str, str]] = (
    "Iscrizioni aggiornate con successo",
    "Enrolments updated successfully",
)
_MEMBERSHIP_REVOKED_MESSAGE: Final[tuple[str, str]] = (
    "Iscrizione revocata con successo",
    "Enrolment revoked successfully",
)
_COMPETENCES_UPDATED_MESSAGE: Final[tuple[str, str]] = (
    "Discipline aggiornate con successo",
    "Disciplines updated successfully",
)
_NOT_PREFERRED_TEACHERS_UPDATED_MESSAGE: Final[tuple[str, str]] = (
    "Docenti aggiornati con successo",
    "Teachers updated successfully",
)
_FORBIDDEN_NOT_PREFERRED_TEACHERS_ERROR: Final[tuple[str, str]] = (
    "Puoi indicare i docenti non graditi solo per i tuoi figli",
    "You can only set teachers to avoid for your own children",
)
_UNKNOWN_TEACHERS_ERROR: Final[tuple[str, str]] = (
    "Alcuni docenti indicati non esistono: {codes}.",
    "Some of the teachers given don't exist: {codes}.",
)
_EDUCATION_UPDATED_MESSAGE: Final[tuple[str, str]] = (
    "Studi aggiornati con successo",
    "Education updated successfully",
)

_SCHOOL_HISTORY_CLOSED_ERROR: Final[tuple[str, str]] = (
    "Le iscrizioni scolastiche si compilano al primo accesso: per modificarle ora "
    "scrivi in segreteria.",
    "School enrolments are filled in at first sign-in: to change them now, write to "
    "the office.",
)
_FORBIDDEN_SCHOOL_HISTORY_ERROR: Final[tuple[str, str]] = (
    "Puoi compilare solo le iscrizioni scolastiche tue o dei tuoi figli",
    "You can only fill in your own school enrolments or your children's",
)
_FORBIDDEN_EDUCATION_ERROR: Final[tuple[str, str]] = (
    "Puoi aggiornare solo i tuoi studi",
    "You can only update your own education",
)
_CONTACTS_UPDATED_MESSAGE: Final[tuple[str, str]] = (
    "Contatti aggiornati con successo",
    "Contacts updated successfully",
)
_FORBIDDEN_CONTACTS_ERROR: Final[tuple[str, str]] = (
    "Puoi aggiornare solo i contatti tuoi o dei tuoi figli",
    "You can only update your own contacts or your children's",
)

_REPORT_EMAIL_SUBJECT: Final[Bilingual] = Bilingual(
    "Richiesta correzione anagrafica - {full_name}",
    "Personal details correction request - {full_name}",
)
_REPORT_EMAIL_HEADING: Final[Bilingual] = Bilingual(
    "Errore anagrafica",
    "Personal details error",
)

_REPORT_EMAIL_BODY: Final[Bilingual] = Bilingual(
    """
    <p>È stata inviata una richiesta di correzione per i dati anagrafici di <strong>{full_name}</strong>.</p>
    <div style="margin: 24px 0; padding: 18px 20px; background-color: {paper};
                border: 1px solid {line}; border-radius: 18px;">
        <p style="margin: 0 0 4px 0; color: {muted}; font-size: 11px; font-weight: 600;
                  letter-spacing: 1.4px; text-transform: uppercase;">Codice fiscale attuale</p>
        <p style="margin: 0;"><strong style="color: {ink}; font-size: 17px;">{tax_code}</strong></p>
    </div>
    <p>Correzioni e modifiche richieste:</p>
    <div style="margin: 24px 0; padding: 18px 20px; background-color: {paper};
                border: 1px solid {line}; border-radius: 18px;">
        {fields}
    </div>
""",
    """
    <p>A correction request was sent for the personal details of <strong>{full_name}</strong>.</p>
    <div style="margin: 24px 0; padding: 18px 20px; background-color: {paper};
                border: 1px solid {line}; border-radius: 18px;">
        <p style="margin: 0 0 4px 0; color: {muted}; font-size: 11px; font-weight: 600;
                  letter-spacing: 1.4px; text-transform: uppercase;">Current tax code</p>
        <p style="margin: 0;"><strong style="color: {ink}; font-size: 17px;">{tax_code}</strong></p>
    </div>
    <p>Corrections and changes requested:</p>
    <div style="margin: 24px 0; padding: 18px 20px; background-color: {paper};
                border: 1px solid {line}; border-radius: 18px;">
        {fields}
    </div>
""",
)

_REPORT_FIELD: Final[str] = """
        <p style="margin: 0 0 4px 0; color: {muted}; font-size: 11px; font-weight: 600;
                  letter-spacing: 1.4px; text-transform: uppercase;">{field}</p>
        <p style="margin: 0;">{value}</p>
"""
_REPORT_FIELD_GAP: Final[str] = '<div style="height: 16px;"></div>'

_ADMIN_UNIQUENESS_ERRORS: Final[dict[str, tuple[str, str]]] = {
    "uq_administrator_president": (
        "Esiste già un Presidente configurato all'interno del sistema.",
        "A President is already set up in the system.",
    ),
    "uq_administrator_vice_president": (
        "Esiste già un Vicepresidente configurato all'interno del sistema.",
        "A Vice-President is already set up in the system.",
    ),
    "uq_administrator_treasurer": (
        "Esiste già un Tesoriere configurato all'interno del sistema.",
        "A Treasurer is already set up in the system.",
    ),
}


_OWN_ADMIN_ROLE_ERRORS: Final[dict[GenderEnum, tuple[str, str]]] = {
    GenderEnum.M: (
        "Non puoi toglierti da solo il ruolo di Amministratore: deve farlo un altro "
        "amministratore.",
        "You can't remove your own Administrator role: another administrator "
        "must do it.",
    ),
    GenderEnum.F: (
        "Non puoi toglierti da sola il ruolo di Amministratore: deve farlo un altro "
        "amministratore.",
        "You can't remove your own Administrator role: another administrator "
        "must do it.",
    ),
}
_OWN_REVOCATION_ERROR: Final[tuple[str, str]] = (
    "Non puoi revocare la tua stessa iscrizione: deve farlo un altro amministratore.",
    "You can't revoke your own enrolment: another administrator must do it.",
)


def _admin_role_uniqueness_error_detail(error_message: str) -> str | None:
    for constraint_name, detail in _ADMIN_UNIQUENESS_ERRORS.items():
        if constraint_name in error_message:
            return tr(*detail)

    return None


def _latest_enrollment(enrollments: list[SchoolEnrollment]) -> SchoolEnrollment | None:
    if not enrollments:
        return None

    return max(enrollments, key=lambda enrollment: enrollment.start_year)


# The latest school year says the level a new pupil's tariff is for.
def _current_program(enrollments: Sequence[SchoolEnrollmentUpdateItem]) -> int | None:
    if not enrollments:
        return None

    return max(enrollments, key=lambda row: row.start_year).study_program_id


# A teacher who is not also a pupil: the parents are on record for paperwork only.
def _is_teacher_only(person: Person) -> bool:
    member = person.member_profile

    if member is None or member.student_profile is not None:
        return False

    staff = member.staff_profile

    return staff is not None and staff.teacher_profile is not None


def _roles_of(person: Person) -> list[str]:
    roles: list[str] = []

    if person.parent_profile is not None:
        roles.append(_ROLE_PARENT)

    member = person.member_profile

    if member is None:
        return roles

    roles.append(_ROLE_MEMBER)

    if member.course_participant_profile is not None:
        roles.append(_ROLE_COURSE_PARTICIPANT)

    if member.student_profile is not None:
        roles.append(_ROLE_STUDENT)

    staff = member.staff_profile

    if staff is None:
        return roles

    if staff.administrator_profile is not None:
        roles.append(_ROLE_ADMIN)

    if staff.teacher_profile is not None:
        roles.append(_ROLE_TEACHER)

    if staff.psychologist_profile is not None:
        roles.append(_ROLE_PSYCHOLOGIST)

    return roles


def _map_child_info(relationship: ParentalResponsibility) -> ChildInfoResponse:
    child = relationship.child

    school_name = None
    school_class = None
    study_program = None

    member = child.member_profile
    student = member.student_profile if member else None
    course = member.course_participant_profile if member else None

    if student is not None:
        latest = _latest_enrollment(student.school_enrollments)

        if latest is not None:
            school_class = roman_numeral(latest.grade)
            school_name = latest.school_label
            study_program = latest.study_program.display_name

    return ChildInfoResponse(
        fiscal_code=child.tax_code,
        first_name=child.first_name,
        last_name=child.last_name,
        gender=child.gender,
        email=child.email,
        phone=child.phone,
        birth_city=child.birth_city,
        birth_nation=child.birth_nation,
        birth_province=child.birth_province,
        residence_type=child.residence_type,
        residence_address=child.residence_address,
        residence_street_number=child.residence_street_number,
        residence_province=child.residence_province,
        postal_code=child.postal_code,
        city=child.residence_city,
        birth_date=child.birth_date,
        profile_image_url=child.profile_image_url,
        roles=_roles_of(child),
        school_name=school_name,
        school_class=school_class,
        study_program=study_program,
        course_type=course.course_type if course else None,
        medical_certificate_expiration=(
            course.medical_certificate_expiration if course else None
        ),
        authorized_pickup=relationship.authorized_pickup,
        pickup_restriction_reason=relationship.pickup_restriction_reason,
    )


def _map_parent_info(relationship: ParentalResponsibility) -> ParentInfoResponse:
    parent = relationship.parent.person

    return ParentInfoResponse(
        fiscal_code=parent.tax_code,
        first_name=parent.first_name,
        last_name=parent.last_name,
        gender=parent.gender,
        email=parent.email,
        phone=parent.phone,
        birth_city=parent.birth_city,
        birth_nation=parent.birth_nation,
        birth_province=parent.birth_province,
        residence_type=parent.residence_type,
        residence_address=parent.residence_address,
        residence_street_number=parent.residence_street_number,
        residence_province=parent.residence_province,
        postal_code=parent.postal_code,
        city=parent.residence_city,
        birth_date=parent.birth_date,
        profile_image_url=parent.profile_image_url,
        roles=_roles_of(parent),
        has_account=parent.account is not None,
        authorized_pickup=relationship.authorized_pickup,
        pickup_restriction_reason=relationship.pickup_restriction_reason,
    )


def _map_teacher_subjects(
    teacher: Teacher,
) -> tuple[list[str], list[TeacherSubjectResponse]]:
    subject_names: set[str] = set()
    subjects_by_id: dict[int, dict[str, Any]] = {}

    for competence in teacher.teaching_competences:
        subject = competence.association_subject

        if subject is None:
            continue

        subject_names.add(subject.name)

        if competence.study_program is None:
            continue

        if subject.id not in subjects_by_id:
            subjects_by_id[subject.id] = {
                "subject_id": subject.id,
                "subject_name": subject.name,
                "subject_area": subject.area,
                "subject_description": subject.description,
                "study_programs": [],
            }

        subjects_by_id[subject.id]["study_programs"].append(
            TeacherProgramResponse.model_validate(competence.study_program)
        )

    # The relationship carries no order; sorted by name like taught_subjects.
    teacher_subjects = [
        TeacherSubjectResponse(**data)
        for data in sorted(subjects_by_id.values(), key=lambda d: d["subject_name"])
    ]

    return sorted(subject_names), teacher_subjects


# The rating is administrator-only.
def _map_person_to_response(
    person: Person,
    *,
    show_teacher_rating: bool,
) -> PersonResponse:
    roles = _roles_of(person)
    today = today_in_rome()
    children: list[ChildInfoResponse] = []
    teacher_children_tax_codes: list[str] = []
    memberships: list[MembershipResponse] = []
    school_enrollments: list[SchoolEnrollmentResponse] = []
    taught_subjects: list[str] = []
    teacher_subjects: list[TeacherSubjectResponse] = []
    teacher_services: list[str] = []
    early_exit_schedules: list[EarlyExitScheduleResponse] = []
    not_preferred_teachers: list[PersonOption] | None = None
    methodological_notes: list[StudentNoteResponse] | None = None
    technical_notes: list[StudentNoteResponse] | None = None
    teacher_notes: list[TeacherNoteResponse] | None = None
    administrator_notes: list[StudentNoteResponse] | None = None

    is_active_collaborator = None
    enrollment_year = None
    collaboration_type = None
    course_type = None
    is_medical_certificate_valid = None
    education_level = None
    school_name = None
    school_class = None
    study_program = None
    early_exit = None
    early_exit_start_date = None
    early_exit_end_date = None

    iban = None
    gross_compensation = None
    admin_role = None
    admin_other_role = None
    is_high_school_student = None
    school_education = None
    university_education = None
    teacher_rating = None
    teacher_criteria = None
    medical_certificate_expiration = None

    certification_types: list[str] = []
    certification_other_detail = None
    certification_dsa_detail = None
    mandatory_psych_meetings_acknowledged = None

    payment_method = None
    payment_method_other = None
    statute_acknowledged = None
    regulation_acknowledged = None
    video_surveillance_acknowledged = None
    special_category_data_consent = None
    newsletter_consent = None
    founder = None
    consents_signed_at = None
    emergency_contact_name = None
    emergency_contact_phone = None
    allergies_notes = None
    medications_notes = None
    psychological_support_start_date = None

    member_updated_at = None
    student_updated_at = None
    teacher_updated_at = None

    # A parent's teacher children are left out: they show on the teacher's side only.
    if person.parent_profile is not None:
        for relationship in person.parent_profile.children_relationships:
            if not relationship.child:
                continue

            if _is_teacher_only(relationship.child):
                teacher_children_tax_codes.append(relationship.child_tax_code)
            else:
                children.append(_map_child_info(relationship))

    parents = [
        _map_parent_info(relationship)
        for relationship in person.parental_relationships
        if relationship.parent.person
    ]

    member = person.member_profile

    if member is not None:
        is_active_collaborator = is_collaborating(member)
        member_updated_at = member.updated_at

        payment_method = member.payment_method
        payment_method_other = member.payment_method_other
        statute_acknowledged = member.statute_acknowledged
        regulation_acknowledged = member.regulation_acknowledged
        video_surveillance_acknowledged = member.video_surveillance_acknowledged
        special_category_data_consent = member.special_category_data_consent
        newsletter_consent = member.newsletter_consent
        founder = member.founder
        consents_signed_at = member.consents_signed_at
        emergency_contact_name = member.emergency_contact_name
        emergency_contact_phone = member.emergency_contact_phone
        allergies_notes = member.allergies_notes
        medications_notes = member.medications_notes

        if member.psychological_support_profile is not None:
            psychological_support_start_date = (
                member.psychological_support_profile.start_date
            )

        if member.memberships:
            first_membership = min(
                member.memberships,
                key=lambda membership: membership.year,
            )
            enrollment_year = str(first_membership.year)

            memberships = [
                MembershipResponse(
                    year=membership.year,
                    start_date=membership.start_date,
                    end_date=membership.end_date,
                    renewal_period_days=membership.renewal_period_days,
                    revocation=membership.revocation,
                )
                for membership in member.memberships
            ]

        if member.course_participant_profile is not None:
            course_profile = member.course_participant_profile
            course_type = course_profile.course_type
            medical_certificate_expiration = (
                course_profile.medical_certificate_expiration
            )
            is_medical_certificate_valid = bool(
                medical_certificate_expiration
                and medical_certificate_expiration >= server_today()
            )

        if member.student_profile is not None:
            student = member.student_profile
            early_exit = student.authorized_early_exit
            early_exit_start_date = student.early_exit_start_date
            early_exit_end_date = student.early_exit_end_date
            early_exit_schedules = [
                EarlyExitScheduleResponse.model_validate(schedule)
                for schedule in student.early_exit_schedules
            ]
            student_updated_at = student.updated_at
            not_preferred_teachers = sorted(
                (
                    PersonOption.model_validate(row.person)
                    for row in student.current_not_preferred_teachers
                ),
                key=lambda option: (option.last_name, option.first_name),
            )

            methodological_notes = [
                note_response(note) for note in student.methodological_notes
            ]
            technical_notes = [note_response(note) for note in student.technical_notes]
            teacher_notes = [
                teacher_note_response(note) for note in student.teacher_notes
            ]

            certification_types = list(student.certification_types)
            certification_other_detail = student.certification_other_detail
            certification_dsa_detail = student.certification_dsa_detail
            mandatory_psych_meetings_acknowledged = (
                student.mandatory_psych_meetings_acknowledged
            )

            for enrollment in student.school_enrollments:
                link = enrollment.school_study_program
                school = None if link is None else link.school

                school_enrollments.append(
                    SchoolEnrollmentResponse(
                        start_year=enrollment.start_year,
                        grade=enrollment.grade,
                        school_id=enrollment.school_id,
                        homeschooling=enrollment.homeschooling,
                        school_name=enrollment.school_label,
                        school_mechanographic_code=(
                            None if school is None else school.mechanographic_code
                        ),
                        study_program_name=enrollment.study_program.display_name,
                        study_program_id=enrollment.study_program_id,
                        education_level=translate_education_level(
                            enrollment.study_program.level
                        )
                        or "",
                    )
                )

            latest = _latest_enrollment(student.school_enrollments)

            if latest is not None:
                school_class = roman_numeral(latest.grade)
                school_name = latest.school_label
                study_program = latest.study_program.display_name
                education_level = translate_education_level(
                    latest.study_program.level
                )

        if member.staff_profile is not None:
            staff = member.staff_profile
            collaboration_type = translate_collaboration_type(staff.collaboration_type)
            iban = staff.iban
            gross_compensation = staff.gross_compensation

            if staff.administrator_profile is not None:
                admin_role = staff.administrator_profile.role
                admin_other_role = staff.administrator_profile.other_role

            if staff.teacher_profile is not None:
                teacher = staff.teacher_profile
                is_high_school_student = teacher.is_high_school_student
                school_education = teacher.school_education
                university_education = teacher.university_education
                if show_teacher_rating:
                    teacher_criteria = ordered_criteria(teacher.met_criteria)
                    teacher_rating = float(
                        teacher_rating_of(
                            teacher.met_criteria,
                            collaborating=is_active_collaborator is True,
                        )
                    )

                teacher_updated_at = teacher.updated_at
                taught_subjects, teacher_subjects = _map_teacher_subjects(teacher)
                teacher_services = sorted(
                    entry.service_name for entry in teacher.teacher_services
                )
                administrator_notes = [
                    note_response(note) for note in teacher.administrator_notes
                ]

    children_count = len(children) if person.parent_profile else None

    # Without the consent to special categories nobody is sent health data.
    if not special_category_data_consent:
        allergies_notes = None
        medications_notes = None
        psychological_support_start_date = None
        certification_types = []
        certification_other_detail = None
        certification_dsa_detail = None
        mandatory_psych_meetings_acknowledged = None
        methodological_notes = None if methodological_notes is None else []

    return PersonResponse(
        fiscal_code=person.tax_code,
        first_name=person.first_name,
        last_name=person.last_name,
        roles=roles,
        created_at=person.created_at,
        profile_image_url=person.profile_image_url,
        has_account=person.account is not None,
        access_lapsed=RoleService.access_lapse(person) is not None,
        gender=person.gender,
        email=person.email,
        phone=person.phone,
        birth_city=person.birth_city,
        birth_nation=person.birth_nation,
        birth_province=person.birth_province,
        residence_type=person.residence_type,
        residence_address=person.residence_address,
        residence_street_number=person.residence_street_number,
        residence_province=person.residence_province,
        postal_code=person.postal_code,
        city=person.residence_city,
        birth_date=person.birth_date,
        age=age_on(person.birth_date, today),
        birthday_today=is_birthday(person.birth_date, today),
        children_count=children_count,
        is_active_collaborator=is_active_collaborator,
        enrollment_year=enrollment_year,
        collaboration_type=collaboration_type,
        course_type=course_type,
        is_medical_certificate_valid=is_medical_certificate_valid,
        education_level=education_level,
        school_name=school_name,
        school_class=school_class,
        study_program=study_program,
        early_exit=early_exit,
        early_exit_start_date=early_exit_start_date,
        early_exit_end_date=early_exit_end_date,
        early_exit_schedules=early_exit_schedules or None,
        taught_subjects=taught_subjects,
        memberships=memberships or None,
        school_enrollments=school_enrollments or None,
        parents=parents or None,
        children=children or None,
        teacher_children_tax_codes=teacher_children_tax_codes,
        teacher_subjects=teacher_subjects or None,
        teacher_services=teacher_services or None,
        not_preferred_teachers=not_preferred_teachers,
        methodological_notes=methodological_notes,
        technical_notes=technical_notes,
        teacher_notes=teacher_notes,
        administrator_notes=administrator_notes,
        member_updated_at=member_updated_at,
        student_updated_at=student_updated_at,
        teacher_updated_at=teacher_updated_at,
        iban=iban,
        gross_compensation=gross_compensation,
        admin_role=admin_role,
        admin_other_role=admin_other_role,
        is_high_school_student=is_high_school_student,
        school_education=school_education,
        university_education=university_education,
        teacher_rating=teacher_rating,
        teacher_criteria=teacher_criteria,
        medical_certificate_expiration=medical_certificate_expiration,
        certification_types=certification_types,
        certification_other_detail=certification_other_detail,
        certification_dsa_detail=certification_dsa_detail,
        mandatory_psych_meetings_acknowledged=mandatory_psych_meetings_acknowledged,
        payment_method=payment_method,
        payment_method_other=payment_method_other,
        statute_acknowledged=statute_acknowledged,
        regulation_acknowledged=regulation_acknowledged,
        video_surveillance_acknowledged=video_surveillance_acknowledged,
        special_category_data_consent=special_category_data_consent,
        newsletter_consent=newsletter_consent,
        founder=founder,
        consents_signed_at=consents_signed_at,
        emergency_contact_name=emergency_contact_name,
        emergency_contact_phone=emergency_contact_phone,
        allergies_notes=allergies_notes,
        medications_notes=medications_notes,
        psychological_support_start_date=psychological_support_start_date,
    )


def _person_load_options() -> tuple[ExecutableOption, ...]:
    member = joinedload(Person.member_profile)
    student = member.joinedload(Member.student_profile)
    staff = member.joinedload(Member.staff_profile)
    teacher = staff.joinedload(Staff.teacher_profile)

    # Collections go through selectinload: joined, each one multiplies the rows.
    child = (
        joinedload(Person.parent_profile)
        .selectinload(Parent.children_relationships)
        .joinedload(ParentalResponsibility.child)
    )
    child_member = child.joinedload(Person.member_profile)
    child_staff = child_member.joinedload(Member.staff_profile)
    child_enrollments = child_member.joinedload(
        Member.student_profile
    ).selectinload(Student.school_enrollments)

    parent = (
        selectinload(Person.parental_relationships)
        .joinedload(ParentalResponsibility.parent)
        .joinedload(Parent.person)
    )
    parent_member = parent.joinedload(Person.member_profile)
    parent_staff = parent_member.joinedload(Member.staff_profile)

    own_enrollments = student.selectinload(Student.school_enrollments)

    competences = teacher.selectinload(Teacher.teaching_competences)

    note_subjects = student.selectinload(Student.teacher_notes).selectinload(
        TeacherNote.subjects
    )

    return (
        joinedload(Person.account).load_only(Account.tax_code),
        child_enrollments.joinedload(SchoolEnrollment.school_study_program).joinedload(
            SchoolStudyProgram.school
        ),
        child_enrollments.joinedload(SchoolEnrollment.study_program),
        child.joinedload(Person.parent_profile),
        child_member.joinedload(Member.course_participant_profile),
        child_member.selectinload(Member.memberships),
        child_staff.joinedload(Staff.administrator_profile),
        child_staff.joinedload(Staff.psychologist_profile),
        child_staff.joinedload(Staff.teacher_profile),
        parent.joinedload(Person.parent_profile),
        parent.joinedload(Person.account).load_only(Account.tax_code),
        parent_member.joinedload(Member.student_profile),
        parent_member.joinedload(Member.course_participant_profile),
        parent_staff.joinedload(Staff.administrator_profile),
        parent_staff.joinedload(Staff.psychologist_profile),
        parent_staff.joinedload(Staff.teacher_profile),
        member.selectinload(Member.memberships),
        member.joinedload(Member.course_participant_profile),
        member.joinedload(Member.psychological_support_profile),
        own_enrollments.joinedload(SchoolEnrollment.school_study_program).joinedload(
            SchoolStudyProgram.school
        ),
        own_enrollments.joinedload(SchoolEnrollment.study_program),
        student.selectinload(Student.early_exit_schedules),
        student.selectinload(Student.tariffs),
        student.selectinload(Student.methodological_notes).joinedload(
            MethodologicalNote.author
        ),
        student.selectinload(Student.methodological_notes).selectinload(
            MethodologicalNote.images
        ),
        student.selectinload(Student.technical_notes).joinedload(TechnicalNote.author),
        student.selectinload(Student.technical_notes).selectinload(
            TechnicalNote.images
        ),
        student.selectinload(Student.teacher_notes).joinedload(TeacherNote.author),
        note_subjects.joinedload(TeacherNoteSubject.ministry_subject),
        note_subjects.joinedload(TeacherNoteSubject.association_subject),
        student.selectinload(Student.current_not_preferred_teachers).joinedload(
            StudentNotPreferredTeacher.person
        ),
        staff.joinedload(Staff.administrator_profile),
        staff.joinedload(Staff.psychologist_profile),
        competences.joinedload(TeachingCompetence.association_subject),
        competences.joinedload(TeachingCompetence.study_program),
        teacher.selectinload(Teacher.teacher_services),
        teacher.selectinload(Teacher.administrator_notes).joinedload(
            AdministratorNote.author
        ),
        teacher.selectinload(Teacher.administrator_notes).selectinload(
            AdministratorNote.images
        ),
    )


async def _get_person_or_404(db: AsyncSession, tax_code: str) -> Person:
    person = await db.get(Person, tax_code.upper())

    if person is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=tr(*_PERSON_NOT_FOUND_ERROR),
        )

    return person


async def _update_general_data(
    db: AsyncSession,
    person: Person,
    data: GeneralDataUpdate,
) -> None:
    await db.execute(
        update(Person)
        .where(Person.tax_code == person.tax_code)
        .values(
            first_name=data.first_name,
            last_name=data.last_name,
            gender=GenderEnum(data.gender),
            birth_date=data.birth_date,
            birth_city=data.birth_city,
            birth_nation=data.birth_nation,
            birth_province=data.birth_province,
            residence_type=data.residence_type,
            residence_address=data.residence_address,
            residence_street_number=data.residence_street_number,
            residence_city=data.residence_city,
            residence_province=data.residence_province,
            postal_code=data.postal_code,
            email=data.email,
            phone=data.phone,
        )
    )
    await db.flush()


async def _sync_parent_profile(
    db: AsyncSession,
    person: Person,
    *,
    is_parent: bool,
) -> None:
    if is_parent:
        existing = await db.scalar(
            select(Parent).where(Parent.tax_code == person.tax_code)
        )

        if existing is None:
            db.add(Parent(tax_code=person.tax_code))
            await db.flush()

        return

    await db.execute(delete(Parent).where(Parent.tax_code == person.tax_code))
    await db.flush()


async def _teacher_only_tax_codes(
    db: AsyncSession,
    tax_codes: Collection[str],
) -> set[str]:
    if not tax_codes:
        return set()

    rows = await db.scalars(
        select(Teacher.tax_code)
        .outerjoin(Student, Student.tax_code == Teacher.tax_code)
        .where(
            Teacher.tax_code.in_([code.upper() for code in tax_codes]),
            Student.tax_code.is_(None),
        )
    )

    return set(rows)


async def _teacher_children_of(db: AsyncSession, parent_tax_code: str) -> set[str]:
    children = await db.scalars(
        select(ParentalResponsibility.child_tax_code).where(
            ParentalResponsibility.parent_tax_code == parent_tax_code
        )
    )

    return await _teacher_only_tax_codes(db, list(children))


async def _assert_not_teacher_only(db: AsyncSession, tax_code: str) -> None:
    if await _teacher_only_tax_codes(db, [tax_code]):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_TEACHER_PARENTS_LOCKED_ERROR),
        )


def _is_adult(birth_date: date) -> bool:
    today = today_in_rome()
    before_birthday = (today.month, today.day) < (birth_date.month, birth_date.day)

    return today.year - birth_date.year - before_birthday >= _ADULT_AGE


# A teacher's parents change only from the teacher's record, and only while a
# minor. Returns the parents the edit drops from the teacher.
async def _check_teacher_relationships(
    db: AsyncSession,
    person: Person,
    payload: PersonUpdatePayload,
    roles: list[str],
    teacher_children: set[str],
) -> set[str]:
    relationships = payload.relationships

    if relationships is None:
        return set()

    minors = [minor.tax_code for minor in relationships.minors_tax_codes]

    if await _teacher_only_tax_codes(db, minors) - teacher_children:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_TEACHER_PARENTS_LOCKED_ERROR),
        )

    if _ROLE_CODE_TEACHER not in roles or _ROLE_CODE_STUDENT in roles:
        return set()

    before = set(
        await db.scalars(
            select(ParentalResponsibility.parent_tax_code).where(
                ParentalResponsibility.child_tax_code == person.tax_code
            )
        )
    )
    after = {parent.tax_code.upper() for parent in relationships.parents_tax_codes}

    if before != after and _is_adult(payload.general_data.birth_date):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_ADULT_TEACHER_PARENTS_ERROR),
        )

    return before - after


# Nothing but the teacher kept a parent on record: one left childless goes,
# unless they have a role of their own. Returns the photo to discard on commit.
async def _discard_childless_parent(db: AsyncSession, tax_code: str) -> str | None:
    remaining = await db.scalar(
        select(func.count())
        .select_from(ParentalResponsibility)
        .where(ParentalResponsibility.parent_tax_code == tax_code)
    )

    if remaining:
        return None

    parent = await _load_person_or_404(
        db,
        tax_code,
        joinedload(Person.member_profile),
        joinedload(Person.account),
    )

    if parent.member_profile is not None or parent.account is not None:
        await db.execute(delete(Parent).where(Parent.tax_code == tax_code))

        return None

    await db.execute(delete(Person).where(Person.tax_code == tax_code))

    return parent.profile_image_url


async def _create_parental_relationships(
    db: AsyncSession,
    person: Person,
    relationships: RelationshipsUpdate,
    *,
    is_parent: bool,
    kept_children: Collection[str] = (),
) -> None:
    if is_parent:
        for minor in relationships.minors_tax_codes:
            code = minor.tax_code.upper()

            if code == person.tax_code or code in kept_children:
                continue

            db.add(
                ParentalResponsibility(
                    parent_tax_code=person.tax_code,
                    child_tax_code=minor.tax_code,
                    authorized_pickup=minor.authorized_pickup,
                    pickup_restriction_reason=(
                        minor.pickup_restriction_reason
                        if not minor.authorized_pickup
                        else None
                    ),
                )
            )

    for parent_item in relationships.parents_tax_codes:
        if parent_item.tax_code == person.tax_code:
            continue

        db.add(
            ParentalResponsibility(
                parent_tax_code=parent_item.tax_code,
                child_tax_code=person.tax_code,
                authorized_pickup=parent_item.authorized_pickup,
                pickup_restriction_reason=(
                    parent_item.pickup_restriction_reason
                    if not parent_item.authorized_pickup
                    else None
                ),
            )
        )

    await db.flush()


# ISCRIVI: the consents given, the year in course on record, its fees paid now
# and whole, a new pupil's first package or month perhaps in part.
async def _join(
    db: AsyncSession,
    member: Member,
    joining: JoiningData,
    tariff: StudentTariffData | None,
) -> None:
    await db.refresh(member)
    today = today_in_rome()
    signed = (
        member.statute_acknowledged,
        member.regulation_acknowledged,
        member.video_surveillance_acknowledged,
    )

    if not all(signed):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_JOIN_CONSENTS_ERROR),
        )

    memberships = await db.scalars(
        select(Membership).where(Membership.member_tax_code == member.tax_code),
    )

    if enrolled_year(list(memberships), today) != today.year:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_JOIN_YEAR_ERROR),
        )

    if member.payment_method is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_JOIN_METHOD_ERROR),
        )

    if not (joining.fees.membership.paid and joining.fees.insurance.paid):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=FEES_NOW_ERROR.for_request(),
        )

    fees = first_fees(
        member.tax_code,
        today.year,
        joining.fees,
        member.payment_method,
        member.payment_method_other,
        today,
    )
    db.add_all(fees)
    await db.flush()
    first: StudentPayment | None = None

    if joining.first_paid:
        if tariff is None or tariff.kind == TariffKindEnum.HOURLY:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=tr(*_NO_TARIFF_ERROR),
            )

        first = await renew(
            db,
            member.tax_code,
            RenewalData(
                amount_cents=tariff.amount_cents,
                package_hours=tariff.package_hours,
                payment=PaymentData(
                    paid_on=today,
                    payment_method=member.payment_method,
                    payment_method_other=member.payment_method_other,
                ),
            ),
            now_in_rome(),
        )

    await pay_enrolment(db, fees, first, joining.paid_cents)


# Revoked years stay as they were; only revoke-membership writes a revocation.
async def _rewrite_memberships(
    db: AsyncSession,
    tax_code: str,
    incoming: Sequence[MembershipUpdateItem],
    *,
    losses: Losses,
) -> None:
    before = list(
        await db.scalars(
            select(Membership).where(Membership.member_tax_code == tax_code),
        ),
    )
    revoked = [
        row for row in before if row.revocation != MembershipRevocationEnum.NO
    ]
    revoked_years = {row.year for row in revoked}
    newest = max((row.year for row in before), default=None)

    # A new year comes only through the re-enrollment, which asks fees and tariff.
    if newest is not None and any(item.year > newest for item in incoming):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=tr(*_NEW_YEAR_ERROR),
        )

    await guard_lost_enrollment(
        db,
        tax_code,
        before,
        [*revoked, *(item for item in incoming if item.year not in revoked_years)],
        losses=losses,
        now=now_in_rome(),
    )

    await db.execute(
        delete(Membership).where(
            Membership.member_tax_code == tax_code,
            Membership.revocation == MembershipRevocationEnum.NO,
        )
    )
    await db.flush()

    for membership_data in incoming:
        if membership_data.year in revoked_years:
            continue

        db.add(
            Membership(
                member_tax_code=tax_code,
                year=membership_data.year,
                start_date=membership_data.start_date,
                end_date=membership_data.end_date,
                renewal_period_days=membership_data.renewal_period_days,
            )
        )

    await db.flush()


# A revoked latest membership closes the register for good.
async def _revoked_for_good(db: AsyncSession, tax_code: str) -> bool:
    latest = await db.scalar(
        select(Membership.revocation)
        .where(Membership.member_tax_code == tax_code)
        .order_by(Membership.year.desc())
        .limit(1),
    )

    return latest is not None and latest != MembershipRevocationEnum.NO


async def _update_member_data(
    db: AsyncSession,
    person: Person,
    member: Member,
    member_data: PersonMembershipsUpdate,
    *,
    keeps_health: bool,
    losses: Losses,
) -> None:
    assert_not_stale(
        member,
        member_data.expected_updated_at,
        entity_label=tr(*_MEMBERSHIPS_LABEL),
    )

    provided_fields = member_data.model_fields_set

    update_values: dict[str, Any] = {"updated_at": datetime.now(UTC)}

    if provided_fields & {"payment_method", "payment_method_other"}:
        payment_method = (
            PaymentMethodEnum(member_data.payment_method)
            if member_data.payment_method
            else None
        )
        update_values["payment_method"] = payment_method
        update_values["payment_method_other"] = (
            member_data.payment_method_other
            if payment_method == PaymentMethodEnum.OTHER
            else None
        )

    for field_name in _MEMBER_OPTIONAL_FIELDS:
        if field_name not in provided_fields:
            continue

        value = getattr(member_data, field_name)

        # Hidden for lack of consent: only a value given now replaces it.
        if keeps_health and field_name in _HEALTH_MEMBER_FIELDS and not value:
            continue

        update_values[field_name] = value

    await db.execute(
        update(Member).where(Member.tax_code == person.tax_code).values(**update_values)
    )

    # A revoked person's memberships are frozen.
    if not await _revoked_for_good(db, person.tax_code):
        await _rewrite_memberships(
            db,
            person.tax_code,
            member_data.memberships,
            losses=losses,
        )


async def _owes_first_tariff(
    db: AsyncSession,
    tax_code: str,
    school_enrollments: Sequence[SchoolEnrollmentUpdateItem],
) -> bool:
    today = today_in_rome()
    memberships = (
        await db.scalars(
            select(Membership).where(Membership.member_tax_code == tax_code),
        )
    ).all()

    if enrolled_year(memberships, today) is None:
        return False

    return await level_has_tariffs(db, school_enrollments, today)


# Certifications are edited on their own route: an edit never touches them.
async def _sync_student_profile(
    db: AsyncSession,
    person: Person,
    student_data: StudentUpdateData,
) -> None:
    if not student_data.school_enrollments:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_EMPTY_SCHOOL_HISTORY_ERROR),
        )

    years = [enrollment.start_year for enrollment in student_data.school_enrollments]

    if len(years) != len(set(years)):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_DUPLICATE_ENROLLMENT_YEAR_ERROR),
        )

    current_student = await db.scalar(
        select(Student).where(Student.tax_code == person.tax_code)
    )

    if current_student is not None:
        assert_not_stale(
            current_student,
            student_data.expected_updated_at,
            entity_label=tr(*_SCHOOL_ENROLLMENTS_LABEL),
        )

        await db.execute(
            update(Student)
            .where(Student.tax_code == person.tax_code)
            .values(
                authorized_early_exit=student_data.authorized_early_exit,
                early_exit_start_date=student_data.early_exit_start_date,
                early_exit_end_date=student_data.early_exit_end_date,
                updated_at=datetime.now(UTC),
            )
        )
    else:
        # A member enrolled this year becoming a pupil takes a tariff, as a new one.
        if student_data.tariff is None and await _owes_first_tariff(
            db,
            person.tax_code,
            student_data.school_enrollments,
        ):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=tr(*_NO_TARIFF_ERROR),
            )

        db.add(
            Student(
                tax_code=person.tax_code,
                authorized_early_exit=student_data.authorized_early_exit,
                early_exit_start_date=student_data.early_exit_start_date,
                early_exit_end_date=student_data.early_exit_end_date,
                tariffs=await first_tariffs(
                    db,
                    student_data.tariff,
                    _current_program(student_data.school_enrollments),
                    today_in_rome(),
                ),
            )
        )
        await db.flush()

    await db.execute(
        delete(EarlyExitSchedule).where(
            EarlyExitSchedule.student_tax_code == person.tax_code
        )
    )
    await db.execute(
        delete(SchoolEnrollment).where(
            SchoolEnrollment.student_tax_code == person.tax_code
        )
    )
    await db.flush()

    for enrollment_data in student_data.school_enrollments:
        db.add(
            SchoolEnrollment(
                student_tax_code=person.tax_code,
                start_year=enrollment_data.start_year,
                grade=enrollment_data.grade,
                study_program_id=enrollment_data.study_program_id,
                school_id=enrollment_data.school_id,
                homeschooling=enrollment_data.homeschooling,
            )
        )

    for ordinal, schedule_data in enumerate(student_data.early_exit_schedules, start=1):
        db.add(
            EarlyExitSchedule(
                student_tax_code=person.tax_code,
                ordinal=ordinal,
                weekdays=sorted(schedule_data.weekdays),
                exit_time=schedule_data.exit_time,
                reason=schedule_data.reason,
            )
        )


async def _delete_student_profile(
    db: AsyncSession,
    person: Person,
    losses: Losses,
) -> None:
    if await _holds(db, Student.tax_code, person.tax_code):
        await end_learning(db, person.tax_code, losses)

    await db.execute(
        delete(EarlyExitSchedule).where(
            EarlyExitSchedule.student_tax_code == person.tax_code
        )
    )
    await db.execute(
        delete(SchoolEnrollment).where(
            SchoolEnrollment.student_tax_code == person.tax_code
        )
    )
    await db.execute(delete(Student).where(Student.tax_code == person.tax_code))


async def _sync_course_participant(
    db: AsyncSession,
    person: Person,
    data: CourseParticipantUpdateData,
) -> None:
    existing = await db.scalar(
        select(CourseParticipant).where(CourseParticipant.tax_code == person.tax_code)
    )

    await assert_course_exists(db, data.course_type)

    if existing is None:
        db.add(
            CourseParticipant(
                tax_code=person.tax_code,
                medical_certificate_expiration=data.medical_certificate_expiration,
                course_type=data.course_type,
            )
        )
        return

    await db.execute(
        update(CourseParticipant)
        .where(CourseParticipant.tax_code == person.tax_code)
        .values(
            medical_certificate_expiration=data.medical_certificate_expiration,
            course_type=data.course_type,
        )
    )


async def _sync_psychological_support(
    db: AsyncSession,
    person: Person,
    data: PsychologicalSupportUpdateData,
) -> None:
    existing = await db.scalar(
        select(PsychologicalSupport).where(
            PsychologicalSupport.tax_code == person.tax_code
        )
    )

    if existing is None:
        db.add(
            PsychologicalSupport(
                tax_code=person.tax_code,
                start_date=data.start_date,
            )
        )
        return

    await db.execute(
        update(PsychologicalSupport)
        .where(PsychologicalSupport.tax_code == person.tax_code)
        .values(start_date=data.start_date)
    )


async def _sync_administrator_profile(
    db: AsyncSession,
    person: Person,
    admin_data: AdminUpdateData,
    collaboration_type: CollaborationTypeEnum,
) -> None:
    admin_role = AdministratorRoleEnum(admin_data.role)

    RoleService.assert_collaboration_type_consistent_with_admin_role(
        admin_role, collaboration_type
    )

    other_role = (
        admin_data.other_role if admin_role == AdministratorRoleEnum.OTHER else None
    )

    existing = await db.scalar(
        select(Administrator).where(Administrator.tax_code == person.tax_code)
    )

    if existing is None:
        db.add(
            Administrator(
                tax_code=person.tax_code,
                role=admin_role,
                other_role=other_role,
            )
        )
        return

    await db.execute(
        update(Administrator)
        .where(Administrator.tax_code == person.tax_code)
        .values(role=admin_role, other_role=other_role)
    )


# Asked of the database: the session may still hold a profile just deleted.
async def _is_teacher(db: AsyncSession, tax_code: str) -> bool:
    found = await db.scalar(select(Teacher.tax_code).where(Teacher.tax_code == tax_code))

    return found is not None


async def _sync_teacher_profile(
    db: AsyncSession,
    person: Person,
    teacher_data: TeacherUpdateData,
) -> None:
    existing = await db.scalar(
        select(Teacher).where(Teacher.tax_code == person.tax_code)
    )

    values: dict[str, Any] = {
        "is_high_school_student": teacher_data.is_high_school_student,
        "school_education": teacher_data.school_education,
        "university_education": teacher_data.university_education,
    }

    if existing is not None:
        entity_label = (
            tr(*_TEACHING_SUBJECTS_LABEL)
            if teacher_data.competences is not None
            else tr(*_TEACHER_DATA_LABEL)
        )
        assert_not_stale(
            existing,
            teacher_data.expected_updated_at,
            entity_label=entity_label,
        )

        await db.execute(
            update(Teacher)
            .where(Teacher.tax_code == person.tax_code)
            .values(**values, updated_at=datetime.now(UTC))
        )
    else:
        db.add(Teacher(tax_code=person.tax_code, **values))
        await db.flush()

    if teacher_data.competences is None and teacher_data.service_names is None:
        return

    if teacher_data.competences is not None:
        await replace_competences(
            db,
            person.tax_code,
            _competence_pairs(teacher_data.competences),
        )

    if teacher_data.service_names is not None:
        await _replace_teacher_services(db, person.tax_code, teacher_data.service_names)


def _competence_pairs(
    competences: list[TeacherCompetenceUpdateItem],
) -> set[tuple[int, int]]:
    return {
        (competence.subject_id, study_program_id)
        for competence in competences
        for study_program_id in competence.study_program_ids
    }


async def _replace_teacher_services(
    db: AsyncSession,
    tax_code: str,
    service_names: list[str],
) -> None:
    unique_names = set(service_names)

    if unique_names:
        existing = set(
            (
                await db.execute(
                    select(Service.name).where(Service.name.in_(unique_names))
                )
            )
            .scalars()
            .all()
        )
        missing = sorted(unique_names - existing)

        if missing:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=tr(*_UNKNOWN_SERVICES_ERROR).format(names=", ".join(missing)),
            )

    await replace_services(db, tax_code, unique_names)


async def _holds(
    db: AsyncSession,
    column: InstrumentedAttribute[str],
    tax_code: str,
) -> bool:
    return (await db.scalar(select(column).where(column == tax_code))) is not None


# Only without a history (end_teaching): settings go with the profile.
async def _delete_teacher_profile(
    db: AsyncSession,
    person: Person,
    losses: Losses,
) -> None:
    if await _holds(db, Teacher.tax_code, person.tax_code):
        await end_teaching(db, person.tax_code, losses)

    await db.execute(
        delete(TeachingCompetence).where(
            TeachingCompetence.teacher_tax_code == person.tax_code
        )
    )
    await db.execute(
        delete(TeacherService).where(TeacherService.teacher_tax_code == person.tax_code)
    )
    await db.execute(delete(Teacher).where(Teacher.tax_code == person.tax_code))


async def _sync_staff_profiles(
    db: AsyncSession,
    person: Person,
    roles: list[str],
    payload: PersonUpdatePayload,
    staff_data: StaffUpdateData,
    losses: Losses,
) -> None:
    iban = staff_data.iban or None

    existing_staff = await db.scalar(
        select(Staff).where(Staff.tax_code == person.tax_code)
    )

    if existing_staff is None:
        if staff_data.collaboration_type is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=tr(*_MISSING_COLLABORATION_ERROR),
            )

        collaboration_type = CollaborationTypeEnum(staff_data.collaboration_type)

        db.add(
            Staff(
                tax_code=person.tax_code,
                collaboration_type=collaboration_type,
                iban=iban,
                gross_compensation=staff_data.gross_compensation,
            )
        )
        await db.flush()
    else:
        # Left out, it stays: it changes in the Compensi tab.
        if "iban" in staff_data.model_fields_set:
            existing_staff.iban = iban

        collaboration_type = existing_staff.collaboration_type

        if staff_data.collaboration_type is not None:
            collaboration_type = CollaborationTypeEnum(staff_data.collaboration_type)

            if (
                collaboration_type != existing_staff.collaboration_type
                or staff_data.gross_compensation != existing_staff.gross_compensation
            ):
                await set_terms(
                    db,
                    existing_staff,
                    now_in_rome().date().replace(day=1),
                    collaboration_type,
                    staff_data.gross_compensation,
                )

    if _ROLE_CODE_ADMIN in roles and payload.admin_data:
        await _sync_administrator_profile(
            db,
            person,
            payload.admin_data,
            collaboration_type,
        )
    else:
        await db.execute(
            delete(Administrator).where(Administrator.tax_code == person.tax_code)
        )

    if _ROLE_CODE_TEACHER in roles and payload.teacher_data:
        await _sync_teacher_profile(db, person, payload.teacher_data)
    else:
        await _delete_teacher_profile(db, person, losses)

    if _ROLE_CODE_PSYCHOLOGIST in roles:
        existing_psychologist = await db.scalar(
            select(Psychologist).where(Psychologist.tax_code == person.tax_code)
        )

        if existing_psychologist is None:
            db.add(Psychologist(tax_code=person.tax_code))
    else:
        await db.execute(
            delete(Psychologist).where(Psychologist.tax_code == person.tax_code)
        )


async def _delete_staff_profiles(
    db: AsyncSession,
    person: Person,
    losses: Losses,
) -> None:
    if await _holds(db, Staff.tax_code, person.tax_code):
        if await _holds(db, Teacher.tax_code, person.tax_code):
            role = "Docente"
        elif await _holds(db, Administrator.tax_code, person.tax_code):
            role = "Amministratore"
        else:
            role = "Psicologo"

        await _delete_teacher_profile(db, person, losses)
        await end_staff(db, person.tax_code, role)

    await db.execute(
        delete(Administrator).where(Administrator.tax_code == person.tax_code)
    )
    await db.execute(
        delete(Psychologist).where(Psychologist.tax_code == person.tax_code)
    )
    await db.execute(delete(Staff).where(Staff.tax_code == person.tax_code))


async def _delete_all_member_profiles(
    db: AsyncSession,
    person: Person,
    *,
    losses: Losses,
) -> None:
    memberships = list(
        await db.scalars(
            select(Membership).where(Membership.member_tax_code == person.tax_code),
        ),
    )

    # Roles first: their history blocks before the enrollment's rules delete hours.
    await _delete_student_profile(db, person, losses)
    await db.execute(
        delete(CourseParticipant).where(CourseParticipant.tax_code == person.tax_code)
    )
    await db.execute(
        delete(PsychologicalSupport).where(
            PsychologicalSupport.tax_code == person.tax_code
        )
    )
    await _delete_staff_profiles(db, person, losses)

    # Fees go with the member row: the same rules as taking every year away.
    if memberships:
        await guard_lost_enrollment(
            db,
            person.tax_code,
            memberships,
            [],
            losses=losses,
            now=now_in_rome(),
        )

    await db.execute(
        delete(Membership).where(Membership.member_tax_code == person.tax_code)
    )
    await db.execute(delete(Member).where(Member.tax_code == person.tax_code))


async def _commit_person_update(db: AsyncSession) -> None:
    try:
        await db.commit()

    except IntegrityError as err:
        await db.rollback()
        error_message = str(err).lower()
        admin_uniqueness_detail = _admin_role_uniqueness_error_detail(error_message)

        if admin_uniqueness_detail:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=admin_uniqueness_detail,
            ) from err

        if "unique constraint" in error_message or "duplicate key" in error_message:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=tr(*_DUPLICATE_CONTACT_ERROR),
            ) from err

        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_CONSTRAINT_ERROR),
        ) from err

    except Exception as err:
        await db.rollback()
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=tr(*_INTERNAL_ERROR).format(error=err),
        ) from err


@router.get(
    "/",
    response_model=list[PersonResponse],
    dependencies=[Depends(require_role("ADMIN"))],
)
async def get_people(
    identity: CurrentIdentity,
    db: DbSession,
) -> list[PersonResponse]:
    stmt = select(Person).options(*_person_load_options())
    result = await db.execute(stmt)
    people = result.unique().scalars().all()

    return [
        _map_person_to_response(person, show_teacher_rating=identity.is_admin)
        for person in people
    ]


# For the edit windows: the years and roles a history holds.
async def _with_edit_locks(
    db: AsyncSession,
    person: Person,
    full: PersonResponse,
) -> PersonResponse:
    member = person.member_profile

    if member is None:
        return full

    kept = await kept_roles(db, person.tax_code)
    update: dict[str, Any] = {"kept_roles": kept.roles, "keeps_staff": kept.staff}

    if full.memberships:
        locks = await year_locks(db, person.tax_code, member.memberships, now_in_rome())
        update["memberships"] = [
            row.model_copy(
                update={
                    "locked": locks[row.year].locked,
                    "latest_start": locks[row.year].latest_start,
                }
            )
            for row in full.memberships
        ]

    return full.model_copy(update=update)


def _view(full: PersonResponse, fields: frozenset[str]) -> PersonResponse:
    return PersonResponse(**full.model_dump(include=set(fields)))


# Pickup settings stay with the administrators, even the reader's own.
def _with_children(full: PersonResponse, kept: frozenset[str]) -> PersonResponse:
    children = [
        child.model_copy(
            update={"authorized_pickup": None, "pickup_restriction_reason": None}
        )
        for child in full.children or []
        if child.fiscal_code in kept
    ]
    count = None if full.children_count is None else len(children)

    return full.model_copy(
        update={"children": children or None, "children_count": count}
    )


def _catalogue_entry(person: Person) -> PersonResponse:
    return _view(
        _map_person_to_response(person, show_teacher_rating=False),
        _PUPIL_VIEW_FIELDS,
    )


# Enrolled: the latest membership, unrevoked and inside its renewal window.
def _enrolled() -> ColumnElement[bool]:
    newer = aliased(Membership)

    return exists().where(
        Membership.member_tax_code == Member.tax_code,
        Membership.revocation == MembershipRevocationEnum.NO,
        lapse_day_column() > today_in_rome(),
        ~exists().where(
            newer.member_tax_code == Membership.member_tax_code,
            newer.year > Membership.year,
        ),
    )


# Collaborating enrolled teachers but the president, reduced, with every discipline
# they teach, whatever the reader's programme. Declared before /{tax_code}, which
# would otherwise claim it.
@router.get(
    "/teachers",
    response_model=list[PersonResponse],
    dependencies=[Depends(require_role("STUDENT", "PARENT"))],
)
async def get_active_teachers(db: DbSession) -> list[PersonResponse]:
    stmt = (
        select(Person)
        .join(Member, Member.tax_code == Person.tax_code)
        .join(Staff, Staff.tax_code == Member.tax_code)
        .join(Teacher, Teacher.tax_code == Staff.tax_code)
        .where(Member.collaborating_active.is_(True), _enrolled())
        .options(*_person_load_options())
        .order_by(Person.first_name, Person.last_name)
    )
    president = await president_tax_code(db)

    if president is not None:
        stmt = stmt.where(Teacher.tax_code != president)

    people = (await db.execute(stmt)).unique().scalars().all()

    return [_catalogue_entry(person) for person in people]


# Declared before /{tax_code}, which would otherwise claim it.
@router.get(
    "/students",
    response_model=list[PersonResponse],
    dependencies=[Depends(require_role("PSYCHOLOGIST"))],
)
async def get_followed_students(db: DbSession) -> list[PersonResponse]:
    stmt = (
        select(Person)
        .join(Member, Member.tax_code == Person.tax_code)
        .join(Student, Student.tax_code == Member.tax_code)
        .where(_enrolled(), Member.special_category_data_consent.is_(True))
        .options(*_person_load_options())
        .order_by(Person.first_name, Person.last_name)
    )
    people = (await db.execute(stmt)).unique().scalars().all()

    return [
        _view(
            _map_person_to_response(person, show_teacher_rating=False),
            _PSYCHOLOGIST_VIEW_FIELDS,
        )
        for person in people
    ]


# Own and children's records in full; a published lesson opens its pair, reduced.
@router.get("/{tax_code}", response_model=PersonResponse)
async def get_person(
    tax_code: str,
    identity: CurrentIdentity,
    db: DbSession,
) -> PersonResponse:
    code = tax_code.upper()

    stmt = (
        select(Person)
        .options(*_person_load_options())
        .where(Person.tax_code == code)
    )
    result = await db.execute(stmt)
    person = result.unique().scalar_one_or_none()

    if person is None:
        if identity.is_admin:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=tr(*_PERSON_NOT_FOUND_ERROR),
            )

        # Unknown codes are refused like hidden ones: the register must not be probed.
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(*_PERSON_FORBIDDEN_ERROR),
        )

    full = _map_person_to_response(person, show_teacher_rating=identity.is_admin)
    taught = await taught_subjects(db, identity, code)

    if taught is not None:
        await mark_unread(db, full, identity.tax_code)

    if identity.is_admin:
        return await _with_edit_locks(db, person, full)

    follows = "PSYCHOLOGIST" in identity.roles and is_followed(person.member_profile)

    # No notes for families; a following psychologist keeps the methodological ones.
    # Parents' records and pickup restrictions stay with the administrators.
    household = full.model_copy(
        update={
            "technical_notes": None,
            "teacher_notes": None,
            "administrator_notes": None,
            "methodological_notes": full.methodological_notes if follows else None,
            "parents": None,
        }
    )

    if code in identity.child_tax_codes:
        return household

    # A parent's record lists only their enrolled children; pupils never see their
    # own certifications, nor their tariff when a parent answers for them.
    if code == identity.tax_code:
        hidden: dict[str, Any] = {
            # Teachers read the administrators' notes on them.
            "administrator_notes": full.administrator_notes,
            "certification_types": [],
            "certification_other_detail": None,
            "certification_dsa_detail": None,
            "mandatory_psych_meetings_acknowledged": None,
        }

        own = household.model_copy(update=hidden)

        return _with_children(own, identity.child_tax_codes)

    # Only while a published lesson with the pupil is still to come, today included,
    # even past the pupil's enrollment: the lesson still has to be taught.
    if taught is not None:
        fields = _TEACHER_VIEW_FIELDS

        if follows:
            fields |= _PSYCHOLOGIST_VIEW_FIELDS

        return _view(diary_of_subjects(full, taught), fields)

    if follows:
        return _view(full, _PSYCHOLOGIST_VIEW_FIELDS)

    lessons = LessonRepository(db)

    for pupil in identity.own_student_tax_codes:
        if await lessons.has_paired(code, pupil):
            return _view(full, _PUPIL_VIEW_FIELDS)

    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail=tr(*_PERSON_FORBIDDEN_ERROR),
    )


@router.put(
    "/{tax_code}",
    status_code=status.HTTP_200_OK,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def update_person(
    tax_code: str,
    payload: PersonUpdatePayload,
    db: DbSession,
    identity: CurrentIdentity,
    background: BackgroundTasks,
) -> dict[str, str]:
    person = await _get_person_or_404(db, tax_code)

    if payload.general_data.tax_code.upper() != person.tax_code:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_TAX_CODE_IMMUTABLE_ERROR),
        )

    consented = bool(
        await db.scalar(
            select(Member.special_category_data_consent).where(
                Member.tax_code == person.tax_code
            )
        )
    )
    sent = (
        payload.member_data.special_category_data_consent
        if payload.member_data is not None
        else None
    )
    consenting = consented if sent is None else sent

    if not consented and not consenting and _brings_health_data(payload):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=health_data_without_consent_error(),
        )

    roles = [role.upper() for role in payload.roles]
    was_teacher = await _is_teacher(db, person.tax_code)

    # Self-demotion refused: only another admin may remove the role.
    if person.tax_code == identity.tax_code and _ROLE_CODE_ADMIN not in roles:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_OWN_ADMIN_ROLE_ERRORS[person.gender]),
        )

    losses = Losses(db, confirm=payload.confirm)
    await losses.open()

    await _update_general_data(db, person, payload.general_data)

    if _ROLE_CODE_PSYCHOLOGIST in roles and payload.psychological_support_data:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_PSYCHOLOGIST_SUPPORT_ERROR),
        )

    # Teacher children are managed from their own record: this rewrite keeps them.
    teacher_children = await _teacher_children_of(db, person.tax_code)
    kept_children = list(teacher_children)
    is_parent = _ROLE_CODE_PARENT in roles or bool(teacher_children)
    dropped_parents: set[str] = set()

    if payload.relationships is not None:
        dropped_parents = await _check_teacher_relationships(
            db,
            person,
            payload,
            roles,
            teacher_children,
        )

        await db.execute(
            delete(ParentalResponsibility).where(
                or_(
                    and_(
                        ParentalResponsibility.parent_tax_code == person.tax_code,
                        ParentalResponsibility.child_tax_code.not_in(kept_children),
                    ),
                    ParentalResponsibility.child_tax_code == person.tax_code,
                )
            )
        )
        await db.flush()

    await _sync_parent_profile(db, person, is_parent=is_parent)

    if payload.relationships is not None:
        await _create_parental_relationships(
            db,
            person,
            payload.relationships,
            is_parent=is_parent,
            kept_children=teacher_children,
        )

    discarded_images: list[str] = []

    for parent_tax_code in dropped_parents:
        image = await _discard_childless_parent(db, parent_tax_code)

        if image is not None:
            discarded_images.append(image)

    if any(role in roles for role in _MEMBER_ROLE_CODES):
        member = await db.scalar(
            select(Member).where(Member.tax_code == person.tax_code)
        )

        # One joins only through ISCRIVI, which brings the year's fees.
        joining = member is None

        if joining and payload.joining is None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=tr(*_ENROL_FIRST_ERROR),
            )

        if not joining and payload.joining is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=tr(*_ALREADY_MEMBER_ERROR),
            )

        if member is None:
            member = Member(
                tax_code=person.tax_code,
                consents_signed_at=today_in_rome(),
            )
            db.add(member)
            await db.flush()

        if payload.member_data:
            await _update_member_data(
                db,
                person,
                member,
                payload.member_data,
                keeps_health=not consented,
                losses=losses,
            )

        if _ROLE_CODE_STUDENT in roles and payload.student_data:
            await _sync_student_profile(db, person, payload.student_data)
        else:
            await _delete_student_profile(db, person, losses)

        # After the pupil's tariff: its first package or month may come with it.
        if payload.joining is not None:
            await _join(
                db,
                member,
                payload.joining,
                payload.student_data.tariff if payload.student_data else None,
            )

        if _ROLE_CODE_COURSE_PARTICIPANT in roles and payload.course_participant_data:
            await _sync_course_participant(
                db,
                person,
                payload.course_participant_data,
            )
        else:
            await db.execute(
                delete(CourseParticipant).where(
                    CourseParticipant.tax_code == person.tax_code
                )
            )

        # The edit forms never send it: it goes only with a psychologist's role.
        if payload.psychological_support_data:
            await _sync_psychological_support(
                db,
                person,
                payload.psychological_support_data,
            )
        elif _ROLE_CODE_PSYCHOLOGIST in roles:
            await db.execute(
                delete(PsychologicalSupport).where(
                    PsychologicalSupport.tax_code == person.tax_code
                )
            )

        if consented and not consenting:
            await erase_health_data(db, person.tax_code)

        needs_staff = any(role in roles for role in _STAFF_ROLE_CODES)

        if needs_staff and payload.staff_data:
            await _sync_staff_profiles(
                db,
                person,
                roles,
                payload,
                payload.staff_data,
                losses,
            )
        else:
            await _delete_staff_profiles(db, person, losses)
    else:
        await _delete_all_member_profiles(db, person, losses=losses)

    # One no longer a teacher: the reminder to rate them goes.
    batch = (
        await rating_updated(db, person.tax_code)
        if was_teacher and not await _is_teacher(db, person.tax_code)
        else push.joined([])
    )

    # Back in order by this edit, a blocked pupil's bookings unblock.
    reopened = await bookings_block.reopen_after_edit(
        db,
        person.tax_code,
        now_in_rome(),
        by=identity.tax_code,
    )

    await losses.settle()
    await _commit_person_update(db)
    background.add_task(push.deliver, push.joined([batch, reopened]))

    for image in discarded_images:
        discard_profile_image(image)

    return {
        "message": tr(*_UPDATE_SUCCESS_MESSAGE),
        "new_tax_code": person.tax_code,
    }


def _brings_health_data(payload: PersonUpdatePayload) -> bool:
    member = payload.member_data

    return bool(
        (member is not None and (member.allergies_notes or member.medications_notes))
        or payload.psychological_support_data is not None
    )


async def _commit_or_500(db: AsyncSession, error_template: str) -> None:
    try:
        await db.commit()

    except Exception as err:
        await db.rollback()
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=error_template.format(error=err),
        ) from err


async def _load_person_or_404(
    db: AsyncSession,
    tax_code: str,
    *options: ExecutableOption,
) -> Person:
    stmt = select(Person).options(*options).where(Person.tax_code == tax_code.upper())
    person = (await db.execute(stmt)).unique().scalar_one_or_none()

    if person is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=tr(*_PERSON_NOT_FOUND_ERROR),
        )

    return person


async def _get_parental_link_or_404(
    db: AsyncSession,
    child_tax_code: str,
    parent_tax_code: str,
) -> ParentalResponsibility:
    stmt = select(ParentalResponsibility).where(
        ParentalResponsibility.child_tax_code == child_tax_code.upper(),
        ParentalResponsibility.parent_tax_code == parent_tax_code.upper(),
    )
    link = (await db.execute(stmt)).scalar_one_or_none()

    if link is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=tr(*_PARENTAL_LINK_NOT_FOUND_ERROR),
        )

    return link


async def _assert_parental_link_absent(
    db: AsyncSession,
    child_tax_code: str,
    parent_tax_code: str,
    error_detail: str,
) -> None:
    stmt = select(ParentalResponsibility).where(
        ParentalResponsibility.child_tax_code == child_tax_code.upper(),
        ParentalResponsibility.parent_tax_code == parent_tax_code.upper(),
    )

    if (await db.execute(stmt)).scalar_one_or_none() is not None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=error_detail,
        )


async def _load_parent_with_profile(
    db: AsyncSession,
    parent_tax_code: str,
    error_detail: str,
) -> Person:
    stmt = (
        select(Person)
        .options(joinedload(Person.parent_profile))
        .where(Person.tax_code == parent_tax_code.upper())
    )
    parent = (await db.execute(stmt)).unique().scalar_one_or_none()

    if parent is None or parent.parent_profile is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=error_detail,
        )

    return parent


def _assert_unique_years(years: list[int], error_detail: str) -> None:
    if len(years) != len(set(years)):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=error_detail,
        )


# Parents and students may write it only during first access; administrators always.
def _assert_may_write_school_history(identity: CurrentIdentity, tax_code: str) -> None:
    if identity.is_admin:
        return

    own = "STUDENT" in identity.roles and tax_code == identity.tax_code
    a_child = "PARENT" in identity.roles and tax_code in identity.child_tax_codes

    if not (own or a_child):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(*_FORBIDDEN_SCHOOL_HISTORY_ERROR),
        )

    if identity.onboarding_completed:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(*_SCHOOL_HISTORY_CLOSED_ERROR),
        )


@router.put("/{tax_code}/school-enrollments", status_code=status.HTTP_200_OK)
async def update_person_school_enrollments(
    tax_code: str,
    payload: PersonSchoolEnrollmentsUpdate,
    identity: CurrentIdentity,
    db: DbSession,
) -> dict[str, str]:
    _assert_may_write_school_history(identity, tax_code.upper())

    if not payload.enrollments:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_EMPTY_SCHOOL_HISTORY_ERROR),
        )

    person = await _load_person_or_404(
        db,
        tax_code,
        joinedload(Person.member_profile)
        .joinedload(Member.student_profile)
        .joinedload(Student.school_enrollments),
    )

    member = person.member_profile

    if member is None or member.student_profile is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_NO_STUDENT_PROFILE_ERROR),
        )

    student = member.student_profile
    assert_not_stale(
        student,
        payload.expected_updated_at,
        entity_label=tr(*_SCHOOL_ENROLLMENTS_LABEL),
    )
    _assert_unique_years(
        [enrollment.start_year for enrollment in payload.enrollments],
        tr(*_DUPLICATE_ENROLLMENT_YEAR_ERROR),
    )

    student.updated_at = datetime.now(UTC)

    await db.execute(
        delete(SchoolEnrollment).where(
            SchoolEnrollment.student_tax_code == person.tax_code
        )
    )
    await db.flush()

    for enrollment_data in payload.enrollments:
        db.add(
            SchoolEnrollment(
                student_tax_code=person.tax_code,
                start_year=enrollment_data.start_year,
                grade=enrollment_data.grade,
                study_program_id=enrollment_data.study_program_id,
                school_id=enrollment_data.school_id,
                homeschooling=enrollment_data.homeschooling,
            )
        )

    await _commit_or_500(db, tr(*_GENERIC_COMMIT_ERROR))

    return {"message": tr(*_SCHOOL_YEARS_UPDATED_MESSAGE)}


@router.post(
    "/{tax_code}/parents",
    status_code=status.HTTP_200_OK,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def add_parental_responsibility(
    tax_code: str,
    payload: ParentUpdatePayload,
    db: DbSession,
) -> dict[str, str]:
    await _assert_not_teacher_only(db, tax_code)

    await _load_person_or_404(db, tax_code)
    await _load_parent_with_profile(
        db,
        payload.parent_tax_code,
        tr(*_NO_PARENT_PROFILE_ERROR),
    )
    await _assert_parental_link_absent(
        db,
        tax_code,
        payload.parent_tax_code,
        tr(*_PARENT_ALREADY_LINKED_ERROR),
    )

    existing_links = await db.execute(
        select(ParentalResponsibility).where(
            ParentalResponsibility.child_tax_code == tax_code.upper()
        )
    )

    if len(existing_links.scalars().all()) >= _MAX_PARENTS:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_MAX_PARENTS_ERROR),
        )

    db.add(
        ParentalResponsibility(
            parent_tax_code=payload.parent_tax_code.upper(),
            child_tax_code=tax_code.upper(),
            authorized_pickup=payload.authorized_pickup,
            pickup_restriction_reason=(
                payload.pickup_restriction_reason
                if not payload.authorized_pickup
                else None
            ),
        )
    )

    await _commit_or_500(db, _RAW_COMMIT_ERROR)

    return {"message": tr(*_PARENT_ADDED_MESSAGE)}


@router.put(
    "/{tax_code}/parents/{old_parent_tax_code}",
    status_code=status.HTTP_200_OK,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def update_parental_responsibility(
    tax_code: str,
    old_parent_tax_code: str,
    payload: ParentUpdatePayload,
    db: DbSession,
) -> dict[str, str]:
    await _assert_not_teacher_only(db, tax_code)

    link = await _get_parental_link_or_404(db, tax_code, old_parent_tax_code)

    restriction_reason = (
        payload.pickup_restriction_reason if not payload.authorized_pickup else None
    )

    if payload.parent_tax_code.upper() == old_parent_tax_code.upper():
        link.authorized_pickup = payload.authorized_pickup
        link.pickup_restriction_reason = restriction_reason

        await _commit_or_500(db, _RAW_COMMIT_ERROR)

        return {"message": tr(*_PICKUP_UPDATED_MESSAGE)}

    await _load_parent_with_profile(
        db,
        payload.parent_tax_code,
        tr(*_NEW_PARENT_NO_PROFILE_ERROR),
    )
    await _assert_parental_link_absent(
        db,
        tax_code,
        payload.parent_tax_code,
        tr(*_NEW_PARENT_ALREADY_LINKED_ERROR),
    )

    await db.delete(link)
    db.add(
        ParentalResponsibility(
            parent_tax_code=payload.parent_tax_code.upper(),
            child_tax_code=tax_code.upper(),
            authorized_pickup=payload.authorized_pickup,
            pickup_restriction_reason=restriction_reason,
        )
    )

    await _commit_or_500(db, _RAW_COMMIT_ERROR)

    return {"message": tr(*_PARENT_UPDATED_MESSAGE)}


@router.delete(
    "/{tax_code}/parents/{parent_tax_code}",
    status_code=status.HTTP_200_OK,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def delete_parental_responsibility(
    tax_code: str,
    parent_tax_code: str,
    db: DbSession,
) -> dict[str, str]:
    await _assert_not_teacher_only(db, tax_code)

    link = await _get_parental_link_or_404(db, tax_code, parent_tax_code)

    await db.delete(link)
    await _commit_or_500(db, _RAW_COMMIT_ERROR)

    return {"message": tr(*_LINK_REMOVED_MESSAGE)}


_ReportedValue = Annotated[
    str,
    StringConstraints(max_length=field_lengths.REPORT_VALUE),
]


@router.post("/{tax_code}/report-error", status_code=status.HTTP_200_OK)
async def report_person_error(
    tax_code: str,
    corrections: dict[str, _ReportedValue],
    identity: CurrentIdentity,
    db: DbSession,
    background: BackgroundTasks,
) -> dict[str, str]:
    target = tax_code.upper()
    own = target == identity.tax_code
    a_child = "PARENT" in identity.roles and target in identity.child_tax_codes

    if not (identity.is_admin or own or a_child):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(*_PERSON_FORBIDDEN_ERROR),
        )

    person = await db.get(Person, tax_code)

    if person is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=tr(*_PERSON_NOT_FOUND_ERROR),
        )

    full_name = f"{person.first_name} {person.last_name}"
    fields = _REPORT_FIELD_GAP.join(
        _REPORT_FIELD.format(
            field=escape(field),
            value=escape(value),
            muted=email_service.MUTED,
        )
        for field, value in corrections.items()
    )

    reporter = await db.get_one(Person, identity.tax_code)
    report, batch = await record_report(
        db,
        reporter,
        identity.active_role,
        ReportKindEnum.PERSONAL_DATA,
        person_tax_code=person.tax_code,
        corrections=list(corrections.items()),
    )

    try:
        rest = await send_to_readers(
            db,
            report,
            subject=_REPORT_EMAIL_SUBJECT.format(full_name=full_name),
            heading=_REPORT_EMAIL_HEADING,
            body=_REPORT_EMAIL_BODY.format(
                full_name=escape(full_name),
                tax_code=escape(person.tax_code),
                fields=fields,
                paper=email_service.PAPER,
                line=email_service.LINE,
                ink=email_service.INK,
                muted=email_service.MUTED,
            ),
        )

    except ReportNotSentError as err:
        await db.rollback()
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=tr(*_REPORT_EMAIL_ERROR).format(error=err),
        ) from err

    await db.commit()
    background.add_task(push.deliver, batch)
    background.add_task(deliver_rest, rest)

    return {"status": "success", "message": tr(*_REPORT_SENT_MESSAGE)}


@router.post(
    "/wizard/",
    status_code=status.HTTP_201_CREATED,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def wizard_create_person(
    payload: PersonWizardPayload,
    db: DbSession,
) -> dict[str, str]:
    minors = [minor.tax_code for minor in payload.relationships.minors_tax_codes]
    teachers = await _teacher_only_tax_codes(db, minors)

    # As on the teacher's record, an adult teacher's parents are frozen.
    if teachers:
        birth_dates = await db.scalars(
            select(Person.birth_date).where(Person.tax_code.in_(teachers))
        )

        if any(_is_adult(birth_date) for birth_date in birth_dates):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=tr(*_ADULT_TEACHER_PARENTS_ERROR),
            )

    try:
        new_person = await create_person_from_wizard(db, payload)

    except HTTPException as http_exc:
        await db.rollback()
        raise http_exc from None

    except IntegrityError as err:
        await db.rollback()
        error_message = str(err).lower()
        admin_uniqueness_detail = _admin_role_uniqueness_error_detail(error_message)

        if admin_uniqueness_detail:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=admin_uniqueness_detail,
            ) from err

        if "unique constraint" in error_message or "duplicate key" in error_message:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=tr(*_DUPLICATE_CONTACT_ERROR),
            ) from err

        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_CONSTRAINT_ERROR),
        ) from err

    except Exception as err:
        await db.rollback()
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=tr(*_WIZARD_CREATE_ERROR).format(error=err),
        ) from err

    return {"message": tr(*_PERSON_CREATED_MESSAGE), "tax_code": new_person.tax_code}


@router.post(
    "/wizard/enrollment-form",
    status_code=status.HTTP_200_OK,
    response_class=Response,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def wizard_enrollment_form(
    payload: EnrollmentFormRequest,
    db: DbSession,
) -> Response:
    try:
        pdf = await build_enrollment_form(db, payload)

    except Exception as err:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=tr(*_ENROLLMENT_FORM_ERROR).format(error=err),
        ) from err

    return Response(
        content=pdf,
        media_type="application/pdf",
        headers={
            "Content-Disposition": inline_disposition(
                enrollment_form_file_name(payload)
            )
        },
    )


@router.post(
    "/wizard/early-exit-form",
    status_code=status.HTTP_200_OK,
    response_class=Response,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def wizard_early_exit_form(
    payload: EnrollmentFormRequest,
) -> Response:
    return await _early_exit_form_response(payload)


# Refused rather than returned blank: an unauthorised exit has no form.
async def _early_exit_form_response(payload: EnrollmentFormRequest) -> Response:
    if not needs_early_exit_form(payload.person):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_NO_EARLY_EXIT_ERROR),
        )

    try:
        pdf = await build_early_exit_form(payload)

    except Exception as err:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=tr(*_EARLY_EXIT_FORM_ERROR).format(error=err),
        ) from err

    return Response(
        content=pdf,
        media_type="application/pdf",
        headers={
            "Content-Disposition": inline_disposition(
                early_exit_form_file_name(payload)
            )
        },
    )


@router.get(
    "/{tax_code}/enrollment-form",
    status_code=status.HTTP_200_OK,
    response_class=Response,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def person_enrollment_form(
    tax_code: str,
    db: DbSession,
) -> Response:
    stmt = (
        select(Person)
        .options(*_person_load_options())
        .where(Person.tax_code == tax_code.upper())
    )
    result = await db.execute(stmt)
    person = result.unique().scalar_one_or_none()

    if person is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=tr(*_PERSON_NOT_FOUND_ERROR),
        )

    payload = request_for_person(person, await member_fees(db, person.tax_code))
    member = person.member_profile
    signed_on: date | None = None

    # No longer enrolled: dated as signed at the last enrolment.
    if (
        member is not None
        and member.memberships
        and not RoleService.is_enrolled(member)
    ):
        signed_on = max(member.memberships, key=lambda row: row.year).start_date

    try:
        pdf = await build_enrollment_form(db, payload, signed_on=signed_on)

    except Exception as err:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=tr(*_ENROLLMENT_FORM_ERROR).format(error=err),
        ) from err

    return Response(
        content=pdf,
        media_type="application/pdf",
        headers={
            "Content-Disposition": inline_disposition(
                enrollment_form_file_name(payload, today=signed_on)
            )
        },
    )


@router.get(
    "/{tax_code}/early-exit-form",
    status_code=status.HTTP_200_OK,
    response_class=Response,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def person_early_exit_form(
    tax_code: str,
    db: DbSession,
) -> Response:
    stmt = (
        select(Person)
        .options(*_person_load_options())
        .where(Person.tax_code == tax_code.upper())
    )
    result = await db.execute(stmt)
    person = result.unique().scalar_one_or_none()

    if person is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=tr(*_PERSON_NOT_FOUND_ERROR),
        )

    return await _early_exit_form_response(request_for_person(person))


@router.get(
    "/{tax_code}/cessation-form",
    status_code=status.HTTP_200_OK,
    response_class=Response,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def person_cessation_form(
    tax_code: str,
    db: DbSession,
) -> Response:
    person = await _load_person_or_404(
        db,
        tax_code,
        joinedload(Person.member_profile)
        .selectinload(Member.memberships)
        .selectinload(Membership.revocation_details)
        .joinedload(MembershipRevocation.guardian),
        joinedload(Person.member_profile).joinedload(Member.staff_profile),
        selectinload(Person.parental_relationships),
    )

    member = person.member_profile
    latest = (
        max(member.memberships, key=lambda row: row.year)
        if member is not None and member.memberships
        else None
    )
    today = today_in_rome()
    # Not revoked: cause B once the renewal window has closed unrenewed.
    lapse = (
        await lapse_of(db, person, latest, today)
        if latest is not None and latest.revocation == MembershipRevocationEnum.NO
        else None
    )

    if latest is None or (
        latest.revocation == MembershipRevocationEnum.NO and lapse is None
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_NOT_REVOKED_ERROR),
        )

    try:
        if lapse is None:
            pdf = await build_cessation_form(person, latest)

        else:
            pdf = await build_lapse_form(
                person,
                latest,
                lapse,
                guardian=await _lapse_guardian(db, person, lapse.day),
                today=today,
            )

    except Exception as err:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=tr(*_CESSATION_FORM_ERROR).format(error=err),
        ) from err

    return Response(
        content=pdf,
        media_type="application/pdf",
        headers={
            "Content-Disposition": inline_disposition(
                cessation_form_file_name(
                    person,
                    latest.end_date if lapse is None else lapse.day,
                )
            )
        },
    )


# A minor with one parent: that parent; with two, the form is left for a hand.
async def _lapse_guardian(db: AsyncSession, person: Person, day: date) -> Person | None:
    parents = [relation.parent_tax_code for relation in person.parental_relationships]

    if not is_minor_on(person, day) or len(parents) != 1:
        return None

    return await db.get(Person, parents[0])


@router.post(
    "/{tax_code}/image",
    status_code=status.HTTP_200_OK,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def upload_profile_image(
    tax_code: str,
    db: DbSession,
    file: Annotated[UploadFile, File()],
) -> dict[str, str]:
    person = await db.get(Person, tax_code)

    if person is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=tr(*_PERSON_NOT_FOUND_ERROR),
        )

    image_url = store_profile_image(person.profile_image_url, await file.read())
    person.profile_image_url = image_url

    await db.commit()

    return {"profile_image_url": image_url}


@router.put(
    "/{tax_code}/memberships",
    status_code=status.HTTP_200_OK,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def update_person_memberships(
    tax_code: str,
    payload: PersonMembershipsEdit,
    db: DbSession,
    identity: CurrentIdentity,
    background: BackgroundTasks,
) -> dict[str, str]:
    if not payload.memberships:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_EMPTY_MEMBERSHIPS_ERROR),
        )

    person = await _load_person_or_404(
        db,
        tax_code,
        joinedload(Person.member_profile).joinedload(Member.memberships),
    )

    member = person.member_profile

    if member is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_NO_MEMBER_PROFILE_ERROR),
        )

    assert_not_stale(
        member,
        payload.expected_updated_at,
        entity_label=tr(*_MEMBERSHIPS_LABEL),
    )
    _assert_unique_years(
        [membership.year for membership in payload.memberships],
        tr(*_DUPLICATE_MEMBERSHIP_YEAR_ERROR),
    )

    # A revocation is final, corrections included.
    if await _revoked_for_good(db, person.tax_code):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_MEMBERSHIP_ALREADY_REVOKED_ERROR),
        )

    losses = Losses(db, confirm=payload.confirm)
    await losses.open()

    member.updated_at = datetime.now(UTC)

    await _rewrite_memberships(
        db,
        person.tax_code,
        payload.memberships,
        losses=losses,
    )
    reopened = await bookings_block.reopen_after_edit(
        db,
        person.tax_code,
        now_in_rome(),
        by=identity.tax_code,
    )

    await losses.settle()
    await _commit_or_500(db, tr(*_GENERIC_COMMIT_ERROR))
    background.add_task(push.deliver, reopened)

    return {"message": tr(*_MEMBERSHIPS_UPDATED_MESSAGE)}


@router.put(
    "/{tax_code}/revoke-membership",
    status_code=status.HTTP_200_OK,
    dependencies=[Depends(require_role("ADMIN"))],
)
async def revoke_person_membership(
    tax_code: str,
    payload: RevokeMembershipPayload,
    db: DbSession,
    identity: CurrentIdentity,
) -> dict[str, str]:
    # Self-revocation would drop one's own account and role for good.
    if tax_code.upper() == identity.tax_code:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_OWN_REVOCATION_ERROR),
        )

    person = await _load_person_or_404(
        db,
        tax_code,
        joinedload(Person.member_profile).joinedload(Member.memberships),
        selectinload(Person.parental_relationships),
    )

    member = person.member_profile

    if member is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_NO_MEMBER_PROFILE_ERROR),
        )

    assert_not_stale(
        member,
        payload.expected_updated_at,
        entity_label=tr(*_MEMBERSHIPS_LABEL),
    )

    if not member.memberships:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_NO_MEMBERSHIP_TO_REVOKE_ERROR),
        )

    latest_membership = max(
        member.memberships,
        key=lambda membership: membership.year,
    )

    if latest_membership.revocation != MembershipRevocationEnum.NO:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_MEMBERSHIP_ALREADY_REVOKED_ERROR),
        )

    lapses_on = lapse_day(
        latest_membership.end_date,
        latest_membership.renewal_period_days,
    )

    # Only a running membership can be revoked: same bound as _enrolled().
    if lapses_on <= today_in_rome():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_NO_MEMBERSHIP_TO_REVOKE_ERROR),
        )

    today = today_in_rome()

    # Revoked from its first day on, ending that day; before it, nothing runs yet.
    if latest_membership.start_date > today:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_MEMBERSHIP_NOT_STARTED_ERROR),
        )

    details = revocation_details(person, latest_membership, payload, today=today)

    latest_membership.end_date = today
    latest_membership.renewal_period_days = 0
    latest_membership.revocation = MembershipRevocationEnum(payload.revocation_type)

    db.add(details)

    member.updated_at = datetime.now(UTC)

    await stop_collaboration(db, member)

    account = await db.get(Account, person.tax_code)

    if account is not None:
        account.status = AccountStatusEnum.REVOKED
        await RefreshTokenRepository(db).revoke_all_for_account(person.tax_code)

    await _commit_or_500(db, tr(*_REVOKE_COMMIT_ERROR))

    return {"message": tr(*_MEMBERSHIP_REVOKED_MESSAGE)}


@router.put("/{tax_code}/teacher-competences", status_code=status.HTTP_200_OK)
async def update_teacher_competences(
    tax_code: str,
    payload: PersonTeacherCompetencesUpdate,
    identity: CurrentIdentity,
    db: DbSession,
) -> dict[str, str]:
    own = "TEACHER" in identity.roles and tax_code.upper() == identity.tax_code

    if not (identity.is_admin or own):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(*_PERSON_FORBIDDEN_ERROR),
        )

    if not payload.competences and not payload.service_names:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_EMPTY_COMPETENCES_ERROR),
        )

    person = await _load_person_or_404(
        db,
        tax_code,
        joinedload(Person.member_profile)
        .joinedload(Member.staff_profile)
        .joinedload(Staff.teacher_profile)
        .joinedload(Teacher.teaching_competences),
    )

    member = person.member_profile
    staff = member.staff_profile if member else None
    teacher = staff.teacher_profile if staff else None

    if teacher is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_NO_TEACHER_PROFILE_ERROR),
        )

    assert_not_stale(
        teacher,
        payload.expected_updated_at,
        entity_label=tr(*_TEACHING_SUBJECTS_LABEL),
    )

    teacher.updated_at = datetime.now(UTC)

    await replace_competences(db, person.tax_code, _competence_pairs(payload.competences))
    await _replace_teacher_services(db, person.tax_code, payload.service_names)

    await _commit_or_500(db, tr(*_GENERIC_COMMIT_ERROR))

    return {"message": tr(*_COMPETENCES_UPDATED_MESSAGE)}


# Admins reach any pupil with the consent, psychologists only those they follow.
async def _certified_student(
    db: AsyncSession,
    identity: IdentityContext,
    tax_code: str,
) -> Student:
    if not identity.is_admin:
        return await followed_student(db, tax_code)

    student = await db.scalar(
        select(Student)
        .options(joinedload(Student.member))
        .where(Student.tax_code == tax_code.upper())
    )

    if student is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_NO_STUDENT_PROFILE_ERROR),
        )

    if not student.member.special_category_data_consent:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=health_data_without_consent_error(),
        )

    return student


# Certifications only: the family's meeting acknowledgement stays theirs.
@router.put(
    "/{tax_code}/certifications",
    status_code=status.HTTP_204_NO_CONTENT,
    dependencies=[Depends(require_role("PSYCHOLOGIST", "ADMIN"))],
)
async def update_certifications(
    tax_code: str,
    payload: StudentCertificationsUpdate,
    identity: CurrentIdentity,
    db: DbSession,
) -> Response:
    student = await _certified_student(db, identity, tax_code)
    kinds = list(payload.certification_types)

    student.certification_types = kinds
    student.certification_other_detail = (
        payload.certification_other_detail
        if CertificationTypeEnum.OTHER in kinds
        else None
    )
    student.certification_dsa_detail = (
        payload.certification_dsa_detail if CertificationTypeEnum.DSA in kinds else None
    )

    await _commit_or_500(db, tr(*_GENERIC_COMMIT_ERROR))

    return Response(status_code=status.HTTP_204_NO_CONTENT)


# Whole list as of today; withdrawn rows are closed, not deleted, so past rankings
# still see them (added and withdrawn the same day leaves nothing).
@router.put("/{tax_code}/not-preferred-teachers", status_code=status.HTTP_200_OK)
async def update_not_preferred_teachers(
    tax_code: str,
    payload: PersonNotPreferredTeachersUpdate,
    identity: CurrentIdentity,
    db: DbSession,
) -> dict[str, str]:
    target = tax_code.upper()
    a_child = "PARENT" in identity.roles and target in identity.child_tax_codes
    themself = "STUDENT" in identity.roles and target == identity.tax_code

    if not (identity.is_admin or a_child or themself):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(*_FORBIDDEN_NOT_PREFERRED_TEACHERS_ERROR),
        )

    person = await _load_person_or_404(
        db,
        tax_code,
        joinedload(Person.member_profile).joinedload(Member.student_profile),
        selectinload(Person.parental_relationships),
    )

    # Parents speak for an answered-for pupil unless autonomous bookings are on.
    let_alone = themself and identity.autonomous_bookings

    answered_for = bool(person.parental_relationships)

    if answered_for and not (identity.is_admin or a_child or let_alone):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(*_FORBIDDEN_NOT_PREFERRED_TEACHERS_ERROR),
        )

    member = person.member_profile
    student = member.student_profile if member else None

    if student is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_NO_STUDENT_PROFILE_ERROR),
        )

    assert_not_stale(
        student,
        payload.expected_updated_at,
        entity_label=tr(*_NOT_PREFERRED_TEACHERS_LABEL),
    )

    # Bookings may change below, so serialize with the pupil's other writes.
    await lock_pupil(db, person.tax_code)

    # Never avoided; an older row on them closes on the next save.
    president = await president_tax_code(db)
    named = [code for code in payload.teacher_tax_codes if code != president]
    wanted = set(named)
    existing = set(
        await db.scalars(select(Teacher.tax_code).where(Teacher.tax_code.in_(wanted)))
    ) - guessed_tax_codes(wanted)
    missing = [code for code in named if code not in existing]

    if missing:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_UNKNOWN_TEACHERS_ERROR).format(codes=", ".join(missing)),
        )

    today = today_in_rome()
    open_rows = (
        await db.scalars(
            select(StudentNotPreferredTeacher).where(
                StudentNotPreferredTeacher.student_tax_code == person.tax_code,
                StudentNotPreferredTeacher.valid_to.is_(None),
            )
        )
    ).all()

    for row in open_rows:
        if row.teacher_tax_code in wanted:
            continue

        if row.valid_from == today:
            await db.delete(row)
        else:
            row.valid_to = today

    newly_avoided = wanted - {row.teacher_tax_code for row in open_rows}

    for code in newly_avoided:
        db.add(
            StudentNotPreferredTeacher(
                student_tax_code=person.tax_code,
                teacher_tax_code=code,
                valid_from=today,
            )
        )

    # Future bookings stop requesting them, or every write of those days is refused.
    asking = (
        list(
            await db.scalars(
                select(BookingPreferredTeacher.booking_id)
                .join(Booking, Booking.id == BookingPreferredTeacher.booking_id)
                .join(Presence, Presence.id == Booking.presence_id)
                .where(
                    BookingPreferredTeacher.teacher_tax_code.in_(newly_avoided),
                    Presence.student_tax_code == person.tax_code,
                    Presence.date >= today,
                ),
            ),
        )
        if newly_avoided
        else []
    )

    if asking:
        await db.execute(
            delete(BookingPreferredTeacher).where(
                BookingPreferredTeacher.teacher_tax_code.in_(newly_avoided),
                BookingPreferredTeacher.booking_id.in_(asking),
            ),
        )
        # Bump versions so a stale write cannot restore them.
        await db.execute(
            update(Booking).where(Booking.id.in_(asking)).values(updated_at=func.now()),
        )

    student.updated_at = datetime.now(UTC)

    await _commit_or_500(db, tr(*_GENERIC_COMMIT_ERROR))

    return {"message": tr(*_NOT_PREFERRED_TEACHERS_UPDATED_MESSAGE)}


# The narrow slice a teacher may change on their own; the rest needs a request.
@router.put("/{tax_code}/teacher-education", status_code=status.HTTP_200_OK)
async def update_teacher_education(
    tax_code: str,
    payload: OwnEducationData,
    identity: CurrentIdentity,
    db: DbSession,
) -> dict[str, str]:
    if not identity.is_admin and tax_code.upper() != identity.tax_code:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(*_FORBIDDEN_EDUCATION_ERROR),
        )

    person = await _load_person_or_404(
        db,
        tax_code,
        joinedload(Person.member_profile)
        .joinedload(Member.staff_profile)
        .joinedload(Staff.teacher_profile),
    )

    member = person.member_profile
    staff = member.staff_profile if member else None
    teacher = staff.teacher_profile if staff else None

    if teacher is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=tr(*_NO_TEACHER_PROFILE_ERROR),
        )

    if teacher.is_high_school_student and payload.university_education is not None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=university_education_at_high_school_error(),
        )

    teacher.school_education = payload.school_education
    teacher.university_education = payload.university_education
    teacher.updated_at = datetime.now(UTC)

    await _commit_or_500(db, tr(*_GENERIC_COMMIT_ERROR))

    return {"message": tr(*_EDUCATION_UPDATED_MESSAGE)}


# First access lets people rewrite their own and their children's contacts freely.
@router.put("/{tax_code}/contacts", status_code=status.HTTP_200_OK)
async def update_contacts(
    tax_code: str,
    payload: ContactsUpdate,
    identity: CurrentIdentity,
    db: DbSession,
) -> dict[str, str]:
    target = tax_code.upper()

    own = target == identity.tax_code
    a_child = "PARENT" in identity.roles and target in identity.child_tax_codes

    if not (identity.is_admin or own or a_child):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=tr(*_FORBIDDEN_CONTACTS_ERROR),
        )

    person = await _load_person_or_404(db, tax_code)

    person.email = payload.email
    person.phone = payload.phone

    await _commit_or_500(db, tr(*_GENERIC_COMMIT_ERROR))

    return {"message": tr(*_CONTACTS_UPDATED_MESSAGE)}
