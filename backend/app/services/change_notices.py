from collections import defaultdict
from collections.abc import Iterable, Mapping, Sequence
from dataclasses import dataclass
from datetime import date
from typing import Any, Final

from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.account import Account
from app.models.notification import Notification, NotificationKindEnum
from app.models.person import Person
from app.services.notice_words import day_words, days_words
from app.services.notification_kinds import holds_kind
from app.services.notifications import (
    Bilingual,
    dismissals,
    fingerprint,
    languages_of,
    notify,
    sentence,
)
from app.services.push import PushBatch, joined

_FOR: Final[Bilingual] = Bilingual("{title} per {owner}", "{title} for {owner}")

# Each item's id with its day.
Days = Mapping[int, date]


@dataclass(frozen=True)
class Item:
    day: date
    # All a reader could see change of it.
    shape: tuple[object, ...]
    # How a notice tells of it after its day: «Matematica dalle 15:00 alle 16:30».
    said: Bilingual | None = None

    @property
    def fingerprint(self) -> str:
        return fingerprint(self.shape)


# The phone taps, the desktop clicks; {author} is who wrote.
@dataclass(frozen=True)
class Texts:
    one: Bilingual
    many: Bilingual
    body_one: Bilingual
    web_body_one: Bilingual
    body_many: Bilingual
    web_body_many: Bilingual
    # For anyone but the owner, where one and many say "tua".
    others_one: Bilingual | None = None
    others_many: Bilingual | None = None
    # One item told before the tap: its day and what it is.
    detail: Bilingual = Bilingual("{day}, {said}", "{day}, {said}")


# What someone else wrote for another: the kinds its news is told in, and the words.
@dataclass(frozen=True)
class Topic:
    added: NotificationKindEnum
    changed: NotificationKindEnum
    cancelled: NotificationKindEnum
    texts: Mapping[NotificationKindEnum, Texts]


# Who wrote, whose the items are and who hears; pupil names a pupil's bookings.
@dataclass(frozen=True)
class Scene:
    author: Person
    owner: Person
    readers: Sequence[Account]
    pupil: str | None = None


def _full_name(person: Person) -> str:
    return f"{person.first_name} {person.last_name}"


def _first_day(known: dict[str, Any]) -> date:
    return min(date.fromisoformat(entry["day"]) for entry in known.values())


def _key(language: str | None) -> str:
    return "en" if language == "en" else "it"


# Before the tap: one item's day and what it is, or the days of several.
def _detail(
    row: Notification,
    texts: Texts,
    language: str | None,
) -> str | None:
    known = row.known or {}
    entries = [known[str(i)] for i in row.item_ids or () if str(i) in known]

    if not entries:
        return None

    key = _key(language)
    days = [date.fromisoformat(entry["day"]) for entry in entries]

    if len(entries) > 1:
        return days_words(days, key)

    said = (entries[0].get("said") or {}).get(key)

    if not said:
        return day_words(days[0], key)

    return texts.detail.to(language).format(day=day_words(days[0], key), said=said)


# Worded for the items it tells of now, in its reader's language; the owner named
# to anyone else.
def _word(
    row: Notification,
    texts: Texts,
    author: Person,
    owner: Person,
    language: str | None,
) -> None:
    many = len(row.item_ids or ()) > 1
    template = texts.many if many else texts.one

    if owner.tax_code != row.account_tax_code:
        template = (texts.others_many if many else texts.others_one) or template

    title = template.to(language).format(author=_full_name(author))

    if owner.tax_code not in (row.account_tax_code, author.tax_code):
        title = _FOR.to(language).format(title=title, owner=owner.first_name)

    row.title = title
    body = (texts.body_many if many else texts.body_one).to(language)
    web_body = (texts.web_body_many if many else texts.web_body_one).to(language)
    detail = _detail(row, texts, language)

    if detail is not None:
        body = f"{detail}. {body}"
        web_body = f"{detail}. {web_body}"

    row.body = sentence(body)
    row.web_body = sentence(web_body)


