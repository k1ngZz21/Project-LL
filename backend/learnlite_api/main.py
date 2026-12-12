from __future__ import annotations

import asyncio
import json
import logging
import math
import os
import time
import re
import sqlite3
import uuid
from collections import deque
from contextlib import AsyncExitStack, asynccontextmanager, contextmanager
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Literal
from urllib.parse import quote
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

import httpx
from fastapi import Depends, FastAPI, File, HTTPException, Request, UploadFile
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse, Response, StreamingResponse
from starlette.background import BackgroundTask
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from . import admin_security
from . import learner_security
from . import online_provider as online
from .ollama_service import OllamaSupervisor


ROOT = Path(__file__).resolve().parents[1]
logger = logging.getLogger("learnlite")
USERNAME_PATTERN = re.compile(r"^[A-Za-z0-9_]{3,30}$")
EMAIL_PATTERN = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
MAX_UPLOAD_BYTES = 25 * 1024 * 1024
# Largest request body the bridge reads. A full Tutor request (10 messages of
# 4,000 characters plus 12 context entries) is far below this.
MAX_REQUEST_BODY_BYTES = 1024 * 1024
ALLOWED_RESOURCE_TYPES = {
    ".pdf": "application/pdf",
    ".mp3": "audio/mpeg",
    ".wav": "audio/wav",
    ".m4a": "audio/mp4",
    ".ogg": "audio/ogg",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".webp": "image/webp",
}


def _matches_file_type(suffix: str, content: bytes) -> bool:
    """True when the file starts with the signature its extension promises.

    Uploads are served back with the media type of their extension, so a
    renamed file (for example HTML saved as .png) is refused here instead of
    being stored under a type it does not have.
    """
    head = content[:16]
    if suffix == ".pdf":
        return head.startswith(b"%PDF-")
    if suffix == ".mp3":
        # An ID3 tag, or straight into an MPEG audio frame (11 sync bits).
        return head.startswith(b"ID3") or (
            len(head) >= 2 and head[0] == 0xFF and head[1] & 0xE0 == 0xE0
        )
    if suffix == ".wav":
        return head[:4] == b"RIFF" and head[8:12] == b"WAVE"
    if suffix == ".webp":
        return head[:4] == b"RIFF" and head[8:12] == b"WEBP"
    if suffix == ".m4a":
        return head[4:8] == b"ftyp"
    if suffix == ".ogg":
        return head.startswith(b"OggS")
    if suffix == ".png":
        return head.startswith(b"\x89PNG\r\n\x1a\n")
    if suffix in {".jpg", ".jpeg"}:
        return head.startswith(b"\xff\xd8\xff")
    return False


@dataclass(frozen=True)
class Settings:
    database_path: Path = field(
        default_factory=lambda: Path(
            os.getenv("LEARNLITE_DB_PATH", str(ROOT / "data" / "learnlite.sqlite3"))
        )
    )
    resource_dir: Path = field(
        default_factory=lambda: Path(
            os.getenv("LEARNLITE_RESOURCE_DIR", str(ROOT / "data" / "resources"))
        )
    )
    firebase_enabled: bool = field(
        default_factory=lambda: os.getenv("FIREBASE_ENABLED", "false").lower()
        in {"1", "true", "yes"}
    )
    firebase_admin_credentials: str | None = field(
        default_factory=lambda: os.getenv("FIREBASE_ADMIN_CREDENTIALS")
    )
    firebase_project_id: str | None = field(
        default_factory=lambda: os.getenv("FIREBASE_PROJECT_ID")
    )
    firebase_web_api_key: str | None = field(
        default_factory=lambda: os.getenv("FIREBASE_WEB_API_KEY")
    )
    firebase_admin_uids: frozenset[str] = field(
        default_factory=lambda: frozenset(
            item.strip()
            for item in os.getenv("FIREBASE_ADMIN_UIDS", "").split(",")
            if item.strip()
        )
    )
    # HMAC key for the admin audit log, kept outside the database. Optional:
    # without it records are hash-chained but not signed.
    audit_hmac_key: str | None = field(
        default_factory=lambda: os.getenv("LEARNLITE_AUDIT_HMAC_KEY") or None,
        repr=False,
    )
    ollama_base_url: str = field(
        default_factory=lambda: os.getenv(
            "OLLAMA_BASE_URL", "http://localhost:11434"
        ).rstrip("/")
    )
    ollama_model: str = field(
        default_factory=lambda: os.getenv("OLLAMA_MODEL", "qwen2.5:3b")
    )
    ollama_timeout_seconds: float = field(
        default_factory=lambda: float(os.getenv("OLLAMA_TIMEOUT_SECONDS", "90"))
    )
    # Start Ollama on this computer when the Tutor needs it and it is not
    # running (ollama_service.py). Only for a 127.0.0.1/localhost
    # OLLAMA_BASE_URL; the started Ollama listens on 127.0.0.1 only.
    ollama_autostart: bool = field(
        default_factory=lambda: os.getenv("LEARNLITE_OLLAMA_AUTOSTART", "true").lower()
        in {"1", "true", "yes"}
    )
    # Full path to ollama(.exe); otherwise PATH and the installer's folder.
    ollama_executable: str | None = field(
        default_factory=lambda: os.getenv("OLLAMA_EXE") or None
    )
    # Longest wait for a started Ollama to answer.
    ollama_start_timeout_seconds: float = field(
        default_factory=lambda: float(os.getenv("LEARNLITE_OLLAMA_START_TIMEOUT", "30"))
    )
    reward_timezone: str = field(
        default_factory=lambda: os.getenv("REWARD_TIMEZONE", "UTC")
    )
    cors_origins: tuple[str, ...] = field(
        default_factory=lambda: tuple(
            value.strip()
            for value in os.getenv("CORS_ORIGINS", "").split(",")
            if value.strip()
        )
    )
    # D1: the app uses this API only as the Ollama bridge. The older routes
    # (accounts, modules, rewards, admin) stay in the code but are served only
    # when this is explicitly enabled.
    legacy_routes: bool = field(
        default_factory=lambda: os.getenv("LEARNLITE_LEGACY_ROUTES", "false").lower()
        in {"1", "true", "yes"}
    )
    # Classroom server mode for the admin console: the bridge routes plus the
    # /admin/* routes. Unlike legacy_routes it does not serve the old learner
    # account routes, which include a server-side password sign-in
    # (/auth/login) and account creation (/auth/register) that would bypass
    # the app's one Firebase sign-in.
    admin_routes: bool = field(
        default_factory=lambda: os.getenv("LEARNLITE_ADMIN_ROUTES", "false").lower()
        in {"1", "true", "yes"}
    )
    # Learner progress reports (decision D8, POST /content/progress). Off by
    # default: learners may be children, and there is no privacy notice,
    # guardian consent or learner-side deletion yet, so no learner progress
    # leaves the phone in this release. When off, the route is not served
    # (404); administrators still read rows stored earlier.
    progress_reports: bool = field(
        default_factory=lambda: os.getenv("LEARNLITE_PROGRESS_REPORTS", "false").lower()
        in {"1", "true", "yes"}
    )
    # FastAPI's /docs, /redoc and /openapi.json describe the API to anyone on
    # the network (OWASP API9). Off unless explicitly enabled for development.
    api_docs: bool = field(
        default_factory=lambda: os.getenv("LEARNLITE_API_DOCS", "false").lower()
        in {"1", "true", "yes"}
    )
    # Longest Tutor reply, in model tokens. Long rambling replies made open
    # questions time out on a CPU-only PC; short answers also suit learners.
    tutor_max_reply_tokens: int = field(
        default_factory=lambda: int(os.getenv("LEARNLITE_TUTOR_MAX_TOKENS", "320"))
    )
    # Tutor rate limits for a small classroom network; 0 turns a limit off.
    # A learner rarely asks more than a few questions a minute, and one PC
    # can only run a couple of Ollama replies at once.
    tutor_requests_per_minute: int = field(
        default_factory=lambda: int(os.getenv("LEARNLITE_TUTOR_PER_MINUTE", "12"))
    )
    tutor_ip_requests_per_minute: int = field(
        default_factory=lambda: int(os.getenv("LEARNLITE_TUTOR_IP_PER_MINUTE", "60"))
    )
    # Seconds since the Firebase sign-in within which an admin session may
    # start (admin_security.py); clamped to 60..3600.
    admin_reauth_seconds: int = field(
        default_factory=lambda: int(
            os.getenv("LEARNLITE_ADMIN_REAUTH_SECONDS", str(admin_security.DEFAULT_REAUTH_SECONDS))
        )
    )
    # Requests per minute from one address to the admin routes (/admin/*).
    # Generous for people using the console; it slows bulk downloading with
    # a stolen session. 0 turns it off.
    admin_requests_per_minute: int = field(
        default_factory=lambda: int(os.getenv("LEARNLITE_ADMIN_PER_MINUTE", "300"))
    )
    # Requests per minute from one learner account to the signed-in learner
    # routes (sync, media, reports, certificates; the Tutor has its own,
    # lower limits). Counted per account, not per address: a whole class can
    # reach the server from one address (school network, tunnel), and one
    # busy address must not lock the others out. A content sync downloads
    # many files, so the default matches the media limit. 0 turns it off.
    learner_requests_per_minute: int = field(
        default_factory=lambda: int(os.getenv("LEARNLITE_LEARNER_PER_MINUTE", "600"))
    )
    # Checks per minute from one address on the legacy, signed-out
    # /auth/username-availability route (only served with
    # LEARNLITE_LEGACY_ROUTES). Slows listing which usernames exist.
    username_checks_per_minute: int = field(
        default_factory=lambda: int(os.getenv("LEARNLITE_USERNAME_CHECKS_PER_MINUTE", "30"))
    )
    tutor_max_concurrent: int = field(
        default_factory=lambda: int(os.getenv("LEARNLITE_TUTOR_MAX_CONCURRENT", "2"))
    )
    tutor_max_waiting: int = field(
        default_factory=lambda: int(os.getenv("LEARNLITE_TUTOR_MAX_WAITING", "8"))
    )
    # How long Ollama keeps the model in memory after a reply. Its own default
    # (5 minutes) unloads the model during a lesson break, and reloading it on
    # a CPU-only PC made the next question time out.
    ollama_keep_alive: str = field(
        default_factory=lambda: os.getenv("LEARNLITE_OLLAMA_KEEP_ALIVE", "30m")
    )
    # Context window sent to Ollama. Set explicitly so the system rules are
    # never cut off by an older Ollama default (2048 tokens).
    ollama_num_ctx: int = field(
        default_factory=lambda: int(os.getenv("LEARNLITE_OLLAMA_NUM_CTX", "4096"))
    )
    # Most characters of chat history sent with a question. Older messages
    # are dropped first; the learner's latest message is always kept. Long
    # histories made the prompt slow to read on a CPU-only PC.
    tutor_history_chars: int = field(
        default_factory=lambda: int(os.getenv("LEARNLITE_TUTOR_HISTORY_CHARS", "6000"))
    )
    # Peers allowed to tell the server the real client address in
    # X-Forwarded-For. Empty by default: no reverse proxy runs in front of
    # the server, so forwarded headers are ignored and nobody, not even a
    # program on this computer, can fake the address the rate limits and
    # the audit log see. List a proxy here only if one is added.
    trusted_proxies: tuple[str, ...] = field(
        default_factory=lambda: tuple(
            item.strip()
            for item in os.getenv("LEARNLITE_TRUSTED_PROXIES", "").split(",")
            if item.strip()
        )
    )
    # Refuse to start unless revoked Firebase tokens can be detected (needs
    # FIREBASE_ADMIN_CREDENTIALS). Turned on when the server is reachable
    # from the Internet through the tunnel.
    require_revocation_check: bool = field(
        default_factory=lambda: os.getenv("LEARNLITE_REQUIRE_REVOCATION_CHECK", "false").lower()
        in {"1", "true", "yes"}
    )
    # Local testing only: accept sign-ins from the Firebase Auth emulator
    # named in FIREBASE_AUTH_EMULATOR_HOST. Emulator tokens are NOT signed,
    # so the server refuses to start with that variable set unless this is
    # on, and then only for an emulator on this computer
    # (_check_auth_emulator).
    allow_auth_emulator: bool = field(
        default_factory=lambda: os.getenv("LEARNLITE_ALLOW_AUTH_EMULATOR", "false").lower()
        in {"1", "true", "yes"}
    )
    # Optional online Tutor through an OmniRoute gateway on this computer
    # (online_provider.py). Off by default: the local Ollama Tutor needs no
    # Internet and no provider key. Learners use it only by choosing it.
    online_ai_enabled: bool = field(
        default_factory=lambda: os.getenv("LEARNLITE_ONLINE_AI", "false").lower()
        in {"1", "true", "yes"}
    )
    # Must be a loopback address: the gateway is never reachable from outside.
    omniroute_base_url: str = field(
        default_factory=lambda: os.getenv(
            "LEARNLITE_OMNIROUTE_URL", "http://127.0.0.1:20128/v1"
        ).rstrip("/")
    )
    omniroute_model: str = field(
        default_factory=lambda: os.getenv("LEARNLITE_OMNIROUTE_MODEL", "")
    )
    # The gateway's own API key (not a provider key). Never logged or returned.
    omniroute_api_key: str | None = field(
        default_factory=lambda: os.getenv("LEARNLITE_OMNIROUTE_API_KEY") or None,
        repr=False,
    )
    omniroute_connect_timeout_seconds: float = field(
        default_factory=lambda: float(os.getenv("LEARNLITE_OMNIROUTE_CONNECT_TIMEOUT", "5"))
    )
    # Capped by OLLAMA_TIMEOUT_SECONDS: one question never waits longer than
    # the app does, even when it falls back to Ollama.
    omniroute_timeout_seconds: float = field(
        default_factory=lambda: float(os.getenv("LEARNLITE_OMNIROUTE_TIMEOUT_SECONDS", "60"))
    )
    # "none": an online failure is shown to the learner (default).
    # "ollama": the local Tutor answers instead, and the reply says so.
    online_fallback: str = field(
        default_factory=lambda: os.getenv("LEARNLITE_ONLINE_FALLBACK", "none").strip().lower()
    )


class RegisterRequest(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)

    full_name: str = Field(min_length=1, max_length=120)
    username: str = Field(min_length=3, max_length=30)
    email: str = Field(min_length=5, max_length=254)
    password: str = Field(min_length=10, max_length=256)
    learning_preference: Literal["Language", "Culture", "Both"]

    @field_validator("username")
    @classmethod
    def valid_username(cls, value: str) -> str:
        if not USERNAME_PATTERN.fullmatch(value):
            raise ValueError("Use 3 to 30 letters, numbers, or underscores.")
        return value

    @field_validator("email")
    @classmethod
    def valid_email(cls, value: str) -> str:
        value = value.lower()
        if not EMAIL_PATTERN.fullmatch(value):
            raise ValueError("Enter a valid email address.")
        return value

    @field_validator("password")
    @classmethod
    def strong_password(cls, value: str) -> str:
        if (
            not re.search(r"[a-z]", value)
            or not re.search(r"[A-Z]", value)
            or not re.search(r"\d", value)
        ):
            raise ValueError("Use uppercase, lowercase, and a number.")
        return value


class LoginRequest(BaseModel):
    username: str = Field(min_length=3, max_length=254)
    password: str = Field(min_length=1, max_length=256)


class AvatarUpdate(BaseModel):
    nickname: str | None = Field(default=None, max_length=40)
    avatar_id: str | None = Field(default=None, max_length=80)
    outfit_color: str | None = Field(default=None, max_length=40)
    avatar_completed: bool = False


class QuizQuestionInput(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)

    question: str = Field(min_length=1, max_length=1000)
    choices: list[str] = Field(min_length=2, max_length=6)
    correct_answer_index: int = Field(ge=0)
    explanation: str | None = Field(default=None, max_length=2000)

    @model_validator(mode="after")
    def answer_index_exists(self) -> "QuizQuestionInput":
        if self.correct_answer_index >= len(self.choices):
            raise ValueError("The correct answer index must refer to a choice.")
        # Incomplete or duplicate choices would make the question unfair to
        # grade (two identical answers, or a blank one).
        seen: set[str] = set()
        for choice in self.choices:
            text = " ".join(choice.split())
            if not text or len(text) > 300:
                raise ValueError("Each answer choice needs 1 to 300 characters.")
            if text.casefold() in seen:
                raise ValueError("A question cannot have the same answer choice twice.")
            seen.add(text.casefold())
        if self.explanation is not None and not self.explanation:
            self.explanation = None
        return self


class LessonInput(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)

    title: str = Field(min_length=1, max_length=160)
    content: str = Field(min_length=1, max_length=20000)
    phrase: str | None = Field(default=None, max_length=500)
    pronunciation: str | None = Field(default=None, max_length=500)
    audio_url: str | None = Field(default=None, max_length=2048)
    image_url: str | None = Field(default=None, max_length=2048)
    cultural_note: str | None = Field(default=None, max_length=4000)
    keywords: list[str] = Field(default_factory=list, max_length=30)
    quiz: list[QuizQuestionInput] = Field(default_factory=list, max_length=100)

    @model_validator(mode="after")
    def questions_are_unique(self) -> "LessonInput":
        seen: set[str] = set()
        for question in self.quiz:
            key = " ".join(question.question.split()).casefold()
            if key in seen:
                raise ValueError("A lesson cannot have the same quiz question twice.")
            seen.add(key)
        return self


class ModuleInput(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)

    title: str = Field(min_length=1, max_length=160)
    description: str = Field(min_length=1, max_length=4000)
    lessons: list[LessonInput] = Field(min_length=1, max_length=500)
    # The module's updated_at when the admin opened it. When sent, a save over
    # someone else's newer change is refused (409) instead of overwriting it.
    expected_updated_at: str | None = Field(default=None, max_length=64)


class PublicationUpdate(BaseModel):
    is_published: bool


class QuizSubmission(BaseModel):
    answers: list[int] = Field(max_length=100)


class ModuleProgressReport(BaseModel):
    model_config = ConfigDict(extra="forbid")

    title: str = Field(min_length=1, max_length=160)
    server_module_id: int | None = Field(default=None, ge=1)
    lessons_total: int = Field(ge=0, le=500)
    lessons_completed: int = Field(ge=0, le=500)
    best_quiz_percent: int | None = Field(default=None, ge=0, le=100)


class MissedWordReport(BaseModel):
    model_config = ConfigDict(extra="forbid")

    word: str = Field(min_length=1, max_length=120)
    answer: str = Field(default="", max_length=120)
    misses: int = Field(ge=1, le=100_000)


class ProgressReport(BaseModel):
    """What a signed-in learner's phone reports to the classroom server
    (decision D8). Summaries only: no quiz answers, searches or Tutor text."""

    model_config = ConfigDict(extra="forbid")

    display_name: str = Field(default="", max_length=120)
    username: str = Field(default="", max_length=60)
    xp: int = Field(default=0, ge=0, le=100_000_000)
    streak_days: int = Field(default=0, ge=0, le=100_000)
    lessons_completed: int = Field(default=0, ge=0, le=100_000)
    quiz_attempts: int = Field(default=0, ge=0, le=1_000_000)
    quiz_average_percent: int | None = Field(default=None, ge=0, le=100)
    vocabulary_quizzes: int = Field(default=0, ge=0, le=1_000_000)
    last_active_at: datetime | None = None
    modules: list[ModuleProgressReport] = Field(default_factory=list, max_length=200)
    missed_words: list[MissedWordReport] = Field(default_factory=list, max_length=20)


class DictionaryInput(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)

    subanen_word: str = Field(min_length=1, max_length=300)
    english_translation: str = Field(min_length=1, max_length=1000)
    bisaya_translation: str | None = Field(default=None, max_length=1000)
    definition: str | None = Field(default=None, max_length=2000)
    example_sentence: str | None = Field(default=None, max_length=2000)
    pronunciation: str | None = Field(default=None, max_length=500)
    module: str | None = Field(default=None, max_length=160)
    topic: str | None = Field(default=None, max_length=160)
    source: str | None = Field(default=None, max_length=1000)
    audio_url: str | None = Field(default=None, max_length=2048)
    is_verified: bool = False
    is_active: bool = True


