"""Learner account status, sign-in records, security reports and in-app
notifications (IT311 PIT security work, step 1: database design).

The tables are created by ``initialize``; ``LearnerSecurity.install`` adds
the routes that use them. See docs/SECURITY_DATABASE.md for the full design.

Who writes what
    * Every row is written by the server, never directly by a client. A
      learner's uid always comes from a verified Firebase ID token, never
      from the request body.
    * ``learner_accounts``: one row per Firebase uid the server has seen.
      No row means the account was never seen and is treated as active.
      Status changes only through an administrator with ``learners.manage``.
    * ``learner_sign_in_events``: one row per sign-in and sign-out. The
      sign-in time is the token's ``auth_time`` claim, which Google signs,
      so a client cannot invent or back-date it. ``UNIQUE(uid, auth_time,
      kind)`` makes resending the same event harmless.
    * ``learner_security_events``: requests the server refused (deactivated
      account, rate limit, wrong role). At most one row per kind, uid, IP
      and minute, so a flood of refused requests cannot fill the disk.
    * ``security_reports``: suspected incidents reported by learners.
      ``UNIQUE(reporter_uid, client_report_id)`` lets the app resend a report
      it queued offline without creating a duplicate. Reports are closed,
      never deleted.
    * ``notifications``: announcements written by administrators.
      ``target_uid`` NULL means every learner. ``UNIQUE(created_by,
      client_request_id)`` stops a double-click or a resent request from
      sending the same announcement twice.
    * ``notification_deliveries``: one row per notification and learner,
      written when the learner's app fetches it (delivered) and updated once
      when it is opened (read). No row means not delivered yet.

Failed sign-ins are not recorded. The phone signs in directly with Firebase,
so the server never sees a failed attempt, and accepting failure reports
from clients that are not signed in would let anyone forge or flood the log.

Integrity
    Sign-in and security event rows cannot be changed (triggers refuse
    UPDATE). They can be deleted only after ``EVENT_RETENTION_DAYS``, so a
    retention job can remove old rows but nobody can quietly remove recent
    ones through SQL that keeps the triggers. As with the admin audit log,
    someone with write access to the database file can drop the triggers:
    this is protection against mistakes and misuse through the server, not
    against the owner of the file.
"""

from __future__ import annotations

import logging
import re
import sqlite3
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable, Literal

import anyio
from fastapi import Depends, FastAPI, HTTPException, Request, Response
from pydantic import BaseModel, ConfigDict, Field, field_validator

from . import admin_security

logger = logging.getLogger("learnlite.learner_security")

# Sign-in and security events are kept this long, then may be deleted.
EVENT_RETENTION_DAYS = 180

SECURITY_REPORT_CATEGORIES = (
    "account_access",  # someone else used or tried to use my account
    "suspicious_message",  # a message or link asked for my password
    "lost_device",  # my phone was lost or stolen
    "data_privacy",  # my information was shown or shared wrongly
    "other",
)
SECURITY_REPORT_STATUSES = ("open", "reviewing", "closed")
LEARNER_STATUSES = ("active", "deactivated")
SIGN_IN_EVENT_KINDS = ("sign_in", "sign_out")
SECURITY_EVENT_KINDS = (
    "deactivated_account",  # a deactivated learner's request was refused
    "rate_limited",  # too many requests from one device or account
    "forbidden",  # a signed-in account asked for something its role forbids
)

# Length limits, shared with the request models of later steps.
REASON_MAX = 500
REPORT_DESCRIPTION_MIN = 10
REPORT_DESCRIPTION_MAX = 2000
REPORT_NOTE_MAX = 2000
NOTIFICATION_TITLE_MAX = 80
NOTIFICATION_BODY_MAX = 500
USER_AGENT_MAX = 200


def _in(values: tuple[str, ...]) -> str:
    return "(" + ", ".join(f"'{v}'" for v in values) + ")"


# The retention cut-off in the same text form as the stored timestamps
# (ISO 8601, UTC), so the comparison is a plain text comparison.
_CUTOFF = f"strftime('%Y-%m-%dT%H:%M:%S', 'now', '-{EVENT_RETENTION_DAYS} days')"

