from app.models.account import Account
from app.models.accounting_opening import (
    AccountingOpening,
    PupilOpening,
    TeacherOpening,
)
from app.models.administrator import Administrator
from app.models.administrator_note import AdministratorNote
from app.models.app_update import AppUpdate, AppUpdateImage, AppUpdateRead
from app.models.association_subject import AssociationSubject
from app.models.availability import Availability
from app.models.booking import Booking
from app.models.booking_preferred_teacher import BookingPreferredTeacher
from app.models.bookings_block import BookingsBlock
from app.models.calendar_activity import CalendarActivity
from app.models.calendar_band_lock import CalendarBandLock
from app.models.calendar_publication import CalendarPublication
from app.models.calendar_teacher_exclusion import CalendarTeacherExclusion
from app.models.calendar_teacher_note import CalendarTeacherNote
from app.models.collaboration_change import CollaborationChange
from app.models.compensation_term import CompensationTerm
from app.models.competence_waiver import CompetenceWaiver
from app.models.confirmed_hours import (
    ConfirmedBand,
    ConfirmedHours,
    ConfirmedVolunteering,
    HoursCorrection,
)
from app.models.course import Course
from app.models.course_participant import CourseParticipant
from app.models.early_exit_schedule import EarlyExitSchedule
from app.models.known_device import KnownDevice
from app.models.lesson import Lesson
from app.models.lesson_booking import LessonBooking
from app.models.lesson_discipline import LessonDiscipline
from app.models.member import Member
from app.models.membership import Membership
from app.models.membership_fee import MembershipFee
from app.models.membership_revocation import MembershipRevocation
from app.models.methodological_note import MethodologicalNote
from app.models.ministry_association_subject import MinistryAssociationSubject
from app.models.ministry_subject import MinistrySubject
from app.models.muted_notification_kind import MutedNotificationKind
from app.models.notice import Notice, NoticeExclusion, NoticeFile, NoticePin
from app.models.notification import Notification
from app.models.online_payment import OnlinePayment
from app.models.opening_day import OpeningDay
from app.models.parent import Parent
from app.models.parental_responsibility import ParentalResponsibility
from app.models.payment_balance import PaymentBalance
from app.models.payment_receipt import PaymentReceipt
from app.models.person import Person
from app.models.presence import Presence
from app.models.psychological_support import PsychologicalSupport
from app.models.psychologist import Psychologist
from app.models.push_device import PushDevice
from app.models.refresh_token import RefreshToken
from app.models.report import Report, ReportRead
from app.models.room import Room
from app.models.room_supervision import RoomSupervision
from app.models.school import School
from app.models.school_enrollment import SchoolEnrollment
from app.models.school_study_program import SchoolStudyProgram
from app.models.seen_tour import SeenTour
from app.models.service import Service
from app.models.staff import Staff
from app.models.standard_tariff import AnnualFees, StandardTariff
from app.models.student import Student
from app.models.student_hours import (
    StudentConfirmedBand,
    StudentConfirmedHours,
    StudentHoursCorrection,
)
from app.models.student_not_preferred_teacher import StudentNotPreferredTeacher
from app.models.student_note_image import StudentNoteImage
from app.models.student_note_read import StudentNoteRead
from app.models.student_payment import StudentPayment, StudentPaymentBand
from app.models.student_tariff import StudentTariff
from app.models.study_program import StudyProgram
from app.models.study_program_subject import StudyProgramSubject
from app.models.subject_requested import SubjectRequested
from app.models.tariff_to_agree import TariffToAgree
from app.models.teacher import Teacher
from app.models.teacher_note import TeacherNote, TeacherNoteSubject
from app.models.teacher_room_assignment import TeacherRoomAssignment
from app.models.teacher_service import TeacherService
from app.models.teaching_competence import TeachingCompetence
from app.models.technical_note import TechnicalNote
from app.models.terms import TermsAcceptance, TermsRequest
from app.models.volunteering import (
    VolunteeringMonth,
    VolunteeringRule,
    VolunteeringRuleChange,
)
from app.models.weekly_template import WeeklyTemplate

__all__ = [
    "Account",
    "AccountingOpening",
    "Administrator",
    "AdministratorNote",
    "AnnualFees",
    "AppUpdate",
    "AppUpdateImage",
    "AppUpdateRead",
    "AssociationSubject",
    "Availability",
    "Booking",
    "BookingPreferredTeacher",
    "BookingsBlock",
    "CalendarActivity",
    "CalendarBandLock",
    "CalendarPublication",
    "CalendarTeacherExclusion",
    "CalendarTeacherNote",
    "CollaborationChange",
    "CompensationTerm",
    "CompetenceWaiver",
    "ConfirmedBand",
    "ConfirmedHours",
    "ConfirmedVolunteering",
    "Course",
    "CourseParticipant",
    "EarlyExitSchedule",
    "HoursCorrection",
    "Lesson",
    "LessonBooking",
    "LessonDiscipline",
    "Member",
    "Membership",
    "MembershipFee",
    "MembershipRevocation",
    "MethodologicalNote",
    "MinistryAssociationSubject",
    "MinistrySubject",
    "KnownDevice",
    "MutedNotificationKind",
    "Notice",
    "NoticeExclusion",
    "NoticeFile",
    "NoticePin",
    "Notification",
    "OnlinePayment",
    "OpeningDay",
    "Parent",
    "ParentalResponsibility",
    "PaymentBalance",
    "PaymentReceipt",
    "Person",
    "Presence",
    "PsychologicalSupport",
    "Psychologist",
    "PupilOpening",
    "PushDevice",
    "RefreshToken",
    "Report",
    "ReportRead",
    "Room",
    "RoomSupervision",
    "School",
    "SchoolEnrollment",
    "SchoolStudyProgram",
    "SeenTour",
    "Service",
    "Staff",
    "StandardTariff",
    "Student",
    "StudentConfirmedBand",
    "StudentConfirmedHours",
    "StudentHoursCorrection",
    "StudentNotPreferredTeacher",
    "StudentNoteImage",
    "StudentNoteRead",
    "StudentPayment",
    "StudentPaymentBand",
    "StudentTariff",
    "StudyProgram",
    "StudyProgramSubject",
    "SubjectRequested",
    "TariffToAgree",
    "Teacher",
    "TeacherNote",
    "TeacherNoteSubject",
    "TeacherOpening",
    "TeacherRoomAssignment",
    "TeacherService",
    "TeachingCompetence",
    "TechnicalNote",
    "TermsAcceptance",
    "TermsRequest",
    "VolunteeringMonth",
    "VolunteeringRule",
    "VolunteeringRuleChange",
    "WeeklyTemplate",
]