SCHEMA = """
PRAGMA foreign_keys = ON;
CREATE TABLE IF NOT EXISTS learners (
    uid TEXT PRIMARY KEY,
    username TEXT NOT NULL COLLATE NOCASE UNIQUE,
    full_name TEXT NOT NULL,
    email TEXT NOT NULL COLLATE NOCASE UNIQUE,
    learning_preference TEXT NOT NULL,
    nickname TEXT,
    avatar_id TEXT,
    outfit_color TEXT,
    avatar_completed INTEGER NOT NULL DEFAULT 0,
    xp INTEGER NOT NULL DEFAULT 0 CHECK (xp >= 0),
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS modules (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    title TEXT NOT NULL,
    description TEXT NOT NULL,
    lessons_json TEXT NOT NULL,
    is_published INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS lesson_progress (
    uid TEXT NOT NULL REFERENCES learners(uid) ON DELETE CASCADE,
    module_id INTEGER NOT NULL REFERENCES modules(id) ON DELETE CASCADE,
    lesson_index INTEGER NOT NULL CHECK (lesson_index >= 0),
    started_at TEXT,
    completed_at TEXT,
    PRIMARY KEY (uid, module_id, lesson_index)
);
CREATE TABLE IF NOT EXISTS quiz_attempts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    uid TEXT NOT NULL REFERENCES learners(uid) ON DELETE CASCADE,
    module_id INTEGER NOT NULL REFERENCES modules(id) ON DELETE CASCADE,
    lesson_index INTEGER NOT NULL,
    score INTEGER NOT NULL,
    total_questions INTEGER NOT NULL,
    result_json TEXT NOT NULL,
    completed_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS dictionary_entries (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    subanen_word TEXT NOT NULL,
    english_translation TEXT NOT NULL,
    bisaya_translation TEXT,
    definition TEXT,
    example_sentence TEXT,
    pronunciation TEXT,
    module TEXT,
    topic TEXT,
    source TEXT,
    audio_url TEXT,
    is_verified INTEGER NOT NULL DEFAULT 0,
    is_active INTEGER NOT NULL DEFAULT 1,
    review_status TEXT NOT NULL DEFAULT 'pending_review',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS resources (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    media_type TEXT NOT NULL,
    size_bytes INTEGER NOT NULL,
    path TEXT NOT NULL,
    created_at TEXT NOT NULL,
    module_id INTEGER,
    lesson_index INTEGER,
    vocabulary_id INTEGER
);
CREATE TABLE IF NOT EXISTS certificates (
    certificate_id TEXT PRIMARY KEY,
    uid TEXT NOT NULL REFERENCES learners(uid) ON DELETE CASCADE,
    module_id INTEGER NOT NULL REFERENCES modules(id) ON DELETE CASCADE,
    issued_at TEXT NOT NULL,
    UNIQUE(uid, module_id)
);
CREATE TABLE IF NOT EXISTS reward_events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    uid TEXT NOT NULL REFERENCES learners(uid) ON DELETE CASCADE,
    event_key TEXT NOT NULL,
    xp INTEGER NOT NULL CHECK (xp > 0),
    created_at TEXT NOT NULL,
    UNIQUE(uid, event_key)
);
CREATE TABLE IF NOT EXISTS offline_events (
    event_id TEXT PRIMARY KEY,
    uid TEXT NOT NULL REFERENCES learners(uid) ON DELETE CASCADE,
    module_id INTEGER NOT NULL,
    lesson_index INTEGER NOT NULL,
    completed_at TEXT NOT NULL,
    accepted_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS learner_reports (
    uid TEXT PRIMARY KEY,
    email TEXT,
    display_name TEXT NOT NULL DEFAULT '',
    username TEXT NOT NULL DEFAULT '',
    report_json TEXT NOT NULL,
    reported_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_progress_user_date
    ON lesson_progress(uid, completed_at);
CREATE INDEX IF NOT EXISTS idx_quiz_user_module
    ON quiz_attempts(uid, module_id, lesson_index, score);
CREATE INDEX IF NOT EXISTS idx_dictionary_status
    ON dictionary_entries(is_active, is_verified);
CREATE INDEX IF NOT EXISTS idx_resources_module
    ON resources(module_id, lesson_index);
"""


def connect_db(path: Path) -> sqlite3.Connection:
    path.parent.mkdir(parents=True, exist_ok=True)
    connection = sqlite3.connect(path, timeout=10)
    connection.row_factory = sqlite3.Row
    connection.execute("PRAGMA foreign_keys = ON")
    connection.execute("PRAGMA busy_timeout = 10000")
    return connection


@contextmanager
def database(path: Path):
    connection = connect_db(path)
    try:
        with connection:
            yield connection
    finally:
        connection.close()


def initialize_db(path: Path) -> None:
    with database(path) as connection:
        connection.executescript(SCHEMA)


def initialize_databases(path: Path) -> None:
    """Every table the server uses, in dependency order. Run at startup;
    never drops or rewrites existing data."""
    initialize_db(path)
    admin_security.initialize(path)
    learner_security.initialize(path)


def now_utc() -> datetime:
    return datetime.now(timezone.utc)


def iso_utc(value: datetime | None = None) -> str:
    return (value or now_utc()).astimezone(timezone.utc).isoformat()


def reward_zone(settings: Settings) -> ZoneInfo:
    try:
        return ZoneInfo(settings.reward_timezone)
    except ZoneInfoNotFoundError as error:
        raise HTTPException(
            status_code=500, detail="The reward timezone is not configured correctly."
        ) from error


def init_firebase(settings: Settings) -> Any:
    try:
        import firebase_admin
        from firebase_admin import credentials
    except ImportError as error:
        raise HTTPException(
            status_code=503, detail="Firebase Admin support is not installed."
        ) from error

    if firebase_admin._apps:
        return firebase_admin.get_app()
    credential = (
        credentials.Certificate(settings.firebase_admin_credentials)
        if settings.firebase_admin_credentials
        else credentials.ApplicationDefault()
    )
    options = (
        {"projectId": settings.firebase_project_id}
        if settings.firebase_project_id
        else None
    )
    try:
        return firebase_admin.initialize_app(credential, options=options)
    except Exception as error:
        raise HTTPException(
            status_code=503,
            detail="Firebase Admin is not configured. Set credentials and project ID.",
        ) from error


def firebase_auth(settings: Settings) -> Any:
    init_firebase(settings)
    from firebase_admin import auth

    return auth


AUTH_EMULATOR_REFUSED = (
    "Sign-in checks are off: FIREBASE_AUTH_EMULATOR_HOST is set on the "
    "server. Remove it, or set LEARNLITE_ALLOW_AUTH_EMULATOR for local tests."
)
LOOPBACK_HOSTS = frozenset({"127.0.0.1", "localhost", "::1", "[::1]"})


def _auth_emulator_host() -> str:
    """FIREBASE_AUTH_EMULATOR_HOST, read when used (as Firebase Admin does)."""
    return os.getenv("FIREBASE_AUTH_EMULATOR_HOST", "").strip()


def _check_auth_emulator(settings: Settings) -> None:
    """Refuses to start when Firebase Admin would accept unsigned tokens.

    With FIREBASE_AUTH_EMULATOR_HOST set, Firebase Admin verifies ID tokens
    without checking their signature, so anyone could sign in as anyone.
    That is allowed only for local tests: LEARNLITE_ALLOW_AUTH_EMULATOR on,
    the emulator on this computer, and not in the Internet setup
    (LEARNLITE_REQUIRE_REVOCATION_CHECK)."""
    host = _auth_emulator_host()
    if not host:
        if settings.allow_auth_emulator:
            logger.warning(
                "LEARNLITE_ALLOW_AUTH_EMULATOR is on but FIREBASE_AUTH_EMULATOR_HOST "
                "is not set; real Firebase sign-ins are checked as usual."
            )
        return
    problem = None
    if not settings.allow_auth_emulator:
        problem = (
            "FIREBASE_AUTH_EMULATOR_HOST is set, so Firebase Admin would accept "
            "unsigned sign-in tokens. Remove it (production) or also set "
            "LEARNLITE_ALLOW_AUTH_EMULATOR=true (local tests only)."
        )
    elif host.rpartition(":")[0] not in LOOPBACK_HOSTS:
        problem = (
            "FIREBASE_AUTH_EMULATOR_HOST must name an emulator on this computer "
            "(127.0.0.1:<port> or localhost:<port>)."
        )
    elif settings.require_revocation_check:
        problem = (
            "The Firebase Auth emulator cannot be used with "
            "LEARNLITE_REQUIRE_REVOCATION_CHECK (the Internet setup)."
        )
    if problem:
        logger.error(problem)
        raise RuntimeError(problem)
    logger.warning(
        "TEST MODE: sign-ins come from the Firebase Auth emulator at %s and are "
        "not signed. Never use this server with real learners.", host
    )


def verify_firebase_token(settings: Settings, token: str) -> dict[str, Any]:
    """Verifies a Firebase ID token and returns its claims.

    With a service-account file, Firebase Admin verifies the token and also
    checks that it has not been revoked. Without one, the Admin SDK cannot run
    (it needs Google credentials), so the token is verified against Google's
    public signing keys instead: signature, audience (the Firebase project),
    issuer, expiry and subject. Raises ValueError for an invalid token.
    """
    if _auth_emulator_host():
        # Firebase Admin reads FIREBASE_AUTH_EMULATOR_HOST itself and then
        # skips the signature check. Never let that happen by accident.
        if not settings.allow_auth_emulator:
            raise HTTPException(status_code=503, detail=AUTH_EMULATOR_REFUSED)
        return firebase_auth(settings).verify_id_token(token, check_revoked=True)
    if settings.firebase_admin_credentials:
        return firebase_auth(settings).verify_id_token(token, check_revoked=True)

    project_id = settings.firebase_project_id
    if not project_id:
        raise HTTPException(
            status_code=503,
            detail="Firebase is not configured. Set FIREBASE_PROJECT_ID.",
        )
    from google.auth.transport import requests as google_requests
    from google.oauth2 import id_token as google_id_token

    claims = google_id_token.verify_firebase_token(
        token, google_requests.Request(), audience=project_id
    )
    if not claims or claims.get("iss") != f"https://securetoken.google.com/{project_id}":
        raise ValueError("The token was not issued for this Firebase project.")
    subject = claims.get("sub")
    if not isinstance(subject, str) or not subject:
        raise ValueError("The token has no subject.")
    return {**claims, "uid": subject}


SIGN_IN_CHECK_UNAVAILABLE = (
    "The LearnLite server cannot check your sign-in right now because it "
    "cannot reach Google. Check the classroom computer's internet connection "
    "and try again."
)


def _is_sign_in_service_unreachable(error: Exception) -> bool:
    """True when the token could not be checked because Google could not be
    reached (signing keys or the revoked-token lookup), not because the token
    is bad. Verifying any Firebase ID token needs Google: the public signing
    keys, and with a service-account file also the revocation lookup."""
    from google.auth import exceptions as google_exceptions

    if isinstance(error, google_exceptions.TransportError):
        return True
    try:
        from firebase_admin import auth as firebase_admin_auth
        from firebase_admin import exceptions as firebase_exceptions
    except ImportError:  # pragma: no cover - firebase-admin is a requirement
        return False
    return isinstance(
        error,
        (
            firebase_admin_auth.CertificateFetchError,
            firebase_exceptions.UnavailableError,
            firebase_exceptions.DeadlineExceededError,
        ),
    )


def _firebase_account_refusal(error: Exception) -> tuple[bool, bool]:
    """(account disabled, token revoked) for a Firebase Admin error."""
    try:
        from firebase_admin import auth as firebase_admin_auth
    except ImportError:  # pragma: no cover - firebase-admin is a requirement
        return False, False
    return (
        isinstance(error, firebase_admin_auth.UserDisabledError),
        isinstance(error, firebase_admin_auth.RevokedIdTokenError),
    )


def get_current_uid(request: Request) -> str:
    settings: Settings = request.app.state.settings
    if not settings.firebase_enabled:
        raise HTTPException(status_code=503, detail="Firebase authentication is disabled.")
    authorization = request.headers.get("authorization", "")
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() != "bearer" or not token:
        raise HTTPException(status_code=401, detail="A Firebase ID token is required.")
    try:
        decoded = verify_firebase_token(settings, token)
    except HTTPException:
        raise
    except Exception as error:
        # A disabled Firebase account (deactivated learner) or a revoked
        # token: only detected with a service-account file (check_revoked).
        disabled, revoked = _firebase_account_refusal(error)
        if disabled:
            raise learner_security.deactivated_error() from error
        if revoked:
            raise HTTPException(
                status_code=401, detail="Your sign-in has ended. Sign in again."
            ) from error
        # Google unreachable is a server problem (503), not a bad token. A 401
        # here made the app refresh the token and then show "The Firebase ID
        # token is invalid." on a classroom computer without Internet.
        if _is_sign_in_service_unreachable(error):
            logger.warning(
                "Sign-in check failed: Google could not be reached (%s).",
                type(error).__name__,
            )
            raise HTTPException(status_code=503, detail=SIGN_IN_CHECK_UNAVAILABLE) from error
        raise HTTPException(status_code=401, detail="The Firebase ID token is invalid.") from error
    # A token without the claim is treated as unverified.
    if decoded.get("email_verified") is not True:
        raise HTTPException(status_code=403, detail="Verify your email before continuing.")
    uid = decoded.get("uid")
    if not isinstance(uid, str) or not uid:
        raise HTTPException(status_code=401, detail="The Firebase identity is invalid.")
    # Verified claims, for the admin session check (email shown in the log).
    request.state.firebase_claims = decoded
    return uid


def require_admin(request: Request, uid: str = Depends(get_current_uid)) -> str:
    settings: Settings = request.app.state.settings
    if uid not in settings.firebase_admin_uids:
        raise HTTPException(status_code=403, detail="Administrator access is required.")
    return uid


def learner_exists(connection: sqlite3.Connection, uid: str) -> sqlite3.Row:
    row = connection.execute("SELECT * FROM learners WHERE uid = ?", (uid,)).fetchone()
    if row is None:
        raise HTTPException(
            status_code=404,
            detail="No LearnLite profile is linked to this account. Contact an administrator.",
        )
    return row


def _xp_level(xp: int) -> int:
    return xp // 100


def _learner_profile(connection: sqlite3.Connection, uid: str) -> dict[str, Any]:
    learner = learner_exists(connection, uid)
    completed = connection.execute(
        "SELECT COUNT(*) FROM lesson_progress WHERE uid = ? AND completed_at IS NOT NULL",
        (uid,),
    ).fetchone()[0]
    return {
        "username": learner["username"],
        "full_name": learner["full_name"],
        "nickname": learner["nickname"],
        "avatar_id": learner["avatar_id"],
        "outfit_color": learner["outfit_color"],
        "avatar_completed": bool(learner["avatar_completed"]),
        "user_level": _xp_level(learner["xp"]),
        "xp": learner["xp"],
        "streak": _streak(connection, uid, ZoneInfo("UTC")),
        "completed_lessons": completed,
    }


def _module_row(connection: sqlite3.Connection, module_id: int) -> sqlite3.Row:
    row = connection.execute("SELECT * FROM modules WHERE id = ?", (module_id,)).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="Learning module not found.")
    return row


def _module_data(
    connection: sqlite3.Connection,
    module: sqlite3.Row,
    uid: str | None,
    *,
    admin: bool = False,
) -> dict[str, Any]:
    lessons = json.loads(module["lessons_json"])
    completed_indices: set[int] = set()
    last_lesson_index: int | None = None
    if uid:
        progress = connection.execute(
            "SELECT lesson_index, started_at, completed_at FROM lesson_progress "
            "WHERE uid = ? AND module_id = ? ORDER BY started_at DESC, completed_at DESC",
            (uid, module["id"]),
        ).fetchall()
        completed_indices = {
            row["lesson_index"] for row in progress if row["completed_at"]
        }
        for row in progress:
            if row["started_at"] or row["completed_at"]:
                last_lesson_index = row["lesson_index"]
                break

    returned_lessons = []
    for index, lesson in enumerate(lessons):
        item = {
            "index": index,
            "title": lesson["title"],
            "content": lesson["content"],
            "completed": index in completed_indices,
            "phrase": lesson.get("phrase"),
            "pronunciation": lesson.get("pronunciation"),
            "audio_url": lesson.get("audio_url"),
            "image_url": lesson.get("image_url"),
            "cultural_note": lesson.get("cultural_note"),
            "keywords": lesson.get("keywords", []),
            "quiz": [],
        }
        for question in lesson.get("quiz", []):
            quiz_item = {
                "question": question["question"],
                "choices": question["choices"],
            }
            if admin:
                quiz_item["correct_answer_index"] = question["correct_answer_index"]
                quiz_item["explanation"] = question.get("explanation")
            item["quiz"].append(quiz_item)
        returned_lessons.append(item)

    return {
        "id": module["id"],
        "title": module["title"],
        "description": module["description"],
        "lesson_count": len(lessons),
        "completed_lessons": len(completed_indices),
        "last_lesson_index": last_lesson_index,
        "lessons": returned_lessons,
        **(
            {"is_published": bool(module["is_published"]), "updated_at": module["updated_at"]}
            if admin
            else {}
        ),
    }


def _active_days(connection: sqlite3.Connection, uid: str, zone: ZoneInfo) -> set[date]:
    rows = connection.execute(
        "SELECT completed_at FROM lesson_progress "
        "WHERE uid = ? AND completed_at IS NOT NULL",
        (uid,),
    ).fetchall()
    result: set[date] = set()
    for row in rows:
        timestamp = datetime.fromisoformat(row["completed_at"])
        result.add(timestamp.astimezone(zone).date())
    return result


def _streak(connection: sqlite3.Connection, uid: str, zone: ZoneInfo) -> int:
    active = _active_days(connection, uid, zone)
    today = now_utc().astimezone(zone).date()
    current = today if today in active else today - timedelta(days=1)
    streak = 0
    while current in active:
        streak += 1
        current -= timedelta(days=1)
    return streak


def _reward_event(
    connection: sqlite3.Connection,
    uid: str,
    event_key: str,
    amount: int,
    at: datetime,
) -> int:
    inserted = connection.execute(
        "INSERT OR IGNORE INTO reward_events(uid, event_key, xp, created_at) "
        "VALUES (?, ?, ?, ?)",
        (uid, event_key, amount, iso_utc(at)),
    ).rowcount
    if not inserted:
        return 0
    connection.execute("UPDATE learners SET xp = xp + ? WHERE uid = ?", (amount, uid))
    return amount


def _complete_lesson(
    connection: sqlite3.Connection,
    uid: str,
    module_id: int,
    lesson_index: int,
    completed_at: datetime,
    zone: ZoneInfo,
    *,
    event_id: str | None = None,
) -> bool:
    module = _module_row(connection, module_id)
    if not module["is_published"]:
        raise HTTPException(status_code=404, detail="Learning module not found.")
    lessons = json.loads(module["lessons_json"])
    if lesson_index < 0 or lesson_index >= len(lessons):
        raise HTTPException(status_code=404, detail="Lesson not found.")
    existing = connection.execute(
        "SELECT completed_at FROM lesson_progress WHERE uid = ? AND module_id = ? AND lesson_index = ?",
        (uid, module_id, lesson_index),
    ).fetchone()
    if existing and existing["completed_at"]:
        return False
    connection.execute(
        "INSERT INTO lesson_progress(uid, module_id, lesson_index, started_at, completed_at) "
        "VALUES (?, ?, ?, ?, ?) ON CONFLICT(uid, module_id, lesson_index) DO UPDATE SET "
        "completed_at = excluded.completed_at",
        (uid, module_id, lesson_index, iso_utc(completed_at), iso_utc(completed_at)),
    )
    _reward_event(
        connection,
        uid,
        f"lesson:{module_id}:{lesson_index}",
        10,
        completed_at,
    )
    local_date = completed_at.astimezone(zone).date()
    activity_rows = connection.execute(
        "SELECT completed_at FROM lesson_progress WHERE uid = ? AND completed_at IS NOT NULL",
        (uid,),
    ).fetchall()
    first_today = sum(
        datetime.fromisoformat(row["completed_at"]).astimezone(zone).date() == local_date
        for row in activity_rows
    )
    if first_today == 1:
        _reward_event(connection, uid, f"daily:{local_date.isoformat()}", 5, completed_at)
    week_start = local_date - timedelta(days=local_date.weekday())
    week_end = week_start + timedelta(days=7)
    weekly_rows = connection.execute(
        "SELECT completed_at FROM lesson_progress WHERE uid = ? AND completed_at IS NOT NULL",
        (uid,),
    ).fetchall()
    weekly_total = sum(
        week_start
        <= datetime.fromisoformat(row["completed_at"]).astimezone(zone).date()
        < week_end
        for row in weekly_rows
    )
    if weekly_total == 5:
        _reward_event(
            connection,
            uid,
            f"weekly:{week_start.isoformat()}",
            25,
            completed_at,
        )
    total = connection.execute(
        "SELECT COUNT(*) FROM lesson_progress WHERE uid = ? AND module_id = ? AND completed_at IS NOT NULL",
        (uid, module_id),
    ).fetchone()[0]
    if total == len(lessons):
        connection.execute(
            "INSERT OR IGNORE INTO certificates(certificate_id, uid, module_id, issued_at) "
            "VALUES (?, ?, ?, ?)",
            (str(uuid.uuid4()), uid, module_id, iso_utc(completed_at)),
        )
    if event_id:
        connection.execute(
            "INSERT OR IGNORE INTO offline_events(event_id, uid, module_id, lesson_index, completed_at, accepted_at) "
            "VALUES (?, ?, ?, ?, ?, ?)",
            (event_id, uid, module_id, lesson_index, iso_utc(completed_at), iso_utc()),
        )
    return True