# One live notice per reader, author and owner: the next replaces it, items merged.
async def _tell(
    db: AsyncSession,
    topic: Topic,
    kind: NotificationKindEnum,
    reader: Account,
    scene: Scene,
    known: Mapping[int, dict[str, str]],
) -> PushBatch:
    live = list(
        await db.scalars(
            update(Notification)
            .where(
                Notification.kind == kind,
                Notification.account_tax_code == reader.tax_code,
                Notification.author_tax_code == scene.author.tax_code,
                Notification.pupil_tax_code == scene.pupil,
                Notification.withdrawn_at.is_(None),
            )
            .values(withdrawn_at=func.now())
            .returning(Notification)
        )
    )
    merged: dict[str, Any] = {}

    for row in live:
        merged.update(row.known or {})

    merged.update({str(i): entry for i, entry in known.items()})
    told = Notification(
        account_tax_code=reader.tax_code,
        kind=kind,
        item_ids=sorted(int(i) for i in merged),
        known=merged,
    )
    _word(told, topic.texts[kind], scene.author, scene.owner, reader.language)

    return joined(
        [
            await dismissals(db, [row for row in live if row.read_at is None]),
            await notify(
                db,
                [reader.tax_code],
                kind=kind,
                title=told.title,
                body=told.body,
                web_body=told.web_body,
                calendar=_first_day(merged),
                pupil_tax_code=scene.pupil,
                author_tax_code=scene.author.tax_code,
                item_ids=told.item_ids,
                known=merged,
            ),
        ]
    )


# Dropped items leave their notices, which are reworded or, once empty, withdrawn.
async def _trim(
    db: AsyncSession,
    topic: Topic,
    rows: Iterable[Notification],
    gone: set[int],
) -> PushBatch:
    rows = list(rows)
    languages = await languages_of(db, [row.account_tax_code for row in rows])
    emptied: list[Notification] = []

    for row in rows:
        left = [i for i in row.item_ids or () if i not in gone]

        if left == row.item_ids:
            continue

        row.item_ids = left
        known = {
            key: entry
            for key, entry in (row.known or {}).items()
            if int(key) not in gone
        }
        row.known = known

        if not left:
            row.withdrawn_at = func.now()
            emptied.append(row)

            continue

        if known:
            row.calendar_date = _first_day(known)

        author = await db.get(Person, row.author_tax_code)
        owner = await db.get(Person, row.pupil_tax_code or row.account_tax_code)

        if author is not None and owner is not None:
            _word(
                row,
                topic.texts[row.kind],
                author,
                owner,
                languages.get(row.account_tax_code),
            )

    return await dismissals(db, [row for row in emptied if row.read_at is None])


# Each item's day and, when it is known, how it is told.
def _entry(item: Item | date) -> dict[str, Any]:
    if isinstance(item, date):
        return {"day": item.isoformat()}

    entry: dict[str, Any] = {"day": item.day.isoformat()}

    if item.said is not None:
        entry["said"] = {"it": item.said.it, "en": item.said.en}

    return entry


def _days(items: Mapping[int, Item | date]) -> dict[int, dict[str, Any]]:
    return {i: _entry(item) for i, item in items.items()}


async def announce(
    db: AsyncSession,
    topic: Topic,
    scene: Scene,
    items: Mapping[int, Item | date],
) -> PushBatch:
    if not items:
        return joined([])

    return joined(
        [
            await _tell(db, topic, topic.added, reader, scene, _days(items))
            for reader in scene.readers
            if holds_kind(reader, topic.added)
        ]
    )


