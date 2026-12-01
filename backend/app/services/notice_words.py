from collections.abc import Callable, Sequence
from datetime import date, time
from typing import Final

from app.core.labels import month_name
from app.services.bilingual import Bilingual

# Days and hours as notifications say them, in both languages.

_WEEKDAYS: Final[tuple[tuple[str, str], ...]] = (
    ("lunedì", "Monday"),
    ("martedì", "Tuesday"),
    ("mercoledì", "Wednesday"),
    ("giovedì", "Thursday"),
    ("venerdì", "Friday"),
    ("sabato", "Saturday"),
    ("domenica", "Sunday"),
)

# «dall'8», «all'11», as week_range.dart elides them.
_ELIDED: Final[frozenset[int]] = frozenset({1, 8, 11})


def _english(language: str) -> bool:
    return language == "en"


def capitalised(text: str) -> str:
    return text[:1].upper() + text[1:]


# The same words in both languages.
def both(words: Callable[[str], str]) -> Bilingual:
    return Bilingual(words("it"), words("en"))


# «15:00», as the app shows hours.
def clock(value: time) -> str:
    return f"{value:%H:%M}"


# «a, b e c», «a, b and c».
def listed(items: Sequence[str], language: str) -> str:
    if len(items) <= 1:
        return "".join(items)

    conjunction = "and" if _english(language) else "e"

    return f"{', '.join(items[:-1])} {conjunction} {items[-1]}"


def _month(day: date, language: str) -> str:
    name = month_name(day.month, language)

    return name.capitalize() if _english(language) else name


# «martedì 2», «Tuesday 2».
def _weekday(day: date, language: str) -> str:
    italian, english = _WEEKDAYS[day.weekday()]

    return f"{english if _english(language) else italian} {day.day}"


# «Martedì 2 dicembre», «Tuesday 2 December».
def day_words(day: date, language: str) -> str:
    return capitalised(f"{_weekday(day, language)} {_month(day, language)}")


# «Lunedì 30 novembre, martedì 2 e giovedì 4 dicembre»: each month named once.
def days_words(days: Sequence[date], language: str) -> str:
    parts: list[str] = []
    ordered = sorted(set(days))

    for index, day in enumerate(ordered):
        following = ordered[index + 1] if index + 1 < len(ordered) else None
        same_month = following is not None and (following.year, following.month) == (
            day.year,
            day.month,
        )
        named = _weekday(day, language)
        parts.append(named if same_month else f"{named} {_month(day, language)}")

    return capitalised(listed(parts, language))


# «dalle 15:00 alle 18:30», «from 15:00 to 18:30».
def span_words(start: time, end: time, language: str) -> str:
    if _english(language):
        return f"from {clock(start)} to {clock(end)}"

    return f"dalle {clock(start)} alle {clock(end)}"


# «dal 7 al 13 dicembre», «dal 28 dicembre al 3 gennaio», «dall'1 all'8 marzo».
def range_words(first: date, last: date, language: str) -> str:
    same = (first.year, first.month) == (last.year, last.month)
    start = f"{first.day}" if same else f"{first.day} {_month(first, language)}"
    end = f"{last.day} {_month(last, language)}"

    if _english(language):
        return f"from {start} to {end}"

    since = "dall'" if first.day in _ELIDED else "dal "
    until = "all'" if last.day in _ELIDED else "al "

    return f"{since}{start} {until}{end}"