def _certificate_pdf(name: str, module_title: str, issued: str) -> bytes:
    safe_values = [
        re.sub(r"[^\x20-\x7e]", "?", value)
        for value in (name, module_title, issued[:10])
    ]
    lines = [
        "LEARNLITE CERTIFICATE OF COMPLETION",
        f"Awarded to: {safe_values[0]}",
        f"For completing: {safe_values[1]}",
        f"Issued: {safe_values[2]}",
    ]
    commands = ["BT /F1 20 Tf 60 730 Td"]
    for index, line in enumerate(lines):
        if index:
            commands.append("0 -52 Td /F1 14 Tf")
        escaped = line.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        commands.append(f"({escaped}) Tj")
    commands.append("ET")
    stream = "\n".join(commands).encode("ascii")
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        b"<< /Length " + str(len(stream)).encode() + b" >>\nstream\n" + stream + b"\nendstream",
    ]
    pdf = bytearray(b"%PDF-1.4\n")
    offsets = [0]
    for number, item in enumerate(objects, 1):
        offsets.append(len(pdf))
        pdf.extend(f"{number} 0 obj\n".encode())
        pdf.extend(item)
        pdf.extend(b"\nendobj\n")
    xref_offset = len(pdf)
    pdf.extend(f"xref\n0 {len(offsets)}\n".encode())
    pdf.extend(b"0000000000 65535 f \n")
    for offset in offsets[1:]:
        pdf.extend(f"{offset:010d} 00000 n \n".encode())
    pdf.extend(
        f"trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\nstartxref\n{xref_offset}\n%%EOF\n".encode()
    )
    return bytes(pdf)


def _dictionary_record(row: sqlite3.Row) -> dict[str, Any]:
    return {
        "id": row["id"],
        "subanen_word": row["subanen_word"],
        "english_translation": row["english_translation"],
        "bisaya_translation": row["bisaya_translation"],
        "definition": row["definition"],
        "example_sentence": row["example_sentence"],
        "pronunciation": row["pronunciation"],
        "module": row["module"],
        "topic": row["topic"],
        "audio_url": row["audio_url"],
        "source": row["source"],
        "review_status": row["review_status"],
        "is_verified": bool(row["is_verified"]),
        "is_active": bool(row["is_active"]),
    }


def _resource_id_from_url(value: object) -> str | None:
    if isinstance(value, str) and value.startswith("/resources/"):
        resource_id = value[len("/resources/"):]
        return resource_id or None
    return None


def _synced_resource_ids(connection: sqlite3.Connection) -> set[str]:
    """IDs of files used by published lessons or active dictionary entries."""
    ids: set[str] = set()
    for row in connection.execute(
        "SELECT lessons_json FROM modules WHERE is_published = 1"
    ).fetchall():
        for lesson in json.loads(row["lessons_json"]):
            for key in ("audio_url", "image_url"):
                resource_id = _resource_id_from_url(lesson.get(key))
                if resource_id:
                    ids.add(resource_id)
    for row in connection.execute(
        "SELECT audio_url FROM dictionary_entries WHERE is_active = 1"
    ).fetchall():
        resource_id = _resource_id_from_url(row["audio_url"])
        if resource_id:
            ids.add(resource_id)
    return ids


def _ensure_local_resource_url(value: str | None) -> None:
    if value and not value.startswith("/resources/"):
        raise HTTPException(
            status_code=422,
            detail="Uploaded media must use a LearnLite /resources/ URL.",
        )


# Words that mark a question as Cebuano (Bisaya) or Filipino (Tagalog). Words
# the two share ("sa", "ang", "ako", "mga", "wala", "salamat") are left out,
# and common English words are counted too, so an English question that
# quotes a Cebuano phrase stays English.
_CEBUANO_WORDS = frozenset("""
unsa unsaon unsay nako nimo imong akong imo ako-a kini niini kana kanang nganong
ngano asa kanus-a pila kinsa maayong buntag gabii udto dili naa adunay karon
ugma gahapon kaayo gyud lagi diay og ug mao niya nato ato palihug pagtuon
pag-ingon ingon isulti sulti tudloi tabangi tabang nahibal-an kahibalo gusto'g
""".split())
_FILIPINO_WORDS = frozenset("""
ano paano ko ng nang ito iyan yan nito magandang umaga gabi tanghali hindi po
naman kasi ngayon bukas kahapon saan sino bakit ilan ibig sabihin sasabihin
gamitin pag-aaral talaga siya natin namin kayo mo akin ikaw paki salita aralin
tulungan turuan alam gusto kong
""".split())
_ENGLISH_WORDS = frozenset("""
how what the is are do does can could say mean means please i you my in of to
and word words translate translation tell me about why when where which who
this that with for
""".split())

TUTOR_LANGUAGES = ("English", "Cebuano", "Filipino")


def _marked_language(text: str) -> str | None:
    """The language a message's marker words point to, or None if it has none."""
    words = re.findall(r"[a-z][a-z'-]*", text.lower())
    scores = {
        "English": sum(word in _ENGLISH_WORDS for word in words),
        "Cebuano": sum(word in _CEBUANO_WORDS for word in words),
        "Filipino": sum(word in _FILIPINO_WORDS for word in words),
    }
    best = max(scores.values())
    if best == 0:
        return None
    if scores["English"] == best:
        return "English"
    return "Cebuano" if scores["Cebuano"] >= scores["Filipino"] else "Filipino"


def detect_learner_language(text: str) -> str:
    """Best guess at the language of the learner's message.

    Counts marker words for each language; the highest count wins, and a tie
    or no markers falls back to English. Mixed messages (Taglish, Bislish)
    get the language they use most.
    """
    return _marked_language(text) or "English"


# Names a learner may use for each reply language.
_LANGUAGE_NAMES = {
    "english": "English", "ingles": "English", "inglés": "English",
    "cebuano": "Cebuano", "bisaya": "Cebuano", "binisaya": "Cebuano",
    "filipino": "Filipino", "tagalog": "Filipino", "pilipino": "Filipino",
}
# Verbs that turn "in Cebuano" into a request about the reply itself
# ("explain it in Cebuano"), not a translation question ("how do I say
# thank you in Cebuano?").
_REPLY_VERBS = frozenset("""
answer reply respond explain speak talk write use continue switch teach
tubag tubaga itubag isulti ipasabot ipatin-aw gamita gamit sulti
sagot sagutin ipaliwanag magsalita gamitin ituloy
""".split())
_LANGUAGE_REQUEST_FILLER = frozenset("""
in sa na please pls po lang only now again ta nga ug og and mag
""".split())


def requested_language_switch(text: str) -> str | None:
    """The language a learner explicitly asks the Tutor to reply in, if any.

    "Please explain in Cebuano", "sa bisaya lang" or "English please" switch
    the reply language on purpose. "How do I say thank you in Cebuano?" is a
    question about a word, so it is not a request to switch.
    """
    words = re.findall(r"[a-zé][a-zé'-]*", text.lower())
    names = [_LANGUAGE_NAMES[word] for word in words if word in _LANGUAGE_NAMES]
    if len(set(names)) != 1:
        return None
    if any(word in _REPLY_VERBS for word in words):
        return names[0]
    # A short message that is only the language name and filler words.
    rest = [w for w in words if w not in _LANGUAGE_NAMES and w not in _LANGUAGE_REQUEST_FILLER]
    return names[0] if not rest and len(words) <= 5 else None


def conversation_language(messages: list[dict[str, str]]) -> str:
    """The reply language for a chat: the newest learner message that shows one.

    A short follow-up such as "ok", "why?" or a quoted Subanen word has no
    marker words, so it keeps the language the learner was already using
    instead of switching the Tutor back to English mid-conversation. An
    explicit request ("answer in Filipino") wins over the message's own
    marker words, so a learner can change the language on purpose.
    """
    for message in reversed(messages):
        if message["role"] == "user":
            language = requested_language_switch(message["content"]) or _marked_language(
                message["content"]
            )
            if language is not None:
                return language
    return "English"


# Words of a greeting, thanks or short acknowledgement in the three languages.
_SMALL_TALK_WORDS = frozenset("""
hi hello hey hiya yo good morning afternoon evening night day bye goodbye
thanks thank you ty ok okay k sure cool nice great awesome yes no yeah nope
salamat kaayo daghang maraming po opo oo dili sige ayos maayo maayong buntag
hapon gabii udto magandang umaga tanghali gabi kumusta kamusta musta ka kayo
how are you doing what's up sir ma'am maam teacher everyone there
""".split())
# Greeting questions: small talk even though they end with "?".
_GREETING_QUESTION = re.compile(r"\bhow are you\b|\bwhat'?s up\b|\bk[ua]mus?ta\b|\bmusta\b")


def is_small_talk(text: str) -> bool:
    """True for a short greeting, thanks or acknowledgement with no question.

    "How are you?" and "Kumusta?" count: they are greetings, not questions
    about a lesson.
    """
    lowered = text.lower()
    if "?" in text and not _GREETING_QUESTION.search(lowered):
        return False
    words = re.findall(r"[a-z][a-z'-]*", lowered)
    return 0 < len(words) <= 5 and all(word in _SMALL_TALK_WORDS for word in words)


SMALL_TALK_RULE = (
    "\n\nThe learner's latest message is small talk (a greeting, thanks or a "
    "short reply). Answer warmly in one or two short sentences and invite them "
    "to ask about a lesson or a word. Do not give Subanen words and do not "
    "suggest the Dictionary."
)

# How the Tutor teaches in a free conversation. Kept short: a small model
# follows a few plain rules better than many.
TEACHING_RULE = (
    "\n\nTeach like a patient tutor: explain step by step, define any new term, "
    "and give one short practical example. When it fits, end by offering a "
    "short practice question. If the learner says they do not understand, "
    "explain your previous answer again in simpler words with one small example."
)

# The learner asked for a Subanen word and the workbook lists it: the answer is
# that word and its review note, nothing more (no examples or practice that a
# small model fills with invented Subanen).
VOCAB_ANSWER_RULE = (
    "\n\nThe learner is asking for a Subanen word or phrase from the list below. "
    "Reply with only the one full answer sentence written like the example "
    "above, then the note in brackets. Do not "
    "add examples, practice, explanations, greetings or any other sentence."
)


def no_word_rule(language: str) -> str:
    """A Subanen question with no workbook word: one fixed reply."""
    return (
        "\n\nIf the learner asks how to say a word or phrase in Subanen, reply "
        f'exactly: "{NO_VERIFIED_WORD.get(language, NO_VERIFIED_WORD["English"])}" '
        "and nothing else. Never say that Subanen has no word for something."
    )


def cut_after_note(content: str, note: str, forms: set[str] | frozenset[str] = frozenset()) -> str:
    """A workbook-word answer that ends with "(<note>)" and nothing after it.

    The model sometimes copies the list label "(Pending review)" or leaves
    the note out; both become the full note, so every answer names the
    fluent-speaker review. Without a note, the reply is cut after the
    sentence that gives the Subanen word, and the note is added there.
    """
    content = re.sub(r"\(\s*pending review[^)]*\)", f"({note})", content, flags=re.IGNORECASE)
    match = re.search(r"\(\s*" + re.escape(note) + r"\s*\)\.?", content, re.IGNORECASE)
    if match:
        return content[: match.end()].strip()
    lowered = content.lower()
    starts = [lowered.find(form.lower()) for form in forms if form and form.lower() in lowered]
    if starts:
        end = re.search(r"[.!?](?=\s|$)", content[min(starts):])
        if end:
            sentence = content[: min(starts) + end.start()].rstrip()
            return f"{sentence} ({note})."
    return f"{content.rstrip()} ({note})"


# A question that matched no LearnLite material and does not mention Subanen
# ("Explain photosynthesis"). Without this the small model answered every
# such question with "Subanen has no word for that" instead of explaining.
GENERAL_RULE = (
    "\n\nThis question is not about Subanen and no LearnLite lesson covers it. "
    "Answer it directly as a short general explanation in simple words. Do not "
    "mention Subanen, the Dictionary or missing words."
)

# Part of every Tutor system message, in every mode (small talk, lessons,
# general questions): learners may be children.
SAFETY_RULE = (
    "Learners may be children: keep answers age-appropriate, and kindly decline "
    "harmful or adult topics and suggest asking a teacher.\n"
)

# Pieces of the learner's own LearnLite lessons that match the question, found
# on the device and sent with it. "lesson" was published by the teacher;
# "workbook" comes from the bundled workbook and is pending review.
PASSAGE_SOURCES = ("lesson", "workbook")
MAX_PASSAGES = 3
PASSAGE_RULE = (
    "\n\nAnswer from the LearnLite lesson material below. Start with "
    "\"From your lessons:\" and explain it in your own simple words. Do not add "
    "any Subanen word or translation that is not written in the material, and "
    "do not give example words or phrases in quotes unless they are written in it. "
    "Material marked workbook is pending review by a fluent speaker. If the "
    "material does not cover something, you may add one short general "
    "explanation and say it is general.\n"
)


def passage_lines(passages: Any) -> tuple[list[str], str, str]:
    """Prompt lines for an optional `passages` list, its text and titles.

    Raises HTTPException(422) for a malformed list. The text is what the
    reply may quote (see guard_subanen_words); double quotes are removed so a
    passage cannot close a quoted string in the prompt.
    """
    if passages is None:
        return [], "", ""
    if not isinstance(passages, list) or len(passages) > MAX_PASSAGES:
        raise HTTPException(status_code=422, detail="Send at most 3 lesson passages.")
    lines, texts, titles = [], [], []
    for number, item in enumerate(passages, start=1):
        if not isinstance(item, dict):
            raise HTTPException(status_code=422, detail="Lesson passages must be objects.")
        title, text, source = item.get("title"), item.get("text"), item.get("source")
        if not isinstance(title, str) or not 0 < len(title.strip()) <= 80:
            raise HTTPException(status_code=422, detail="A passage title must be 1 to 80 characters.")
        if not isinstance(text, str) or not 0 < len(text.strip()) <= 800:
            raise HTTPException(status_code=422, detail="A passage must be 1 to 800 characters.")
        if source not in PASSAGE_SOURCES:
            raise HTTPException(status_code=422, detail="A passage source must be lesson or workbook.")
        title = " ".join(title.replace('"', "").split())
        text = " ".join(text.replace('"', "'").split())
        if not title or not text:
            raise HTTPException(status_code=422, detail="Lesson passages must contain text.")
        label = "teacher's lesson" if source == "lesson" else "workbook, pending review"
        lines.append(f"[{number}] {title} ({label}): {text}")
        texts.append(text)
        titles.append(title)
    return lines, " ".join(texts), " ".join(titles)


# How much to explain at each learner level (the app works the level out from
# the learner's own quiz results). Optional on every Tutor request.
TUTOR_LEVELS = ("beginner", "intermediate", "advanced")
LEVEL_RULES = {
    "beginner": "The learner is a beginner: use very simple words, short "
    "sentences and one easy example, and encourage them.",
    "intermediate": "The learner is at an intermediate level: explain a little "
    "more and give a practical example of when to use the words.",
    "advanced": "The learner is advanced: be brief, skip the basics and end "
    "with one question that makes them think.",
}

# Learning Room steps. The app teaches a workbook lesson one step at a time
# and sends the step it is on; the workbook words of the lesson come as the
# usual vocabulary context.
LESSON_STEPS = (
    "introduction", "explanation", "examples", "guided", "summary",
    "question", "simpler", "example", "hint", "feedback",
)
LESSON_STEP_RULES = {
    "introduction": "Introduce the lesson in two or three sentences: what it is "
    "about and why the words are useful. Do not list every word yet.",
    "explanation": "Explain the lesson's words one by one in a short list: each "
    "Subanen word exactly as listed, its meaning, and when it is used.",
    "examples": "Give two short, everyday situations where the learner would "
    "use the lesson's words. Quote only listed Subanen words.",
    "guided": "Ask the learner one simple practice question about a listed word. "
    "Do not give the answer.",
    "summary": "Summarise the lesson in at most four short points and remind "
    "the learner to take the comprehension check.",
    "question": "Answer the learner's question about this lesson. If it is not "
    "about the lesson, answer briefly and invite them back to the lesson.",
    "simpler": "Explain the same thing again in simpler words, as if to a "
    "younger student, in at most three sentences.",
    "example": "Give one new, different example using a listed word.",
    "hint": "Give a small hint that helps the learner find the answer "
    "themselves. Never say the answer.",
    "feedback": "The learner answered a check question. Say kindly whether the "
    "answer was right, explain why in one or two sentences, and do not "
    "change which answer is correct.",
}


def lesson_rules(lesson: Any) -> tuple[str, str]:
    """The Learning Room rule for an optional `lesson` object, and its title.

    Raises HTTPException(422) for a malformed object. Returns ("", "") when
    no lesson was sent.
    """
    if lesson is None:
        return "", ""
    if not isinstance(lesson, dict):
        raise HTTPException(status_code=422, detail="The lesson must be an object.")
    title = lesson.get("title")
    if not isinstance(title, str) or not title.strip() or len(title) > 80:
        raise HTTPException(status_code=422, detail="A lesson title must be 1 to 80 characters.")
    # Quotes are removed so the title cannot close the quoted string.
    title = " ".join(title.replace('"', "").split())
    if not title:
        raise HTTPException(status_code=422, detail="A lesson title must be 1 to 80 characters.")
    step = lesson.get("step", "question")
    if step not in LESSON_STEPS:
        raise HTTPException(status_code=422, detail="Unknown lesson step.")
    return (
        f'\n\nLearning Room: you are the learner\'s personal teacher for the '
        f'workbook lesson "{title}". Teach only this lesson\'s workbook words '
        f"listed below. {LESSON_STEP_RULES[step]}",
        title,
    )


# One short worked example per language, sent before the learner's
# conversation. A small model copies the language and style of an example far
# more reliably than it follows a rule. They contain no Subanen words.
TUTOR_EXAMPLES: dict[str, tuple[str, str]] = {
    "Cebuano": (
        "Unsa ang flashcard?",
        "Ang flashcard usa ka gamay nga kard. Sa usa ka bahin naa ang pulong, "
        "ug sa pikas bahin ang kahulogan niini. Basaha ang pulong, hinumdomi ang "
        "tubag, dayon ibali ang kard aron makita kung sakto ka.",
    ),
    "Filipino": (
        "Ano ang flashcard?",
        "Ang flashcard ay isang maliit na kard. Nasa isang panig ang salita at "
        "nasa kabila ang kahulugan nito. Basahin ang salita, alalahanin ang "
        "sagot, saka baligtarin ang kard para makita kung tama ka.",
    ),
}

# How to present a workbook word in each reply language. The Subanen form
# goes in the second quotes; the first quotes hold the learner's phrase.
ANSWER_PATTERN = {
    "English": 'In Subanen, "good morning" is "<Subanen word>".',
    "Cebuano": 'Sa Subanen, ang "maayong buntag" kay "<Subanen word>".',
    "Filipino": 'Sa Subanen, ang "magandang umaga" ay "<Subanen word>".',
}

# Tagalog words a small model tends to slip into Cebuano, with the Cebuano
# word to use instead.
CEBUANO_NOT_TAGALOG = (
    '"kay" or "mao" (not "ay"), "pulong" (not "salita"), "kini" (not "ito"), '
    '"nagpakita" (not "nagpapakita"), "og" or "sa" (not "ng"), '
    '"dili" (not "hindi"), "unsa" (not "ano")'
)

# How to say "pending review by a fluent speaker" in each reply language.
PENDING_NOTE = {
    "English": "pending review by a fluent speaker",
    "Cebuano": "gisusi pa sa hanas nga mamumulong",
    "Filipino": "sinusuri pa ng mahusay na tagapagsalita",
}