# Those whose arrival was not seen yet leave the notices that told of them, as from
# the notices of their changes; the other readers hear who cancelled the rest.
async def cancel(
    db: AsyncSession,
    topic: Topic,
    scene: Scene,
    items: Mapping[int, Item | date],
) -> PushBatch:
    if not items:
        return joined([])

    rows = list(
        await db.scalars(
            select(Notification).where(
                Notification.kind.in_([topic.added, topic.changed]),
                Notification.withdrawn_at.is_(None),
                Notification.item_ids.overlap(list(items)),
            )
        )
    )
    unseen: dict[str, set[int]] = defaultdict(set)

    for row in rows:
        if row.kind == topic.added:
            unseen[row.account_tax_code].update(
                i for i in row.item_ids or () if i in items
            )

    batches = [await _trim(db, topic, rows, set(items))]

    for reader in scene.readers:
        seen = {
            i: item for i, item in items.items() if i not in unseen[reader.tax_code]
        }

        if seen and holds_kind(reader, topic.cancelled):
            batches.append(
                await _tell(
                    db,
                    topic,
                    topic.cancelled,
                    reader,
                    scene,
                    _days(seen),
                )
            )

    return joined(batches)

async def change(
    db: AsyncSession,
    topic: Topic,
    scene: Scene,
    items: Mapping[int, tuple[Item, Item]],
) -> PushBatch:
    if not items:
        return joined([])

    batches: list[PushBatch] = []

    for reader in scene.readers:
        if not holds_kind(reader, topic.changed):
            continue

        live = list(
            await db.scalars(
                select(Notification).where(
                    Notification.kind == topic.changed,
                    Notification.account_tax_code == reader.tax_code,
                    Notification.withdrawn_at.is_(None),
                    Notification.item_ids.overlap(list(items)),
                )
            )
        )
        knew = {
            int(key): entry["knew"]
            for row in live
            for key, entry in (row.known or {}).items()
            if "knew" in entry
        }
        undone = {
            i
            for i, (old, new) in items.items()
            if new.fingerprint == knew.get(i, old.fingerprint)
        }
        batches.append(await _trim(db, topic, live, undone))

        told = {
            i: {**_entry(new), "knew": knew.get(i, old.fingerprint)}
            for i, (old, new) in items.items()
            if i not in undone
        }

        if told:
            batches.append(
                await _tell(db, topic, topic.changed, reader, scene, told)
            )

    return joined(batches)


# Gone -> cancelled, new -> added, reshaped -> changed; each told on its current day.
# The author's own news of these items is trimmed: they know them as they are.
async def tell_changes(
    db: AsyncSession,
    topic: Topic,
    scene: Scene,
    before: Mapping[int, Item],
    after: Mapping[int, Item],
) -> PushBatch:
    touched = set(before) | set(after)
    own = await db.scalars(
        select(Notification).where(
            Notification.kind.in_([topic.added, topic.changed, topic.cancelled]),
            Notification.account_tax_code == scene.author.tax_code,
            Notification.withdrawn_at.is_(None),
            Notification.item_ids.overlap(list(touched)),
        )
    )

    return joined(
        [
            await _trim(db, topic, own, touched),
            await cancel(
                db,
                topic,
                scene,
                {i: item for i, item in before.items() if i not in after},
            ),
            await announce(
                db,
                topic,
                scene,
                {i: item for i, item in after.items() if i not in before},
            ),
            await change(
                db,
                topic,
                scene,
                {
                    i: (before[i], item)
                    for i, item in after.items()
                    if i in before and before[i].shape != item.shape
                },
            ),
        ]
    )


# Those days on screen, of that pupil's bookings when named: their news is seen.
async def seen(
    db: AsyncSession,
    topic: Topic,
    tax_code: str,
    first: date,
    last: date,
    *,
    pupil: str | None = None,
) -> PushBatch:
    statement = (
        update(Notification)
        .where(
            Notification.kind.in_([topic.added, topic.changed, topic.cancelled]),
            Notification.account_tax_code == tax_code,
            Notification.calendar_date.between(first, last),
            Notification.withdrawn_at.is_(None),
        )
        .values(withdrawn_at=func.now())
        .returning(Notification)
    )

    if pupil is not None:
        statement = statement.where(Notification.pupil_tax_code == pupil)

    rows = list(await db.scalars(statement))

    return await dismissals(db, [row for row in rows if row.read_at is None])
