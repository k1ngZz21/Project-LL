"""Administrator RBAC, sessions, audit log and security settings.

Used by the admin interface of the LearnLite app (the web build of
`mobile/`, code in `mobile/lib/admin`). The student interface never calls
these routes.

Who is an administrator
    * Every UID in FIREBASE_ADMIN_UIDS is a SUPER_ADMIN. This bootstrap list is
      read from the environment on every request; it cannot be changed through
      the API, and removing a UID from it ends that account's access at once.
    * Other administrators are added by an administrator with the
      ``admins.manage`` permission and get one or more roles. Nobody becomes an
      administrator by registering, and there are no admin passwords: sign-in
      is always the shared Firebase account (verified email required).

Authorization is deny-by-default: every admin route names one permission from
PERMISSIONS, and an account gets only the permissions of its roles. Roles and
permissions sent by a client are never trusted; they are loaded from SQLite.

Sessions
    After Firebase sign-in, POST /admin/sessions returns a random session
    secret (sent back in the X-Admin-Session header). Only its SHA-256 hash is
    stored. Each admin request must carry a Firebase ID token for the same UID
    and a session that is not revoked, not past its maximum age and not idle
    too long. Logout, suspension and revocation take effect on the next
    request.

Audit log
    Append-only (SQLite triggers refuse UPDATE and DELETE), with sequential
    numbers and a hash chain over a canonical JSON form of each record. With
    LEARNLITE_AUDIT_HMAC_KEY set, each link is an HMAC with a key kept outside
    the database. This makes the log tamper-evident, not tamper-proof: someone
    with write access to the database file can drop the triggers, and without
    an outside copy of the latest record, deleting the newest records cannot
    be detected.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import re
import secrets
import sqlite3
from contextlib import contextmanager
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable, Iterator

from fastapi import Depends, FastAPI, HTTPException, Request, Response
from pydantic import BaseModel, ConfigDict, Field

# ---------------------------------------------------------------------------
# Central permission and role definitions
# ---------------------------------------------------------------------------

# name -> (description, read_only)
PERMISSIONS: dict[str, tuple[str, bool]] = {
    "dashboard.view": ("See dashboard counts and learner activity", True),
    "modules.view": ("See modules and lessons", True),
    "modules.edit": ("Create and edit modules and lessons", False),
    "modules.publish": ("Publish or unpublish modules", False),
    "modules.delete": ("Delete modules", False),
    "dictionary.view": ("See dictionary entries", True),
    "dictionary.edit": ("Add and edit dictionary entries", False),
    "dictionary.verify": ("Mark entries verified or pending", False),
    "dictionary.hide": ("Hide and restore dictionary entries", False),
    "resources.upload": ("Upload audio, image and PDF resources", False),
    "admins.view": ("See administrator accounts, roles and permissions", True),
    "admins.manage": ("Add administrators, change their roles, suspend them", False),
    "roles.manage": ("Change role permissions; grant Super Admin or Admin", False),
    "sessions.view_all": ("See every administrator's sessions", True),
    "sessions.revoke": ("Revoke other administrators' sessions", False),
    "audit.view": ("Read the audit log and check its integrity", True),
    "security.view": ("Open the Security Center", True),
    "security.configure": ("Change security settings", False),
    "learners.view": ("See learners' progress reports and class reports", True),
    "learners.manage": ("Deactivate and reactivate learner accounts", False),
    "incidents.view": ("Read security reports sent by learners", True),
    "incidents.manage": ("Review and close security reports sent by learners", False),
    "notifications.send": ("Send and withdraw in-app announcements to learners", False),
}
ALL_PERMISSIONS = frozenset(PERMISSIONS)
READ_ONLY_PERMISSIONS = frozenset(p for p, (_, ro) in PERMISSIONS.items() if ro)
# Only SUPER_ADMIN may ever hold these.
CRITICAL_PERMISSIONS = frozenset({"roles.manage", "security.configure"})

# name -> (description, default permissions)
ROLES: dict[str, tuple[str, frozenset[str]]] = {
    "SUPER_ADMIN": ("Full access, including roles and security settings", ALL_PERMISSIONS),
    "ADMIN": (
        "Runs the console; cannot change roles of Super Admins or Admins",
        ALL_PERMISSIONS - CRITICAL_PERMISSIONS,
    ),
    "CONTENT_MANAGER": (
        "Creates, edits and publishes learning content",
        frozenset({
            "dashboard.view", "modules.view", "modules.edit", "modules.publish",
            "dictionary.view", "dictionary.edit", "resources.upload",
            "notifications.send",
        }),
    ),
    "MODERATOR": (
        "Reviews dictionary entries: verifies, hides and restores them",
        frozenset({
            "dashboard.view", "modules.view", "dictionary.view",
            "dictionary.verify", "dictionary.hide",
            "incidents.view", "incidents.manage",
        }),
    ),
    "ANALYST": (
        "Read-only access to content, numbers and the audit log",
        frozenset({
            "dashboard.view", "modules.view", "dictionary.view", "audit.view", "learners.view",
        }),
    ),
}
# Permissions added after the first release. A role's defaults are written
# only once, so these are granted once more to roles that list them by
# default, on servers seeded before they existed. Each is granted at most
# once per role, so a Super Admin can still remove it for good.
ADDED_PERMISSIONS = frozenset({
    "learners.view",
    "learners.manage",
    "incidents.view",
    "incidents.manage",
    "notifications.send",
})
CRITICAL_ROLES = frozenset({"SUPER_ADMIN", "ADMIN"})
READ_ONLY_ROLES = frozenset({"ANALYST"})

SESSION_HEADER = "X-Admin-Session"
# Response header that tells the app why a request was refused, where the
# status code alone is ambiguous (several kinds of 401).
ERROR_CODE_HEADER = "X-LearnLite-Error"
REAUTH_REQUIRED_CODE = "reauth_required"
REAUTH_REQUIRED = (
    "For your security, confirm your password to open the admin dashboard."
)
# Longest time since the Firebase sign-in (the token's auth_time) at which
# an admin session may start. A stolen ID token (valid for an hour) then
# cannot be turned into a 12-hour admin session unless it is minutes old.
DEFAULT_REAUTH_SECONDS = 300
REAUTH_SECONDS_LIMITS = (60, 3600)
UID_PATTERN = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
GENESIS_HASH = "0" * 64

# Validated security settings: key -> (default, minimum, maximum).
CONFIG_LIMITS: dict[str, tuple[int, int, int]] = {
    "session_idle_minutes": (60, 5, 240),
    "session_max_hours": (12, 1, 24),
}

ADMIN_SCHEMA = """
CREATE TABLE IF NOT EXISTS admin_accounts (
    uid TEXT PRIMARY KEY,
    email TEXT,
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'suspended')),
    source TEXT NOT NULL CHECK (source IN ('bootstrap', 'managed')),
    version INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    created_by TEXT,
    updated_at TEXT NOT NULL,
    last_login_at TEXT
);
CREATE TABLE IF NOT EXISTS admin_roles (
    name TEXT PRIMARY KEY,
    description TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS admin_permissions (
    name TEXT PRIMARY KEY,
    description TEXT NOT NULL,
    read_only INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS admin_role_permissions (
    role TEXT NOT NULL REFERENCES admin_roles(name) ON DELETE CASCADE,
    permission TEXT NOT NULL REFERENCES admin_permissions(name) ON DELETE CASCADE,
    PRIMARY KEY (role, permission)
);
CREATE TABLE IF NOT EXISTS admin_account_roles (
    uid TEXT NOT NULL REFERENCES admin_accounts(uid) ON DELETE CASCADE,
    role TEXT NOT NULL REFERENCES admin_roles(name),
    granted_by TEXT,
    granted_at TEXT NOT NULL,
    PRIMARY KEY (uid, role)
);
CREATE TABLE IF NOT EXISTS admin_sessions (
    public_id TEXT PRIMARY KEY,
    token_hash TEXT NOT NULL UNIQUE,
    uid TEXT NOT NULL,
    created_at TEXT NOT NULL,
    last_seen_at TEXT NOT NULL,
    expires_at TEXT NOT NULL,
    revoked_at TEXT,
    revoked_by TEXT,
    revoke_reason TEXT,
    ip TEXT,
    user_agent TEXT
);
CREATE INDEX IF NOT EXISTS idx_admin_sessions_uid ON admin_sessions(uid, revoked_at);
CREATE TABLE IF NOT EXISTS admin_audit_logs (
    seq INTEGER PRIMARY KEY,
    created_at TEXT NOT NULL,
    actor_uid TEXT,
    actor_roles TEXT NOT NULL,
    action TEXT NOT NULL,
    target_type TEXT,
    target_id TEXT,
    outcome TEXT NOT NULL CHECK (outcome IN ('success', 'failure', 'denied')),
    detail TEXT NOT NULL,
    prev_hash TEXT NOT NULL,
    hash_alg TEXT NOT NULL,
    hash TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_admin_audit_action ON admin_audit_logs(action, created_at);
CREATE TRIGGER IF NOT EXISTS admin_audit_no_update BEFORE UPDATE ON admin_audit_logs
BEGIN SELECT RAISE(ABORT, 'The audit log is append-only.'); END;
CREATE TRIGGER IF NOT EXISTS admin_audit_no_delete BEFORE DELETE ON admin_audit_logs
BEGIN SELECT RAISE(ABORT, 'The audit log is append-only.'); END;
CREATE TABLE IF NOT EXISTS admin_settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    updated_by TEXT
);
"""


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(value: datetime | None = None) -> str:
    return (value or _now()).astimezone(timezone.utc).isoformat()


def _parse(value: str) -> datetime:
    return datetime.fromisoformat(value)


def _hash_secret(secret: str) -> str:
    return hashlib.sha256(secret.encode()).hexdigest()


def role_permission_problem(role: str, permissions: set[str]) -> str | None:
    """Why [permissions] may not be given to [role], or None if allowed."""
    unknown = permissions - ALL_PERMISSIONS
    if unknown:
        return f"Unknown permissions: {', '.join(sorted(unknown))}."
    if role == "SUPER_ADMIN":
        return "Super Admin always has every permission."
    critical = permissions & CRITICAL_PERMISSIONS
    if critical:
        return f"Only Super Admin may hold {', '.join(sorted(critical))}."
    if role in READ_ONLY_ROLES and permissions - READ_ONLY_PERMISSIONS:
        return f"{role} is read-only and cannot receive write permissions."
    return None


def initialize(path: Path) -> None:
    """Adds the admin tables (never drops or rewrites existing data) and
    seeds the central role and permission catalog."""
    connection = sqlite3.connect(path, timeout=10)
    try:
        connection.execute("PRAGMA foreign_keys = ON")
        connection.executescript(ADMIN_SCHEMA)
        with connection:
            for name, (description, read_only) in PERMISSIONS.items():
                connection.execute(
                    "INSERT INTO admin_permissions(name, description, read_only) VALUES (?, ?, ?) "
                    "ON CONFLICT(name) DO UPDATE SET description = excluded.description, "
                    "read_only = excluded.read_only",
                    (name, description, int(read_only)),
                )
            for name, (description, defaults) in ROLES.items():
                connection.execute(
                    "INSERT INTO admin_roles(name, description) VALUES (?, ?) "
                    "ON CONFLICT(name) DO UPDATE SET description = excluded.description",
                    (name, description),
                )
                if name == "SUPER_ADMIN":
                    continue
                # Defaults are written once. After that the stored set is
                # authoritative, so a Super Admin's edits survive restarts.
                seeded_key = f"seeded_role:{name}"
                newly_seeded = connection.execute(
                    "SELECT 1 FROM admin_settings WHERE key = ?", (seeded_key,)
                ).fetchone() is None
                for permission in sorted(ADDED_PERMISSIONS & defaults):
                    added_key = f"seeded_permission:{name}:{permission}"
                    if connection.execute(
                        "SELECT 1 FROM admin_settings WHERE key = ?", (added_key,)
                    ).fetchone() is None:
                        connection.execute(
                            "INSERT OR IGNORE INTO admin_role_permissions(role, permission) VALUES (?, ?)",
                            (name, permission),
                        )
                        connection.execute(
                            "INSERT INTO admin_settings(key, value, updated_at, updated_by) "
                            "VALUES (?, '1', ?, 'system')",
                            (added_key, _iso()),
                        )
                if newly_seeded:
                    connection.executemany(
                        "INSERT OR IGNORE INTO admin_role_permissions(role, permission) VALUES (?, ?)",
                        [(name, p) for p in sorted(defaults)],
                    )
                    connection.execute(
                        "INSERT INTO admin_settings(key, value, updated_at, updated_by) "
                        "VALUES (?, '1', ?, 'system')",
                        (seeded_key, _iso()),
                    )
    finally:
        connection.close()


# ---------------------------------------------------------------------------
# Audit log
# ---------------------------------------------------------------------------

_SECRET_KEYS = re.compile(r"token|password|secret|authorization|session_secret|key", re.I)


def _clean(value: Any) -> Any:
    """Drops anything that looks like a credential before it is logged."""
    if isinstance(value, dict):
        return {
            str(k): _clean(v) for k, v in value.items() if not _SECRET_KEYS.search(str(k))
        }
    if isinstance(value, (list, tuple)):
        return [_clean(v) for v in value]
    if isinstance(value, str):
        return value[:500]
    return value


def _canonical(record: dict[str, Any]) -> bytes:
    return json.dumps(record, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()


def _digest(key: bytes | None, alg: str, payload: bytes) -> str:
    if alg == "hmac-sha256":
        if key is None:
            raise ValueError("no key")
        return hmac.new(key, payload, hashlib.sha256).hexdigest()
    return hashlib.sha256(payload).hexdigest()


def _record_body(row: sqlite3.Row | dict[str, Any]) -> dict[str, Any]:
    return {
        "seq": row["seq"],
        "created_at": row["created_at"],
        "actor_uid": row["actor_uid"],
        "actor_roles": json.loads(row["actor_roles"]),
        "action": row["action"],
        "target_type": row["target_type"],
        "target_id": row["target_id"],
        "outcome": row["outcome"],
        "detail": json.loads(row["detail"]),
        "prev_hash": row["prev_hash"],
        "hash_alg": row["hash_alg"],
    }


def append_audit(
    connection: sqlite3.Connection,
    key: bytes | None,
    *,
    actor_uid: str | None,
    actor_roles: Any,
    action: str,
    target_type: str | None,
    target_id: Any,
    outcome: str,
    detail: dict[str, Any] | None = None,
) -> int:
    """Appends one record. Must run inside a BEGIN IMMEDIATE transaction so
    concurrent writers cannot both link to the same previous record."""
    last = connection.execute(
        "SELECT seq, hash FROM admin_audit_logs ORDER BY seq DESC LIMIT 1"
    ).fetchone()
    row = {
        "seq": 1 if last is None else last["seq"] + 1,
        "created_at": _iso(),
        "actor_uid": actor_uid,
        "actor_roles": json.dumps(sorted(actor_roles or [])),
        "action": action,
        "target_type": target_type,
        "target_id": None if target_id is None else str(target_id),
        "outcome": outcome,
        "detail": json.dumps(_clean(detail or {}), sort_keys=True, ensure_ascii=False),
        "prev_hash": GENESIS_HASH if last is None else last["hash"],
        "hash_alg": "hmac-sha256" if key else "sha256",
    }
    digest = _digest(key, row["hash_alg"], _canonical(_record_body(row)))
    connection.execute(
        "INSERT INTO admin_audit_logs(seq, created_at, actor_uid, actor_roles, action, "
        "target_type, target_id, outcome, detail, prev_hash, hash_alg, hash) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        (
            row["seq"], row["created_at"], row["actor_uid"], row["actor_roles"], row["action"],
            row["target_type"], row["target_id"], row["outcome"], row["detail"],
            row["prev_hash"], row["hash_alg"], digest,
        ),
    )
    return row["seq"]


def verify_audit_chain(connection: sqlite3.Connection, key: bytes | None) -> dict[str, Any]:
    """Re-checks every record: numbering, links and hashes.

    Detects edited, missing (except at the newest end), duplicated and
    reordered records."""
    expected_seq, prev, checked, signed = 1, GENESIS_HASH, 0, 0
    for row in connection.execute("SELECT * FROM admin_audit_logs ORDER BY seq"):
        problem = None
        if row["seq"] != expected_seq:
            problem = f"Record {expected_seq} is missing or out of order."
        elif row["prev_hash"] != prev:
            problem = f"Record {row['seq']} does not link to the record before it."
        else:
            try:
                computed = _digest(key, row["hash_alg"], _canonical(_record_body(row)))
            except ValueError:
                return {
                    "ok": False, "checked": checked, "first_bad_seq": row["seq"],
                    "problem": "Signed records need LEARNLITE_AUDIT_HMAC_KEY to be checked.",
                    "signed_records": signed, "key_configured": key is not None,
                }
            except (json.JSONDecodeError, TypeError):
                computed = None
            if computed is None or not hmac.compare_digest(computed, row["hash"]):
                problem = f"Record {row['seq']} was changed after it was written."
        if problem:
            return {
                "ok": False, "checked": checked, "first_bad_seq": row["seq"], "problem": problem,
                "signed_records": signed, "key_configured": key is not None,
            }
        signed += row["hash_alg"] == "hmac-sha256"
        prev, expected_seq, checked = row["hash"], expected_seq + 1, checked + 1
    return {
        "ok": True, "checked": checked, "first_bad_seq": None, "problem": None,
        "signed_records": signed, "key_configured": key is not None,
    }


# ---------------------------------------------------------------------------
# Request models
# ---------------------------------------------------------------------------


class _Strict(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class SessionStart(_Strict):
    # The session this page started before a reload. Ended when the new one
    # starts, but only if it belongs to the same account: the id alone is
    # not a credential.
    replaces: str | None = Field(default=None, pattern="^[0-9a-f]{24}$")


class AdminCreate(_Strict):
    uid: str = Field(min_length=1, max_length=128)
    email: str | None = Field(default=None, max_length=254)
    roles: list[str] = Field(min_length=1, max_length=len(ROLES))


class AdminUpdate(_Strict):
    expected_version: int = Field(ge=1)
    roles: list[str] | None = Field(default=None, min_length=1, max_length=len(ROLES))
    status: str | None = Field(default=None, pattern="^(active|suspended)$")


class RolePermissionsUpdate(_Strict):
    permissions: list[str] = Field(max_length=len(PERMISSIONS))


class SecurityConfigUpdate(_Strict):
    session_idle_minutes: int
    session_max_hours: int


# ---------------------------------------------------------------------------
# Runtime
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class AdminContext:
    uid: str
    email: str | None
    roles: frozenset[str]
    permissions: frozenset[str]
    session_id: str
    bootstrap: bool


SESSION_ENDED = "Your admin session has ended. Sign in again."


class AdminSecurity:
    def __init__(
        self,
        *,
        database_path: Path,
        bootstrap_uids: frozenset[str],
        audit_key: str | None,
        connect: Callable[[Path], sqlite3.Connection],
        reauth_seconds: int = DEFAULT_REAUTH_SECONDS,
    ) -> None:
        low, high = REAUTH_SECONDS_LIMITS
        self.reauth_seconds = min(max(int(reauth_seconds), low), high)
        self.path = database_path
        self.bootstrap_uids = bootstrap_uids
        self.key = audit_key.encode() if audit_key else None
        self._connect = connect

    # -- database helpers -------------------------------------------------

    @contextmanager
    def tx(self) -> Iterator[sqlite3.Connection]:
        """One write transaction, taken immediately so security changes and
        their audit record commit together or not at all."""
        connection = self._connect(self.path)
        connection.isolation_level = None
        try:
            connection.execute("BEGIN IMMEDIATE")
            try:
                yield connection
            except BaseException:
                connection.execute("ROLLBACK")
                raise
            connection.execute("COMMIT")
        finally:
            connection.close()

    @contextmanager
    def read(self) -> Iterator[sqlite3.Connection]:
        connection = self._connect(self.path)
        try:
            yield connection
        finally:
            connection.close()

    def config(self, connection: sqlite3.Connection) -> dict[str, int]:
        values = {k: d for k, (d, _, _) in CONFIG_LIMITS.items()}
        for row in connection.execute(
            "SELECT key, value FROM admin_settings WHERE key IN (%s)"
            % ",".join("?" * len(CONFIG_LIMITS)),
            tuple(CONFIG_LIMITS),
        ):
            low, high = CONFIG_LIMITS[row["key"]][1:]
            try:
                values[row["key"]] = min(max(int(row["value"]), low), high)
            except ValueError:
                pass
        return values

    # -- identity -----------------------------------------------------------

    def resolve(self, connection: sqlite3.Connection, uid: str) -> tuple[sqlite3.Row | None, frozenset[str], str]:
        """Account row, effective roles and the reason when there are none."""
        account = connection.execute(
            "SELECT * FROM admin_accounts WHERE uid = ?", (uid,)
        ).fetchone()
        if uid in self.bootstrap_uids:
            return account, frozenset({"SUPER_ADMIN"}), ""
        if account is None or account["source"] == "bootstrap":
            return account, frozenset(), "not_admin"
        if account["status"] != "active":
            return account, frozenset(), "suspended"
        roles = frozenset(
            r["role"]
            for r in connection.execute("SELECT role FROM admin_account_roles WHERE uid = ?", (uid,))
            if r["role"] in ROLES
        )
        return account, roles, "" if roles else "not_admin"

    def permissions_for(self, connection: sqlite3.Connection, roles: frozenset[str]) -> frozenset[str]:
        if "SUPER_ADMIN" in roles:
            return ALL_PERMISSIONS
        granted: set[str] = set()
        for role in roles:
            stored = {
                r["permission"]
                for r in connection.execute(
                    "SELECT permission FROM admin_role_permissions WHERE role = ?", (role,)
                )
            } & ALL_PERMISSIONS
            # Defense in depth: even a hand-edited table cannot give a
            # non-Super role critical permissions, or ANALYST write access.
            stored -= CRITICAL_PERMISSIONS
            if role in READ_ONLY_ROLES:
                stored &= READ_ONLY_PERMISSIONS
            granted |= stored
        return frozenset(granted)

    def active_super_admins(self, connection: sqlite3.Connection) -> set[str]:
        managed = {
            r["uid"]
            for r in connection.execute(
                "SELECT a.uid FROM admin_accounts a JOIN admin_account_roles r ON r.uid = a.uid "
                "WHERE r.role = 'SUPER_ADMIN' AND a.status = 'active' AND a.source = 'managed'"
            )
        }
        return managed | set(self.bootstrap_uids)

    # -- audit --------------------------------------------------------------

    @staticmethod
    def _meta(request: Request | None) -> dict[str, Any]:
        if request is None:
            return {}
        return {
            "ip": request.client.host if request.client else None,
            "user_agent": (request.headers.get("user-agent") or "")[:200],
            "method": request.method,
            "path": request.url.path,
        }

    def audit(
        self,
        connection: sqlite3.Connection,
        request: Request | None,
        *,
        actor_uid: str | None,
        actor_roles: Any,
        action: str,
        target_type: str | None = None,
        target_id: Any = None,
        outcome: str = "success",
        detail: dict[str, Any] | None = None,
    ) -> None:
        append_audit(
            connection, self.key,
            actor_uid=actor_uid, actor_roles=actor_roles, action=action,
            target_type=target_type, target_id=target_id, outcome=outcome,
            detail={**(detail or {}), "request": self._meta(request)},
        )

    def record(self, request: Request | None, **kwargs: Any) -> None:
        """Writes one audit record in its own transaction."""
        with self.tx() as connection:
            self.audit(connection, request, **kwargs)

    @contextmanager
    def audited(
        self,
        ctx: AdminContext,
        request: Request,
        action: str,
        target_type: str,
        target_id: Any = None,
        detail: dict[str, Any] | None = None,
    ) -> Iterator[dict[str, Any]]:
        """Records success or failure of a content change made inside the block.
        The block may set holder["target_id"] / holder["detail"]."""
        holder: dict[str, Any] = {"target_id": target_id, "detail": dict(detail or {})}
        try:
            yield holder
        except HTTPException as error:
            self.record(
                request, actor_uid=ctx.uid, actor_roles=ctx.roles, action=action,
                target_type=target_type, target_id=holder["target_id"], outcome="failure",
                detail={**holder["detail"], "status": error.status_code},
            )
            raise
        except Exception:
            self.record(
                request, actor_uid=ctx.uid, actor_roles=ctx.roles, action=action,
                target_type=target_type, target_id=holder["target_id"], outcome="failure",
                detail={**holder["detail"], "status": 500},
            )
            raise
        self.record(
            request, actor_uid=ctx.uid, actor_roles=ctx.roles, action=action,
            target_type=target_type, target_id=holder["target_id"], detail=holder["detail"],
        )

    # -- dependencies ---------------------------------------------------------

    def context_dependency(self, current_uid: Callable[..., str]) -> Callable[..., AdminContext]:
        def admin_context(request: Request, uid: str = Depends(current_uid)) -> AdminContext:
            claims = getattr(request.state, "firebase_claims", None) or {}
            with self.read() as connection:
                account, roles, reason = self.resolve(connection, uid)
                permissions = self.permissions_for(connection, roles)
            if not roles:
                self.record(
                    request, actor_uid=uid, actor_roles=[], action="access.denied",
                    target_type="route", target_id=request.url.path, outcome="denied",
                    detail={"reason": reason},
                )
                raise HTTPException(
                    status_code=403,
                    detail="This administrator account is suspended."
                    if reason == "suspended" else "Administrator access is required.",
                )
            secret = request.headers.get(SESSION_HEADER, "")
            if not secret:
                raise HTTPException(status_code=401, detail=SESSION_ENDED)
            problem, session_id = self._touch_session(request, uid, roles, secret)
            if problem:
                raise HTTPException(status_code=401, detail=SESSION_ENDED)
            return AdminContext(
                uid=uid,
                email=claims.get("email") or (account["email"] if account else None),
                roles=roles,
                permissions=permissions,
                session_id=session_id,
                bootstrap=uid in self.bootstrap_uids,
            )

        return admin_context

    def _touch_session(
        self, request: Request, uid: str, roles: frozenset[str], secret: str
    ) -> tuple[str | None, str]:
        now = _now()
        with self.tx() as connection:
            row = connection.execute(
                "SELECT * FROM admin_sessions WHERE token_hash = ?", (_hash_secret(secret),)
            ).fetchone()
            cfg = self.config(connection)
            problem = None
            if row is None:
                problem = "unknown"
            elif row["revoked_at"] is not None:
                problem = "revoked"
            elif row["uid"] != uid:
                problem = "uid_mismatch"
            elif now >= _parse(row["expires_at"]):
                problem = "expired"
            elif now - _parse(row["last_seen_at"]) > timedelta(minutes=cfg["session_idle_minutes"]):
                problem = "idle"
            if problem:
                if row is not None and row["revoked_at"] is None:
                    # A session presented with someone else's token is treated
                    # as stolen; expired and idle sessions are closed for good.
                    connection.execute(
                        "UPDATE admin_sessions SET revoked_at = ?, revoked_by = 'system', "
                        "revoke_reason = ? WHERE public_id = ?",
                        (_iso(now), problem, row["public_id"]),
                    )
                self.audit(
                    connection, request, actor_uid=uid, actor_roles=roles,
                    action="session.rejected", target_type="session",
                    target_id=row["public_id"] if row is not None else None,
                    outcome="denied", detail={"reason": problem},
                )
                return problem, ""
            connection.execute(
                "UPDATE admin_sessions SET last_seen_at = ? WHERE public_id = ?",
                (_iso(now), row["public_id"]),
            )
            return None, row["public_id"]

    def _recent_sign_in(self, claims: dict[str, Any], now: datetime) -> bool:
        """True when the Firebase sign-in behind the token (auth_time, which
        Google signs) happened within reauth_seconds. A missing or malformed
        claim counts as old. A little clock skew into the future is allowed."""
        auth_time = claims.get("auth_time")
        if isinstance(auth_time, bool) or not isinstance(auth_time, (int, float)):
            return False
        age = now.timestamp() - float(auth_time)
        return -300 <= age <= self.reauth_seconds

    def require(self, context: Callable[..., AdminContext], permission: str) -> Callable[..., AdminContext]:
        if permission not in ALL_PERMISSIONS:
            raise ValueError(f"Unknown permission {permission}")

        def dependency(request: Request, ctx: AdminContext = Depends(context)) -> AdminContext:
            self.demand(ctx, request, permission)
            return ctx

        return dependency

    def demand(self, ctx: AdminContext, request: Request, *permissions: str) -> None:
        missing = [p for p in permissions if p not in ctx.permissions]
        if missing:
            self.record(
                request, actor_uid=ctx.uid, actor_roles=ctx.roles, action="permission.denied",
                target_type="permission", target_id=",".join(missing), outcome="denied",
            )
            raise HTTPException(status_code=403, detail="Your role does not allow this action.")

    # -- helpers for routes ---------------------------------------------------

    def _session_view(self, row: sqlite3.Row, ctx: AdminContext, now: datetime, idle: int) -> dict[str, Any]:
        active = (
            row["revoked_at"] is None
            and now < _parse(row["expires_at"])
            and now - _parse(row["last_seen_at"]) <= timedelta(minutes=idle)
        )
        return {
            "id": row["public_id"],
            "uid": row["uid"],
            "email": row["email"] if "email" in row.keys() else None,
            "created_at": row["created_at"],
            "last_seen_at": row["last_seen_at"],
            "expires_at": row["expires_at"],
            "revoked_at": row["revoked_at"],
            "revoke_reason": row["revoke_reason"],
            "ip": row["ip"],
            "user_agent": row["user_agent"],
            "active": active,
            "current": row["public_id"] == ctx.session_id,
        }

    def _account_roles(self, connection: sqlite3.Connection, uid: str) -> set[str]:
        if uid in self.bootstrap_uids:
            return {"SUPER_ADMIN"}
        return {
            r["role"]
            for r in connection.execute("SELECT role FROM admin_account_roles WHERE uid = ?", (uid,))
        }

    def _guard_target(self, ctx: AdminContext, target_roles: set[str], verb: str) -> None:
        if target_roles & CRITICAL_ROLES and "roles.manage" not in ctx.permissions:
            raise HTTPException(
                status_code=403,
                detail=f"Only a Super Admin can {verb} Super Admin or Admin accounts.",
            )

    def _revoke_all(
        self, connection: sqlite3.Connection, uid: str, by: str, reason: str
    ) -> int:
        return connection.execute(
            "UPDATE admin_sessions SET revoked_at = ?, revoked_by = ?, revoke_reason = ? "
            "WHERE uid = ? AND revoked_at IS NULL",
            (_iso(), by, reason, uid),
        ).rowcount

    # -- routes ---------------------------------------------------------------

    def install(self, app: FastAPI, current_uid: Callable[..., str]) -> Callable[..., AdminContext]:
        context = self.context_dependency(current_uid)
        perm = lambda name: self.require(context, name)  # noqa: E731

        @app.get("/auth/role")
        def account_role(uid: str = Depends(current_uid)) -> dict[str, Any]:
            """Role detection after the shared sign-in. Any verified Firebase
            account may ask (learners get no roles). Read-only: it starts no
            admin session and writes nothing, so learners signing in leave no
            audit noise. The roles come from this server's registry only."""
            with self.read() as connection:
                _, roles, reason = self.resolve(connection, uid)
                permissions = self.permissions_for(connection, roles)
            if roles:
                status = "active"
            elif reason == "suspended":
                status = "suspended"
            else:
                status = "learner"
            return {
                "uid": uid,
                "is_admin": bool(roles),
                "status": status,
                "roles": sorted(roles),
                "permissions": sorted(permissions),
            }

        @app.post("/admin/sessions", status_code=201)
        def start_session(
            request: Request,
            body: SessionStart | None = None,
            uid: str = Depends(current_uid),
        ) -> dict[str, Any]:
            claims = getattr(request.state, "firebase_claims", None) or {}
            email = claims.get("email")
            now = _now()
            if not self._recent_sign_in(claims, now):
                self.record(
                    request, actor_uid=uid, actor_roles=[], action="session.denied",
                    target_type="admin", target_id=uid, outcome="denied",
                    detail={"reason": "stale_sign_in"},
                )
                raise HTTPException(
                    status_code=401,
                    detail=REAUTH_REQUIRED,
                    headers={ERROR_CODE_HEADER: REAUTH_REQUIRED_CODE},
                )
            secret = secrets.token_urlsafe(32)
            public_id = secrets.token_hex(12)
            with self.tx() as connection:
                if uid in self.bootstrap_uids:
                    connection.execute(
                        "INSERT INTO admin_accounts(uid, email, status, source, created_at, "
                        "created_by, updated_at) VALUES (?, ?, 'active', 'bootstrap', ?, "
                        "'FIREBASE_ADMIN_UIDS', ?) ON CONFLICT(uid) DO UPDATE SET "
                        "source = 'bootstrap', status = 'active'",
                        (uid, email, _iso(now), _iso(now)),
                    )
                account, roles, reason = self.resolve(connection, uid)
                if not roles:
                    self.audit(
                        connection, request, actor_uid=uid, actor_roles=[],
                        action="session.denied", target_type="admin", target_id=uid,
                        outcome="denied", detail={"reason": reason},
                    )
                else:
                    cfg = self.config(connection)
                    expires = now + timedelta(hours=cfg["session_max_hours"])
                    connection.execute(
                        "INSERT INTO admin_sessions(public_id, token_hash, uid, created_at, "
                        "last_seen_at, expires_at, ip, user_agent) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                        (
                            public_id, _hash_secret(secret), uid, _iso(now), _iso(now),
                            _iso(expires), request.client.host if request.client else None,
                            (request.headers.get("user-agent") or "")[:200],
                        ),
                    )
                    connection.execute(
                        "UPDATE admin_accounts SET last_login_at = ?, email = COALESCE(?, email) "
                        "WHERE uid = ?",
                        (_iso(now), email, uid),
                    )
                    self.audit(
                        connection, request, actor_uid=uid, actor_roles=roles,
                        action="session.start", target_type="session", target_id=public_id,
                    )
                    replaced = body.replaces if body else None
                    if replaced and replaced != public_id:
                        ended = connection.execute(
                            "UPDATE admin_sessions SET revoked_at = ?, revoked_by = ?, "
                            "revoke_reason = 'replaced' "
                            "WHERE public_id = ? AND uid = ? AND revoked_at IS NULL",
                            (_iso(now), uid, replaced, uid),
                        ).rowcount
                        if ended:
                            self.audit(
                                connection, request, actor_uid=uid, actor_roles=roles,
                                action="session.replace", target_type="session",
                                target_id=replaced, detail={"by": public_id},
                            )
                    permissions = self.permissions_for(connection, roles)
            if not roles:
                raise HTTPException(
                    status_code=403,
                    detail="This administrator account is suspended."
                    if reason == "suspended" else "Administrator access is required.",
                )
            return {
                "session": secret,
                "session_id": public_id,
                "expires_at": _iso(expires),
                "idle_timeout_minutes": cfg["session_idle_minutes"],
                "admin": {
                    "uid": uid, "email": email, "roles": sorted(roles),
                    "permissions": sorted(permissions), "bootstrap": uid in self.bootstrap_uids,
                },
            }

        @app.get("/admin/session")
        def who_am_i(ctx: AdminContext = Depends(context)) -> dict[str, Any]:
            return {
                "is_admin": True, "uid": ctx.uid, "email": ctx.email,
                "roles": sorted(ctx.roles), "permissions": sorted(ctx.permissions),
                "session_id": ctx.session_id, "bootstrap": ctx.bootstrap,
            }

        @app.delete("/admin/sessions/current", status_code=204)
        def logout(request: Request, ctx: AdminContext = Depends(context)) -> Response:
            with self.tx() as connection:
                connection.execute(
                    "UPDATE admin_sessions SET revoked_at = ?, revoked_by = ?, revoke_reason = 'logout' "
                    "WHERE public_id = ? AND revoked_at IS NULL",
                    (_iso(), ctx.uid, ctx.session_id),
                )
                self.audit(
                    connection, request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                    action="session.logout", target_type="session", target_id=ctx.session_id,
                )
            return Response(status_code=204)

        @app.get("/admin/sessions")
        def list_sessions(
            request: Request, scope: str = "mine", ctx: AdminContext = Depends(context)
        ) -> list[dict[str, Any]]:
            if scope not in {"mine", "all"}:
                raise HTTPException(status_code=422, detail="scope must be mine or all.")
            if scope == "all":
                self.demand(ctx, request, "sessions.view_all")
            with self.read() as connection:
                cfg = self.config(connection)
                sql = (
                    "SELECT s.*, a.email FROM admin_sessions s "
                    "LEFT JOIN admin_accounts a ON a.uid = s.uid "
                )
                params: tuple[Any, ...] = ()
                if scope == "mine":
                    sql += "WHERE s.uid = ? "
                    params = (ctx.uid,)
                sql += "ORDER BY (s.revoked_at IS NULL) DESC, s.last_seen_at DESC LIMIT 200"
                now = _now()
                return [
                    self._session_view(r, ctx, now, cfg["session_idle_minutes"])
                    for r in connection.execute(sql, params)
                ]

        @app.post("/admin/sessions/{session_id}/revoke")
        def revoke_session(
            session_id: str, request: Request, ctx: AdminContext = Depends(context)
        ) -> dict[str, Any]:
            with self.read() as connection:
                row = connection.execute(
                    "SELECT uid FROM admin_sessions WHERE public_id = ?", (session_id,)
                ).fetchone()
                target_roles = self._account_roles(connection, row["uid"]) if row else set()
            if row is None:
                raise HTTPException(status_code=404, detail="Session not found.")
            if row["uid"] != ctx.uid:
                self.demand(ctx, request, "sessions.revoke")
                self._guard_target(ctx, target_roles, "revoke sessions of")
            with self.tx() as connection:
                changed = connection.execute(
                    "UPDATE admin_sessions SET revoked_at = ?, revoked_by = ?, revoke_reason = 'revoked' "
                    "WHERE public_id = ? AND revoked_at IS NULL",
                    (_iso(), ctx.uid, session_id),
                ).rowcount
                self.audit(
                    connection, request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                    action="session.revoke", target_type="session", target_id=session_id,
                    detail={"owner": row["uid"], "already_ended": not changed},
                )
            return {"revoked": bool(changed)}

        @app.get("/admin/admins")
        def list_admins(ctx: AdminContext = Depends(perm("admins.view"))) -> list[dict[str, Any]]:
            with self.read() as connection:
                now = _iso()
                accounts = {
                    r["uid"]: dict(r) for r in connection.execute("SELECT * FROM admin_accounts")
                }
                for uid in self.bootstrap_uids:
                    accounts.setdefault(uid, {
                        "uid": uid, "email": None, "status": "active", "source": "bootstrap",
                        "version": 1, "created_at": None, "created_by": "FIREBASE_ADMIN_UIDS",
                        "updated_at": None, "last_login_at": None,
                    })
                result = []
                for uid, a in accounts.items():
                    in_env = uid in self.bootstrap_uids
                    if a["source"] == "bootstrap" and not in_env:
                        status = "removed"
                    else:
                        status = a["status"]
                    active_sessions = connection.execute(
                        "SELECT COUNT(*) FROM admin_sessions WHERE uid = ? AND revoked_at IS NULL "
                        "AND expires_at > ?",
                        (uid, now),
                    ).fetchone()[0]
                    result.append({
                        "uid": uid, "email": a["email"], "status": status, "source": a["source"],
                        "roles": sorted(self._account_roles(connection, uid)) if status != "removed" else [],
                        "version": a["version"], "created_at": a["created_at"],
                        "created_by": a["created_by"], "last_login_at": a["last_login_at"],
                        "active_sessions": active_sessions, "is_you": uid == ctx.uid,
                    })
                result.sort(key=lambda a: (a["source"] != "bootstrap", (a["email"] or a["uid"]).lower()))
                return result

        @app.post("/admin/admins", status_code=201)
        def create_admin(
            body: AdminCreate, request: Request, ctx: AdminContext = Depends(perm("admins.manage"))
        ) -> dict[str, Any]:
            roles = set(body.roles)
            if not UID_PATTERN.fullmatch(body.uid):
                raise HTTPException(status_code=422, detail="Enter the account's Firebase UID.")
            if roles - set(ROLES):
                raise HTTPException(status_code=422, detail="Unknown role.")
            if body.uid in self.bootstrap_uids:
                raise HTTPException(status_code=409, detail="This account is already a Super Admin through FIREBASE_ADMIN_UIDS.")
            self._guard_target(ctx, roles, "create")
            with self.tx() as connection:
                if connection.execute("SELECT 1 FROM admin_accounts WHERE uid = ?", (body.uid,)).fetchone():
                    raise HTTPException(status_code=409, detail="This account is already an administrator.")
                now = _iso()
                connection.execute(
                    "INSERT INTO admin_accounts(uid, email, status, source, created_at, created_by, updated_at) "
                    "VALUES (?, ?, 'active', 'managed', ?, ?, ?)",
                    (body.uid, body.email, now, ctx.uid, now),
                )
                connection.executemany(
                    "INSERT INTO admin_account_roles(uid, role, granted_by, granted_at) VALUES (?, ?, ?, ?)",
                    [(body.uid, r, ctx.uid, now) for r in sorted(roles)],
                )
                self.audit(
                    connection, request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                    action="admin.create", target_type="admin", target_id=body.uid,
                    detail={"roles": sorted(roles), "email": body.email},
                )
            return {"uid": body.uid, "roles": sorted(roles), "status": "active", "version": 1}

        @app.patch("/admin/admins/{uid}")
        def update_admin(
            uid: str, body: AdminUpdate, request: Request,
            ctx: AdminContext = Depends(perm("admins.manage")),
        ) -> dict[str, Any]:
            if body.roles is None and body.status is None:
                raise HTTPException(status_code=422, detail="Nothing to change.")
            if uid == ctx.uid:
                raise HTTPException(status_code=403, detail="You cannot change your own roles or status.")
            if uid in self.bootstrap_uids:
                raise HTTPException(
                    status_code=409,
                    detail="This Super Admin is set by FIREBASE_ADMIN_UIDS on the server. Change it there.",
                )
            new_roles = set(body.roles) if body.roles is not None else None
            if new_roles is not None and new_roles - set(ROLES):
                raise HTTPException(status_code=422, detail="Unknown role.")
            try:
                with self.tx() as connection:
                    account = connection.execute(
                        "SELECT * FROM admin_accounts WHERE uid = ?", (uid,)
                    ).fetchone()
                    if account is None or account["source"] != "managed":
                        raise HTTPException(status_code=404, detail="Administrator not found.")
                    if account["version"] != body.expected_version:
                        raise HTTPException(
                            status_code=409,
                            detail="Someone else changed this administrator. Reload and try again.",
                        )
                    current = self._account_roles(connection, uid)
                    self._guard_target(ctx, current | (new_roles or set()), "change")
                    final_roles = new_roles if new_roles is not None else current
                    final_status = body.status or account["status"]
                    # Never leave the system without an active Super Admin.
                    supers = self.active_super_admins(connection)
                    if uid in supers and ("SUPER_ADMIN" not in final_roles or final_status != "active"):
                        if not supers - {uid}:
                            raise HTTPException(
                                status_code=409, detail="This is the last active Super Admin."
                            )
                    now = _iso()
                    if new_roles is not None and new_roles != current:
                        connection.execute("DELETE FROM admin_account_roles WHERE uid = ?", (uid,))
                        connection.executemany(
                            "INSERT INTO admin_account_roles(uid, role, granted_by, granted_at) VALUES (?, ?, ?, ?)",
                            [(uid, r, ctx.uid, now) for r in sorted(new_roles)],
                        )
                    revoked = 0
                    if final_status == "suspended" and account["status"] != "suspended":
                        revoked = self._revoke_all(connection, uid, ctx.uid, "suspended")
                    connection.execute(
                        "UPDATE admin_accounts SET status = ?, version = version + 1, updated_at = ? WHERE uid = ?",
                        (final_status, now, uid),
                    )
                    self.audit(
                        connection, request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                        action="admin.update", target_type="admin", target_id=uid,
                        detail={
                            "roles_before": sorted(current), "roles_after": sorted(final_roles),
                            "status_before": account["status"], "status_after": final_status,
                            "sessions_revoked": revoked,
                        },
                    )
            except HTTPException as error:
                self.record(
                    request, actor_uid=ctx.uid, actor_roles=ctx.roles, action="admin.update",
                    target_type="admin", target_id=uid, outcome="denied" if error.status_code == 403 else "failure",
                    detail={"status": error.status_code, "reason": error.detail},
                )
                raise
            return {"uid": uid, "roles": sorted(final_roles), "status": final_status,
                    "version": account["version"] + 1}

        @app.post("/admin/admins/{uid}/sessions/revoke")
        def revoke_admin_sessions(
            uid: str, request: Request, ctx: AdminContext = Depends(perm("sessions.revoke"))
        ) -> dict[str, int]:
            with self.read() as connection:
                target_roles = self._account_roles(connection, uid)
            if uid != ctx.uid:
                self._guard_target(ctx, target_roles, "revoke sessions of")
            with self.tx() as connection:
                count = self._revoke_all(connection, uid, ctx.uid, "revoked_all")
                self.audit(
                    connection, request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                    action="session.revoke_all", target_type="admin", target_id=uid,
                    detail={"sessions_revoked": count},
                )
            return {"revoked": count}

        @app.get("/admin/roles")
        def list_roles(ctx: AdminContext = Depends(perm("admins.view"))) -> dict[str, Any]:
            with self.read() as connection:
                roles = []
                for name, (description, _) in ROLES.items():
                    roles.append({
                        "name": name, "description": description,
                        "critical": name in CRITICAL_ROLES, "read_only": name in READ_ONLY_ROLES,
                        "editable": name != "SUPER_ADMIN",
                        "permissions": sorted(self.permissions_for(connection, frozenset({name}))),
                    })
            return {
                "roles": roles,
                "permissions": [
                    {"name": n, "description": d, "read_only": ro, "critical": n in CRITICAL_PERMISSIONS}
                    for n, (d, ro) in PERMISSIONS.items()
                ],
            }

        @app.put("/admin/roles/{role}/permissions")
        def set_role_permissions(
            role: str, body: RolePermissionsUpdate, request: Request,
            ctx: AdminContext = Depends(perm("roles.manage")),
        ) -> dict[str, Any]:
            if role not in ROLES:
                raise HTTPException(status_code=404, detail="Role not found.")
            wanted = set(body.permissions)
            problem = role_permission_problem(role, wanted)
            if problem:
                self.record(
                    request, actor_uid=ctx.uid, actor_roles=ctx.roles, action="role.permissions",
                    target_type="role", target_id=role, outcome="failure",
                    detail={"reason": problem, "requested": sorted(wanted)},
                )
                raise HTTPException(status_code=422, detail=problem)
            with self.tx() as connection:
                before = {
                    r["permission"] for r in connection.execute(
                        "SELECT permission FROM admin_role_permissions WHERE role = ?", (role,)
                    )
                }
                connection.execute("DELETE FROM admin_role_permissions WHERE role = ?", (role,))
                connection.executemany(
                    "INSERT INTO admin_role_permissions(role, permission) VALUES (?, ?)",
                    [(role, p) for p in sorted(wanted)],
                )
                self.audit(
                    connection, request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                    action="role.permissions", target_type="role", target_id=role,
                    detail={"added": sorted(wanted - before), "removed": sorted(before - wanted)},
                )
            return {"role": role, "permissions": sorted(wanted)}

        @app.get("/admin/audit")
        def list_audit(
            limit: int = 50, before_seq: int | None = None, action: str = "",
            outcome: str = "", actor: str = "",
            ctx: AdminContext = Depends(perm("audit.view")),
        ) -> dict[str, Any]:
            limit = min(max(limit, 1), 200)
            sql, params = "SELECT * FROM admin_audit_logs WHERE 1 = 1", []
            if before_seq is not None:
                sql += " AND seq < ?"
                params.append(before_seq)
            if action:
                sql += " AND action LIKE ?"
                params.append(action.replace("%", "") + "%")
            if outcome:
                sql += " AND outcome = ?"
                params.append(outcome)
            if actor:
                sql += " AND actor_uid = ?"
                params.append(actor)
            sql += " ORDER BY seq DESC LIMIT ?"
            params.append(limit)
            with self.read() as connection:
                rows = connection.execute(sql, params).fetchall()
            items = [
                {
                    "seq": r["seq"], "created_at": r["created_at"], "actor_uid": r["actor_uid"],
                    "actor_roles": json.loads(r["actor_roles"]), "action": r["action"],
                    "target_type": r["target_type"], "target_id": r["target_id"],
                    "outcome": r["outcome"], "detail": json.loads(r["detail"]),
                    "signed": r["hash_alg"] == "hmac-sha256",
                }
                for r in rows
            ]
            return {"items": items, "next_before_seq": items[-1]["seq"] if len(items) == limit else None}

        @app.get("/admin/audit/verify")
        def verify_audit(ctx: AdminContext = Depends(perm("audit.view"))) -> dict[str, Any]:
            with self.read() as connection:
                return verify_audit_chain(connection, self.key)

        @app.get("/admin/security/overview")
        def security_overview(ctx: AdminContext = Depends(perm("security.view"))) -> dict[str, Any]:
            with self.read() as connection:
                now = _now()
                since = _iso(now - timedelta(hours=24))
                cfg = self.config(connection)

                def count(sql: str, *params: Any) -> int:
                    return connection.execute(sql, params).fetchone()[0]

                accounts = connection.execute(
                    "SELECT status, COUNT(*) AS n FROM admin_accounts WHERE source = 'managed' GROUP BY status"
                ).fetchall()
                by_status = {r["status"]: r["n"] for r in accounts}
                return {
                    "admins": {
                        "bootstrap_super_admins": len(self.bootstrap_uids),
                        "active_managed": by_status.get("active", 0),
                        "suspended": by_status.get("suspended", 0),
                        "active_super_admins": len(self.active_super_admins(connection)),
                    },
                    "sessions": {
                        "active": count(
                            "SELECT COUNT(*) FROM admin_sessions WHERE revoked_at IS NULL "
                            "AND expires_at > ? AND last_seen_at > ?",
                            _iso(now), _iso(now - timedelta(minutes=cfg["session_idle_minutes"])),
                        ),
                    },
                    "last_24h": {
                        "sign_ins": count(
                            "SELECT COUNT(*) FROM admin_audit_logs WHERE action = 'session.start' AND created_at > ?",
                            since,
                        ),
                        "sign_ins_denied": count(
                            "SELECT COUNT(*) FROM admin_audit_logs WHERE action = 'session.denied' AND created_at > ?",
                            since,
                        ),
                        "access_denied": count(
                            "SELECT COUNT(*) FROM admin_audit_logs WHERE outcome = 'denied' AND created_at > ?",
                            since,
                        ),
                        "failures": count(
                            "SELECT COUNT(*) FROM admin_audit_logs WHERE outcome = 'failure' AND created_at > ?",
                            since,
                        ),
                    },
                    "audit": verify_audit_chain(connection, self.key),
                    "config": cfg,
                }

        @app.get("/admin/security/config")
        def security_config(ctx: AdminContext = Depends(perm("security.view"))) -> dict[str, Any]:
            with self.read() as connection:
                values = self.config(connection)
            return {
                "values": values,
                "limits": {k: {"default": d, "min": lo, "max": hi} for k, (d, lo, hi) in CONFIG_LIMITS.items()},
                # Fixed protections: shown, never switchable through the API.
                "fixed": {
                    "email_verification_required": True,
                    "deny_by_default": True,
                    "audit_log_append_only": True,
                    "audit_signing": self.key is not None,
                },
            }

        @app.put("/admin/security/config")
        def update_security_config(
            body: SecurityConfigUpdate, request: Request,
            ctx: AdminContext = Depends(perm("security.configure")),
        ) -> dict[str, Any]:
            wanted = body.model_dump()
            for key, value in wanted.items():
                _, low, high = CONFIG_LIMITS[key]
                if not low <= value <= high:
                    self.record(
                        request, actor_uid=ctx.uid, actor_roles=ctx.roles, action="security.config",
                        target_type="config", target_id=key, outcome="failure",
                        detail={"reason": "out_of_range", "value": value},
                    )
                    raise HTTPException(
                        status_code=422, detail=f"{key} must be between {low} and {high}."
                    )
            with self.tx() as connection:
                before = self.config(connection)
                now = _iso()
                for key, value in wanted.items():
                    connection.execute(
                        "INSERT INTO admin_settings(key, value, updated_at, updated_by) VALUES (?, ?, ?, ?) "
                        "ON CONFLICT(key) DO UPDATE SET value = excluded.value, "
                        "updated_at = excluded.updated_at, updated_by = excluded.updated_by",
                        (key, str(value), now, ctx.uid),
                    )
                self.audit(
                    connection, request, actor_uid=ctx.uid, actor_roles=ctx.roles,
                    action="security.config", target_type="config", target_id="sessions",
                    detail={"before": before, "after": wanted},
                )
            return {"values": wanted}

        return context