LEARNER_SECURITY_SCHEMA = f"""
CREATE TABLE IF NOT EXISTS learner_accounts (
    uid TEXT PRIMARY KEY CHECK (length(uid) BETWEEN 1 AND 128),
    email TEXT,
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN {_in(LEARNER_STATUSES)}),
    status_reason TEXT CHECK (status_reason IS NULL OR length(status_reason) <= {REASON_MAX}),
    status_changed_by TEXT REFERENCES admin_accounts(uid),
    status_changed_at TEXT,
    first_seen_at TEXT NOT NULL,
    last_sign_in_at TEXT,
    version INTEGER NOT NULL DEFAULT 1,
    CHECK (status = 'active' OR (status_changed_by IS NOT NULL AND status_changed_at IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS idx_learner_accounts_status ON learner_accounts(status);

CREATE TABLE IF NOT EXISTS learner_sign_in_events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    uid TEXT NOT NULL REFERENCES learner_accounts(uid),
    kind TEXT NOT NULL CHECK (kind IN {_in(SIGN_IN_EVENT_KINDS)}),
    auth_time INTEGER NOT NULL CHECK (auth_time > 0),
    recorded_at TEXT NOT NULL,
    ip TEXT,
    user_agent TEXT CHECK (user_agent IS NULL OR length(user_agent) <= {USER_AGENT_MAX}),
    UNIQUE (uid, auth_time, kind)
);
CREATE INDEX IF NOT EXISTS idx_sign_in_events_time ON learner_sign_in_events(recorded_at);
CREATE TRIGGER IF NOT EXISTS learner_sign_in_events_no_update
BEFORE UPDATE ON learner_sign_in_events
BEGIN SELECT RAISE(ABORT, 'Sign-in records cannot be changed.'); END;
CREATE TRIGGER IF NOT EXISTS learner_sign_in_events_retention
BEFORE DELETE ON learner_sign_in_events
WHEN OLD.recorded_at >= {_CUTOFF}
BEGIN SELECT RAISE(ABORT, 'Sign-in records are kept for {EVENT_RETENTION_DAYS} days.'); END;

CREATE TABLE IF NOT EXISTS learner_security_events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    kind TEXT NOT NULL CHECK (kind IN {_in(SECURITY_EVENT_KINDS)}),
    uid TEXT NOT NULL DEFAULT '',
    ip TEXT NOT NULL DEFAULT '',
    path TEXT NOT NULL DEFAULT '' CHECK (length(path) <= 200),
    minute TEXT NOT NULL,
    recorded_at TEXT NOT NULL,
    UNIQUE (kind, uid, ip, minute)
);
CREATE INDEX IF NOT EXISTS idx_security_events_time ON learner_security_events(recorded_at);
CREATE TRIGGER IF NOT EXISTS learner_security_events_no_update
BEFORE UPDATE ON learner_security_events
BEGIN SELECT RAISE(ABORT, 'Security events cannot be changed.'); END;
CREATE TRIGGER IF NOT EXISTS learner_security_events_retention
BEFORE DELETE ON learner_security_events
WHEN OLD.recorded_at >= {_CUTOFF}
BEGIN SELECT RAISE(ABORT, 'Security events are kept for {EVENT_RETENTION_DAYS} days.'); END;

CREATE TABLE IF NOT EXISTS security_reports (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    reporter_uid TEXT NOT NULL REFERENCES learner_accounts(uid),
    client_report_id TEXT NOT NULL CHECK (length(client_report_id) BETWEEN 8 AND 64),
    category TEXT NOT NULL CHECK (category IN {_in(SECURITY_REPORT_CATEGORIES)}),
    description TEXT NOT NULL CHECK (
        length(trim(description)) BETWEEN {REPORT_DESCRIPTION_MIN} AND {REPORT_DESCRIPTION_MAX}
    ),
    status TEXT NOT NULL DEFAULT 'open' CHECK (status IN {_in(SECURITY_REPORT_STATUSES)}),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    handled_by TEXT REFERENCES admin_accounts(uid),
    resolution_note TEXT CHECK (resolution_note IS NULL OR length(resolution_note) <= {REPORT_NOTE_MAX}),
    version INTEGER NOT NULL DEFAULT 1,
    UNIQUE (reporter_uid, client_report_id),
    CHECK (status = 'open' OR handled_by IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS idx_security_reports_status ON security_reports(status, created_at);
CREATE TRIGGER IF NOT EXISTS security_reports_no_delete
BEFORE DELETE ON security_reports
BEGIN SELECT RAISE(ABORT, 'Security reports are closed, not deleted.'); END;

CREATE TABLE IF NOT EXISTS notifications (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    client_request_id TEXT NOT NULL CHECK (length(client_request_id) BETWEEN 8 AND 64),
    title TEXT NOT NULL CHECK (length(trim(title)) BETWEEN 1 AND {NOTIFICATION_TITLE_MAX}),
    body TEXT NOT NULL CHECK (length(trim(body)) BETWEEN 1 AND {NOTIFICATION_BODY_MAX}),
    target_uid TEXT REFERENCES learner_accounts(uid),
    created_by TEXT NOT NULL REFERENCES admin_accounts(uid),
    created_at TEXT NOT NULL,
    expires_at TEXT,
    withdrawn_at TEXT,
    withdrawn_by TEXT REFERENCES admin_accounts(uid),
    CHECK (expires_at IS NULL OR expires_at > created_at),
    CHECK ((withdrawn_at IS NULL) = (withdrawn_by IS NULL))
);
CREATE INDEX IF NOT EXISTS idx_notifications_target ON notifications(target_uid, created_at);

CREATE TABLE IF NOT EXISTS notification_deliveries (
    notification_id INTEGER NOT NULL REFERENCES notifications(id),
    uid TEXT NOT NULL REFERENCES learner_accounts(uid),
    delivered_at TEXT NOT NULL,
    read_at TEXT,
    PRIMARY KEY (notification_id, uid),
    CHECK (read_at IS NULL OR read_at >= delivered_at)
);
CREATE TRIGGER IF NOT EXISTS notification_deliveries_no_delete
BEFORE DELETE ON notification_deliveries
BEGIN SELECT RAISE(ABORT, 'Delivery records cannot be deleted.'); END;
CREATE TRIGGER IF NOT EXISTS notification_deliveries_read_once
BEFORE UPDATE ON notification_deliveries
WHEN NEW.notification_id IS NOT OLD.notification_id
    OR NEW.uid IS NOT OLD.uid
    OR NEW.delivered_at IS NOT OLD.delivered_at
    OR OLD.read_at IS NOT NULL
BEGIN SELECT RAISE(ABORT, 'A delivery can only be marked read, once.'); END;
"""

# Added after the first version of the notifications table (step 1). The
# unique index is created separately so it also applies to that version.
_NOTIFICATION_UPGRADE = """
CREATE UNIQUE INDEX IF NOT EXISTS idx_notifications_request
    ON notifications(created_by, client_request_id);
"""


def initialize(path: Path) -> None:
    """Adds the tables above. Never drops or rewrites existing data. Must run
    after admin_security.initialize, whose admin_accounts table the foreign
    keys name."""
    connection = sqlite3.connect(path, timeout=10)
    try:
        connection.execute("PRAGMA foreign_keys = ON")
        connection.executescript(LEARNER_SECURITY_SCHEMA)
        columns = {row[1] for row in connection.execute("PRAGMA table_info(notifications)")}
        if "client_request_id" not in columns:
            connection.execute("ALTER TABLE notifications ADD COLUMN client_request_id TEXT")
        connection.executescript(_NOTIFICATION_UPGRADE)
    finally:
        connection.close()


# ---------------------------------------------------------------------------
# Runtime: learner account status, sign-in records, deactivation
# ---------------------------------------------------------------------------

# Sent with every 403 for a deactivated account, so the app can tell it apart
# from other refusals (for example an unverified email) without parsing text.
ACCOUNT_STATUS_HEADER = "X-LearnLite-Account-Status"
DEACTIVATED_MESSAGE = (
    "This LearnLite account has been deactivated. Contact your teacher or "
    "the LearnLite administrator."
)
STATUS_UNAVAILABLE_MESSAGE = (
    "The LearnLite server could not check your account right now. Try again later."
)
SIGN_IN_UNVERIFIED_MESSAGE = "Your sign-in could not be verified. Sign out and sign in again."
SIGNED_OUT_MESSAGE = "You signed out on this device. Sign in again."

# A token's auth_time may be at most this far ahead of the server clock.
_CLOCK_SKEW_SECONDS = 300


def deactivated_error() -> HTTPException:
    return HTTPException(
        status_code=403,
        detail=DEACTIVATED_MESSAGE,
        headers={ACCOUNT_STATUS_HEADER: "deactivated"},
    )


def _iso(value: datetime | None = None) -> str:
    return (value or datetime.now(timezone.utc)).astimezone(timezone.utc).isoformat()


class _Strict(BaseModel):
    model_config = ConfigDict(extra="forbid")


class SignInEventIn(_Strict):
    kind: Literal["sign_in", "sign_out"]