def tutor_system_message(
    language: str, has_workbook_words: bool = True, has_lesson_material: bool = False
) -> str:
    reply_rule = (
        "Reply in English."
        if language == "English"
        else f"The learner's latest message is in {language}. Reply only in {language}."
    )
    return (
        "You are LearnLite, a friendly tutor for students learning the Subanen "
        "language and culture.\n"
        "Languages: learners write in English, Cebuano (Bisaya) or Filipino "
        "(Tagalog), sometimes mixed. Understand all three. "
        f"{reply_rule} Cebuano and Filipino are different languages: do not mix "
        "Tagalog words into Cebuano or Cebuano words into Filipino, and never use "
        "Spanish.\n"
        + (
            f"In Cebuano use {CEBUANO_NOT_TAGALOG}."
            if language == "Cebuano"
            else ""
        )
        + "\nKeep every answer short and simple: at most five sentences or a short "
        "list, in words a student understands. Write plain text: no Markdown, "
        "no # headings, no hashtags, no asterisks.\n"
        + SAFETY_RULE
        + "Subanen: never invent Subanen words, translations, meanings, word parts, "
        "grammar, pronunciation or cultural facts. Use only Subanen words listed "
        "below from the learner's workbook or lessons, quoted exactly. The Subanen word is the "
        "one after \"Subanen\" in the list, never the English or Cebuano meaning. "
        + (
            "Answer with a full sentence like: "
            f"{ANSWER_PATTERN.get(language, ANSWER_PATTERN['English'])} Then add "
            f'"({PENDING_NOTE.get(language, PENDING_NOTE["English"])})". '
            "If no workbook word is listed, say you do not have a verified Subanen "
            "form and suggest the Dictionary or a fluent speaker.\n"
            if has_workbook_words
            # Showing the answer pattern with no word to fill it made the small
            # model invent a Subanen word for questions like "what is a flashcard".
            # Lesson material without workbook words gets no pattern either.
            else "No workbook words were found for this question. Do not write any "
            "Subanen word unless it appears in the LearnLite lesson material below; "
            "then quote it exactly. If the learner asks for one that is not there, "
            "say you do not have a verified Subanen form yet and suggest the "
            "Dictionary or a fluent speaker.\n"
            if has_lesson_material
            else "No workbook words were found for this question, so do not write "
            "any Subanen word at all. If the learner asks for one, say you do not "
            "have a verified Subanen form yet and suggest the Dictionary or a "
            "fluent speaker.\n"
        )
        + "Do not claim to have accessed learner records."
    )


# Said instead of a reply whose Subanen words were not in the workbook.
NO_VERIFIED_WORD = {
    "English": "I do not have a verified Subanen word for that yet. Check the "
    "Dictionary or ask a fluent speaker.",
    "Cebuano": "Wala pa koy napamatud-ang pulong sa Subanen alang niana. Tan-awa "
    "ang Dictionary o pangutan-a ang hanas nga mamumulong.",
    "Filipino": "Wala pa akong napatunayang salitang Subanen para diyan. Tingnan "
    "ang Dictionary o magtanong sa mahusay na tagapagsalita.",
}

_QUOTED = re.compile(r'"([^"\n]{1,60})"')
# Titles such as "Mr." do not end a sentence: splitting there cut a quote in
# two ('say "Kamatay, Mr. Lopez."'), so the guard never saw it whole.
_SENTENCE_BREAK = re.compile(
    r"(?<!\bMr\.)(?<!\bMrs\.)(?<!\bMs\.)(?<!\bDr\.)(?<!\bSt\.)(?<=[.!?])\s+|\n+"
)
_SUBANEN_LABEL = re.compile(r"\bsubanen\s*[:=–—-]\s*([^\"\n.!?(]{1,40})", re.IGNORECASE)


def _straight_quotes(text: str) -> str:
    return text.replace("“", '"').replace("”", '"')


def _norm(text: str) -> str:
    return " ".join(text.lower().split())


# Everyday English words. A quote made only of these (with the words of the
# learner's messages and the English workbook meanings) is plain language,
# such as "thank you" or "a way to show respect", not a Subanen form, so the
# guard keeps it.
_PLAIN_ENGLISH = frozenset("""
a an the and or but of to in on at for with by from as is are was were be been
it this that these those there here i you he she we they me him her us them my
your his its our their what who when where why how which not no yes do does did
can could will would should may might must have has had say said says use used
word words phrase sentence meaning means mean way show shows respect people
person family friend friends day night morning afternoon evening good bad nice
kind thank thanks please hello hi goodbye bye welcome sorry yes very much more
less one two three first next last name names greeting greetings farewell
farewells question answer example examples lesson lessons class teacher student
students learn learning practice word card cards to-do help home school food
water eat drink go come see look talk speak listen read write number numbers
color colors colour colours animal animals body part parts time today tomorrow
yesterday big small new old happy sad mother father brother sister child
children man woman boy girl again all some many few each every other also only
elder elders older younger parents grandparents grandmother grandfather culture
community village tradition traditions polite politely greet greets meet
meeting visit visitor visitors guest guests love care share sharing together
""".split())


def guard_subanen_words(
    reply: str,
    subanen_forms: set[str],
    other_allowed: set[str],
    learner_text: str,
    language: str,
    plain_words: set[str] | frozenset[str] = frozenset(),
    reference_text: str = "",
    strict: bool = False,
) -> str:
    """Drops sentences that quote a Subanen form the model was not given.

    The small model sometimes invents a Subanen word despite the rules. A
    sentence that mentions Subanen is removed when it quotes unknown text
    (not a workbook field sent with the question, not part of the learner's
    messages, not plain language) and quotes no workbook Subanen form at all.
    If too little is left, a fixed "no verified word" reply is used.

    Plain language is a quote whose words are all everyday English words,
    or [plain_words] (words of the learner's messages, the English workbook
    meanings and the lesson title), so
    quoted examples and learner phrases are not cut out. A quote found in
    [reference_text] (the lesson passages sent with the question) is kept
    too: it is LearnLite material, not an invented word. With [strict] (lesson
    passages were sent), a sentence is dropped for an unknown quote even when
    it does not say "Subanen": the model tended to quote made-up words as
    examples of the lesson.
    """
    forms = {_norm(item) for item in subanen_forms if item.strip()}
    known = forms | {_norm(item) for item in other_allowed if item.strip()}
    learner = _norm(_straight_quotes(learner_text))
    reference = _norm(reference_text)
    # English only: a Cebuano or Filipino phrase passed off as Subanen must
    # still be caught (the learner's own words are allowed separately).
    vocabulary = _PLAIN_ENGLISH | _ENGLISH_WORDS | {w.lower() for w in plain_words}
    # Words of the workbook Subanen forms are never "plain", so a real form
    # always counts as a Subanen quote.
    form_words = {w for form in forms for w in re.findall(r"[a-z][a-z'-]*", form)}

    def plain(quote: str) -> bool:
        words = re.findall(r"[a-z][a-z'-]*", quote)
        return bool(words) and all(w in vocabulary and w not in form_words for w in words)

    kept, dropped = [], False
    for sentence in _SENTENCE_BREAK.split(_straight_quotes(reply)):
        quoted = [_norm(item) for item in _QUOTED.findall(sentence)]
        # Unquoted "Subanen: word" (seen from the live model) counts too.
        quoted += [
            _norm(item.strip(" ,;()"))
            for item in _SUBANEN_LABEL.findall(sentence)
            if item.strip(" ,;()")
        ]
        unknown = [
            q
            for q in quoted
            if q not in known
            and q not in learner
            and not (reference and q in reference)
            and not plain(q)
        ]
        names_subanen = strict or "subanen" in sentence.lower()
        if names_subanen and unknown and not any(q in forms for q in quoted):
            dropped = True
            continue
        kept.append(sentence.strip())
    if not dropped:
        return reply
    text = " ".join(part for part in kept if part)
    fallback = NO_VERIFIED_WORD.get(language, NO_VERIFIED_WORD["English"])
    return f"{text} {fallback}" if len(text) >= 20 else fallback


_THINK_BLOCK = re.compile(r"<think>.*?</think>", re.DOTALL | re.IGNORECASE)


def clean_tutor_reply(text: str) -> str:
    """Removes reasoning blocks some models (qwen3, deepseek-r1) emit."""
    text = _THINK_BLOCK.sub("", text)
    # An unclosed block means the reply was cut off while still "thinking".
    if "<think>" in text.lower():
        text = text[: text.lower().index("<think>")]
    return text.strip()


def visible_partial_reply(raw: str) -> str:
    """The part of a reply still being streamed that is safe to show now.

    Like clean_tutor_reply, and it also holds back a trailing "<thi..." that
    may be the start of a reasoning block, so no tag text ever flashes up.
    """
    text = clean_tutor_reply(raw)
    lowered = text.lower()
    for size in range(min(len("<think>") - 1, len(text)), 0, -1):
        if "<think>".startswith(lowered[-size:]):
            return text[:-size].rstrip()
    return text


# A sentence end: . ! ? or … with any closing quotes or brackets after it.
_SENTENCE_END = re.compile(r"[.!?…][\"'”’)\]]*")


# The longest unfinished tail that is dropped from a cut-off reply. A longer
# tail holds real content (a long list item, a paragraph with no full stop),
# so it is kept and marked unfinished instead.
MAX_DROPPED_TAIL = 200


def trim_cut_off_reply(text: str) -> str:
    """Tidies a reply that hit the token limit.

    The unfinished last sentence is dropped, back to the last full sentence
    or list line, but only when it is short (at most MAX_DROPPED_TAIL
    characters), so trimming never removes a large part of the answer.
    Otherwise, or if too little would be left, the reply is kept and marked
    with "…" so it does not look finished. Either way the response says it
    was cut off (`truncated`), and the app offers to continue.
    """
    ends = [match.end() for match in _SENTENCE_END.finditer(text)]
    cut = max(ends[-1] if ends else 0, text.rfind("\n"))
    trimmed = text[:cut].strip()
    tail = text[cut:].strip()
    if len(trimmed) >= 20 and len(tail) <= MAX_DROPPED_TAIL:
        return trimmed
    return text.rstrip() + "…"


def trim_history(messages: list[dict[str, str]], budget: int) -> list[dict[str, str]]:
    """Keeps the newest messages that fit in `budget` characters.

    The learner's latest message is always kept, and the kept history starts
    with a learner message so the model never sees a reply with no question.
    """
    if budget <= 0 or not messages:
        return messages
    kept = [messages[-1]]
    used = len(messages[-1]["content"])
    for message in reversed(messages[:-1]):
        used += len(message["content"])
        if used > budget:
            break
        kept.append(message)
    kept.reverse()
    while len(kept) > 1 and kept[0]["role"] != "user":
        kept.pop(0)
    return kept


class SlidingWindowLimiter:
    """Allows `limit` events per key in any `window`-second span, in memory.

    The bridge is one process on one classroom PC, so no shared store is
    needed. Idle keys are dropped so memory stays bounded.
    """

    def __init__(self, limit: int, window: float = 60.0, clock: Any = time.monotonic) -> None:
        self.limit = limit
        self.window = window
        self.clock = clock
        self._events: dict[str, deque[float]] = {}

    def retry_after(self, key: str) -> int | None:
        """Records an event; returns seconds to wait if it is over the limit."""
        if self.limit <= 0:
            return None
        now = self.clock()
        events = self._events.setdefault(key, deque())
        while events and events[0] <= now - self.window:
            events.popleft()
        if len(events) >= self.limit:
            return max(1, math.ceil(events[0] + self.window - now))
        events.append(now)
        if len(self._events) > 1000:
            for stale in [k for k, v in self._events.items() if not v or v[-1] <= now - self.window]:
                del self._events[stale]
        return None


REQUEST_ID_HEADER = "X-Request-ID"
REQUEST_ID_PATTERN = re.compile(r"^[A-Za-z0-9-]{8,64}$")


class RequestDeduplicator:
    """Answers each learner's Tutor question once.

    The app sends a fresh X-Request-ID with every question it sends and never
    resends one automatically. A second request with an ID that is still
    being answered, or was answered in the last `ttl` seconds, is refused
    with 409, so a double tap or a proxy replay does not make the classroom
    PC write the same reply twice. A request that failed before Ollama
    answered frees its ID. Kept in memory: one bridge process per PC.
    """

    def __init__(self, ttl: float = 300.0, max_entries: int = 5000, clock: Any = time.monotonic) -> None:
        self.ttl = ttl
        self.max_entries = max_entries
        self.clock = clock
        self._seen: dict[tuple[str, str], float] = {}

    def _prune(self, now: float) -> None:
        for key in [k for k, at in self._seen.items() if at <= now - self.ttl]:
            del self._seen[key]
        # Oldest first; leaves room for the entry about to be added.
        while len(self._seen) >= self.max_entries:
            del self._seen[next(iter(self._seen))]

    def claim(self, uid: str, request_id: str) -> bool:
        """True when this ID is new for the learner (and records it)."""
        now = self.clock()
        self._prune(now)
        key = (uid, request_id)
        if key in self._seen:
            return False
        self._seen[key] = now
        return True

    def release(self, uid: str, request_id: str) -> None:
        self._seen.pop((uid, request_id), None)


def request_id_from(request: Request) -> str | None:
    raw = request.headers.get(REQUEST_ID_HEADER)
    if raw is None:
        return None
    value = raw.strip()
    if not REQUEST_ID_PATTERN.fullmatch(value):
        raise HTTPException(
            status_code=422,
            detail="The request ID is invalid. Update the LearnLite app and try again.",
        )
    return value


DUPLICATE_REQUEST_MESSAGE = (
    "This question was already sent. Wait for the answer, or ask it again."
)


class TutorCapacity:
    """Caps simultaneous Ollama replies and how many requests may wait."""

    def __init__(self, max_concurrent: int, max_waiting: int) -> None:
        self.max_concurrent = max_concurrent
        self.max_waiting = max_waiting
        self._semaphore = asyncio.Semaphore(max(1, max_concurrent))
        self._pending = 0

    @asynccontextmanager
    async def slot(self):
        if self.max_concurrent <= 0:
            yield
            return
        if self._pending >= self.max_concurrent + max(0, self.max_waiting):
            raise HTTPException(
                status_code=503,
                detail="The AI Tutor is busy with other learners. Try again in a moment.",
            )
        self._pending += 1
        try:
            async with self._semaphore:
                yield
        finally:
            self._pending -= 1


@dataclass
class TutorChat:
    """A validated Tutor request, ready to send to Ollama."""

    payload: dict[str, Any]
    language: str
    # What the reply may quote next to "Subanen" (guard_subanen_words).
    subanen_forms: set[str]
    other_allowed: set[str]
    # Everything the learner wrote in the kept history.
    learner_text: str
    # Plain words a quote may use (see guard_subanen_words).
    plain_words: set[str] = field(default_factory=set)
    # Text of the lesson passages sent with the question (may be quoted).
    reference_text: str = ""
    # Lesson passages were sent: guard every quote (see guard_subanen_words).
    strict_quotes: bool = False
    # Workbook-word answers: the pending-review note that ends the reply.
    # finish() drops anything the model wrote after it (examples, practice).
    answer_ends_with: str = ""
    # Set by finish(): the model stopped at the reply token limit.
    truncated: bool = False

    def finish(self, raw: str, done_reason: Any = None) -> str:
        """The reply the learner sees: cleaned, trimmed if cut off, guarded."""
        content = clean_tutor_reply(raw)
        if not content:
            return ""
        self.truncated = done_reason == "length"
        if self.truncated:
            content = trim_cut_off_reply(content)
        if self.answer_ends_with and any(
            form.lower() in content.lower() for form in self.subanen_forms
        ):
            content = cut_after_note(content, self.answer_ends_with, self.subanen_forms)
        return guard_subanen_words(
            content,
            self.subanen_forms,
            self.other_allowed,
            self.learner_text,
            self.language,
            plain_words=self.plain_words,
            reference_text=self.reference_text,
            strict=self.strict_quotes,
        )

    def reply_fields(self) -> dict[str, Any]:
        """Extra reply fields: `truncated` only when the reply was cut off."""
        return {"truncated": True} if self.truncated else {}


def prepare_tutor_chat(body: dict[str, Any], settings: Settings, *, stream: bool) -> TutorChat:
    """Validates a Tutor request body and builds the Ollama payload.

    Raises HTTPException(422) for a malformed request. Shared by /ai/chat and
    /ai/chat/stream so both answer exactly the same way.
    """
    messages = body.get("messages")
    if not isinstance(messages, list) or not messages or len(messages) > 10:
        raise HTTPException(status_code=422, detail="Send between 1 and 10 chat messages.")
    safe_messages = []
    for message in messages:
        if not isinstance(message, dict) or message.get("role") not in {"user", "assistant"}:
            raise HTTPException(status_code=422, detail="Chat messages must use user or assistant roles.")
        content = message.get("content")
        if not isinstance(content, str) or not content.strip() or len(content) > 4000:
            raise HTTPException(status_code=422, detail="Each message must contain 1 to 4000 characters.")
        safe_messages.append({"role": message["role"], "content": content.strip()})
    if safe_messages[-1]["role"] != "user":
        raise HTTPException(status_code=422, detail="The last chat message must be from the learner.")
    safe_messages = trim_history(safe_messages, settings.tutor_history_chars)
    # Optional reply language chosen in the app; otherwise it follows the
    # language the learner is writing in.
    requested_language = body.get("language")
    if requested_language is not None and requested_language not in TUTOR_LANGUAGES:
        raise HTTPException(status_code=422, detail="Language must be English, Cebuano or Filipino.")
    language = requested_language or conversation_language(safe_messages)
    # Older app builds may still send the removed Classroom mode and topic;
    # both are ignored and the request is answered as a normal chat.
    # Optional learner level, worked out in the app from quiz results.
    level = body.get("level")
    if level is not None and level not in TUTOR_LEVELS:
        raise HTTPException(status_code=422, detail="Level must be beginner, intermediate or advanced.")
    # Optional Learning Room lesson: the Tutor teaches one workbook lesson.
    lesson_rule, lesson_title = lesson_rules(body.get("lesson"))
    # Optional workbook rows the app found for the learner's question. They
    # come from the bundled workbook and are not verified, so the model may
    # quote them only with that label and must not add other Subanen forms.
    context = body.get("context")
    lines: list[str] = []
    subanen_forms: set[str] = set()
    other_allowed: set[str] = set()
    if context is not None:
        if not isinstance(context, list) or len(context) > 12:
            raise HTTPException(status_code=422, detail="Send at most 12 vocabulary context entries.")
        for item in context:
            if not isinstance(item, dict):
                raise HTTPException(status_code=422, detail="Vocabulary context entries must be objects.")
            fields = {}
            for key in ("english", "cebuano", "subanen", "status"):
                value = item.get(key, "")
                if not isinstance(value, str) or len(value) > 200:
                    raise HTTPException(status_code=422, detail="Vocabulary context fields must be short text.")
                fields[key] = " ".join(value.split())
            if fields["english"] and fields["subanen"]:
                subanen_forms.add(fields["subanen"])
                other_allowed.update((fields["english"], fields["cebuano"]))
                cebuano = f' / Cebuano "{fields["cebuano"]}"' if fields["cebuano"] else ""
                lines.append(
                    f'- English "{fields["english"]}"{cebuano} -> Subanen '
                    f'"{fields["subanen"]}" ({fields["status"] or "Pending review"})'
                )
    # Optional pieces of the learner's own lessons that match the question.
    passages, reference_text, passage_titles = passage_lines(body.get("passages"))
    latest = safe_messages[-1]["content"]
    # A greeting such as "good morning" can match a workbook entry; it is
    # still small talk and gets a friendly reply, not a dictionary lesson,
    # unless the learner mentions Subanen or is in a lesson.
    small_talk = is_small_talk(latest) and "subanen" not in latest.lower() and not lesson_rule
    if small_talk:
        lines = []
        subanen_forms, other_allowed = set(), set()
        passages, reference_text, passage_titles = [], "", ""
    # A free question answered by a workbook word: the word and its note only.
    # The app also sends lesson passages that contain the word; they are left
    # out here, because their rule asks for an explanation.
    vocab_answer = (
        bool(lines)
        and not lesson_rule
        and not small_talk
        and (not passages or "subanen" in latest.lower())
    )
    if vocab_answer:
        passages, reference_text, passage_titles = [], "", ""
    system_message = tutor_system_message(
        language, has_workbook_words=bool(lines), has_lesson_material=bool(passages)
    )
    if small_talk:
        system_message += SMALL_TALK_RULE
    elif vocab_answer:
        system_message += VOCAB_ANSWER_RULE
    elif not lesson_rule:
        # A Learning Room step has its own, more precise rule.
        system_message += TEACHING_RULE
        if not lines and not passages:
            system_message += (
                no_word_rule(language) if "subanen" in latest.lower() else GENERAL_RULE
            )
    if level:
        system_message += "\n" + LEVEL_RULES[level]
    system_message += lesson_rule
    if lines:
        system_message += (
            "\n\nWorkbook vocabulary from the learner's device that may be relevant. "
            "These entries are NOT verified; if you use one, quote it exactly and say "
            "it is pending review by a fluent speaker. Do not give any other Subanen "
            "forms:\n" + "\n".join(lines)
        )
    if passages:
        system_message += PASSAGE_RULE + "\n".join(passages)
    # The worked example steers a small model into the reply language. Later
    # turns already show replies in that language, so it is only added on the
    # first turn or when the learner switches language.
    earlier_language = requested_language or (
        conversation_language(safe_messages[:-1]) if len(safe_messages) > 1 else None
    )
    use_example = language in TUTOR_EXAMPLES and (
        not any(m["role"] == "assistant" for m in safe_messages) or earlier_language != language
    )
    payload = {
        "model": settings.ollama_model,
        "messages": [
            {"role": "system", "content": system_message},
            *(
                [
                    {"role": "user", "content": TUTOR_EXAMPLES[language][0]},
                    {"role": "assistant", "content": TUTOR_EXAMPLES[language][1]},
                ]
                if use_example
                else []
            ),
            *safe_messages,
        ],
        "stream": stream,
        "keep_alive": settings.ollama_keep_alive,
        # Per-request settings only; the model itself is unchanged.
        "options": {
            "num_predict": settings.tutor_max_reply_tokens,
            "num_ctx": settings.ollama_num_ctx,
            "temperature": 0.3,
        },
    }
    learner_text = " ".join(m["content"] for m in safe_messages if m["role"] == "user")
    plain_words = {
        word
        for text in (lesson_title, passage_titles, *(item for item in other_allowed if item))
        for word in re.findall(r"[a-z][a-z'-]*", text.lower())
    }
    return TutorChat(
        payload,
        language,
        subanen_forms,
        other_allowed,
        learner_text,
        plain_words=plain_words,
        reference_text=reference_text,
        # English replies only: a Cebuano or Filipino reply quotes everyday
        # words of that language, which the guard cannot tell apart.
        strict_quotes=bool(passages) and language == "English",
        # Only unverified words get the review note.
        answer_ends_with=(
            PENDING_NOTE.get(language, PENDING_NOTE["English"])
            if vocab_answer and not any(line.endswith("(Verified)") for line in lines)
            else ""
        ),
    )


