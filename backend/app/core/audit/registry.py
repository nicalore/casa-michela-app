from typing import Final

from app.core.audit.rules import ActorSource, AuditRule

RouteKey = tuple[str, str]

MUTATING_METHODS: Final[frozenset[str]] = frozenset(
    {"POST", "PUT", "PATCH", "DELETE"}
)


def _crud(
    prefix: str,
    entity: str,
    param: str,
    key: str = "id",
    body_fields: tuple[str, ...] = (),
) -> dict[RouteKey, AuditRule]:
    return {
        ("POST", f"{prefix}/"): AuditRule(
            f"{entity} creation",
            response_field=key,
            body_fields=body_fields,
        ),
        ("PUT", f"{prefix}/{{{param}}}"): AuditRule(
            f"{entity} modification",
            path_params=(param,),
        ),
        ("DELETE", f"{prefix}/{{{param}}}"): AuditRule(
            f"{entity} elimination",
            path_params=(param,),
        ),
    }


AUDIT_RULES: Final[dict[RouteKey, AuditRule]] = {
    **_crud(
        "/association-subjects",
        "Association subject",
        "subject_id",
        body_fields=("name",),
    ),
    ("POST", "/association-subjects/report-missing"): AuditRule(
        "Missing subject report",
        body_fields=("name",),
    ),
    ("POST", "/support/report-problem"): AuditRule("Problem report"),
    ("PUT", "/reports/{report_id}/resolve"): AuditRule(
        "Report resolution",
        path_params=("report_id",),
    ),
    **_crud(
        "/ministry-subjects",
        "Ministry subject",
        "subject_id",
        body_fields=("name",),
    ),
    **_crud("/schools", "School", "school_id", body_fields=("name",)),
    **_crud("/study-programs", "Study program", "program_id", body_fields=("name",)),
    **_crud("/rooms", "Room", "room_id", body_fields=("name",)),
    **_crud("/notices", "Notice", "notice_id"),
    **_crud("/app-updates", "App update", "update_id"),
    ("POST", "/app-updates/terms-requests"): AuditRule("Terms acceptance request"),
    # Sent on closing the message, with every update it showed.
    ("PUT", "/app-updates/seen"): AuditRule("App update read", body_fields=("ids",)),
    ("PUT", "/notices/{notice_id}/pin"): AuditRule(
        "Notice pin",
        path_params=("notice_id",),
        body_fields=("until",),
    ),
    ("DELETE", "/notices/{notice_id}/pin"): AuditRule(
        "Notice unpin",
        path_params=("notice_id",),
    ),
    **_crud("/lessons", "Lesson", "lesson_id"),
    ("DELETE", "/lessons/{lesson_date}/{band}"): AuditRule(
        "Band lessons elimination",
        path_params=("lesson_date", "band"),
    ),
    ("POST", "/calendar-generations/"): AuditRule(
        "Calendar generation",
        body_fields=("date", "band"),
    ),
    ("POST", "/calendar-generations/{generation_id}/proceed"): AuditRule(
        "Calendar generation continuation",
        path_params=("generation_id",),
    ),
    ("DELETE", "/calendar-generations/{generation_id}"): AuditRule(
        "Calendar generation cancellation",
        path_params=("generation_id",),
    ),
    **_crud("/bookings", "Booking", "booking_id"),
    **_crud(
        "/weekly-templates",
        "Weekly template",
        "template_id",
        body_fields=("weekday",),
    ),
    ("POST", "/weekly-templates/announce"): AuditRule(
        "Standard hours change announcement",
        body_fields=("effective_from",),
    ),
    **_crud(
        "/availabilities",
        "Availability",
        "availability_id",
        body_fields=("date", "teacher_tax_code"),
    ),
    ("PUT", "/presences/{presence_id}"): AuditRule(
        "Presence modification",
        path_params=("presence_id",),
    ),
    ("DELETE", "/presences/{presence_id}"): AuditRule(
        "Presence elimination",
        path_params=("presence_id",),
    ),
    **_crud(
        "/room-supervisions",
        "Room supervision",
        "supervision_id",
        body_fields=("date", "teacher_tax_code"),
    ),
    **_crud(
        "/calendar-activities",
        "Calendar activity",
        "activity_id",
        body_fields=("date", "band"),
    ),
    # Entities keyed by name: their responses carry no id.
    **_crud("/services", "Service", "name", key="name", body_fields=("name",)),
    **_crud("/courses", "Course", "name", key="name", body_fields=("name",)),
    # Opening days: two routes act on a whole day rather than on one row.
    ("POST", "/opening-days/"): AuditRule(
        "Opening day creation",
        response_field="id",
        body_fields=("date",),
    ),
    ("PUT", "/opening-days/{opening_day_id}"): AuditRule(
        "Opening day modification",
        path_params=("opening_day_id",),
    ),
    ("DELETE", "/opening-days/{opening_day_id}"): AuditRule(
        "Opening day elimination",
        path_params=("opening_day_id",),
    ),
    ("PUT", "/opening-days/day"): AuditRule(
        "Opening day replacement",
        body_fields=("date",),
    ),
    ("POST", "/opening-days/restore-standard"): AuditRule(
        "Standard hours restoration",
        body_fields=("date_from", "date_to"),
    ),
    ("POST", "/opening-days/announce"): AuditRule(
        "Opening hours change announcement",
        body_fields=("date_from", "date_to"),
    ),
    # Composite natural keys: the target is spelled out field by field.
    ("POST", "/lesson-requests/"): AuditRule(
        "Lesson request creation",
        body_fields=("date", "student_tax_code"),
    ),
    ("PUT", "/lesson-requests/"): AuditRule(
        "Lesson request replacement",
        body_fields=("date", "student_tax_code"),
    ),
    ("PUT", "/lesson-requests/days"): AuditRule(
        "Lesson request replacement over days",
        body_fields=("student_tax_code",),
    ),
    ("PUT", "/lesson-requests/notes"): AuditRule(
        "Booking note change",
        body_fields=("date", "band", "student_tax_code"),
    ),
    ("POST", "/teacher-room-assignments/"): AuditRule(
        "Teacher room assignment creation",
        body_fields=("date", "teacher_tax_code"),
    ),
    ("PUT", "/teacher-room-assignments/{day}"): AuditRule(
        "Room plan replacement",
        path_params=("day",),
    ),
    ("DELETE", "/teacher-room-assignments/{day}/{teacher_tax_code}"): AuditRule(
        "Teacher room assignment elimination",
        path_params=("day", "teacher_tax_code"),
    ),
    ("POST", "/calendar-publications/"): AuditRule(
        "Band publication",
        body_fields=("date", "band"),
    ),
    ("DELETE", "/calendar-publications/{publication_date}/{band}"): AuditRule(
        "Band unpublication",
        path_params=("publication_date", "band"),
    ),
    ("POST", "/calendar-publications/{publication_date}/{band}/draft"): AuditRule(
        "Band draft reopening",
        path_params=("publication_date", "band"),
    ),
    ("DELETE", "/calendar-publications/{publication_date}/{band}/draft"): AuditRule(
        "Band draft closure",
        path_params=("publication_date", "band"),
    ),
    ("POST", "/calendar-publications/{publication_date}/{band}/discard"): AuditRule(
        "Band draft discard",
        path_params=("publication_date", "band"),
    ),
    ("POST", "/calendar-teacher-exclusions/"): AuditRule(
        "Teacher exclusion creation",
        body_fields=("date", "band", "teacher_tax_code"),
    ),
    (
        "DELETE",
        "/calendar-teacher-exclusions/{exclusion_date}/{band}/{teacher_tax_code}",
    ): AuditRule(
        "Teacher readmission",
        path_params=("exclusion_date", "band", "teacher_tax_code"),
    ),
    ("PUT", "/calendar-teacher-notes/"): AuditRule(
        "Notes for teachers change",
        body_fields=("date", "band"),
    ),
    ("POST", "/people/wizard/"): AuditRule(
        "Person creation",
        response_field="tax_code",
        body_fields=("general_data.tax_code",),
    ),
    ("POST", "/people/wizard/enrollment-form"): AuditRule(
        "Enrollment form generation",
        body_fields=("person.general_data.tax_code",),
    ),
    ("POST", "/people/wizard/early-exit-form"): AuditRule(
        "Early exit form generation",
        body_fields=("person.general_data.tax_code",),
    ),
    ("GET", "/people/{tax_code}/enrollment-form"): AuditRule(
        "Enrollment form download",
        path_params=("tax_code",),
    ),
    ("GET", "/people/{tax_code}/early-exit-form"): AuditRule(
        "Early exit form download",
        path_params=("tax_code",),
    ),
    ("GET", "/people/{tax_code}/cessation-form"): AuditRule(
        "Cessation form download",
        path_params=("tax_code",),
    ),
    ("PUT", "/people/{tax_code}"): AuditRule(
        "Person modification",
        path_params=("tax_code",),
    ),
    ("PUT", "/people/{tax_code}/contacts"): AuditRule(
        "Contacts modification",
        path_params=("tax_code",),
    ),
    ("PUT", "/people/{tax_code}/school-enrollments"): AuditRule(
        "School enrollment modification",
        path_params=("tax_code",),
    ),
    ("POST", "/people/{tax_code}/parents"): AuditRule(
        "Parental responsibility creation",
        path_params=("tax_code",),
        body_fields=("parent_tax_code",),
    ),
    ("PUT", "/people/{tax_code}/parents/{old_parent_tax_code}"): AuditRule(
        "Parental responsibility modification",
        path_params=("tax_code", "old_parent_tax_code"),
    ),
    ("DELETE", "/people/{tax_code}/parents/{parent_tax_code}"): AuditRule(
        "Parental responsibility elimination",
        path_params=("tax_code", "parent_tax_code"),
    ),
    ("POST", "/people/{tax_code}/report-error"): AuditRule(
        "Person data error report",
        path_params=("tax_code",),
    ),
    ("POST", "/people/{tax_code}/image"): AuditRule(
        "Profile image upload",
        path_params=("tax_code",),
    ),
    ("PUT", "/people/{tax_code}/memberships"): AuditRule(
        "Membership modification",
        path_params=("tax_code",),
    ),
    ("PUT", "/people/{tax_code}/revoke-membership"): AuditRule(
        "Enrollment revocation",
        path_params=("tax_code",),
    ),
    ("POST", "/people/{tax_code}/re-enrollment"): AuditRule(
        "Re-enrollment",
        path_params=("tax_code",),
        body_fields=("start_date", "payment_method", "paid_cents"),
    ),
    ("PUT", "/people/{tax_code}/collaboration"): AuditRule(
        "Collaboration change",
        path_params=("tax_code",),
    ),
    ("PUT", "/people/{tax_code}/compensation/iban"): AuditRule(
        "Bank account change",
        path_params=("tax_code",),
    ),
    ("PUT", "/people/{tax_code}/compensation"): AuditRule(
        "Compensation change",
        path_params=("tax_code",),
        body_fields=("year", "month", "collaboration_type"),
    ),
    ("POST", "/people/{tax_code}/payments/annual-renewal"): AuditRule(
        "January enrolment renewal",
        path_params=("tax_code",),
        body_fields=("membership_cents", "insurance_cents", "payment.paid_on"),
    ),
    ("POST", "/people/{tax_code}/payments/renewal"): AuditRule(
        "Student renewal",
        path_params=("tax_code",),
        body_fields=("amount_cents", "package_hours", "paid_cents"),
    ),
    ("POST", "/people/{tax_code}/payments/tariff"): AuditRule(
        "Student tariff change",
        path_params=("tax_code",),
        body_fields=("kind", "amount_cents", "package_hours", "paid_cents"),
    ),
    ("POST", "/people/{tax_code}/payments/return"): AuditRule(
        "Student tariff on return",
        path_params=("tax_code",),
        body_fields=(
            "keep",
            "tariff.kind",
            "tariff.amount_cents",
            "tariff.package_hours",
            "paid_cents",
            "activate",
        ),
    ),
    ("POST", "/people/{tax_code}/payments/ahead"): AuditRule(
        "Student hours paid ahead",
        path_params=("tax_code",),
        body_fields=("minutes", "cents_per_hour", "paid_cents"),
    ),
    ("POST", "/people/{tax_code}/payments/settlement"): AuditRule(
        "Student hours settlement",
        path_params=("tax_code",),
        body_fields=("hours_kind", "cents_per_hour"),
    ),
    ("POST", "/people/{tax_code}/payments/settlements"): AuditRule(
        "Settlement of what is owed",
        path_params=("tax_code",),
        body_fields=("fee_ids", "balance_ids", "paid_cents"),
    ),
    ("POST", "/people/{tax_code}/payments/fees/{fee_id}/settlement"): AuditRule(
        "Membership fee settlement",
        path_params=("tax_code", "fee_id"),
        body_fields=("paid_on", "payment_method"),
    ),
    ("POST", "/people/{tax_code}/payments/bookings-block"): AuditRule(
        "Student bookings block",
        path_params=("tax_code",),
    ),
    ("DELETE", "/people/{tax_code}/payments/bookings-block"): AuditRule(
        "Student bookings unblock",
        path_params=("tax_code",),
    ),
    ("POST", "/people/{tax_code}/payments/checkout"): AuditRule(
        "Online payment started",
        path_params=("tax_code",),
        response_field="id",
    ),
    ("POST", "/online-payments/{payment_id}/close"): AuditRule(
        "Online payment closed",
        path_params=("payment_id",),
        response_field="state",
    ),
    ("DELETE", "/people/{tax_code}/payments/{payment_id}"): AuditRule(
        "Student payment cancellation",
        path_params=("tax_code", "payment_id"),
    ),
    ("DELETE", "/people/{tax_code}/payments/fees/{fee_id}/settlement"): AuditRule(
        "Membership fee payment cancellation",
        path_params=("tax_code", "fee_id"),
    ),
    ("DELETE", "/people/{tax_code}/payments/balances/{balance_id}/settlement"): AuditRule(
        "Balance payment cancellation",
        path_params=("tax_code", "balance_id"),
    ),
    ("PUT", "/standard-tariffs/levels/{level}"): AuditRule(
        "Standard tariffs change",
        path_params=("level",),
        body_fields=(
            "hourly_enabled",
            "hourly_cents",
            "package_enabled",
            "package_cents",
            "package_hours",
            "monthly_enabled",
            "monthly_cents",
            "weekend_online_cents",
        ),
    ),
    ("PUT", "/standard-tariffs/fees"): AuditRule(
        "Annual fees change",
        body_fields=("membership_cents", "insurance_cents"),
    ),
    ("PUT", "/accounting/opening/teachers/{tax_code}"): AuditRule(
        "Initial set-up of a teacher",
        path_params=("tax_code",),
        body_fields=("collaboration_type", "gross_compensation", "gross"),
    ),
    ("PUT", "/accounting/opening/pupils/{tax_code}"): AuditRule(
        "Initial set-up of a pupil",
        path_params=("tax_code",),
        body_fields=(
            "kind",
            "amount_cents",
            "package_hours",
            "package_ended",
            "left_minutes",
            "due_minutes",
            "weekend_minutes",
        ),
    ),
    ("POST", "/accounting/opening/close"): AuditRule("Initial set-up closed"),
    ("PUT", "/people/{tax_code}/compensation/volunteering"): AuditRule(
        "Volunteering rule change",
        path_params=("tax_code",),
        body_fields=("year", "month", "rule"),
    ),
    ("PUT", "/accounting/teacher-hours/{day}/{band}/{tax_code}"): AuditRule(
        "Teacher hours correction",
        path_params=("day", "band", "tax_code"),
    ),
    ("POST", "/accounting/teacher-hours/{day}/{band}"): AuditRule(
        "Teacher added to the hours",
        path_params=("day", "band"),
        body_fields=("tax_code",),
    ),
    ("DELETE", "/accounting/teacher-hours/{day}/{band}/{tax_code}"): AuditRule(
        "Teacher hours back to the calendar",
        path_params=("day", "band", "tax_code"),
    ),
    ("POST", "/accounting/teacher-hours/{day}/{band}/confirm"): AuditRule(
        "Teacher hours confirmation",
        path_params=("day", "band"),
    ),
    ("POST", "/accounting/teacher-hours/{day}/{band}/reopen"): AuditRule(
        "Teacher hours reopened",
        path_params=("day", "band"),
    ),
    ("PUT", "/accounting/student-hours/{day}/{band}/{tax_code}"): AuditRule(
        "Student hours correction",
        path_params=("day", "band", "tax_code"),
        body_fields=("in_tariff",),
    ),
    ("POST", "/accounting/student-hours/{day}/{band}"): AuditRule(
        "Student added to the hours",
        path_params=("day", "band"),
        body_fields=("tax_code",),
    ),
    ("DELETE", "/accounting/student-hours/{day}/{band}/{tax_code}"): AuditRule(
        "Student hours back to the calendar",
        path_params=("day", "band", "tax_code"),
    ),
    ("POST", "/accounting/student-hours/{day}/{band}/confirm"): AuditRule(
        "Student hours confirmation",
        path_params=("day", "band"),
    ),
    ("POST", "/accounting/student-hours/{day}/{band}/reopen"): AuditRule(
        "Student hours reopened",
        path_params=("day", "band"),
    ),
    ("PUT", "/accounting/teacher-month/{year}/{month}/{tax_code}/volunteering"): (
        AuditRule(
            "Volunteering rule change",
            path_params=("year", "month", "tax_code"),
            body_fields=("rule",),
        )
    ),
    ("PUT", "/accounting/teacher-month/{year}/{month}/{tax_code}/receipt"): (
        AuditRule(
            "Payment receipt upload",
            path_params=("year", "month", "tax_code"),
        )
    ),
    ("DELETE", "/accounting/teacher-month/{year}/{month}/{tax_code}/receipt"): (
        AuditRule(
            "Payment receipt deletion",
            path_params=("year", "month", "tax_code"),
        )
    ),
    ("PUT", "/people/{tax_code}/teacher-competences"): AuditRule(
        "Teacher competences modification",
        path_params=("tax_code",),
    ),
    ("PUT", "/people/{tax_code}/teacher-education"): AuditRule(
        "Teacher education modification",
        path_params=("tax_code",),
    ),
    ("PUT", "/people/{tax_code}/not-preferred-teachers"): AuditRule(
        "Not preferred teachers modification",
        path_params=("tax_code",),
    ),
    ("PUT", "/people/{tax_code}/certifications"): AuditRule(
        "Certifications modification",
        path_params=("tax_code",),
    ),
    ("POST", "/people/{tax_code}/methodological-notes/"): AuditRule(
        "Methodological note creation",
        path_params=("tax_code",),
        response_field="id",
    ),
    ("PUT", "/people/{tax_code}/methodological-notes/{note_id}"): AuditRule(
        "Methodological note modification",
        path_params=("tax_code", "note_id"),
    ),
    ("DELETE", "/people/{tax_code}/methodological-notes/{note_id}"): AuditRule(
        "Methodological note elimination",
        path_params=("tax_code", "note_id"),
    ),
    ("POST", "/people/{tax_code}/technical-notes/"): AuditRule(
        "Technical note creation",
        path_params=("tax_code",),
        response_field="id",
    ),
    ("PUT", "/people/{tax_code}/technical-notes/{note_id}"): AuditRule(
        "Technical note modification",
        path_params=("tax_code", "note_id"),
    ),
    ("DELETE", "/people/{tax_code}/technical-notes/{note_id}"): AuditRule(
        "Technical note elimination",
        path_params=("tax_code", "note_id"),
    ),
    ("POST", "/people/{tax_code}/administrator-notes/"): AuditRule(
        "Administrator note creation",
        path_params=("tax_code",),
        response_field="id",
    ),
    ("PUT", "/people/{tax_code}/administrator-notes/{note_id}"): AuditRule(
        "Administrator note modification",
        path_params=("tax_code", "note_id"),
    ),
    ("DELETE", "/people/{tax_code}/administrator-notes/{note_id}"): AuditRule(
        "Administrator note elimination",
        path_params=("tax_code", "note_id"),
    ),
    ("PUT", "/people/{tax_code}/evaluation/{criterion}"): AuditRule(
        "Teacher evaluation change",
        path_params=("tax_code", "criterion"),
    ),
    ("POST", "/lessons/{lesson_id}/teacher-notes/"): AuditRule(
        "Teacher note creation",
        path_params=("lesson_id",),
        response_field="id",
    ),
    ("DELETE", "/people/{tax_code}/teacher-notes/{note_id}"): AuditRule(
        "Teacher note elimination",
        path_params=("tax_code", "note_id"),
    ),
    ("POST", "/people/{tax_code}/account"): AuditRule(
        "Account creation",
        path_params=("tax_code",),
    ),
    ("POST", "/people/{tax_code}/account/password-change"): AuditRule(
        "Forced password change",
        path_params=("tax_code",),
    ),
    ("POST", "/people/{tax_code}/account/password-reset-email"): AuditRule(
        "Password reset email",
        path_params=("tax_code",),
    ),
    ("PUT", "/people/{tax_code}/account/autonomous-bookings"): AuditRule(
        "Autonomous bookings change",
        path_params=("tax_code",),
    ),
    ("POST", "/people/{tax_code}/account/suspension"): AuditRule(
        "Account suspension",
        path_params=("tax_code",),
    ),
    ("DELETE", "/people/{tax_code}/account/suspension"): AuditRule(
        "Account reactivation",
        path_params=("tax_code",),
    ),
    ("DELETE", "/people/{tax_code}/account/lock"): AuditRule(
        "Account unlock",
        path_params=("tax_code",),
    ),
    ("DELETE", "/people/{tax_code}/account/sessions"): AuditRule(
        "Account sessions revocation",
        path_params=("tax_code",),
    ),
    ("DELETE", "/people/{tax_code}/account/sessions/{session_id}"): AuditRule(
        "Account session revocation",
        path_params=("tax_code", "session_id"),
    ),
    # Auth: the actor is whoever the request claims, as no bearer token is guaranteed.
    ("POST", "/auth/login"): AuditRule(
        "Authentication",
        actor_fallback=ActorSource.BODY_USERNAME,
    ),
    ("POST", "/auth/refresh"): AuditRule(
        "Token refresh",
        actor_fallback=ActorSource.BODY_REFRESH_TOKEN,
    ),
    ("POST", "/auth/logout"): AuditRule(
        "Logout",
        actor_fallback=ActorSource.BODY_REFRESH_TOKEN,
    ),
    ("DELETE", "/auth/sessions"): AuditRule("Other sessions revocation"),
    ("DELETE", "/auth/sessions/{session_id}"): AuditRule(
        "Session revocation",
        path_params=("session_id",),
    ),
    ("PUT", "/auth/active-role"): AuditRule(
        "Active role change",
        body_fields=("role",),
    ),
    ("POST", "/auth/complete-onboarding"): AuditRule("Onboarding completion"),
    ("POST", "/auth/accept-terms"): AuditRule("Terms acceptance"),
    ("POST", "/auth/profile-image"): AuditRule("Profile image upload"),
    ("DELETE", "/auth/profile-image"): AuditRule("Profile image removal"),
    ("POST", "/auth/change-password"): AuditRule(
        "Password change",
        actor_fallback=ActorSource.BODY_REFRESH_TOKEN,
    ),
    ("POST", "/auth/request-password-reset"): AuditRule(
        "Password reset request",
        actor_fallback=ActorSource.BODY_USERNAME,
    ),
    ("POST", "/auth/reset-password"): AuditRule(
        "Password reset",
        actor_fallback=ActorSource.BODY_RESET_TOKEN,
    ),
}