class StatusChangeIn(_Strict):
    reason: str = Field(min_length=1, max_length=REASON_MAX)
    expected_version: int = Field(ge=1)

    @field_validator("reason")
    @classmethod
    def _reason(cls, value: str) -> str:
        value = " ".join(value.split())
        if len(value) < 5:
            raise ValueError("Give a reason of at least 5 characters.")
        return value


NOTIFICATION_REQUEST_ID = re.compile(r"^[A-Za-z0-9_-]{8,64}$")
NOTIFICATION_DAYS_MAX = 90
NOTIFICATION_LIST_MAX = 50


class NotificationIn(_Strict):
    """An announcement from an administrator. ``target_uid`` None means every
    learner. ``client_request_id`` is chosen by the console once per
    announcement, so a resent or double-clicked request is stored once."""

    client_request_id: str
    title: str = Field(min_length=1, max_length=NOTIFICATION_TITLE_MAX)
    body: str = Field(min_length=1, max_length=NOTIFICATION_BODY_MAX)
    target_uid: str | None = Field(default=None, max_length=128)
    expires_in_days: int = Field(default=14, ge=1, le=NOTIFICATION_DAYS_MAX)

    @field_validator("client_request_id")
    @classmethod
    def _request_id(cls, value: str) -> str:
        if not NOTIFICATION_REQUEST_ID.fullmatch(value):
            raise ValueError("The request ID must be 8 to 64 letters, digits, - or _.")
        return value

    @field_validator("title")
    @classmethod
    def _title(cls, value: str) -> str:
        value = " ".join(value.split())
        if not value:
            raise ValueError("Write a title.")
        return value

    @field_validator("body")
    @classmethod
    def _body(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Write the message.")
        return value

    @field_validator("target_uid")
    @classmethod
    def _target(cls, value: str | None) -> str | None:
        if value is None or value == "":
            return None
        if not admin_security.UID_PATTERN.fullmatch(value):
            raise ValueError("Enter a valid account ID.")
        return value


REPORT_ID = NOTIFICATION_REQUEST_ID
# A learner may send this many security reports in 24 hours. Enough for a
# real problem, too few to flood the administrators' review list.
REPORTS_PER_DAY_MAX = 5


class SecurityReportIn(_Strict):
    """A suspected incident reported by a learner. ``client_report_id`` is
    chosen by the app once per report, so a report queued offline and sent
    again is stored once."""

    client_report_id: str
    category: Literal[
        "account_access", "suspicious_message", "lost_device", "data_privacy", "other"
    ]
    description: str = Field(min_length=1, max_length=REPORT_DESCRIPTION_MAX)

    @field_validator("client_report_id")
    @classmethod
    def _report_id(cls, value: str) -> str:
        if not REPORT_ID.fullmatch(value):
            raise ValueError("The report ID must be 8 to 64 letters, digits, - or _.")
        return value

    @field_validator("description")
    @classmethod
    def _description(cls, value: str) -> str:
        value = value.strip()
        if len(value) < REPORT_DESCRIPTION_MIN:
            raise ValueError(
                f"Describe what happened in at least {REPORT_DESCRIPTION_MIN} characters."
            )
        return value


class ReportReviewIn(_Strict):
    status: Literal["open", "reviewing", "closed"]
    resolution_note: str | None = Field(default=None, max_length=REPORT_NOTE_MAX)
    expected_version: int = Field(ge=1)

    @field_validator("resolution_note")
    @classmethod
    def _note(cls, value: str | None) -> str | None:
        if value is None:
            return None
        value = value.strip()
        return value or None


# Suspicious-activity rules, all over the last 24 hours. Each refused-request
# row stands for at least one refusal in one minute (see record_refusal).
FLAG_WINDOW_HOURS = 24
FLAG_ACCOUNT_REFUSED_MINUTES = 5  # minutes with refused requests, per account
FLAG_ADDRESS_LIMITED_MINUTES = 10  # minutes rate-limited, per address
FLAG_SIGN_IN_ADDRESSES = 3  # different addresses signing in to one account
FLAG_SIGN_INS = 10  # sign-ins to one account
ACTIVITY_LIST_MAX = 100


def suspicious_flags(connection: sqlite3.Connection, now: datetime | None = None) -> list[dict[str, Any]]:
    """Patterns worth a look by an administrator. A flag is a prompt to
    review, not proof: a shared classroom computer can sign in many
    learners, and a weak Wi-Fi can make the app retry."""
    since = _iso((now or datetime.now(timezone.utc)) - timedelta(hours=FLAG_WINDOW_HOURS))
    flags: list[dict[str, Any]] = []

    def add(kind: str, subject: str, count: int, message: str, severity: str = "warning") -> None:
        flags.append(
            {"kind": kind, "subject": subject, "count": count, "message": message,
             "severity": severity}
        )

    for row in connection.execute(
        "SELECT uid, COUNT(*) AS n FROM learner_security_events "
        "WHERE kind = 'deactivated_account' AND uid != '' AND recorded_at > ? GROUP BY uid",
        (since,),
    ):
        add("deactivated_still_trying", row["uid"], row["n"],
            "A deactivated account is still trying to use LearnLite.", "high")
    for row in connection.execute(
        "SELECT uid, COUNT(*) AS n FROM learner_security_events "
        "WHERE kind != 'deactivated_account' AND uid != '' AND recorded_at > ? "
        "GROUP BY uid HAVING n >= ?",
        (since, FLAG_ACCOUNT_REFUSED_MINUTES),
    ):
        add("account_refused_repeatedly", row["uid"], row["n"],
            "This account was refused (rate limit or role) in many different minutes.")
    for row in connection.execute(
        "SELECT ip, COUNT(*) AS n FROM learner_security_events "
        "WHERE kind = 'rate_limited' AND ip != '' AND recorded_at > ? GROUP BY ip HAVING n >= ?",
        (since, FLAG_ADDRESS_LIMITED_MINUTES),
    ):
        add("address_rate_limited", row["ip"], row["n"],
            "One network address hit the rate limit in many different minutes.")
    for row in connection.execute(
        "SELECT uid, COUNT(DISTINCT ip) AS n FROM learner_sign_in_events "
        "WHERE kind = 'sign_in' AND ip IS NOT NULL AND recorded_at > ? GROUP BY uid HAVING n >= ?",
        (since, FLAG_SIGN_IN_ADDRESSES),
    ):
        add("many_sign_in_addresses", row["uid"], row["n"],
            "This account signed in from several different network addresses.")
    for row in connection.execute(
        "SELECT uid, COUNT(*) AS n FROM learner_sign_in_events "
        "WHERE kind = 'sign_in' AND recorded_at > ? GROUP BY uid HAVING n >= ?",
        (since, FLAG_SIGN_INS),
    ):
        add("many_sign_ins", row["uid"], row["n"], "This account signed in unusually often.")
    for row in connection.execute(
        "SELECT reporter_uid, COUNT(*) AS n FROM security_reports WHERE status != 'closed' "
        "AND category IN ('account_access', 'lost_device') GROUP BY reporter_uid"
    ):
        add("reported_account_problem", row["reporter_uid"], row["n"],
            "The learner reported that someone else used the account or the phone is lost.",
            "high")
    flags.sort(key=lambda f: (f["severity"] != "high", -f["count"]))
    return flags


def _report_row(row: sqlite3.Row, *, admin: bool, show_reporter: bool = True) -> dict[str, Any]:
    data: dict[str, Any] = {
        "id": row["id"],
        "client_report_id": row["client_report_id"],
        "category": row["category"],
        "status": row["status"],
        "created_at": row["created_at"],
        "updated_at": row["updated_at"],
    }
    if admin:
        data.update(
            description=row["description"],
            handled_by=row["handled_by"],
            resolution_note=row["resolution_note"],
            version=row["version"],
            reporter_uid=row["reporter_uid"] if show_reporter else None,
            reporter_email=row["reporter_email"] if show_reporter else None,
        )
    return data


class RefusalRecorder:
    """Records refused requests (429 rate limit, 403 role) as
    learner_security_events after the response is sent.

    Pure ASGI, so streamed Tutor replies pass through untouched. The account
    is taken only from claims the server verified (request.state), never
    from the request. A deactivated account's 403 is already recorded by
    ``ensure_active``, so it is skipped here."""

    def __init__(self, app: Any, learners: "LearnerSecurity") -> None:
        self.app = app
        self.learners = learners

    async def __call__(self, scope: dict, receive: Any, send: Any) -> None:
        if scope.get("type") != "http":
            await self.app(scope, receive, send)
            return
        seen: dict[str, Any] = {"status": 0, "deactivated": False}

        async def watch(message: dict) -> None:
            if message.get("type") == "http.response.start":
                seen["status"] = message.get("status", 0)
                header = ACCOUNT_STATUS_HEADER.lower().encode()
                seen["deactivated"] = any(
                    name.lower() == header for name, _ in message.get("headers", [])
                )
            await send(message)

        await self.app(scope, receive, watch)
        status = seen["status"]
        claims = (scope.get("state") or {}).get("firebase_claims") or {}
        uid = claims.get("uid") or claims.get("sub") or ""
        if not isinstance(uid, str):
            uid = ""
        kind = None
        if status == 429:
            kind = "rate_limited"
        elif status == 403 and uid and not seen["deactivated"]:
            kind = "forbidden"
        if kind is None:
            return
        client = scope.get("client") or ("", 0)
        await anyio.to_thread.run_sync(
            self.learners.record_refusal_at, kind, uid, client[0] or "", scope.get("path", "")
        )


def _notification_row(row: sqlite3.Row, *, admin: bool) -> dict[str, Any]:
    data: dict[str, Any] = {
        "id": row["id"],
        "title": row["title"],
        "body": row["body"],
        "created_at": row["created_at"],
        "expires_at": row["expires_at"],
    }
    if admin:
        data.update(
            client_request_id=row["client_request_id"],
            target_uid=row["target_uid"],
            created_by=row["created_by"],
            withdrawn_at=row["withdrawn_at"],
            withdrawn_by=row["withdrawn_by"],
            delivered=row["delivered"],
            read=row["read"],
        )
    else:
        data["read_at"] = row["read_at"]
    return data


class LearnerSecurity:
    """Learner account checks and the routes that manage them.

    [firebase_admin_auth] returns the firebase_admin ``auth`` module, or None
    when this server has no service-account file (the Admin SDK cannot then
    disable Firebase accounts; the server's own refusal still applies).
    """

    def __init__(
        self,
        *,
        admin: admin_security.AdminSecurity,
        firebase_admin_auth: Callable[[], Any | None],
    ) -> None:
        self.admin = admin
        self._firebase = firebase_admin_auth

    # -- checks -------------------------------------------------------------

    def record_refusal(self, request: Request, kind: str, uid: str = "") -> None:
        """At most one row per kind, account, address and minute. Never
        raises: failing to record must not turn a refusal into an error."""
        self.record_refusal_at(
            kind, uid, request.client.host if request.client else "", request.url.path
        )

    def record_refusal_at(self, kind: str, uid: str, ip: str, path: str) -> None:
        now = datetime.now(timezone.utc)
        try:
            with self.admin.tx() as connection:
                connection.execute(
                    "INSERT OR IGNORE INTO learner_security_events"
                    "(kind, uid, ip, path, minute, recorded_at) VALUES (?, ?, ?, ?, ?, ?)",
                    (
                        kind,
                        uid[:128],
                        ip[:64],
                        path[:200],
                        now.strftime("%Y-%m-%dT%H:%M"),
                        _iso(now),
                    ),
                )
        except sqlite3.Error as error:
            logger.warning("Could not record a refused request (%s).", type(error).__name__)

    def ensure_active(self, request: Request, uid: str) -> None:
        """Refuses a deactivated account (403) and a token from a sign-in that
        was signed out (401). Fails closed: when the status cannot be read,
        the request is refused (503), never let through.

        Signing out on the phone only forgets the token there. Recording the
        sign-out (POST /auth/sign-in-events) ends that sign-in here too: every
        ID token of the same sign-in carries the same Google-signed auth_time,
        so a copy of the token taken before the sign-out is refused from then
        on, even though it has not expired."""
        claims = getattr(request.state, "firebase_claims", None) or {}
        auth_time = claims.get("auth_time")
        try:
            with self.admin.read() as connection:
                row = connection.execute(
                    "SELECT status FROM learner_accounts WHERE uid = ?", (uid,)
                ).fetchone()
                signed_out = (
                    isinstance(auth_time, int)
                    and not isinstance(auth_time, bool)
                    and connection.execute(
                        "SELECT 1 FROM learner_sign_in_events "
                        "WHERE uid = ? AND kind = 'sign_out' AND auth_time = ?",
                        (uid, auth_time),
                    ).fetchone()
                    is not None
                )
        except sqlite3.Error as error:
            logger.error("Account status check failed (%s).", type(error).__name__)
            raise HTTPException(status_code=503, detail=STATUS_UNAVAILABLE_MESSAGE) from error
        if row is not None and row["status"] != "active":
            self.record_refusal(request, "deactivated_account", uid)
            raise deactivated_error()
        if signed_out:
            raise HTTPException(status_code=401, detail=SIGNED_OUT_MESSAGE)

    def active_uid_dependency(self, current_uid: Callable[..., str]) -> Callable[..., str]:
        def active_uid(request: Request, uid: str = Depends(current_uid)) -> str:
            self.ensure_active(request, uid)
            return uid

        return active_uid

    # -- Firebase Admin -------------------------------------------------------

    def _set_firebase_disabled(self, uid: str, disabled: bool) -> str:
        """``done``, ``unavailable`` (no service-account file) or ``failed``."""
        try:
            auth = self._firebase()
        except Exception as error:  # noqa: BLE001 - any setup failure
            logger.error("Firebase Admin is unavailable (%s).", type(error).__name__)
            return "failed"
        if auth is None:
            return "unavailable"
        try:
            auth.update_user(uid, disabled=disabled)
            if disabled:
                # Refresh tokens stop working at once; ID tokens already issued
                # are refused by this server (check_revoked) and expire within
                # an hour everywhere else.
                auth.revoke_refresh_tokens(uid)
        except Exception as error:  # noqa: BLE001 - reported, never raised
            logger.error("Firebase account update failed (%s).", type(error).__name__)
            return "failed"
        return "done"

    # -- routes ---------------------------------------------------------------

    def install(
        self,
        app: FastAPI,
        *,
        active_uid: Callable[..., str],
        perm: Callable[[str], Callable[..., admin_security.AdminContext]],
        rate_limit: Callable[..., None],
    ) -> None:
        security = self.admin

        @app.post("/auth/sign-in-events")
        def record_sign_in_event(
            body: SignInEventIn,
            request: Request,
            _limit: None = Depends(rate_limit),
            uid: str = Depends(active_uid),
        ) -> dict[str, bool]:
            """Records a sign-in or sign-out of the token's account. The time
            is the token's auth_time (signed by Google), so the same sign-in
            sent again is recorded once, and no time can be made up."""
            claims = getattr(request.state, "firebase_claims", None) or {}
            auth_time = claims.get("auth_time")
            if (
                isinstance(auth_time, bool)
                or not isinstance(auth_time, int)
                or auth_time <= 0
                or auth_time > time.time() + _CLOCK_SKEW_SECONDS
            ):
                raise HTTPException(status_code=401, detail=SIGN_IN_UNVERIFIED_MESSAGE)
            email = claims.get("email") if isinstance(claims.get("email"), str) else None
            now = _iso()
            user_agent = (request.headers.get("user-agent") or "")[:USER_AGENT_MAX] or None
            with security.tx() as connection:
                connection.execute(
                    "INSERT INTO learner_accounts(uid, email, first_seen_at) VALUES (?, ?, ?) "
                    "ON CONFLICT(uid) DO UPDATE SET email = COALESCE(excluded.email, email)",
                    (uid, email, now),
                )
                inserted = connection.execute(
                    "INSERT OR IGNORE INTO learner_sign_in_events"
                    "(uid, kind, auth_time, recorded_at, ip, user_agent) VALUES (?, ?, ?, ?, ?, ?)",
                    (
                        uid, body.kind, auth_time, now,
                        request.client.host if request.client else None, user_agent,
                    ),
                ).rowcount
                if inserted and body.kind == "sign_in":
                    connection.execute(
                        "UPDATE learner_accounts SET last_sign_in_at = ? WHERE uid = ?",
                        (now, uid),
                    )
            return {"recorded": bool(inserted)}

        @app.get("/admin/learner-accounts")
        def list_learner_accounts(
            status: Literal["active", "deactivated"] | None = None,
            q: str = "",
            _ctx: admin_security.AdminContext = Depends(perm("learners.view")),
        ) -> list[dict[str, Any]]:
            query = q.strip()[:100]
            sql = "SELECT * FROM learner_accounts WHERE 1 = 1"
            params: list[Any] = []
            if status:
                sql += " AND status = ?"
                params.append(status)
            if query:
                sql += " AND (uid = ? OR email LIKE ? ESCAPE '\\')"
                escaped = re.sub(r"([%_\\])", r"\\\1", query)
                params += [query, f"%{escaped}%"]
            sql += " ORDER BY COALESCE(last_sign_in_at, first_seen_at) DESC LIMIT 500"
            with security.read() as connection:
                rows = connection.execute(sql, params).fetchall()
            return [
                {
                    "uid": r["uid"],
                    "email": r["email"],
                    "status": r["status"],
                    "status_reason": r["status_reason"],
                    "status_changed_by": r["status_changed_by"],
                    "status_changed_at": r["status_changed_at"],
                    "first_seen_at": r["first_seen_at"],
                    "last_sign_in_at": r["last_sign_in_at"],
                    "version": r["version"],
                }
                for r in rows
            ]

        def change_status(
            uid: str,
            body: StatusChangeIn,
            request: Request,
            ctx: admin_security.AdminContext,
            new_status: str,
        ) -> dict[str, Any]:
            action = "learner.deactivate" if new_status == "deactivated" else "learner.reactivate"
            try:
                return _change_status(uid, body, request, ctx, new_status, action)
            except HTTPException as error:
                # Recorded after the transaction has rolled back, in its own.
                security.record(
                    request, actor_uid=ctx.uid, actor_roles=ctx.roles, action=action,
                    target_type="learner", target_id=uid,
                    outcome="denied" if error.status_code in (403, 409) else "failure",
                    detail={"status": error.status_code, "reason_given": body.reason,
                            "refused": error.detail},
                )
                raise

        def _change_status(
            uid: str,
            body: StatusChangeIn,
            request: Request,
            ctx: admin_security.AdminContext,
            new_status: str,
            action: str,
        ) -> dict[str, Any]:
            if not admin_security.UID_PATTERN.fullmatch(uid):
                raise HTTPException(status_code=422, detail="Enter a valid account ID.")
            if uid == ctx.uid:
                raise HTTPException(status_code=403, detail="You cannot change your own account status.")

            def check_target(connection: sqlite3.Connection) -> sqlite3.Row:
                # An administrator is suspended from the Administrators page,
                # where the Super Admin and Admin guards apply. A learner-level
                # permission must never lock out an administrator.
                if uid in security.bootstrap_uids or connection.execute(
                    "SELECT 1 FROM admin_accounts WHERE uid = ?", (uid,)
                ).fetchone():
                    raise HTTPException(
                        status_code=409,
                        detail="This is an administrator account. Suspend it from the "
                        "Administrators page instead.",
                    )
                row = connection.execute(
                    "SELECT * FROM learner_accounts WHERE uid = ?", (uid,)
                ).fetchone()
                if row is None:
                    raise HTTPException(
                        status_code=404,
                        detail="No learner account with this ID has signed in to this server.",
                    )
                if row["version"] != body.expected_version:
                    raise HTTPException(
                        status_code=409,
                        detail="Someone else changed this learner. Reload and try again.",
                    )
                return row

            # Reactivation: Firebase first. If the Firebase account cannot be
            # enabled, nothing changes and the learner stays blocked.
            firebase = "skipped"
            if new_status == "active":
                with security.read() as connection:
                    row = check_target(connection)
                if row["status"] == "deactivated":
                    firebase = self._set_firebase_disabled(uid, False)
                    if firebase == "failed":
                        raise HTTPException(
                            status_code=503,
                            detail="The Firebase account could not be enabled, so the learner "
                            "stays deactivated. Try again later.",
                        )

            def write_status() -> tuple[bool, int]:
                with security.tx() as connection:
                    row = check_target(connection)
                    changed = row["status"] != new_status
                    version = row["version"]
                    if changed:
                        version += 1
                        connection.execute(
                            "UPDATE learner_accounts SET status = ?, status_reason = ?, "
                            "status_changed_by = ?, status_changed_at = ?, version = ? WHERE uid = ?",
                            (new_status, body.reason, ctx.uid, _iso(), version, uid),
                        )
                    security.audit(
                        connection, request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                        action=action, target_type="learner", target_id=uid,
                        detail={
                            "reason": body.reason,
                            "status_before": row["status"],
                            "status_after": new_status,
                            "changed": changed,
                            "firebase": firebase,
                        },
                    )
                return changed, version

            try:
                changed, version = write_status()
            except BaseException:
                if firebase == "done":
                    # Fail closed: the Firebase account was enabled, but the
                    # learner is still deactivated here, so disable it again.
                    self._set_firebase_disabled(uid, True)
                raise

            # Deactivation: the server refuses the account from this moment.
            # Disabling the Firebase account as well ends sign-in and Firestore
            # backup access; deactivating again retries it.
            if new_status == "deactivated":
                firebase = self._set_firebase_disabled(uid, True)
                security.record(
                    request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                    action="learner.firebase_disable", target_type="learner", target_id=uid,
                    outcome="success" if firebase == "done" else "failure",
                    detail={"firebase": firebase},
                )
            return {
                "uid": uid,
                "status": new_status,
                "version": version,
                "changed": changed,
                "firebase": firebase,
            }

        @app.post("/admin/learner-accounts/{uid}/deactivate")
        def deactivate_learner(
            uid: str,
            body: StatusChangeIn,
            request: Request,
            ctx: admin_security.AdminContext = Depends(perm("learners.manage")),
        ) -> dict[str, Any]:
            return change_status(uid, body, request, ctx, "deactivated")

        @app.post("/admin/learner-accounts/{uid}/reactivate")
        def reactivate_learner(
            uid: str,
            body: StatusChangeIn,
            request: Request,
            ctx: admin_security.AdminContext = Depends(perm("learners.manage")),
        ) -> dict[str, Any]:
            return change_status(uid, body, request, ctx, "active")

        # ---- In-app notifications (stage 5) -----------------------------
        # Announcements live on this server only; there are no push messages.
        # A learner's app fetches them when it can reach the server and keeps
        # a copy for offline reading. Every send and withdrawal is audited.

        admin_select = (
            "SELECT n.*, "
            "(SELECT COUNT(*) FROM notification_deliveries d WHERE d.notification_id = n.id) "
            "AS delivered, "
            "(SELECT COUNT(*) FROM notification_deliveries d WHERE d.notification_id = n.id "
            "AND d.read_at IS NOT NULL) AS read "
            "FROM notifications n"
        )

        def send_refused(request: Request, ctx: admin_security.AdminContext,
                         body: NotificationIn, error: HTTPException) -> None:
            security.record(
                request, actor_uid=ctx.uid, actor_roles=ctx.roles, action="notification.send",
                target_type="notification", target_id=body.target_uid or "all",
                outcome="denied" if error.status_code in (403, 409) else "failure",
                detail={"status": error.status_code, "title": body.title, "refused": error.detail},
            )

        @app.post("/admin/notifications", status_code=201)
        def send_notification(
            body: NotificationIn,
            request: Request,
            response: Response,
            _limit: None = Depends(rate_limit),
            ctx: admin_security.AdminContext = Depends(perm("notifications.send")),
        ) -> dict[str, Any]:
            # Writing to one learner names that learner, so it also needs the
            # permission to see learner accounts (least privilege).
            if body.target_uid is not None and "learners.view" not in ctx.permissions:
                error = HTTPException(
                    status_code=403,
                    detail="Your role can send announcements to all learners only.",
                )
                send_refused(request, ctx, body, error)
                raise error
            try:
                with security.tx() as connection:
                    existing = connection.execute(
                        f"{admin_select} WHERE n.created_by = ? AND n.client_request_id = ?",
                        (ctx.uid, body.client_request_id),
                    ).fetchone()
                    if existing is not None:
                        same = (existing["title"], existing["body"], existing["target_uid"]) == (
                            body.title, body.body, body.target_uid,
                        )
                        if not same:
                            raise HTTPException(
                                status_code=409,
                                detail="This announcement was already sent with different text. "
                                "Reload the page and write it again.",
                            )
                        # The same request again (a retry or a double click).
                        response.status_code = 200
                        return {**_notification_row(existing, admin=True), "duplicate": True}
                    if body.target_uid is not None:
                        if body.target_uid in security.bootstrap_uids or connection.execute(
                            "SELECT 1 FROM admin_accounts WHERE uid = ?", (body.target_uid,)
                        ).fetchone():
                            raise HTTPException(
                                status_code=409,
                                detail="Announcements go to learners. This is an administrator account.",
                            )
                        target = connection.execute(
                            "SELECT status FROM learner_accounts WHERE uid = ?", (body.target_uid,)
                        ).fetchone()
                        if target is None:
                            raise HTTPException(
                                status_code=404,
                                detail="No learner account with this ID has signed in to this server.",
                            )
                        if target["status"] != "active":
                            raise HTTPException(
                                status_code=409,
                                detail="This learner account is deactivated.",
                            )
                    now = datetime.now(timezone.utc)
                    created_at = _iso(now)
                    expires_at = _iso(now + timedelta(days=body.expires_in_days))
                    notification_id = connection.execute(
                        "INSERT INTO notifications(client_request_id, title, body, target_uid, "
                        "created_by, created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
                        (body.client_request_id, body.title, body.body, body.target_uid,
                         ctx.uid, created_at, expires_at),
                    ).lastrowid
                    security.audit(
                        connection, request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                        action="notification.send", target_type="notification",
                        target_id=str(notification_id),
                        detail={
                            "title": body.title,
                            "body_length": len(body.body),
                            "audience": body.target_uid or "all learners",
                            "expires_at": expires_at,
                        },
                    )
                    row = connection.execute(
                        f"{admin_select} WHERE n.id = ?", (notification_id,)
                    ).fetchone()
            except HTTPException as error:
                send_refused(request, ctx, body, error)
                raise
            return {**_notification_row(row, admin=True), "duplicate": False}

        @app.get("/admin/notifications")
        def list_notifications(
            _ctx: admin_security.AdminContext = Depends(perm("notifications.send")),
        ) -> list[dict[str, Any]]:
            with security.read() as connection:
                rows = connection.execute(
                    f"{admin_select} ORDER BY n.created_at DESC, n.id DESC LIMIT 200"
                ).fetchall()
            return [_notification_row(r, admin=True) for r in rows]

        @app.post("/admin/notifications/{notification_id}/withdraw")
        def withdraw_notification(
            notification_id: int,
            request: Request,
            ctx: admin_security.AdminContext = Depends(perm("notifications.send")),
        ) -> dict[str, Any]:
            with security.tx() as connection:
                row = connection.execute(
                    "SELECT * FROM notifications WHERE id = ?", (notification_id,)
                ).fetchone()
                if row is None:
                    raise HTTPException(status_code=404, detail="This announcement does not exist.")
                changed = row["withdrawn_at"] is None
                if changed:
                    connection.execute(
                        "UPDATE notifications SET withdrawn_at = ?, withdrawn_by = ? WHERE id = ?",
                        (_iso(), ctx.uid, notification_id),
                    )
                    security.audit(
                        connection, request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                        action="notification.withdraw", target_type="notification",
                        target_id=str(notification_id),
                        detail={"title": row["title"], "sent_by": row["created_by"]},
                    )
                updated = connection.execute(
                    f"{admin_select} WHERE n.id = ?", (notification_id,)
                ).fetchone()
            return {**_notification_row(updated, admin=True), "changed": changed}

        @app.get("/notifications")
        def learner_notifications(
            request: Request,
            _limit: None = Depends(rate_limit),
            uid: str = Depends(active_uid),
        ) -> list[dict[str, Any]]:
            """The signed-in learner's current announcements: sent to everyone
            or to this account, not withdrawn, not expired. Fetching them
            records the delivery. The uid comes from the verified token only."""
            claims = getattr(request.state, "firebase_claims", None) or {}
            email = claims.get("email") if isinstance(claims.get("email"), str) else None
            now = _iso()
            with security.tx() as connection:
                connection.execute(
                    "INSERT INTO learner_accounts(uid, email, first_seen_at) VALUES (?, ?, ?) "
                    "ON CONFLICT(uid) DO NOTHING",
                    (uid, email, now),
                )
                visible = connection.execute(
                    "SELECT id FROM notifications WHERE withdrawn_at IS NULL "
                    "AND (expires_at IS NULL OR expires_at > ?) "
                    "AND (target_uid IS NULL OR target_uid = ?) "
                    "ORDER BY created_at DESC, id DESC LIMIT ?",
                    (now, uid, NOTIFICATION_LIST_MAX),
                ).fetchall()
                connection.executemany(
                    "INSERT OR IGNORE INTO notification_deliveries(notification_id, uid, delivered_at) "
                    "VALUES (?, ?, ?)",
                    [(r["id"], uid, now) for r in visible],
                )
                rows = connection.execute(
                    "SELECT n.*, d.read_at FROM notifications n "
                    "JOIN notification_deliveries d ON d.notification_id = n.id AND d.uid = ? "
                    f"WHERE n.id IN ({', '.join('?' for _ in visible) or 'NULL'}) "
                    "ORDER BY n.created_at DESC, n.id DESC",
                    (uid, *[r["id"] for r in visible]),
                ).fetchall()
            return [_notification_row(r, admin=False) for r in rows]

        @app.post("/notifications/{notification_id}/read")
        def mark_notification_read(
            notification_id: int,
            _limit: None = Depends(rate_limit),
            uid: str = Depends(active_uid),
        ) -> dict[str, bool]:
            with security.tx() as connection:
                delivery = connection.execute(
                    "SELECT read_at FROM notification_deliveries WHERE notification_id = ? AND uid = ?",
                    (notification_id, uid),
                ).fetchone()
                # Only announcements delivered to this account can be marked,
                # so one learner cannot touch another's records.
                if delivery is None:
                    raise HTTPException(status_code=404, detail="This announcement does not exist.")
                changed = delivery["read_at"] is None
                if changed:
                    connection.execute(
                        "UPDATE notification_deliveries SET read_at = ? "
                        "WHERE notification_id = ? AND uid = ? AND read_at IS NULL",
                        (_iso(), notification_id, uid),
                    )
            return {"read": True, "changed": changed}

        # ---- Security reports and activity review (stage 6) --------------
        # Learners report suspected incidents from the app (queued offline,
        # sent once). Administrators with incidents.view read them and with
        # incidents.manage move them through open -> reviewing -> closed.
        # Reports are closed, never deleted (trigger).

        app.add_middleware(RefusalRecorder, learners=self)

        report_select = (
            "SELECT r.*, a.email AS reporter_email FROM security_reports r "
            "LEFT JOIN learner_accounts a ON a.uid = r.reporter_uid"
        )

        @app.post("/security-reports", status_code=201)
        def send_security_report(
            body: SecurityReportIn,
            request: Request,
            response: Response,
            _limit: None = Depends(rate_limit),
            uid: str = Depends(active_uid),
        ) -> dict[str, Any]:
            """Stores a learner's report. The reporter is the token's account,
            never a field of the request. The same report ID again returns the
            stored report (a resend from the offline queue)."""
            claims = getattr(request.state, "firebase_claims", None) or {}
            email = claims.get("email") if isinstance(claims.get("email"), str) else None
            now = datetime.now(timezone.utc)
            with security.tx() as connection:
                connection.execute(
                    "INSERT INTO learner_accounts(uid, email, first_seen_at) VALUES (?, ?, ?) "
                    "ON CONFLICT(uid) DO UPDATE SET email = COALESCE(excluded.email, email)",
                    (uid, email, _iso(now)),
                )
                existing = connection.execute(
                    f"{report_select} WHERE r.reporter_uid = ? AND r.client_report_id = ?",
                    (uid, body.client_report_id),
                ).fetchone()
                if existing is not None:
                    if (existing["category"], existing["description"]) != (
                        body.category, body.description,
                    ):
                        raise HTTPException(
                            status_code=409,
                            detail="This report was already sent with different text.",
                        )
                    response.status_code = 200
                    return {**_report_row(existing, admin=False), "duplicate": True}
                recent = connection.execute(
                    "SELECT COUNT(*) FROM security_reports WHERE reporter_uid = ? AND created_at > ?",
                    (uid, _iso(now - timedelta(hours=24))),
                ).fetchone()[0]
                if recent >= REPORTS_PER_DAY_MAX:
                    raise HTTPException(
                        status_code=429,
                        detail="You have sent several reports today. Tell your teacher directly "
                        "if this is urgent.",
                        headers={"Retry-After": "3600"},
                    )
                report_id = connection.execute(
                    "INSERT INTO security_reports(reporter_uid, client_report_id, category, "
                    "description, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)",
                    (uid, body.client_report_id, body.category, body.description,
                     _iso(now), _iso(now)),
                ).lastrowid
                row = connection.execute(
                    f"{report_select} WHERE r.id = ?", (report_id,)
                ).fetchone()
            return {**_report_row(row, admin=False), "duplicate": False}

        @app.get("/security-reports")
        def my_security_reports(
            _limit: None = Depends(rate_limit),
            uid: str = Depends(active_uid),
        ) -> list[dict[str, Any]]:
            """The signed-in learner's own reports and their status only."""
            with security.read() as connection:
                rows = connection.execute(
                    f"{report_select} WHERE r.reporter_uid = ? ORDER BY r.created_at DESC LIMIT 50",
                    (uid,),
                ).fetchall()
            return [_report_row(r, admin=False) for r in rows]

        @app.get("/admin/security-reports")
        def list_security_reports(
            status: Literal["open", "reviewing", "closed"] | None = None,
            ctx: admin_security.AdminContext = Depends(perm("incidents.view")),
        ) -> list[dict[str, Any]]:
            sql = report_select
            params: list[Any] = []
            if status:
                sql += " WHERE r.status = ?"
                params.append(status)
            sql += " ORDER BY CASE r.status WHEN 'open' THEN 0 WHEN 'reviewing' THEN 1 ELSE 2 END, " \
                   "r.created_at DESC LIMIT 500"
            with security.read() as connection:
                rows = connection.execute(sql, params).fetchall()
            # Who reported is learner information: shown only to roles that
            # may see learner accounts (least privilege).
            show = "learners.view" in ctx.permissions
            return [_report_row(r, admin=True, show_reporter=show) for r in rows]

        @app.post("/admin/security-reports/{report_id}")
        def review_security_report(
            report_id: int,
            body: ReportReviewIn,
            request: Request,
            ctx: admin_security.AdminContext = Depends(perm("incidents.manage")),
        ) -> dict[str, Any]:
            try:
                with security.tx() as connection:
                    row = connection.execute(
                        f"{report_select} WHERE r.id = ?", (report_id,)
                    ).fetchone()
                    if row is None:
                        raise HTTPException(status_code=404, detail="This report does not exist.")
                    if row["version"] != body.expected_version:
                        raise HTTPException(
                            status_code=409,
                            detail="Someone else changed this report. Reload and try again.",
                        )
                    if body.status == "closed" and not (body.resolution_note or row["resolution_note"]):
                        raise HTTPException(
                            status_code=422,
                            detail="Write what was done before closing the report.",
                        )
                    note = body.resolution_note if body.resolution_note is not None else row["resolution_note"]
                    connection.execute(
                        "UPDATE security_reports SET status = ?, resolution_note = ?, handled_by = ?, "
                        "updated_at = ?, version = version + 1 WHERE id = ?",
                        (body.status, note, ctx.uid, _iso(), report_id),
                    )
                    security.audit(
                        connection, request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                        action="incident.update", target_type="security_report",
                        target_id=str(report_id),
                        detail={
                            "status_before": row["status"],
                            "status_after": body.status,
                            "category": row["category"],
                            "note_changed": note != row["resolution_note"],
                        },
                    )
                    updated = connection.execute(
                        f"{report_select} WHERE r.id = ?", (report_id,)
                    ).fetchone()
            except HTTPException as error:
                if error.status_code != 404:
                    security.record(
                        request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                        action="incident.update", target_type="security_report",
                        target_id=str(report_id),
                        outcome="denied" if error.status_code in (403, 409) else "failure",
                        detail={"status": error.status_code, "refused": error.detail},
                    )
                raise
            return _report_row(updated, admin=True,
                               show_reporter="learners.view" in ctx.permissions)

        @app.get("/admin/security/learner-activity")
        def learner_activity(
            _ctx: admin_security.AdminContext = Depends(perm("security.view")),
        ) -> dict[str, Any]:
            """Learner sign-ins, refused requests and suspicious-activity
            flags for the Security Center."""
            now = datetime.now(timezone.utc)
            since = _iso(now - timedelta(hours=FLAG_WINDOW_HOURS))
            with security.read() as connection:
                def count(sql: str, *params: Any) -> int:
                    return connection.execute(sql, params).fetchone()[0]

                sign_ins = connection.execute(
                    "SELECT e.uid, a.email, e.kind, e.recorded_at, e.ip, e.user_agent "
                    "FROM learner_sign_in_events e LEFT JOIN learner_accounts a ON a.uid = e.uid "
                    "ORDER BY e.recorded_at DESC, e.id DESC LIMIT ?",
                    (ACTIVITY_LIST_MAX,),
                ).fetchall()
                refused = connection.execute(
                    "SELECT kind, uid, ip, path, recorded_at FROM learner_security_events "
                    "ORDER BY recorded_at DESC, id DESC LIMIT ?",
                    (ACTIVITY_LIST_MAX,),
                ).fetchall()
                return {
                    "window_hours": FLAG_WINDOW_HOURS,
                    "last_24h": {
                        "sign_ins": count(
                            "SELECT COUNT(*) FROM learner_sign_in_events "
                            "WHERE kind = 'sign_in' AND recorded_at > ?", since),
                        "sign_outs": count(
                            "SELECT COUNT(*) FROM learner_sign_in_events "
                            "WHERE kind = 'sign_out' AND recorded_at > ?", since),
                        "refused": count(
                            "SELECT COUNT(*) FROM learner_security_events WHERE recorded_at > ?",
                            since),
                    },
                    "open_reports": count(
                        "SELECT COUNT(*) FROM security_reports WHERE status != 'closed'"),
                    "flags": suspicious_flags(connection, now),
                    "sign_ins": [dict(r) for r in sign_ins],
                    "refused": [dict(r) for r in refused],
                }