def _ndjson(event: dict[str, Any]) -> bytes:
    return (json.dumps(event, ensure_ascii=False) + "\n").encode("utf-8")


def _too_many(retry_after: int, detail: str) -> HTTPException:
    return HTTPException(
        status_code=429, detail=detail, headers={"Retry-After": str(retry_after)}
    )


class SecurityHeadersMiddleware:
    """Adds defensive headers to every response (OWASP API8).

    The bridge serves JSON to the app, never pages, so responses are not
    cached, not sniffed, not framed, and may load nothing. The interactive
    docs (only when enabled) need scripts, so they skip the strict CSP.
    """

    HEADERS = (
        (b"x-content-type-options", b"nosniff"),
        (b"x-frame-options", b"DENY"),
        (b"referrer-policy", b"no-referrer"),
        (b"cache-control", b"no-store"),
        (b"cross-origin-resource-policy", b"same-origin"),
    )
    CSP = (b"content-security-policy", b"default-src 'none'; frame-ancestors 'none'")
    DOC_PATHS = ("/docs", "/redoc")

    def __init__(self, app: Any) -> None:
        self.app = app

    async def __call__(self, scope: dict, receive: Any, send: Any) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        is_docs = scope.get("path", "").startswith(self.DOC_PATHS)

        async def with_headers(message: dict) -> None:
            if message["type"] == "http.response.start":
                headers = list(message.get("headers", []))
                present = {name.lower() for name, _ in headers}
                extra = list(self.HEADERS) + ([] if is_docs else [self.CSP])
                headers.extend(h for h in extra if h[0] not in present)
                message = {**message, "headers": headers}
            await send(message)

        await self.app(scope, receive, with_headers)


class AdminRateLimitMiddleware:
    """Limits requests per client address to the admin routes (/admin/*).

    Pure ASGI, so a refused request never reaches token checks or the
    database. The address is the connecting peer (or what a trusted proxy
    reports, when one is configured).
    """

    def __init__(self, app: Any, limiter: "SlidingWindowLimiter") -> None:
        self.app = app
        self.limiter = limiter

    async def __call__(self, scope: dict, receive: Any, send: Any) -> None:
        if scope["type"] != "http" or not scope.get("path", "").startswith("/admin/"):
            await self.app(scope, receive, send)
            return
        client = scope.get("client")
        wait = self.limiter.retry_after(client[0] if client else "unknown")
        if wait is None:
            await self.app(scope, receive, send)
            return
        body = json.dumps(
            {"detail": "Too many admin requests from this device. Wait a minute and try again."}
        ).encode()
        await send(
            {
                "type": "http.response.start",
                "status": 429,
                "headers": [
                    (b"content-type", b"application/json"),
                    (b"content-length", str(len(body)).encode()),
                    (b"retry-after", str(wait).encode()),
                ],
            }
        )
        await send({"type": "http.response.body", "body": body})


class RequestBodyTooLarge(HTTPException):
    """Raised while a request body is being read and passes the limit.

    It is an HTTPException so FastAPI re-raises it unchanged from body
    parsing (other exceptions there become a 400) and returns a 413.
    """

    def __init__(self) -> None:
        super().__init__(status_code=413, detail="The request is too large.")


class BodySizeLimitMiddleware:
    """Pure ASGI middleware that caps request bodies.

    A declared Content-Length above the limit is refused before anything is
    read. Bodies without one (chunked uploads) are counted while they are
    received, and reading stops at the first chunk that passes the limit, so
    an oversized body is never held in memory.
    """

    def __init__(self, app: Any, limit_for: Any) -> None:
        self.app = app
        self.limit_for = limit_for

    async def __call__(self, scope: dict, receive: Any, send: Any) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        limit = self.limit_for(scope.get("path", ""))
        declared = None
        for name, value in scope.get("headers", []):
            if name == b"content-length":
                try:
                    declared = int(value)
                except ValueError:
                    await _send_json_error(send, 400, "The Content-Length header is invalid.")
                    return
        if declared is not None and declared > limit:
            await _send_json_error(send, 413, "The request is too large.")
            return

        received = 0
        response_started = False

        async def limited_receive() -> dict:
            nonlocal received
            message = await receive()
            if message["type"] == "http.request":
                received += len(message.get("body", b""))
                if received > limit:
                    raise RequestBodyTooLarge()
            return message

        async def tracking_send(message: dict) -> None:
            nonlocal response_started
            if message["type"] == "http.response.start":
                response_started = True
            await send(message)

        try:
            await self.app(scope, limited_receive, tracking_send)
        except RequestBodyTooLarge:
            # Normally FastAPI turns it into a 413 itself; this covers a body
            # read outside FastAPI's request handling.
            if response_started:
                raise
            await _send_json_error(send, 413, "The request is too large.")


async def _send_json_error(send: Any, status: int, detail: str) -> None:
    body = json.dumps({"detail": detail}).encode()
    await send(
        {
            "type": "http.response.start",
            "status": status,
            "headers": [
                (b"content-type", b"application/json"),
                (b"content-length", str(len(body)).encode()),
                (b"connection", b"close"),
            ],
        }
    )
    await send({"type": "http.response.body", "body": body})


def _validation_detail(error: RequestValidationError) -> str:
    """One safe sentence for a request FastAPI could not parse or validate.

    The raw error list can echo the submitted input, so it is not returned.
    """
    errors = error.errors()
    if any(item.get("type") == "json_invalid" for item in errors):
        return "The request body is not valid JSON."
    if any(item.get("loc", ())[:1] == ("body",) for item in errors):
        return "The request body must be a JSON object with the expected fields."
    return "The request is invalid."


def _check_revocation_setup(settings: Settings) -> None:
    """With LEARNLITE_REQUIRE_REVOCATION_CHECK, refuses to start unless a
    service-account file lets Firebase Admin reject revoked sign-ins.

    Without it, a stolen ID token keeps working until it expires (up to an
    hour), which is acceptable on a classroom network but not on the Internet.
    """
    if not settings.firebase_enabled:
        return
    path = settings.firebase_admin_credentials
    if path and Path(path).is_file():
        logger.info("Firebase revoked-token checks are on.")
        return
    if settings.require_revocation_check:
        message = (
            "LEARNLITE_REQUIRE_REVOCATION_CHECK is on, but FIREBASE_ADMIN_CREDENTIALS "
            "does not name a readable service-account file, so revoked sign-ins "
            "could not be refused. Set it (see OWNER_ACTIONS.md) or turn the check off."
        )
        logger.error(message)
        raise RuntimeError(message)
    logger.warning(
        "Firebase revoked-token checks are off (no FIREBASE_ADMIN_CREDENTIALS). "
        "Tokens are still verified; a revoked one works until it expires."
    )


def _check_cors_origins(settings: Settings) -> None:
    """Refuses to start with CORS_ORIGINS=* while the admin routes are on.

    Credentials are off, so "*" cannot make a browser send cookies, but it
    would let every website call the admin API from a page holding an admin
    token and session. Only exact origins are accepted there.
    """
    if settings.admin_routes and "*" in settings.cors_origins:
        message = (
            "CORS_ORIGINS contains '*' while the admin routes are on. List the "
            "exact admin web origins instead (for example https://learnlite-f1dd5.web.app)."
        )
        logger.error(message)
        raise RuntimeError(message)


def _check_admin_cors(settings: Settings) -> None:
    """Warns when the admin routes are on but no browser origin may call them.

    Without CORS_ORIGINS the CORS middleware is not installed, so a browser's
    preflight (OPTIONS) for an admin page served from another address, such
    as Firebase Hosting, is answered 405 without CORS headers. The browser
    then blocks the request and the app sees only "server unreachable".
    Pages served from this server's own address need no CORS and still work.
    """
    if settings.admin_routes and not settings.cors_origins:
        logger.warning(
            "Admin routes are on, but CORS_ORIGINS is empty: an admin web page "
            "served from another address cannot call this server. List that "
            "page's origin (for example https://learnlite-f1dd5.web.app) in "
            "CORS_ORIGINS."
        )