# UI bookkeeping routes: auditing them would bury the real entries.
IGNORED_ROUTES: Final[frozenset[RouteKey]] = frozenset(
    {
        ("POST", "/calendar-locks/{lock_date}/{band}/heartbeat"),
        # A read sent as POST only to keep the token out of the access logs.
        ("POST", "/auth/validate-reset-token"),
        ("DELETE", "/calendar-locks/{lock_date}/{band}"),
        ("PUT", "/people/{tax_code}/notes/read"),
        ("PUT", "/tours/{platform}"),
        ("DELETE", "/tours/{platform}"),
        ("PUT", "/notifications/{notification_id}/read"),
        ("PUT", "/notifications/{notification_id}/unread"),
        ("DELETE", "/notifications/{notification_id}"),
        ("PUT", "/notifications/kinds"),
        ("PUT", "/auth/colour-theme"),
        ("PUT", "/auth/theme-mode"),
        ("PUT", "/auth/language"),
        ("PUT", "/notifications/calendar/{calendar_date}/{band}/seen"),
        ("PUT", "/notifications/bookings/{pupil_tax_code}/seen"),
        ("PUT", "/notifications/availabilities/seen"),
        ("PUT", "/notifications/teacher-notes/{pupil_tax_code}/seen"),
        ("PUT", "/notifications/administrator-notes/seen"),
        ("PUT", "/notifications/compensation/seen"),
        ("PUT", "/notifications/in-app-payments/{member_tax_code}/seen"),
        ("PUT", "/push/devices"),
        ("DELETE", "/push/devices"),
        # Stripe's, with nobody signed in: the online payment's row records it.
        ("POST", "/online-payments/stripe-webhook"),
    }
)

LOCKOUT_ROUTE: Final[RouteKey] = ("POST", "/auth/login")
LOCKOUT_OPERATION: Final[str] = "Account lockout"
