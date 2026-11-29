"""Off-device copy of a signed-in learner's progress (tester report: a
reinstall or a new phone reset the learner to "Create avatar").

Firebase stays sign-in only (decision D2). The classroom server keeps one
backup per learner, merged item by item so that two phones, or one phone
that was offline for a week, never undo each other's work:

- lessons, quiz results and daily/weekly bonuses are a union: nothing that
  was ever recorded is removed;
- module positions and word progress: the newest ``updated_at`` wins;
- the profile (name, avatar): the newest ``updated_at`` wins, and a phone
  sends it only after the learner actually saved it, so a fresh empty
  profile can never replace a real one;
- XP: each phone (``device_id``, new on every install) reports the XP it
  earned itself, and a phone's own count only grows. The total is the sum,
  so XP earned on two phones adds up instead of one overwriting the other.

Modules are named by stable keys (``bundled:<workbook key>`` or
``server:<server module id>``), never by a phone's local row ids.
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Annotated, Any

from pydantic import AfterValidator, BaseModel, ConfigDict, Field, field_validator

BACKUP_VERSION = 1

# Workbook keys may contain spaces; control characters are refused.
_KEY = r"^(bundled|server):[^\x00-\x1f\x7f]{1,160}$"


def _aware(value: datetime) -> datetime:
    """Timestamps without a zone are read as UTC, so comparisons never mix
    naive and aware values."""
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)


UtcDatetime = Annotated[datetime, AfterValidator(_aware)]


class _Item(BaseModel):
    model_config = ConfigDict(extra="forbid")


class BackupProfile(_Item):
    full_name: str = Field(default="", max_length=80)
    nickname: str | None = Field(default=None, max_length=40)
    avatar_id: str | None = Field(default=None, max_length=80)
    outfit_color: str | None = Field(default=None, max_length=40)
    avatar_completed: bool = False
    learning_preference: str | None = Field(default=None, max_length=20)
    updated_at: UtcDatetime


class BackupLesson(_Item):
    module: str = Field(pattern=_KEY)
    lesson: int = Field(ge=0, le=500)
    completed_at: UtcDatetime


class BackupPosition(_Item):
    module: str = Field(pattern=_KEY)
    last_lesson_index: int | None = Field(default=None, ge=0, le=500)
    updated_at: UtcDatetime


class BackupQuiz(_Item):
    module: str = Field(pattern=_KEY)
    lesson: int = Field(ge=0, le=500)
    score: int = Field(ge=0, le=100)
    total: int = Field(ge=1, le=500)
    correct: int = Field(ge=0, le=500)
    completed_at: UtcDatetime


class BackupWord(_Item):
    key: str = Field(min_length=1, max_length=200)
    learned: bool = False
    bookmarked: bool = False
    updated_at: UtcDatetime


class BackupBonus(_Item):
    type: str = Field(pattern=r"^(daily_bonus_awarded|weekly_bonus_awarded)$")
    entity: str = Field(pattern=r"^\d{4}-\d{2}-\d{2}$")
    created_at: UtcDatetime


class ProgressBackup(_Item):
    """One phone's snapshot (request) or the merged backup (response)."""

    version: int = Field(default=BACKUP_VERSION, ge=1, le=BACKUP_VERSION)
    device_id: str | None = Field(default=None, min_length=8, max_length=64)
    profile: BackupProfile | None = None
    xp_by_device: dict[str, int] = Field(default_factory=dict, max_length=50)
    lessons: list[BackupLesson] = Field(default_factory=list, max_length=5000)
    positions: list[BackupPosition] = Field(default_factory=list, max_length=500)
    quizzes: list[BackupQuiz] = Field(default_factory=list, max_length=5000)
    words: list[BackupWord] = Field(default_factory=list, max_length=5000)
    bonuses: list[BackupBonus] = Field(default_factory=list, max_length=2000)

    @field_validator("xp_by_device")
    @classmethod
    def _xp(cls, value: dict[str, int]) -> dict[str, int]:
        for device, xp in value.items():
            if not 8 <= len(device) <= 64:
                raise ValueError("device ids are 8 to 64 characters")
            if not 0 <= xp <= 100_000_000:
                raise ValueError("xp is out of range")
        return value


def _newer(current, incoming, field: str):
    if current is None:
        return incoming
    return incoming if getattr(incoming, field) > getattr(current, field) else current


def merge(stored: ProgressBackup | None, incoming: ProgressBackup) -> ProgressBackup:
    """The union of [stored] and [incoming] by the rules in the module
    docstring. Never drops an item that either side has."""
    base = stored or ProgressBackup()

    profile = base.profile
    if incoming.profile is not None:
        profile = _newer(profile, incoming.profile, "updated_at")

    xp = dict(base.xp_by_device)
    for device, value in incoming.xp_by_device.items():
        xp[device] = max(xp.get(device, 0), value)

    lessons: dict[tuple[str, int], BackupLesson] = {}
    for item in [*base.lessons, *incoming.lessons]:
        key = (item.module, item.lesson)
        # The first completion is the one that counts for streaks.
        if key not in lessons or item.completed_at < lessons[key].completed_at:
            lessons[key] = item

    positions: dict[str, BackupPosition] = {}
    for item in [*base.positions, *incoming.positions]:
        positions[item.module] = _newer(positions.get(item.module), item, "updated_at")

    quizzes: dict[tuple, BackupQuiz] = {}
    for item in [*base.quizzes, *incoming.quizzes]:
        quizzes.setdefault((item.module, item.lesson, item.completed_at, item.score), item)

    words: dict[str, BackupWord] = {}
    for item in [*base.words, *incoming.words]:
        words[item.key] = _newer(words.get(item.key), item, "updated_at")

    bonuses: dict[tuple[str, str], BackupBonus] = {}
    for item in [*base.bonuses, *incoming.bonuses]:
        bonuses.setdefault((item.type, item.entity), item)

    return ProgressBackup(
        profile=profile,
        xp_by_device=xp,
        lessons=sorted(lessons.values(), key=lambda i: (i.module, i.lesson)),
        positions=sorted(positions.values(), key=lambda i: i.module),
        quizzes=sorted(quizzes.values(), key=lambda i: (i.module, i.lesson, i.completed_at)),
        words=sorted(words.values(), key=lambda i: i.key),
        bonuses=sorted(bonuses.values(), key=lambda i: (i.type, i.entity)),
    )


def is_empty(backup: ProgressBackup) -> bool:
    return not (
        backup.profile
        or any(backup.xp_by_device.values())
        or backup.lessons
        or backup.positions
        or backup.quizzes
        or backup.words
        or backup.bonuses
    )


def dump(backup: ProgressBackup) -> dict[str, Any]:
    data = backup.model_dump(mode="json")
    data.pop("device_id", None)
    return data
