from datetime import date
from decimal import Decimal
from typing import Final, Self

from pydantic import BaseModel, Field, model_validator

from app.core import field_lengths
from app.core.i18n import tr
from app.core.membership_renewal import RENEWAL_PERIOD_DAYS
from app.schemas.membership_fees import MAX_AMOUNT_CENTS, WizardFeesData
from app.schemas.person import (
    BirthPlaceData,
    ParentalRelationshipInput,
    SchoolOrHomeschooling,
    StudentCertificationData,
    StudentEarlyExitData,
    StudentTariffChoice,
    TeacherEducationData,
    health_data_without_consent_error,
)
from app.schemas.student_payments import WizardTariffData
from app.schemas.validators import (
    OptionalOpeningCapitalStr,
    OptionalSentenceCaseStr,
    OptionalTitleCaseStr,
    TitleCaseStr,
    UpperCaseStr,
)

_MISSING_CONSENTS_ERROR: Final[tuple[str, str]] = (
    "Per completare l'iscrizione è necessario accettare: {consents}.",
    "To complete the enrolment you need to accept: {consents}.",
)

_MANDATORY_PSYCH_MEETINGS_ERROR: Final[tuple[str, str]] = (
    "È necessario prendere atto dei due incontri obbligatori con lo psicologo.",
    "You need to acknowledge the two mandatory meetings with the psychologist.",
)

_MISSING_PAYMENT_METHOD_ERROR: Final[tuple[str, str]] = (
    "È necessario indicare la modalità di pagamento.",
    "The payment method is required.",
)

_MANDATORY_CONSENTS: Final[tuple[tuple[str, tuple[str, str]], ...]] = (
    (
        "statute_acknowledged",
        ("presa visione dello Statuto", "acknowledgement of the Statute"),
    ),
    (
        "regulation_acknowledged",
        ("accettazione del Regolamento", "acceptance of the Regulations"),
    ),
    (
        "video_surveillance_acknowledged",
        (
            "consapevolezza della videosorveglianza",
            "awareness of the video surveillance",
        ),
    ),
)


class WizardGeneralData(BirthPlaceData):
    first_name: TitleCaseStr = Field(
        ...,
        min_length=1,
        max_length=field_lengths.PERSON_NAME,
    )
    last_name: TitleCaseStr = Field(
        ...,
        min_length=1,
        max_length=field_lengths.PERSON_NAME,
    )
    tax_code: str = Field(
        ...,
        min_length=field_lengths.TAX_CODE,
        max_length=field_lengths.TAX_CODE,
    )
    gender: str
    birth_date: date
    residence_type: TitleCaseStr = Field(..., max_length=field_lengths.RESIDENCE_TYPE)
    residence_address: TitleCaseStr = Field(..., max_length=field_lengths.ADDRESS)
    residence_street_number: UpperCaseStr = Field(
        ...,
        max_length=field_lengths.STREET_NUMBER,
    )
    residence_city: TitleCaseStr = Field(..., max_length=field_lengths.CITY)
    residence_province: str = Field(..., max_length=field_lengths.PROVINCE)
    postal_code: str = Field(..., max_length=field_lengths.POSTAL_CODE)
    email: str = Field(..., max_length=field_lengths.EMAIL)
    phone: str = Field(..., max_length=field_lengths.PHONE)


# No revocation: revoke-membership alone writes one.
class WizardMembershipData(BaseModel):
    year: int
    start_date: date
    end_date: date

    # The server's own rule: the days a client sends are ignored.
    @property
    def renewal_period_days(self) -> int:
        return RENEWAL_PERIOD_DAYS


class WizardMemberDataBase(BaseModel):
    memberships: list[WizardMembershipData] = Field(default_factory=list)
    # Only for someone enrolled in the current year.
    fees: WizardFeesData | None = None
    # An administrator's part payment of the fees and the first package or fee,
    # in that order: the money received; the rest is a balance.
    paid_cents: int | None = Field(None, gt=0, le=MAX_AMOUNT_CENTS)
    payment_method: str | None = None
    payment_method_other: OptionalSentenceCaseStr = Field(
        None,
        max_length=field_lengths.OTHER_DETAIL,
    )
    statute_acknowledged: bool
    regulation_acknowledged: bool
    video_surveillance_acknowledged: bool
    special_category_data_consent: bool
    newsletter_consent: bool
    founder: bool = False
    consents_signed_at: date | None = None
    emergency_contact_name: OptionalTitleCaseStr = Field(
        None,
        max_length=field_lengths.CONTACT_NAME,
    )
    emergency_contact_phone: str | None = Field(None, max_length=field_lengths.PHONE)
    allergies_notes: OptionalOpeningCapitalStr = Field(
        None,
        max_length=field_lengths.NOTES,
    )
    medications_notes: OptionalOpeningCapitalStr = Field(
        None,
        max_length=field_lengths.NOTES,
    )


