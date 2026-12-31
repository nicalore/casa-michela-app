from typing import Final

# Mirrored by frontend/lib/core/constants/field_limits.dart: change the two together.
NAME: Final[int] = 255

DESCRIPTION: Final[int] = 1000

NOTES: Final[int] = 1000

STUDENT_NOTE: Final[int] = 2000
# Each part of a teacher's note in the diary.
DIARY_PART: Final[int] = 500
# Methodological and administrators' notes, Markdown with escapes.
STUDENT_NOTE_MARKDOWN: Final[int] = 10000

NOTICE_TITLE: Final[int] = 150
NOTICE_MESSAGE: Final[int] = 20000
# The app's version an update is about, x.y.z.
APP_VERSION: Final[int] = 20
FILE_NAME: Final[int] = 255

TOPIC: Final[int] = 255

PERSON_NAME: Final[int] = 100
TAX_CODE: Final[int] = 16
CITY: Final[int] = 100
NATION: Final[int] = 100

PROVINCE: Final[int] = 2
POSTAL_CODE: Final[int] = 5

RESIDENCE_TYPE: Final[int] = 100
ADDRESS: Final[int] = 255
STREET_NUMBER: Final[int] = 20

EMAIL: Final[int] = 255
PHONE: Final[int] = 20

CONTACT_NAME: Final[int] = 200

IBAN: Final[int] = 27

EDUCATION: Final[int] = 500

OTHER_ROLE: Final[int] = 100
OTHER_DETAIL: Final[int] = 255
DSA_DETAIL: Final[int] = 255

PICKUP_REASON: Final[int] = 500
EARLY_EXIT_REASON: Final[int] = 255

REPORT_VALUE: Final[int] = 255

MECHANOGRAPHIC_CODE: Final[int] = 100
SECTOR: Final[int] = 100

COST: Final[int] = 100

# Sized on the cessation form's lines; longer text would shrink out of sight.
REVOCATION_REASON: Final[int] = 100
REVOCATION_MINUTES: Final[int] = 10
REVOCATION_OTHER_GROUND: Final[int] = 60
REVOCATION_PROTOCOL: Final[int] = 10
REVOCATION_CARD: Final[int] = 20

USERNAME: Final[int] = 50