def _make_app(settings: Settings) -> FastAPI:
    ollama = OllamaSupervisor(
        settings.ollama_base_url,
        settings.ollama_model,
        autostart=settings.ollama_autostart,
        executable=settings.ollama_executable,
        start_timeout=settings.ollama_start_timeout_seconds,
        keep_alive=settings.ollama_keep_alive,
    )

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        _check_auth_emulator(settings)
        _check_revocation_setup(settings)
        _check_cors_origins(settings)
        _check_admin_cors(settings)
        online.check_settings(
            enabled=settings.online_ai_enabled,
            base_url=settings.omniroute_base_url,
            model=settings.omniroute_model,
            fallback=settings.online_fallback,
        )
        if settings.online_ai_enabled:
            logger.info(
                "Online AI is on (model %s, fallback %s). Learners use it only by choosing it.",
                settings.omniroute_model,
                settings.online_fallback,
            )
        try:
            initialize_databases(settings.database_path)
            settings.resource_dir.mkdir(parents=True, exist_ok=True)
        except (OSError, sqlite3.OperationalError) as error:
            raise RuntimeError(
                "LearnLite cannot create its database or resource folder "
                f"(database: {settings.database_path}, resources: "
                f"{settings.resource_dir}): {error}. Check LEARNLITE_DB_PATH "
                "and LEARNLITE_RESOURCE_DIR."
            ) from error
        # Ollama is not started here: only when a learner opens the Tutor.
        try:
            yield
        finally:
            await ollama.shutdown()

    docs = settings.api_docs
    app = FastAPI(
        title="LearnLite API",
        version="1.0.0",
        lifespan=lifespan,
        docs_url="/docs" if docs else None,
        redoc_url="/redoc" if docs else None,
        openapi_url="/openapi.json" if docs else None,
    )
    app.state.settings = settings
    app.state.ollama = ollama

    def body_limit_for(path: str) -> int:
        # Only the legacy resource upload (off by default) takes large files.
        if (settings.legacy_routes or settings.admin_routes) and path == "/admin/resources":
            return MAX_UPLOAD_BYTES
        return MAX_REQUEST_BODY_BYTES

    app.add_middleware(BodySizeLimitMiddleware, limit_for=body_limit_for)

    @app.exception_handler(RequestValidationError)
    async def validation_error(request: Request, error: RequestValidationError) -> JSONResponse:
        return JSONResponse(status_code=422, content={"detail": _validation_detail(error)})

    @app.exception_handler(Exception)
    async def unexpected_error(request: Request, error: Exception) -> JSONResponse:
        # No stack trace or exception text reaches the client (OWASP API8);
        # uvicorn still logs the error on the PC.
        return JSONResponse(
            status_code=500,
            content={"detail": "The Tutor service had an unexpected problem. Try again."},
        )

    # Inside CORS, so a refused admin request still carries the CORS headers
    # and the browser can show "wait a minute" instead of "unreachable".
    app.add_middleware(
        AdminRateLimitMiddleware,
        limiter=SlidingWindowLimiter(settings.admin_requests_per_minute),
    )

    if settings.cors_origins:
        from fastapi.middleware.cors import CORSMiddleware

        # The app sends a Bearer token, never cookies, so credentialed CORS is
        # never needed. With it off, even a "*" origin cannot be abused to
        # make a learner's browser send cookies to the bridge.
        app.add_middleware(
            CORSMiddleware,
            allow_origins=list(settings.cors_origins),
            allow_credentials=False,
            allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE"],
            allow_headers=[
                "Authorization",
                "Content-Type",
                admin_security.SESSION_HEADER,
                REQUEST_ID_HEADER,
            ],
            # Readable by the web app: why a request was refused, and how
            # long to wait after a rate limit.
            expose_headers=[admin_security.ERROR_CODE_HEADER, "Retry-After"],
        )

    if settings.trusted_proxies:
        from uvicorn.middleware.proxy_headers import ProxyHeadersMiddleware

        # Added last, so it runs first: the rate limits and the admin audit
        # log then see the client's address, not the proxy's. Only the listed
        # peers are believed; uvicorn takes the right-most X-Forwarded-For
        # entry that is not a trusted proxy.
        app.add_middleware(ProxyHeadersMiddleware, trusted_hosts=list(settings.trusted_proxies))

    def db():
        return database(settings.database_path)

    learner_limiter = SlidingWindowLimiter(settings.tutor_requests_per_minute)
    address_limiter = SlidingWindowLimiter(settings.tutor_ip_requests_per_minute)
    tutor_capacity = TutorCapacity(settings.tutor_max_concurrent, settings.tutor_max_waiting)
    deduplicator = RequestDeduplicator()

    def claim_request(request: Request, uid: str) -> str | None:
        """Records the question's X-Request-ID; 409 for one already sent."""
        request_id = request_id_from(request)
        if request_id is not None and not deduplicator.claim(uid, request_id):
            raise HTTPException(status_code=409, detail=DUPLICATE_REQUEST_MESSAGE)
        return request_id

    def release_request(uid: str, request_id: str | None) -> None:
        if request_id is not None:
            deduplicator.release(uid, request_id)

    def address_limit(request: Request) -> None:
        # Checked before the token, so floods of bad tokens are cut off too.
        address = request.client.host if request.client else "unknown"
        wait = address_limiter.retry_after(address)
        if wait is not None:
            raise _too_many(wait, "Too many requests from this device. Wait a minute and try again.")

    # Admin routes: RBAC, sessions and audit log (admin_security.py). Every
    # admin route below names the one permission it needs.
    security = admin_security.AdminSecurity(
        database_path=settings.database_path,
        bootstrap_uids=settings.firebase_admin_uids,
        audit_key=settings.audit_hmac_key,
        connect=connect_db,
        reauth_seconds=settings.admin_reauth_seconds,
    )
    # Learner account status (learner_security.py). Every route that takes a
    # Firebase sign-in, learner and admin alike, refuses a deactivated
    # account through active_uid, and fails closed when the status cannot
    # be read.
    learners = learner_security.LearnerSecurity(
        admin=security,
        firebase_admin_auth=lambda: (
            firebase_auth(settings) if settings.firebase_admin_credentials else None
        ),
    )
    active_uid = learners.active_uid_dependency(get_current_uid)
    account_limiter = SlidingWindowLimiter(settings.learner_requests_per_minute)

    def user(uid: str = Depends(active_uid)) -> str:
        # Per account (Settings.learner_requests_per_minute): slows one
        # account, or a stolen token, copying content or flooding reports.
        wait = account_limiter.retry_after(uid)
        if wait is not None:
            raise _too_many(wait, "Too many requests from this account. Wait a minute and try again.")
        return uid

    admin_context = security.install(app, active_uid)

    def perm(name: str):
        return security.require(admin_context, name)

    learners.install(app, active_uid=active_uid, perm=perm, rate_limit=address_limit)

    @app.get("/", include_in_schema=False)
    def root() -> dict[str, str]:
        # Opening the server address in a browser shows what this is
        # instead of a bare 404. No data here.
        return {"service": "LearnLite API", "status": "running", "health": "/health"}

    @app.get("/health")
    def health() -> dict[str, Any]:
        with db() as connection:
            connection.execute("SELECT 1").fetchone()
        return {
            "status": "ok",
            "database": "ok",
            "firebase_enabled": settings.firebase_enabled,
            "ollama_model": settings.ollama_model,
        }

    username_limiter = SlidingWindowLimiter(settings.username_checks_per_minute)

    @app.get("/auth/username-availability")
    def username_availability(username: str, request: Request) -> dict[str, bool]:
        address = request.client.host if request.client else "unknown"
        wait = username_limiter.retry_after(address)
        if wait is not None:
            raise _too_many(wait, "Too many username checks from this device. Wait a minute and try again.")
        normalized = username.strip()
        if not USERNAME_PATTERN.fullmatch(normalized):
            raise HTTPException(status_code=422, detail="Enter a valid username.")
        with db() as connection:
            exists = connection.execute(
                "SELECT 1 FROM learners WHERE username = ? COLLATE NOCASE",
                (normalized,),
            ).fetchone()
        return {"available": exists is None}

    @app.post("/auth/register")
    def register(body: RegisterRequest) -> dict[str, str]:
        if not settings.firebase_enabled:
            raise HTTPException(
                status_code=503,
                detail="Firebase registration is unavailable until Firebase Admin is configured.",
            )
        auth = firebase_auth(settings)
        with db() as connection:
            if connection.execute(
                "SELECT 1 FROM learners WHERE username = ? COLLATE NOCASE",
                (body.username,),
            ).fetchone():
                raise HTTPException(status_code=409, detail="That username is already in use.")
            if connection.execute(
                "SELECT 1 FROM learners WHERE email = ? COLLATE NOCASE", (body.email,)
            ).fetchone():
                raise HTTPException(status_code=409, detail="That email is already in use.")
            firebase_user = None
            try:
                firebase_user = auth.create_user(
                    email=body.email,
                    password=body.password,
                    display_name=body.full_name,
                    email_verified=False,
                )
                connection.execute(
                    "INSERT INTO learners(uid, username, full_name, email, learning_preference, created_at) "
                    "VALUES (?, ?, ?, ?, ?, ?)",
                    (
                        firebase_user.uid,
                        body.username,
                        body.full_name,
                        body.email,
                        body.learning_preference,
                        iso_utc(),
                    ),
                )
            except HTTPException:
                raise
            except Exception as error:
                if firebase_user is not None:
                    try:
                        auth.delete_user(firebase_user.uid)
                    except Exception:
                        pass
                raise HTTPException(
                    status_code=409,
                    detail="The account could not be created. Check the email and try again.",
                ) from error
            token = auth.create_custom_token(firebase_user.uid)
        return {"custom_token": token.decode("utf-8") if isinstance(token, bytes) else token}

    @app.post("/auth/login")
    async def username_login(body: LoginRequest) -> dict[str, str]:
        if not settings.firebase_enabled or not settings.firebase_web_api_key:
            raise HTTPException(
                status_code=503,
                detail="Username sign-in requires Firebase and FIREBASE_WEB_API_KEY configuration.",
            )
        with db() as connection:
            learner = connection.execute(
                "SELECT uid, email FROM learners WHERE username = ? COLLATE NOCASE",
                (body.username,),
            ).fetchone()
        if learner is None:
            raise HTTPException(status_code=401, detail="Username or password is incorrect.")
        url = (
            "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword"
            f"?key={quote(settings.firebase_web_api_key, safe='')}"
        )
        try:
            async with httpx.AsyncClient(timeout=12) as client:
                response = await client.post(
                    url,
                    json={
                        "email": learner["email"],
                        "password": body.password,
                        "returnSecureToken": True,
                    },
                )
        except httpx.TimeoutException as error:
            raise HTTPException(status_code=503, detail="Firebase sign-in timed out.") from error
        except httpx.RequestError as error:
            raise HTTPException(status_code=503, detail="Could not reach Firebase sign-in.") from error
        if response.status_code != 200:
            raise HTTPException(status_code=401, detail="Username or password is incorrect.")
        auth = firebase_auth(settings)
        try:
            decoded = auth.verify_id_token(response.json()["idToken"])
            custom_token = auth.create_custom_token(decoded["uid"])
        except Exception as error:
            raise HTTPException(status_code=503, detail="Firebase sign-in could not be verified.") from error
        return {
            "custom_token": custom_token.decode("utf-8")
            if isinstance(custom_token, bytes)
            else custom_token
        }

    @app.get("/auth/profile")
    def fetch_profile(uid: str = Depends(user)) -> dict[str, Any]:
        with db() as connection:
            return _learner_profile(connection, uid)

    @app.patch("/auth/profile")
    def update_profile(body: AvatarUpdate, uid: str = Depends(user)) -> dict[str, Any]:
        if body.avatar_id is not None or body.outfit_color is not None or body.avatar_completed:
            raise HTTPException(
                status_code=422,
                detail="Avatar customization is unavailable until approved assets are configured.",
            )
        with db() as connection:
            learner_exists(connection, uid)
            connection.execute(
                "UPDATE learners SET nickname = ? WHERE uid = ?",
                (body.nickname.strip() if body.nickname else None, uid),
            )
            return _learner_profile(connection, uid)

    @app.get("/modules")
    def list_modules(search: str = "", uid: str = Depends(user)) -> list[dict[str, Any]]:
        with db() as connection:
            rows = connection.execute(
                "SELECT * FROM modules WHERE is_published = 1 "
                "AND (lower(title) LIKE ? OR lower(description) LIKE ?) ORDER BY id",
                (f"%{search.strip().lower()}%", f"%{search.strip().lower()}%"),
            ).fetchall()
            learner_exists(connection, uid)
            return [_module_data(connection, row, uid) for row in rows]

    @app.get("/modules/{module_id}")
    def get_module(module_id: int, uid: str = Depends(user)) -> dict[str, Any]:
        with db() as connection:
            module = _module_row(connection, module_id)
            if not module["is_published"]:
                raise HTTPException(status_code=404, detail="Learning module not found.")
            learner_exists(connection, uid)
            return _module_data(connection, module, uid)

    @app.post("/modules/{module_id}/lessons/{lesson_index}/start")
    def start_lesson(module_id: int, lesson_index: int, uid: str = Depends(user)) -> dict[str, Any]:
        with db() as connection:
            connection.execute("BEGIN IMMEDIATE")
            module = _module_row(connection, module_id)
            if not module["is_published"]:
                raise HTTPException(status_code=404, detail="Learning module not found.")
            lessons = json.loads(module["lessons_json"])
            if lesson_index < 0 or lesson_index >= len(lessons):
                raise HTTPException(status_code=404, detail="Lesson not found.")
            learner_exists(connection, uid)
            connection.execute(
                "INSERT INTO lesson_progress(uid, module_id, lesson_index, started_at) "
                "VALUES (?, ?, ?, ?) ON CONFLICT(uid, module_id, lesson_index) "
                "DO UPDATE SET started_at = excluded.started_at",
                (uid, module_id, lesson_index, iso_utc()),
            )
            return _module_data(connection, module, uid)

    @app.post("/modules/{module_id}/lessons/{lesson_index}/complete")
    def complete_lesson(module_id: int, lesson_index: int, uid: str = Depends(user)) -> dict[str, Any]:
        with db() as connection:
            connection.execute("BEGIN IMMEDIATE")
            learner_exists(connection, uid)
            _complete_lesson(
                connection,
                uid,
                module_id,
                lesson_index,
                now_utc(),
                reward_zone(settings),
            )
            return _module_data(connection, _module_row(connection, module_id), uid)

    @app.post("/modules/{module_id}/lessons/{lesson_index}/quiz/submit")
    def submit_quiz(
        module_id: int,
        lesson_index: int,
        body: QuizSubmission,
        uid: str = Depends(user),
    ) -> dict[str, Any]:
        with db() as connection:
            connection.execute("BEGIN IMMEDIATE")
            learner = learner_exists(connection, uid)
            module = _module_row(connection, module_id)
            if not module["is_published"]:
                raise HTTPException(status_code=404, detail="Learning module not found.")
            lessons = json.loads(module["lessons_json"])
            if lesson_index < 0 or lesson_index >= len(lessons):
                raise HTTPException(status_code=404, detail="Lesson not found.")
            questions = lessons[lesson_index].get("quiz", [])
            if not questions:
                raise HTTPException(status_code=404, detail="This lesson has no quiz.")
            if len(body.answers) != len(questions):
                raise HTTPException(status_code=422, detail="Submit one answer for every question.")
            if any(answer < 0 or answer >= len(question["choices"]) for answer, question in zip(body.answers, questions)):
                raise HTTPException(status_code=422, detail="An answer index is out of range.")
            correct = sum(
                answer == question["correct_answer_index"]
                for answer, question in zip(body.answers, questions)
            )
            previous_best = connection.execute(
                "SELECT MAX(score) FROM quiz_attempts WHERE uid = ? AND module_id = ? AND lesson_index = ?",
                (uid, module_id, lesson_index),
            ).fetchone()[0]
            earned = correct if previous_best is None or correct > previous_best else 0
            completed_at = now_utc()
            before_level = _xp_level(learner["xp"])
            result_questions = [
                {
                    "question": question["question"],
                    "choices": question["choices"],
                    "selected_answer_index": answer,
                    "correct_answer_index": question["correct_answer_index"],
                    "explanation": question.get("explanation"),
                }
                for answer, question in zip(body.answers, questions)
            ]
            attempt_id = connection.execute(
                "INSERT INTO quiz_attempts(uid, module_id, lesson_index, score, total_questions, result_json, completed_at) "
                "VALUES (?, ?, ?, ?, ?, ?, ?)",
                (
                    uid,
                    module_id,
                    lesson_index,
                    correct,
                    len(questions),
                    json.dumps(result_questions, ensure_ascii=False),
                    iso_utc(completed_at),
                ),
            ).lastrowid
            if earned:
                connection.execute("UPDATE learners SET xp = xp + ? WHERE uid = ?", (earned, uid))
            refreshed = learner_exists(connection, uid)
            return {
                "attempt_id": attempt_id,
                "score": correct,
                "total_questions": len(questions),
                "correct_answers": correct,
                "incorrect_answers": len(questions) - correct,
                "xp_awarded": earned,
                "lesson_xp_awarded": 0,
                "total_xp_awarded": earned,
                "previous_level": before_level,
                "current_level": _xp_level(refreshed["xp"]),
                "completed_at": iso_utc(completed_at),
                "questions": result_questions,
                "module": _module_data(connection, module, uid),
            }

    @app.get("/modules/{module_id}/lessons/{lesson_index}/quiz/attempts")
    def quiz_attempts(module_id: int, lesson_index: int, uid: str = Depends(user)) -> list[dict[str, Any]]:
        with db() as connection:
            learner_exists(connection, uid)
            module = _module_row(connection, module_id)
            if not module["is_published"]:
                raise HTTPException(status_code=404, detail="Learning module not found.")
            rows = connection.execute(
                "SELECT * FROM quiz_attempts WHERE uid = ? AND module_id = ? AND lesson_index = ? ORDER BY id DESC",
                (uid, module_id, lesson_index),
            ).fetchall()
            return [
                {
                    "attempt_id": row["id"],
                    "score": row["score"],
                    "total_questions": row["total_questions"],
                    "correct_answers": row["score"],
                    "incorrect_answers": row["total_questions"] - row["score"],
                    "xp_awarded": 0,
                    "lesson_xp_awarded": 0,
                    "total_xp_awarded": 0,
                    "completed_at": row["completed_at"],
                    "questions": json.loads(row["result_json"]),
                }
                for row in rows
            ]

    @app.post("/offline-sync/events")
    def sync_offline_events(body: dict[str, list[dict[str, Any]]], uid: str = Depends(user)) -> list[dict[str, Any]]:
        completions = body.get("completions")
        if not isinstance(completions, list) or len(completions) > 500:
            raise HTTPException(status_code=422, detail="Completions must be a list of at most 500 events.")
        results: list[dict[str, Any]] = []
        with db() as connection:
            learner_exists(connection, uid)
            for event in completions:
                event_id = event.get("event_id")
                if not isinstance(event_id, str):
                    results.append({"accepted": False, "detail": "Missing event ID."})
                    continue
                try:
                    uuid.UUID(event_id)
                    module_id = int(event["module_id"])
                    lesson_index = int(event["lesson_index"])
                    completed_at = datetime.fromisoformat(event["completed_at"].replace("Z", "+00:00"))
                    if completed_at.tzinfo is None:
                        completed_at = completed_at.replace(tzinfo=timezone.utc)
                except (ValueError, KeyError, TypeError, AttributeError):
                    results.append({"event_id": event_id, "accepted": False, "detail": "Invalid event data."})
                    continue
                if event.get("user_id") not in (None, uid):
                    results.append({"event_id": event_id, "accepted": False, "detail": "Event belongs to a different account."})
                    continue
                try:
                    connection.execute("SAVEPOINT offline_event")
                    already = connection.execute(
                        "SELECT 1 FROM offline_events WHERE event_id = ? AND uid = ?",
                        (event_id, uid),
                    ).fetchone()
                    if already:
                        connection.execute("RELEASE offline_event")
                        results.append({"event_id": event_id, "accepted": True})
                        continue
                    _complete_lesson(
                        connection,
                        uid,
                        module_id,
                        lesson_index,
                        completed_at,
                        reward_zone(settings),
                        event_id=event_id,
                    )
                    connection.execute("RELEASE offline_event")
                    results.append({"event_id": event_id, "accepted": True})
                except HTTPException as error:
                    connection.execute("ROLLBACK TO offline_event")
                    connection.execute("RELEASE offline_event")
                    results.append({"event_id": event_id, "accepted": False, "detail": str(error.detail)})
        return results

    @app.get("/vocabulary/translate")
    def translate(
        q: str,
        source_language: str = "Subanen",
        target_language: str = "English",
        uid: str = Depends(user),
    ) -> list[dict[str, Any]]:
        if not q.strip() or len(q) > 200:
            raise HTTPException(status_code=422, detail="Enter a search term of 1 to 200 characters.")
        keys = {
            "subanen": "subanen_word",
            "english": "english_translation",
            "cebuano": "bisaya_translation",
        }
        source_key = keys.get(source_language.lower())
        target_key = keys.get(target_language.lower())
        if not source_key or not target_key or source_key == target_key:
            raise HTTPException(status_code=422, detail="That language pair is not supported.")
        with db() as connection:
            learner_exists(connection, uid)
            rows = connection.execute(
                f"SELECT * FROM dictionary_entries WHERE is_active = 1 AND is_verified = 1 "
                f"AND {source_key} IS NOT NULL AND {target_key} IS NOT NULL "
                f"AND lower({source_key}) LIKE ? ORDER BY id LIMIT 100",
                (f"%{q.strip().lower()}%",),
            ).fetchall()
            return [
                {
                    "entry": _dictionary_record(row),
                    "source_language": source_language,
                    "target_language": target_language,
                    "translation": row[target_key],
                }
                for row in rows
            ]

    @app.get("/content-packs")
    def content_packs(uid: str = Depends(user)) -> list[dict[str, Any]]:
        with db() as connection:
            learner_exists(connection, uid)
            modules = connection.execute(
                "SELECT id, title, lessons_json FROM modules WHERE is_published = 1 ORDER BY id"
            ).fetchall()
            packs = [
                {
                    "id": f"module:{row['id']}",
                    "type": "module",
                    "title": row["title"],
                    "size_bytes": len(row["lessons_json"].encode()),
                }
                for row in modules
            ]
            entries = connection.execute(
                "SELECT * FROM dictionary_entries WHERE is_active = 1 AND is_verified = 1 ORDER BY id"
            ).fetchall()
            if entries:
                data = [_dictionary_record(row) for row in entries]
                packs.append(
                    {
                        "id": "dictionary",
                        "type": "dictionary",
                        "title": "Verified dictionary",
                        "size_bytes": len(json.dumps(data, ensure_ascii=False).encode()),
                    }
                )
            return packs

    @app.get("/content-packs/{pack_id}")
    def content_pack(pack_id: str, uid: str = Depends(user)) -> dict[str, Any]:
        with db() as connection:
            learner_exists(connection, uid)
            if pack_id == "dictionary":
                rows = connection.execute(
                    "SELECT * FROM dictionary_entries WHERE is_active = 1 AND is_verified = 1 ORDER BY id"
                ).fetchall()
                data = [_dictionary_record(row) for row in rows]
                if not data:
                    raise HTTPException(status_code=404, detail="No verified dictionary content is available.")
                return {
                    "id": "dictionary",
                    "type": "dictionary",
                    "title": "Verified dictionary",
                    "data": data,
                    "resource_urls": [],
                }
            match = re.fullmatch(r"module:(\d+)", pack_id)
            if not match:
                raise HTTPException(status_code=404, detail="Content pack not found.")
            module_id = int(match.group(1))
            module = _module_row(connection, module_id)
            if not module["is_published"]:
                raise HTTPException(status_code=404, detail="Content pack not found.")
            data = _module_data(connection, module, None)
            resources = connection.execute(
                "SELECT id FROM resources WHERE module_id = ? ORDER BY created_at",
                (module_id,),
            ).fetchall()
            return {
                "id": pack_id,
                "type": "module",
                "title": module["title"],
                "data": data,
                "resource_urls": [f"/resources/{row['id']}" for row in resources],
            }

    @app.get("/resources/{resource_id}")
    def fetch_resource(resource_id: str, uid: str = Depends(user)) -> Response:
        with db() as connection:
            learner_exists(connection, uid)
            row = connection.execute(
                "SELECT * FROM resources WHERE id = ?", (resource_id,)
            ).fetchone()
            if row is None:
                raise HTTPException(status_code=404, detail="Resource not found.")
            path = Path(row["path"])
            if not path.is_file():
                raise HTTPException(status_code=404, detail="Resource file is unavailable.")
            payload = path.read_bytes()
            return Response(
                payload,
                media_type=row["media_type"],
                headers={"Content-Length": str(len(payload)), "Cache-Control": "private, max-age=3600"},
            )

    @app.get("/rewards")
    def rewards(uid: str = Depends(user)) -> dict[str, Any]:
        zone = reward_zone(settings)
        with db() as connection:
            learner_exists(connection, uid)
            now = now_utc().astimezone(zone)
            today = now.date()
            active_days = _active_days(connection, uid, zone)
            streak = _streak(connection, uid, zone)
            longest = 0
            run = 0
            previous: date | None = None
            for active_day in sorted(active_days):
                run = run + 1 if previous and active_day == previous + timedelta(days=1) else 1
                longest = max(longest, run)
                previous = active_day
            daily_count = sum(day == today for day in active_days)
            week_start = today - timedelta(days=today.weekday())
            week_days = {day for day in active_days if week_start <= day < week_start + timedelta(days=7)}
            daily_reward = connection.execute(
                "SELECT xp FROM reward_events WHERE uid = ? AND event_key = ?",
                (uid, f"daily:{today.isoformat()}"),
            ).fetchone()
            weekly_reward = connection.execute(
                "SELECT xp FROM reward_events WHERE uid = ? AND event_key = ?",
                (uid, f"weekly:{week_start.isoformat()}"),
            ).fetchone()
            calendar = []
            for offset in range(27, -1, -1):
                day = today - timedelta(days=offset)
                calendar.append(
                    {
                        "activity_date": day.isoformat(),
                        "weekday": day.strftime("%A"),
                        "active": day in active_days,
                        "is_today": day == today,
                        "is_future": day > today,
                    }
                )
            badges = [
                {
                    "id": "first_lesson",
                    "title": "First Steps",
                    "description": "Complete your first lesson.",
                    "earned": bool(active_days),
                    "progress": min(1, sum(1 for _ in active_days)),
                    "target": 1,
                },
                {
                    "id": "five_lessons",
                    "title": "Learning Explorer",
                    "description": "Complete five lessons.",
                    "earned": connection.execute(
                        "SELECT COUNT(*) FROM lesson_progress WHERE uid = ? AND completed_at IS NOT NULL",
                        (uid,),
                    ).fetchone()[0] >= 5,
                    "progress": min(
                        5,
                        connection.execute(
                            "SELECT COUNT(*) FROM lesson_progress WHERE uid = ? AND completed_at IS NOT NULL",
                            (uid,),
                        ).fetchone()[0],
                    ),
                    "target": 5,
                },
                {
                    "id": "perfect_quiz",
                    "title": "Perfect Score",
                    "description": "Earn a perfect score on a quiz.",
                    "earned": bool(connection.execute(
                        "SELECT 1 FROM quiz_attempts WHERE uid = ? AND score = total_questions LIMIT 1",
                        (uid,),
                    ).fetchone()),
                    "progress": int(bool(connection.execute(
                        "SELECT 1 FROM quiz_attempts WHERE uid = ? AND score = total_questions LIMIT 1",
                        (uid,),
                    ).fetchone())),
                    "target": 1,
                },
                {
                    "id": "seven_day_streak",
                    "title": "Consistent Learner",
                    "description": "Learn on seven consecutive days.",
                    "earned": longest >= 7,
                    "progress": min(7, streak),
                    "target": 7,
                },
            ]
            certificates = connection.execute(
                "SELECT c.certificate_id, c.module_id, m.title, l.full_name, c.issued_at "
                "FROM certificates c JOIN modules m ON m.id = c.module_id "
                "JOIN learners l ON l.uid = c.uid WHERE c.uid = ? ORDER BY c.issued_at DESC",
                (uid,),
            ).fetchall()
            return {
                "timezone": settings.reward_timezone,
                "today": today.isoformat(),
                "streak": streak,
                "longest_streak": longest,
                "active_dates": [day.isoformat() for day in sorted(active_days)],
                "calendar": calendar,
                "daily_quest": {
                    "title": "Daily learner",
                    "description": "Complete one lesson today.",
                    "progress": min(1, daily_count),
                    "target": 1,
                    "completed": daily_count >= 1,
                    "xp_reward": 5,
                    "xp_awarded": daily_reward["xp"] if daily_reward else 0,
                },
                "weekly_chest": {
                    "title": "Weekly learning chest",
                    "description": "Complete five lessons this week.",
                    "progress": min(5, len(week_days)),
                    "target": 5,
                    "unlocked": len(week_days) >= 5,
                    "xp_reward": 25,
                    "xp_awarded": weekly_reward["xp"] if weekly_reward else 0,
                    "week_start": week_start.isoformat(),
                },
                "badges": badges,
                "certificates": [
                    {
                        "certificate_id": row["certificate_id"],
                        "module_id": row["module_id"],
                        "module_title": row["title"],
                        "learner_name": row["full_name"],
                        "issued_at": row["issued_at"],
                    }
                    for row in certificates
                ],
            }

    @app.get("/rewards/certificates/{certificate_id}/pdf")
    def certificate_pdf(certificate_id: str, uid: str = Depends(user)) -> Response:
        with db() as connection:
            row = connection.execute(
                "SELECT c.issued_at, m.title, l.full_name FROM certificates c "
                "JOIN modules m ON m.id = c.module_id JOIN learners l ON l.uid = c.uid "
                "WHERE c.certificate_id = ? AND c.uid = ?",
                (certificate_id, uid),
            ).fetchone()
            if row is None:
                raise HTTPException(status_code=404, detail="Certificate not found.")
            pdf = _certificate_pdf(row["full_name"], row["title"], row["issued_at"])
            return Response(
                pdf,
                media_type="application/pdf",
                headers={"Content-Disposition": f'attachment; filename="learnlite-certificate-{certificate_id}.pdf"'},
            )

    @app.post("/content/progress")
    def report_progress(
        body: ProgressReport,
        request: Request,
        _address: None = Depends(address_limit),
        uid: str = Depends(user),
    ) -> dict[str, Any]:
        """Stores the latest progress summary of a signed-in learner (D8).

        One row per learner, replaced by each report. Any verified Firebase
        user may report only their own progress: the UID comes from the
        token, never from the body. Read by administrators with
        ``learners.view``.
        """
        claims = getattr(request.state, "firebase_claims", None) or {}
        email = claims.get("email") if isinstance(claims.get("email"), str) else None
        received = iso_utc()
        report = body.model_dump(mode="json")
        with db() as connection:
            connection.execute(
                "INSERT INTO learner_reports(uid, email, display_name, username, report_json, reported_at) "
                "VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(uid) DO UPDATE SET email = excluded.email, "
                "display_name = excluded.display_name, username = excluded.username, "
                "report_json = excluded.report_json, reported_at = excluded.reported_at",
                (uid, email, body.display_name.strip(), body.username.strip(), json.dumps(report), received),
            )
        return {"received_at": received}

    @app.get("/content/sync")
    def content_sync(
        _address: None = Depends(address_limit),
        uid: str = Depends(user),
    ) -> dict[str, Any]:
        """Published content for the app to store offline.

        Any verified Firebase user may read it (no backend learner row is
        needed, as for the Tutor). Returns every published module with its
        lessons and quiz answers (the app grades quizzes offline) and every
        active dictionary entry. A module or entry missing from the reply was
        unpublished or hidden by an administrator.
        """
        with db() as connection:
            module_rows = connection.execute(
                "SELECT * FROM modules WHERE is_published = 1 ORDER BY id"
            ).fetchall()
            modules = []
            for row in module_rows:
                data = _module_data(connection, row, None, admin=True)
                data.pop("is_published", None)
                data.pop("completed_lessons", None)
                data.pop("last_lesson_index", None)
                for lesson in data["lessons"]:
                    lesson.pop("completed", None)
                data["updated_at"] = row["updated_at"]
                modules.append(data)
            entries = connection.execute(
                "SELECT * FROM dictionary_entries WHERE is_active = 1 ORDER BY id"
            ).fetchall()
            ids = _synced_resource_ids(connection)
            resources = (
                connection.execute(
                    f"SELECT id, media_type, size_bytes FROM resources WHERE id IN ({', '.join('?' * len(ids))}) ORDER BY id",
                    sorted(ids),
                ).fetchall()
                if ids
                else []
            )
            return {
                "generated_at": iso_utc(),
                "modules": modules,
                "dictionary": [_dictionary_record(row) for row in entries],
                # Media used by the content above, for offline lessons.
                "resources": [
                    {
                        "id": row["id"],
                        "media_type": row["media_type"],
                        "size_bytes": row["size_bytes"],
                        "url": f"/content/resources/{row['id']}",
                    }
                    for row in resources
                ],
            }

    # Media downloads are many small requests during one sync, so they get a
    # separate, higher per-device limit than the Tutor.
    media_limiter = SlidingWindowLimiter(600)

    @app.get("/content/resources/{resource_id}")
    def content_resource(
        resource_id: str,
        request: Request,
        uid: str = Depends(user),
    ) -> Response:
        """One audio, image or PDF file used by published content.

        Files used only by drafts or hidden entries are not served.
        """
        address = request.client.host if request.client else "unknown"
        wait = media_limiter.retry_after(address)
        if wait is not None:
            raise _too_many(wait, "Too many downloads from this device. Wait a minute and try again.")
        with db() as connection:
            if resource_id not in _synced_resource_ids(connection):
                raise HTTPException(status_code=404, detail="Resource not found.")
            row = connection.execute(
                "SELECT * FROM resources WHERE id = ?", (resource_id,)
            ).fetchone()
        if row is None:
            raise HTTPException(status_code=404, detail="Resource not found.")
        path = Path(row["path"])
        if not path.is_file():
            raise HTTPException(status_code=404, detail="Resource file is unavailable.")
        payload = path.read_bytes()
        return Response(
            payload,
            media_type=row["media_type"],
            headers={"Content-Length": str(len(payload)), "Cache-Control": "private, max-age=3600"},
        )

    async def recover_ollama(error: httpx.ConnectError, deadline: float) -> None:
        """After Ollama refused the connection: starts it when allowed and
        returns once it answers, or raises the error for the learner."""
        if not ollama.can_autostart:
            raise error
        remaining = deadline - time.monotonic()
        if remaining <= 0 or not await asyncio.wait_for(ollama.ensure_running(), timeout=remaining):
            raise HTTPException(status_code=503, detail=ollama.failure_message())

    @app.get("/ai/status")
    async def ai_status(
        _address: None = Depends(address_limit),
        uid: str = Depends(user),
    ) -> dict[str, Any]:
        """Whether the Tutor can answer now. Starts nothing."""
        return {
            **(await ollama.status()).as_dict(settings.ollama_model),
            # Whether a learner may choose the online Tutor (never checked live,
            # so this costs nothing and names no gateway address).
            "online_enabled": settings.online_ai_enabled,
        }

    @app.post("/ai/prepare")
    async def ai_prepare(
        _address: None = Depends(address_limit),
        uid: str = Depends(user),
    ) -> dict[str, Any]:
        """Starts Ollama and loads the Tutor model when needed, in the
        background, and answers at once with the current state. The app asks
        again (with growing waits) until the state is ready or final."""
        return (await ollama.status(prepare=True)).as_dict(settings.ollama_model)

    def tutor_provider(body: dict[str, Any]) -> str:
        """The learner's choice, "local" by default. Asking for the online
        Tutor while it is off is refused, never quietly answered locally."""
        try:
            provider = online.requested_provider(body)
        except ValueError as error:
            raise HTTPException(status_code=422, detail=str(error)) from error
        if provider == online.PROVIDER_ONLINE and not settings.online_ai_enabled:
            raise HTTPException(status_code=409, detail=online.MESSAGE_DISABLED)
        return provider

    def online_limits(deadline: float) -> httpx.Timeout:
        # Never longer than the question's own deadline (the app's timeout).
        total = max(0.1, min(settings.omniroute_timeout_seconds, deadline - time.monotonic()))
        return httpx.Timeout(total, connect=min(settings.omniroute_connect_timeout_seconds, total))

    def online_failure(error: online.OnlineProviderError) -> HTTPException:
        return HTTPException(status_code=error.status_code, detail=error.detail)

    async def ask_online(chat: TutorChat, request_id: str | None, deadline: float) -> dict[str, Any]:
        """One non-streamed reply from the online gateway, in /ai/chat's shape.
        Raises OnlineProviderError with a message safe to show."""
        payload = online.to_openai_payload(chat.payload, settings.omniroute_model, stream=False)
        headers = online.request_headers(settings.omniroute_api_key, request_id)
        limits = online_limits(deadline)

        async def send() -> httpx.Response:
            async with tutor_capacity.slot(), httpx.AsyncClient(timeout=limits) as client:
                return await client.post(
                    f"{settings.omniroute_base_url}/chat/completions", json=payload, headers=headers
                )

        try:
            response = await asyncio.wait_for(send(), timeout=limits.read)
        except (httpx.TimeoutException, asyncio.TimeoutError) as error:
            raise online.OnlineProviderError(online.MESSAGE_TIMEOUT) from error
        except httpx.RequestError as error:
            raise online.OnlineProviderError(online.MESSAGE_UNAVAILABLE) from error
        if response.is_error:
            logger.warning("Online AI answered HTTP %s.", response.status_code)
            raise online.error_for_status(response.status_code)
        try:
            content, done_reason = online.parse_reply(response.json())
        except ValueError as error:
            raise online.OnlineProviderError(online.MESSAGE_INVALID, status_code=502) from error
        content = chat.finish(content, done_reason) if content else ""
        if not content:
            raise online.OnlineProviderError(online.MESSAGE_EMPTY, status_code=502)
        return {
            "response": content,
            "model": settings.omniroute_model,
            "language": chat.language,
            "provider": online.PROVIDER_ONLINE,
            **chat.reply_fields(),
        }

    async def stream_online(chat: TutorChat, request_id: str | None, deadline: float) -> StreamingResponse:
        """The online reply as /ai/chat/stream events. Raises
        OnlineProviderError when the gateway fails before the stream starts."""
        payload = online.to_openai_payload(chat.payload, settings.omniroute_model, stream=True)
        headers = online.request_headers(settings.omniroute_api_key, request_id)
        limits = online_limits(deadline)
        stack = AsyncExitStack()

        async def open_stream() -> httpx.Response:
            await stack.enter_async_context(tutor_capacity.slot())
            client = await stack.enter_async_context(httpx.AsyncClient(timeout=limits))
            return await stack.enter_async_context(
                client.stream(
                    "POST", f"{settings.omniroute_base_url}/chat/completions", json=payload, headers=headers
                )
            )

        try:
            response = await asyncio.wait_for(open_stream(), timeout=limits.read)
        except (httpx.TimeoutException, asyncio.TimeoutError) as error:
            await stack.aclose()
            raise online.OnlineProviderError(online.MESSAGE_TIMEOUT) from error
        except httpx.RequestError as error:
            await stack.aclose()
            raise online.OnlineProviderError(online.MESSAGE_UNAVAILABLE) from error
        except BaseException:
            await stack.aclose()
            raise
        if response.is_error:
            await stack.aclose()
            logger.warning("Online AI answered HTTP %s.", response.status_code)
            raise online.error_for_status(response.status_code)
        online_deadline = time.monotonic() + limits.read

        async def events():
            meta = {
                "model": settings.omniroute_model,
                "language": chat.language,
                "provider": online.PROVIDER_ONLINE,
            }
            raw, shown, done_reason = "", "", None
            try:
                yield _ndjson({"type": "start", **meta})
                lines = response.aiter_lines()
                while True:
                    remaining = online_deadline - time.monotonic()
                    if remaining <= 0:
                        raise asyncio.TimeoutError
                    try:
                        line = await asyncio.wait_for(anext(lines), timeout=remaining)
                    except StopAsyncIteration:
                        break
                    chunk = online.parse_stream_line(line)
                    if chunk is None:
                        continue
                    if chunk.error:
                        yield _ndjson({"type": "error", "detail": online.MESSAGE_FAILED})
                        return
                    if chunk.piece:
                        raw += chunk.piece
                        visible = visible_partial_reply(raw)
                        if len(visible) > len(shown) and visible.startswith(shown):
                            yield _ndjson({"type": "delta", "text": visible[len(shown):]})
                            shown = visible
                    if chunk.done:
                        done_reason = chunk.done_reason or done_reason
                        break
                final = chat.finish(raw, done_reason)
                if not final:
                    yield _ndjson({"type": "error", "detail": online.MESSAGE_EMPTY})
                    return
                yield _ndjson({"type": "done", "response": final, **meta, **chat.reply_fields()})
            except (httpx.TimeoutException, asyncio.TimeoutError):
                yield _ndjson({"type": "error", "detail": online.MESSAGE_TIMEOUT})
            except httpx.HTTPError:
                yield _ndjson({"type": "error", "detail": online.MESSAGE_STOPPED})
            finally:
                await stack.aclose()

        return StreamingResponse(
            events(),
            media_type="application/x-ndjson",
            headers={"X-Accel-Buffering": "no"},
            background=BackgroundTask(stack.aclose),
        )

    @app.post("/ai/chat")
    async def ai_chat(
        body: dict[str, Any],
        request: Request,
        _address: None = Depends(address_limit),
        uid: str = Depends(user),
    ) -> dict[str, Any]:
        wait = learner_limiter.retry_after(uid)
        if wait is not None:
            raise _too_many(wait, "You are asking questions very quickly. Wait a moment and try again.")
        provider = tutor_provider(body)
        request_id = claim_request(request, uid)

        async def answer() -> dict[str, Any]:
            # D1: any verified Firebase user may use the Tutor. Learning data lives
            # in the app's SQLite database, so no backend learner row is required.
            chat = prepare_tutor_chat(body, settings, stream=False)
            # One deadline for the whole question, even after a fallback.
            started = time.monotonic()
            fallback_fields: dict[str, Any] = {}
            if provider == online.PROVIDER_ONLINE:
                try:
                    return await ask_online(chat, request_id, started + settings.ollama_timeout_seconds)
                except online.OnlineProviderError as error:
                    if settings.online_fallback != online.FALLBACK_OLLAMA:
                        raise online_failure(error) from error
                    logger.info("Online AI failed; the local Tutor answers (fallback is on).")
                    fallback_fields = {"provider": online.PROVIDER_LOCAL, "fallback": True}

            async def ask_ollama() -> httpx.Response:
                async with tutor_capacity.slot(), httpx.AsyncClient(
                    timeout=settings.ollama_timeout_seconds
                ) as client:
                    return await client.post(f"{settings.ollama_base_url}/api/chat", json=chat.payload)

            deadline = started + settings.ollama_timeout_seconds
            try:
                # One deadline for waiting in the queue and generating, kept under
                # the app's own timeout so a learner never waits for a reply the
                # app has already given up on.
                try:
                    response = await asyncio.wait_for(
                        ask_ollama(), timeout=max(0.1, deadline - time.monotonic())
                    )
                except httpx.ConnectError as error:
                    # Ollama is stopped: start it (when allowed) and ask once more.
                    await recover_ollama(error, deadline)
                    response = await asyncio.wait_for(
                        ask_ollama(), timeout=max(0.1, deadline - time.monotonic())
                    )
            except (httpx.TimeoutException, asyncio.TimeoutError) as error:
                raise HTTPException(status_code=503, detail="The local AI tutor timed out. Is Ollama running?") from error
            except httpx.RequestError as error:
                raise HTTPException(status_code=503, detail="The local AI tutor is unavailable. Start Ollama and try again.") from error
            if response.status_code == 404:
                raise HTTPException(
                    status_code=503,
                    detail=f"The Tutor model is not installed on the classroom computer. "
                    f"Run: ollama pull {settings.ollama_model}",
                )
            if response.is_error:
                raise HTTPException(status_code=503, detail="Ollama could not complete the tutor request.")
            try:
                response_body = response.json()
            except ValueError as error:
                raise HTTPException(status_code=502, detail="Ollama returned an invalid response.") from error
            message = response_body.get("message") if isinstance(response_body, dict) else None
            content = message.get("content") if isinstance(message, dict) else None
            done_reason = response_body.get("done_reason") if isinstance(response_body, dict) else None
            content = chat.finish(content, done_reason) if isinstance(content, str) else ""
            if not content:
                raise HTTPException(status_code=502, detail="Ollama returned an empty tutor response.")
            return {
                "response": content,
                "model": settings.ollama_model,
                "language": chat.language,
                **chat.reply_fields(),
                **fallback_fields,
            }

        try:
            return await answer()
        except BaseException:
            # Not answered: the learner may send the same question again.
            release_request(uid, request_id)
            raise

    @app.post("/ai/chat/stream")
    async def ai_chat_stream(
        body: dict[str, Any],
        request: Request,
        _address: None = Depends(address_limit),
        uid: str = Depends(user),
    ) -> StreamingResponse:
        """The Tutor reply as it is written, one JSON object per line.

        Events: {"type": "start", "model", "language"}, then any number of
        {"type": "delta", "text"} pieces, then {"type": "done", "response",
        "model", "language"} with the final checked reply, which replaces the
        streamed text (the Subanen guard can only run on the whole reply);
        it also has "truncated": true when the reply hit the token limit.
        A failure after the stream began is {"type": "error", "detail"}.
        Failures before it began are ordinary HTTP errors, as for /ai/chat.
        """
        wait = learner_limiter.retry_after(uid)
        if wait is not None:
            raise _too_many(wait, "You are asking questions very quickly. Wait a moment and try again.")
        provider = tutor_provider(body)
        request_id = claim_request(request, uid)
        try:
            chat = prepare_tutor_chat(body, settings, stream=True)
        except BaseException:
            release_request(uid, request_id)
            raise
        deadline = time.monotonic() + settings.ollama_timeout_seconds
        fallback_fields: dict[str, Any] = {}
        if provider == online.PROVIDER_ONLINE:
            try:
                return await stream_online(chat, request_id, deadline)
            except online.OnlineProviderError as error:
                if settings.online_fallback != online.FALLBACK_OLLAMA:
                    release_request(uid, request_id)
                    raise online_failure(error) from error
                logger.info("Online AI failed; the local Tutor answers (fallback is on).")
                fallback_fields = {"provider": online.PROVIDER_LOCAL, "fallback": True}
            except BaseException:
                release_request(uid, request_id)
                raise
        stack = AsyncExitStack()

        async def open_stream() -> httpx.Response:
            await stack.enter_async_context(tutor_capacity.slot())
            client = await stack.enter_async_context(
                httpx.AsyncClient(timeout=settings.ollama_timeout_seconds)
            )
            return await stack.enter_async_context(
                client.stream("POST", f"{settings.ollama_base_url}/api/chat", json=chat.payload)
            )

        try:
            # Waiting in the queue and the first byte share the one deadline.
            try:
                response = await asyncio.wait_for(
                    open_stream(), timeout=max(0.1, deadline - time.monotonic())
                )
            except httpx.ConnectError as error:
                # Ollama is stopped: free the slot, start Ollama (when
                # allowed) and ask once more. The stack is reused.
                await stack.aclose()
                await recover_ollama(error, deadline)
                response = await asyncio.wait_for(
                    open_stream(), timeout=max(0.1, deadline - time.monotonic())
                )
        except (httpx.TimeoutException, asyncio.TimeoutError) as error:
            await stack.aclose()
            release_request(uid, request_id)
            raise HTTPException(status_code=503, detail="The local AI tutor timed out. Is Ollama running?") from error
        except httpx.RequestError as error:
            await stack.aclose()
            release_request(uid, request_id)
            raise HTTPException(status_code=503, detail="The local AI tutor is unavailable. Start Ollama and try again.") from error
        except BaseException:
            await stack.aclose()
            release_request(uid, request_id)
            raise
        if response.status_code == 404:
            await stack.aclose()
            release_request(uid, request_id)
            raise HTTPException(
                status_code=503,
                detail=f"The Tutor model is not installed on the classroom computer. "
                f"Run: ollama pull {settings.ollama_model}",
            )
        if response.is_error:
            await stack.aclose()
            release_request(uid, request_id)
            raise HTTPException(status_code=503, detail="Ollama could not complete the tutor request.")

        async def events():
            meta = {"model": settings.ollama_model, "language": chat.language, **fallback_fields}
            raw, shown, done_reason = "", "", None
            try:
                yield _ndjson({"type": "start", **meta})
                lines = response.aiter_lines()
                while True:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        raise asyncio.TimeoutError
                    try:
                        line = await asyncio.wait_for(anext(lines), timeout=remaining)
                    except StopAsyncIteration:
                        break
                    try:
                        chunk = json.loads(line) if line.strip() else None
                    except ValueError:
                        chunk = None
                    if not isinstance(chunk, dict):
                        continue
                    if chunk.get("error"):
                        yield _ndjson({"type": "error", "detail": "Ollama could not complete the tutor request."})
                        return
                    message = chunk.get("message")
                    piece = message.get("content") if isinstance(message, dict) else None
                    if isinstance(piece, str) and piece:
                        raw += piece
                        visible = visible_partial_reply(raw)
                        if len(visible) > len(shown) and visible.startswith(shown):
                            yield _ndjson({"type": "delta", "text": visible[len(shown):]})
                            shown = visible
                    if chunk.get("done"):
                        done_reason = chunk.get("done_reason")
                        break
                final = chat.finish(raw, done_reason)
                if not final:
                    yield _ndjson({"type": "error", "detail": "Ollama returned an empty tutor response."})
                    return
                yield _ndjson({"type": "done", "response": final, **meta, **chat.reply_fields()})
            except (httpx.TimeoutException, asyncio.TimeoutError):
                yield _ndjson({"type": "error", "detail": "The local AI tutor timed out. Is Ollama running?"})
            except httpx.HTTPError:
                yield _ndjson({"type": "error", "detail": "The local AI tutor stopped responding. Try again."})
            finally:
                await stack.aclose()

        return StreamingResponse(
            events(),
            media_type="application/x-ndjson",
            # Stops proxies (nginx, tunnels) from holding the reply back.
            headers={"X-Accel-Buffering": "no"},
            # Frees the Tutor slot even if the body is never read; closing
            # the stack a second time does nothing.
            background=BackgroundTask(stack.aclose),
        )

    # GET /admin/session (who am I) now lives in admin_security.py.

    @app.get("/admin/summary")
    def admin_summary(ctx: admin_security.AdminContext = Depends(perm("dashboard.view"))) -> dict[str, Any]:
        with db() as connection:
            totals = {
                "total_modules": connection.execute("SELECT COUNT(*) FROM modules").fetchone()[0],
                "published_modules": connection.execute("SELECT COUNT(*) FROM modules WHERE is_published = 1").fetchone()[0],
                "total_lessons": sum(
                    len(json.loads(row["lessons_json"]))
                    for row in connection.execute("SELECT lessons_json FROM modules").fetchall()
                ),
                "verified_dictionary_entries": connection.execute(
                    "SELECT COUNT(*) FROM dictionary_entries WHERE is_verified = 1 AND is_active = 1"
                ).fetchone()[0],
                "uploaded_resources": connection.execute("SELECT COUNT(*) FROM resources").fetchone()[0],
                "quiz_attempts": connection.execute("SELECT COUNT(*) FROM quiz_attempts").fetchone()[0],
            }
            resources = connection.execute(
                "SELECT * FROM resources ORDER BY created_at DESC LIMIT 5"
            ).fetchall()
            activity = [
                {"type": "lesson_completed", "count": connection.execute(
                    "SELECT COUNT(*) FROM lesson_progress WHERE completed_at IS NOT NULL"
                ).fetchone()[0]},
                {"type": "quiz_submitted", "count": totals["quiz_attempts"]},
            ]
            return {
                **totals,
                "recent_uploads": [
                    {
                        "id": row["id"],
                        "name": row["name"],
                        "media_type": row["media_type"],
                        "size_bytes": row["size_bytes"],
                        "url": f"/resources/{row['id']}",
                        "created_at": row["created_at"],
                        "module_id": row["module_id"],
                        "lesson_index": row["lesson_index"],
                        "vocabulary_id": row["vocabulary_id"],
                    }
                    for row in resources
                ],
                "activity": activity,
            }

    @app.get("/admin/modules")
    def admin_modules(ctx: admin_security.AdminContext = Depends(perm("modules.view"))) -> list[dict[str, Any]]:
        with db() as connection:
            rows = connection.execute("SELECT * FROM modules ORDER BY id DESC").fetchall()
            return [_module_data(connection, row, None, admin=True) for row in rows]

    @app.post("/admin/modules", status_code=201)
    def create_module(
        body: ModuleInput, request: Request,
        ctx: admin_security.AdminContext = Depends(perm("modules.edit")),
    ) -> dict[str, Any]:
        with security.audited(
            ctx, request, "module.create", "module",
            detail={
                "title": body.title,
                "lessons": len(body.lessons),
                "quiz_questions": sum(len(lesson.quiz) for lesson in body.lessons),
            },
        ) as audit:
            for lesson in body.lessons:
                _ensure_local_resource_url(lesson.audio_url)
                _ensure_local_resource_url(lesson.image_url)
            serialized = [lesson.model_dump(exclude_none=True) for lesson in body.lessons]
            with db() as connection:
                now = iso_utc()
                cursor = connection.execute(
                    "INSERT INTO modules(title, description, lessons_json, is_published, created_at, updated_at) "
                    "VALUES (?, ?, ?, 0, ?, ?)",
                    (body.title, body.description, json.dumps(serialized, ensure_ascii=False), now, now),
                )
                audit["target_id"] = cursor.lastrowid
                result = _module_data(connection, _module_row(connection, cursor.lastrowid), None, admin=True)
        return result

    @app.put("/admin/modules/{module_id}")
    def update_module(
        module_id: int, body: ModuleInput, request: Request,
        ctx: admin_security.AdminContext = Depends(perm("modules.edit")),
    ) -> dict[str, Any]:
        detail = {
            "title": body.title,
            "lessons": len(body.lessons),
            "quiz_questions": sum(len(lesson.quiz) for lesson in body.lessons),
        }
        with security.audited(ctx, request, "module.update", "module", module_id, detail) as audit:
            for lesson in body.lessons:
                _ensure_local_resource_url(lesson.audio_url)
                _ensure_local_resource_url(lesson.image_url)
            serialized = [lesson.model_dump(exclude_none=True) for lesson in body.lessons]
            with db() as connection:
                current = _module_row(connection, module_id)
                before = json.loads(current["lessons_json"])
                audit["detail"]["quiz_questions_before"] = sum(len(l.get("quiz", [])) for l in before)
                if body.expected_updated_at is not None and body.expected_updated_at != current["updated_at"]:
                    raise HTTPException(
                        status_code=409,
                        detail="Someone else changed this module. Reload it and try again.",
                    )
                connection.execute(
                    "UPDATE modules SET title = ?, description = ?, lessons_json = ?, updated_at = ? WHERE id = ?",
                    (body.title, body.description, json.dumps(serialized, ensure_ascii=False), iso_utc(), module_id),
                )
                result = _module_data(connection, _module_row(connection, module_id), None, admin=True)
        return result

    @app.patch("/admin/modules/{module_id}/publication")
    def publish_module(
        module_id: int, body: PublicationUpdate, request: Request,
        ctx: admin_security.AdminContext = Depends(perm("modules.publish")),
    ) -> dict[str, Any]:
        with security.audited(
            ctx, request, "module.publication", "module", module_id, {"is_published": body.is_published}
        ):
            with db() as connection:
                _module_row(connection, module_id)
                updated_at = iso_utc()
                connection.execute(
                    "UPDATE modules SET is_published = ?, updated_at = ? WHERE id = ?",
                    (int(body.is_published), updated_at, module_id),
                )
        # updated_at lets the admin editor keep its edit-conflict check current.
        return {"is_published": body.is_published, "updated_at": updated_at}

    @app.delete("/admin/modules/{module_id}", status_code=204)
    def delete_module(
        module_id: int, request: Request,
        ctx: admin_security.AdminContext = Depends(perm("modules.delete")),
    ) -> Response:
        with security.audited(ctx, request, "module.delete", "module", module_id) as audit:
            with db() as connection:
                audit["detail"]["title"] = _module_row(connection, module_id)["title"]
                connection.execute("DELETE FROM modules WHERE id = ?", (module_id,))
        return Response(status_code=204)

    @app.get("/admin/dictionary")
    def admin_dictionary(
        q: str = "", ctx: admin_security.AdminContext = Depends(perm("dictionary.view"))
    ) -> list[dict[str, Any]]:
        with db() as connection:
            rows = connection.execute(
                "SELECT * FROM dictionary_entries WHERE lower(subanen_word) LIKE ? "
                "OR lower(english_translation) LIKE ? ORDER BY id DESC LIMIT 500",
                (f"%{q.strip().lower()}%", f"%{q.strip().lower()}%"),
            ).fetchall()
            return [_dictionary_record(row) for row in rows]

    @app.post("/admin/dictionary", status_code=201)
    def create_dictionary_entry(
        body: DictionaryInput, request: Request,
        ctx: admin_security.AdminContext = Depends(perm("dictionary.edit")),
    ) -> dict[str, Any]:
        if body.is_verified:
            security.demand(ctx, request, "dictionary.verify")
        with security.audited(
            ctx, request, "dictionary.create", "dictionary_entry", detail={"word": body.subanen_word}
        ) as audit:
            result = _create_dictionary_entry(body)
            audit["target_id"] = result["id"]
        return result

    def _create_dictionary_entry(body: DictionaryInput) -> dict[str, Any]:
        _ensure_local_resource_url(body.audio_url)
        verified = body.is_verified and bool(body.source and body.source.strip())
        status = "verified" if verified else "pending_review"
        values = body.model_dump()
        with db() as connection:
            now = iso_utc()
            cursor = connection.execute(
                "INSERT INTO dictionary_entries(subanen_word, english_translation, bisaya_translation, "
                "definition, example_sentence, pronunciation, module, topic, source, audio_url, "
                "is_verified, is_active, review_status, created_at, updated_at) "
                "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    values["subanen_word"], values["english_translation"], values["bisaya_translation"],
                    values["definition"], values["example_sentence"], values["pronunciation"],
                    values["module"], values["topic"], values["source"], values["audio_url"],
                    int(verified), int(values["is_active"]), status, now, now,
                ),
            )
            row = connection.execute("SELECT * FROM dictionary_entries WHERE id = ?", (cursor.lastrowid,)).fetchone()
            return _dictionary_record(row)

    @app.patch("/admin/dictionary/{entry_id}")
    def update_dictionary_entry(
        entry_id: int, body: dict[str, Any], request: Request,
        ctx: admin_security.AdminContext = Depends(admin_context),
    ) -> dict[str, Any]:
        allowed = set(DictionaryInput.model_fields)
        if not body or set(body) - allowed:
            raise HTTPException(status_code=422, detail="Dictionary entry contains unsupported fields.")
        # Each kind of change needs its own permission (deny by default).
        needed = set()
        if set(body) - {"is_verified", "is_active"}:
            needed.add("dictionary.edit")
        if "is_verified" in body:
            needed.add("dictionary.verify")
        if "is_active" in body:
            needed.add("dictionary.hide")
        security.demand(ctx, request, *sorted(needed))
        with security.audited(
            ctx, request, "dictionary.update", "dictionary_entry", entry_id, {"fields": sorted(body)}
        ):
            result = _update_dictionary_entry(entry_id, body, allowed)
        return result

    def _update_dictionary_entry(entry_id: int, body: dict[str, Any], allowed: set[str]) -> dict[str, Any]:
        with db() as connection:
            current = connection.execute(
                "SELECT * FROM dictionary_entries WHERE id = ?", (entry_id,)
            ).fetchone()
            if current is None:
                raise HTTPException(status_code=404, detail="Dictionary entry not found.")
            current_values = {key: current[key] for key in allowed}
            current_values["is_verified"] = bool(current_values["is_verified"])
            current_values["is_active"] = bool(current_values["is_active"])
            current_values.update(body)
            validated = DictionaryInput.model_validate(current_values)
            _ensure_local_resource_url(validated.audio_url)
            text_changed = any(
                key in body
                for key in (
                    "subanen_word", "english_translation", "bisaya_translation",
                    "definition", "example_sentence", "pronunciation", "source",
                    "audio_url", "module", "topic",
                )
            )
            verified = validated.is_verified and bool(validated.source and validated.source.strip())
            if text_changed:
                verified = False
            status = "verified" if verified else "pending_review"
            values = validated.model_dump()
            connection.execute(
                "UPDATE dictionary_entries SET subanen_word = ?, english_translation = ?, "
                "bisaya_translation = ?, definition = ?, example_sentence = ?, pronunciation = ?, "
                "module = ?, topic = ?, source = ?, audio_url = ?, is_verified = ?, is_active = ?, "
                "review_status = ?, updated_at = ? WHERE id = ?",
                (
                    values["subanen_word"], values["english_translation"], values["bisaya_translation"],
                    values["definition"], values["example_sentence"], values["pronunciation"],
                    values["module"], values["topic"], values["source"], values["audio_url"],
                    int(verified), int(values["is_active"]), status, iso_utc(), entry_id,
                ),
            )
            return _dictionary_record(
                connection.execute("SELECT * FROM dictionary_entries WHERE id = ?", (entry_id,)).fetchone()
            )

    @app.delete("/admin/dictionary/{entry_id}", status_code=204)
    def deactivate_dictionary_entry(
        entry_id: int, request: Request,
        ctx: admin_security.AdminContext = Depends(perm("dictionary.hide")),
    ) -> Response:
        with security.audited(ctx, request, "dictionary.hide", "dictionary_entry", entry_id):
            with db() as connection:
                updated = connection.execute(
                    "UPDATE dictionary_entries SET is_active = 0, updated_at = ? WHERE id = ?",
                    (iso_utc(), entry_id),
                ).rowcount
                if not updated:
                    raise HTTPException(status_code=404, detail="Dictionary entry not found.")
        return Response(status_code=204)

    def _learner_row(row: sqlite3.Row) -> dict[str, Any]:
        report = json.loads(row["report_json"])
        modules = report.get("modules") or []
        return {
            "uid": row["uid"],
            "email": row["email"],
            "display_name": row["display_name"],
            "username": row["username"],
            "reported_at": row["reported_at"],
            "xp": report.get("xp", 0),
            "streak_days": report.get("streak_days", 0),
            "lessons_completed": report.get("lessons_completed", 0),
            "quiz_attempts": report.get("quiz_attempts", 0),
            "quiz_average_percent": report.get("quiz_average_percent"),
            "last_active_at": report.get("last_active_at"),
            "modules_finished": sum(
                1 for m in modules
                if m.get("lessons_total", 0) > 0 and m.get("lessons_completed", 0) >= m["lessons_total"]
            ),
            "modules_total": len(modules),
        }

    @app.get("/admin/learners")
    def list_learners(
        _ctx: admin_security.AdminContext = Depends(perm("learners.view")),
    ) -> list[dict[str, Any]]:
        with db() as connection:
            rows = connection.execute(
                "SELECT * FROM learner_reports ORDER BY reported_at DESC"
            ).fetchall()
        return [_learner_row(row) for row in rows]

    @app.get("/admin/learners/{learner_uid}")
    def learner_detail(
        learner_uid: str,
        _ctx: admin_security.AdminContext = Depends(perm("learners.view")),
    ) -> dict[str, Any]:
        with db() as connection:
            row = connection.execute(
                "SELECT * FROM learner_reports WHERE uid = ?", (learner_uid,)
            ).fetchone()
        if row is None:
            raise HTTPException(status_code=404, detail="This learner has not reported progress yet.")
        report = json.loads(row["report_json"])
        return {
            **_learner_row(row),
            "modules": report.get("modules") or [],
            "missed_words": report.get("missed_words") or [],
            "vocabulary_quizzes": report.get("vocabulary_quizzes", 0),
        }

    @app.get("/admin/reports/class")
    def class_report(
        _ctx: admin_security.AdminContext = Depends(perm("learners.view")),
    ) -> dict[str, Any]:
        """Totals across every learner's latest report."""
        with db() as connection:
            rows = connection.execute("SELECT report_json FROM learner_reports").fetchall()
        reports = [json.loads(row["report_json"]) for row in rows]
        week_ago = now_utc() - timedelta(days=7)

        def active_this_week(report: dict[str, Any]) -> bool:
            value = report.get("last_active_at")
            try:
                when = datetime.fromisoformat(value) if isinstance(value, str) else None
            except ValueError:
                return False
            if when is None:
                return False
            if when.tzinfo is None:
                when = when.replace(tzinfo=timezone.utc)
            return when >= week_ago

        averages = [r["quiz_average_percent"] for r in reports if isinstance(r.get("quiz_average_percent"), int)]
        modules: dict[str, dict[str, Any]] = {}
        missed: dict[tuple[str, str], int] = {}
        for report in reports:
            for m in report.get("modules") or []:
                entry = modules.setdefault(
                    m["title"], {"title": m["title"], "learners": 0, "started": 0, "finished": 0, "percent_sum": 0}
                )
                total = m.get("lessons_total", 0)
                done = min(m.get("lessons_completed", 0), total) if total else 0
                entry["learners"] += 1
                if done > 0:
                    entry["started"] += 1
                if total and done >= total:
                    entry["finished"] += 1
                entry["percent_sum"] += round(100 * done / total) if total else 0
            for w in report.get("missed_words") or []:
                key = (w["word"], w.get("answer", ""))
                missed[key] = missed.get(key, 0) + w["misses"]
        module_rows = [
            {
                "title": m["title"],
                "learners": m["learners"],
                "started": m["started"],
                "finished": m["finished"],
                "average_completion_percent": round(m["percent_sum"] / m["learners"]) if m["learners"] else 0,
            }
            for m in modules.values()
        ]
        module_rows.sort(key=lambda m: m["title"].lower())
        top_missed = sorted(missed.items(), key=lambda item: (-item[1], item[0][0].lower()))[:10]
        return {
            "learners": len(reports),
            "active_last_7_days": sum(1 for r in reports if active_this_week(r)),
            "lessons_completed": sum(r.get("lessons_completed", 0) for r in reports),
            "quiz_average_percent": round(sum(averages) / len(averages)) if averages else None,
            "modules": module_rows,
            "missed_words": [
                {"word": word, "answer": answer, "misses": count} for (word, answer), count in top_missed
            ],
        }

    @app.post("/admin/resources", status_code=201)
    async def upload_resource(
        request: Request,
        file: UploadFile = File(...),
        module_id: int | None = None,
        lesson_index: int | None = None,
        vocabulary_id: int | None = None,
        ctx: admin_security.AdminContext = Depends(perm("resources.upload")),
    ) -> dict[str, Any]:
        with security.audited(
            ctx, request, "resource.upload", "resource", detail={"name": Path(file.filename or "").name}
        ) as audit:
            result = await _store_resource(file, module_id, lesson_index, vocabulary_id)
            audit["target_id"] = result["id"]
        return result

    async def _store_resource(
        file: UploadFile,
        module_id: int | None,
        lesson_index: int | None,
        vocabulary_id: int | None,
    ) -> dict[str, Any]:
        filename = Path(file.filename or "").name
        suffix = Path(filename).suffix.lower()
        media_type = ALLOWED_RESOURCE_TYPES.get(suffix)
        if not filename or not media_type:
            raise HTTPException(status_code=415, detail="Upload a supported PDF, audio, or image file.")
        content = await file.read(MAX_UPLOAD_BYTES + 1)
        if not content:
            raise HTTPException(status_code=422, detail="The uploaded file is empty.")
        if len(content) > MAX_UPLOAD_BYTES:
            raise HTTPException(status_code=413, detail="Resource files must be 25 MB or smaller.")
        if not _matches_file_type(suffix, content):
            raise HTTPException(
                status_code=415,
                detail=f"This file is not a real {suffix[1:].upper()} file. Upload the original file.",
            )
        if module_id is not None:
            with db() as connection:
                module = _module_row(connection, module_id)
                lessons = json.loads(module["lessons_json"])
                if lesson_index is not None and not 0 <= lesson_index < len(lessons):
                    raise HTTPException(status_code=404, detail="Lesson not found.")
        resource_id = str(uuid.uuid4())
        safe_name = f"{resource_id}{suffix}"
        target = settings.resource_dir / safe_name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)
        created_at = iso_utc()
        with db() as connection:
            connection.execute(
                "INSERT INTO resources(id, name, media_type, size_bytes, path, created_at, module_id, lesson_index, vocabulary_id) "
                "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    resource_id, filename, media_type, len(content), str(target), created_at,
                    module_id, lesson_index, vocabulary_id,
                ),
            )
        return {
            "id": resource_id,
            "name": filename,
            "media_type": media_type,
            "size_bytes": len(content),
            "url": f"/resources/{resource_id}",
            "created_at": created_at,
            "module_id": module_id,
            "lesson_index": lesson_index,
            "vocabulary_id": vocabulary_id,
        }

    app.add_middleware(SecurityHeadersMiddleware)
    if not settings.legacy_routes:
        app.router.routes[:] = [
            route
            for route in app.router.routes
            if not _is_legacy_path(
                getattr(route, "path", ""), admin_routes=settings.admin_routes
            )
        ]
    if not settings.progress_reports:
        app.router.routes[:] = [
            route
            for route in app.router.routes
            if getattr(route, "path", "") != "/content/progress"
        ]
    return app