class WizardMemberData(WizardMemberDataBase):
    @model_validator(mode="after")
    def _check_mandatory_consents(self) -> Self:
        missing = [
            tr(*label)
            for field_name, label in _MANDATORY_CONSENTS
            if not getattr(self, field_name)
        ]

        if missing:
            raise ValueError(
                tr(*_MISSING_CONSENTS_ERROR).format(consents=", ".join(missing))
            )

        return self

    # A payment recorded with the enrolment needs the method whole.
    @model_validator(mode="after")
    def _check_payment_method(self) -> Self:
        if self.payment_method == "OTHER" and not self.payment_method_other:
            raise ValueError(tr(*_MISSING_PAYMENT_METHOD_ERROR))

        return self


class WizardStaffData(BaseModel):
    collaboration_type: str
    iban: str | None = Field(None, max_length=field_lengths.IBAN)
    gross_compensation: Decimal | None = Field(None, ge=0, max_digits=10, decimal_places=2)


class WizardAdminData(BaseModel):
    role: str
    other_role: OptionalOpeningCapitalStr = Field(
        None,
        max_length=field_lengths.OTHER_ROLE,
    )


class WizardTeachingCompetence(BaseModel):
    subject_id: int
    study_program_ids: list[int]


class WizardTeacherData(TeacherEducationData):
    competences: list[WizardTeachingCompetence] = Field(default_factory=list)

    service_names: list[str] = Field(default_factory=list)


class WizardCourseParticipantData(BaseModel):
    medical_certificate_expiration: date | None = None
    course_type: str


class WizardPsychologicalSupportData(BaseModel):
    start_date: date


class WizardSchoolEnrollmentData(SchoolOrHomeschooling):
    start_year: int
    study_program_id: int
    school_class: str


class WizardStudentDataBase(
    StudentCertificationData,
    StudentEarlyExitData,
    StudentTariffChoice,
):
    tariff: WizardTariffData | None = None
    mandatory_psych_meetings_acknowledged: bool
    school_enrollments: list[WizardSchoolEnrollmentData] = Field(default_factory=list)


# Only on entry: a psychologist may record certifications the family never saw.
class WizardStudentData(WizardStudentDataBase):
    @model_validator(mode="after")
    def _check_mandatory_psych_meetings(self) -> Self:
        if self.certification_types and not self.mandatory_psych_meetings_acknowledged:
            raise ValueError(tr(*_MANDATORY_PSYCH_MEETINGS_ERROR))

        return self


class WizardRelationships(BaseModel):
    minors_tax_codes: list[ParentalRelationshipInput] = Field(default_factory=list)
    parents_tax_codes: list[ParentalRelationshipInput] = Field(default_factory=list)


class PersonWizardPayloadBase(BaseModel):
    general_data: WizardGeneralData
    roles: list[str]
    member_data: WizardMemberDataBase | None = None
    staff_data: WizardStaffData | None = None
    admin_data: WizardAdminData | None = None
    teacher_data: WizardTeacherData | None = None
    course_participant_data: WizardCourseParticipantData | None = None
    psychological_support_data: WizardPsychologicalSupportData | None = None
    student_data: WizardStudentDataBase | None = None
    relationships: WizardRelationships


class PersonWizardPayload(PersonWizardPayloadBase):
    member_data: WizardMemberData | None = None
    student_data: WizardStudentData | None = None

    @model_validator(mode="after")
    def _health_data_needs_consent(self) -> Self:
        member = self.member_data

        if member is not None and member.special_category_data_consent:
            return self

        if (
            (member is not None and (member.allergies_notes or member.medications_notes))
            or (self.student_data is not None and self.student_data.certification_types)
            or self.psychological_support_data is not None
        ):
            raise ValueError(health_data_without_consent_error())

        return self

    # The method goes with this year's fees, always paid with the enrolment:
    # whoever is not enrolled this year has none to give.
    @model_validator(mode="after")
    def _method_with_the_fees(self) -> Self:
        member = self.member_data
        tariff = self.student_data.tariff if self.student_data is not None else None
        asked = (member is not None and member.fees is not None) or (
            tariff is not None and tariff.paid
        )

        if asked and (member is None or member.payment_method is None):
            raise ValueError(tr(*_MISSING_PAYMENT_METHOD_ERROR))

        return self
