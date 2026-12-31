from datetime import date, datetime
from typing import Final, Self

from pydantic import BaseModel, Field, model_validator

from app.core import field_lengths
from app.core.i18n import tr
from app.schemas.validators import CleanStr, OptionalCleanStr

_EMPTY_NOTE_ERROR: Final[tuple[str, str]] = (
    "Il contenuto non può essere vuoto.",
    "The content cannot be empty.",
)

# More than a pupil's diary will ever hold unread.
_MAX_READ: Final[int] = 1000


class StudentNoteImageResponse(BaseModel):
    key: str
    size: int


# Methodological, administrators' and technical notes alike.
class StudentNoteResponse(BaseModel):
    id: int
    text: str
    author_tax_code: str
    author_name: str
    created_at: datetime
    updated_at: datetime
    images: list[StudentNoteImageResponse]

    # False for plain text.
    markdown: bool = True

    # For a teacher who has not opened it yet.
    unread: bool = False


# An administrator's note in the diary, plain text.
class TechnicalNoteWrite(BaseModel):
    text: CleanStr = Field(
        ...,
        min_length=1,
        max_length=field_lengths.STUDENT_NOTE,
    )


# In parts, any of them left out; apps older than the diary send one text.
class TeacherNoteWrite(BaseModel):
    worked_on: OptionalCleanStr = Field(None, max_length=field_lengths.DIARY_PART)
    left_to_do: OptionalCleanStr = Field(None, max_length=field_lengths.DIARY_PART)
    difficulties: OptionalCleanStr = Field(None, max_length=field_lengths.DIARY_PART)

    text: OptionalCleanStr = Field(None, max_length=field_lengths.STUDENT_NOTE)

    @model_validator(mode="after")
    def _text_or_parts(self) -> Self:
        parts = (self.worked_on, self.left_to_do, self.difficulties)

        if any(parts):
            self.text = None

        elif self.text is None:
            raise ValueError(tr(*_EMPTY_NOTE_ERROR))

        return self


class TeacherNoteResponse(BaseModel):
    id: int
    # The parts joined, when the note has them.
    text: str
    worked_on: str | None
    left_to_do: str | None
    difficulties: str | None
    author_tax_code: str
    author_name: str
    created_at: datetime
    lesson_date: date
    # Every subject of the lesson, as one name and one by one.
    subject: str
    subjects: list[str]

    unread: bool = False


# The notes a teacher has just opened, by kind.
class NotesRead(BaseModel):
    technical: list[int] = Field(default_factory=list, max_length=_MAX_READ)
    teacher: list[int] = Field(default_factory=list, max_length=_MAX_READ)
    methodological: list[int] = Field(default_factory=list, max_length=_MAX_READ)