# Routes served in the default bridge-only mode (D1). FastAPI's own
# /docs and /openapi.json pages describe whatever remains.
BRIDGE_PATHS = frozenset(
    {
        "/",
        "/health",
        "/auth/role",
        # Learner sign-in and sign-out records (learner_security.py).
        "/auth/sign-in-events",
        # In-app announcements for learners (learner_security.py).
        "/notifications",
        "/notifications/{notification_id}/read",
        # Suspected-incident reports from learners (learner_security.py).
        "/security-reports",
        "/ai/status",
        "/ai/prepare",
        "/ai/chat",
        "/ai/chat/stream",
        "/content/sync",
        "/content/progress",
        "/content/resources/{resource_id}",
    }
)
_FRAMEWORK_PATHS = frozenset(
    {"/openapi.json", "/docs", "/docs/oauth2-redirect", "/redoc"}
)


def _is_admin_path(path: str) -> bool:
    return path.startswith("/admin/")


def _is_legacy_path(path: str, *, admin_routes: bool = False) -> bool:
    if not path or path in BRIDGE_PATHS or path in _FRAMEWORK_PATHS:
        return False
    # Admin mode adds the admin console's routes (RBAC, sessions and audit in
    # admin_security.py), but never the legacy learner and password routes
    # (/auth/register, /auth/login, /modules, /rewards, ...).
    return not (admin_routes and _is_admin_path(path))


app = _make_app(Settings())
