"""Checks a LearnLite account and grants it an administrator role.

The trusted place for roles is this server's admin registry (SQLite,
admin_security.py). This tool writes to that registry directly on the
classroom computer, with an audit record, exactly like a Super Admin adding
an administrator under Security in the admin console.

It never creates passwords and never marks an email as verified. The account
owner creates the account in the LearnLite app (Create account), which makes
Firebase send the real verification email, and opens the link. This tool
then confirms, with the Firebase Admin SDK, that the account exists and that
``emailVerified`` is true before it grants a role.

Usage, from backend/ (stop the server first, or run while it is idle):
    $env:FIREBASE_ADMIN_CREDENTIALS = "C:\\secure\\learnlite-admin.json"
    python provision_admin.py status  admin@example.org
    python provision_admin.py grant   admin@example.org --role ADMIN
    python provision_admin.py revoke  admin@example.org

The service-account file grants full access to the Firebase project. Keep it
outside git and OneDrive (OWNER_ACTIONS.md section 7). Without it, use the
admin console: Security > Administrators > Add, with the account's UID.

Exit codes: 0 done, 2 configuration problem, 3 refused (see the message).
"""

from __future__ import annotations

import argparse
import os
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from learnlite_api import admin_security, main

ASSIGNABLE_ROLES = sorted(set(admin_security.ROLES) - {"SUPER_ADMIN"})
ACTOR = "provision_admin.py"


def _firebase_user(email_or_uid: str) -> Any:
    key_path = os.environ.get("FIREBASE_ADMIN_CREDENTIALS", "").strip()
    if not key_path or not os.path.isfile(key_path):
        raise SystemExit(
            "Set FIREBASE_ADMIN_CREDENTIALS to the service-account JSON path "
            "(OWNER_ACTIONS.md section 7), or add the administrator in the admin "
            "console under Security."
        )
    import firebase_admin
    from firebase_admin import auth, credentials

    if not firebase_admin._apps:
        firebase_admin.initialize_app(credentials.Certificate(key_path))
    try:
        if "@" in email_or_uid:
            return auth.get_user_by_email(email_or_uid.strip().lower())
        return auth.get_user(email_or_uid.strip())
    except auth.UserNotFoundError:
        return None


def _security(settings: main.Settings) -> admin_security.AdminSecurity:
    admin_security.initialize(settings.database_path)
    return admin_security.AdminSecurity(
        database_path=settings.database_path,
        bootstrap_uids=settings.firebase_admin_uids,
        audit_key=settings.audit_hmac_key,
        connect=main.connect_db,
    )


def status(security: admin_security.AdminSecurity, user: Any) -> dict[str, Any]:
    with security.read() as connection:
        _, roles, reason = security.resolve(connection, user.uid)
        permissions = security.permissions_for(connection, roles)
    return {
        "uid": user.uid,
        "email": user.email,
        "email_verified": bool(user.email_verified),
        "disabled": bool(user.disabled),
        "roles": sorted(roles),
        "registry": "active" if roles else ("suspended" if reason == "suspended" else "none"),
        "super_admin_permissions": sorted(permissions & admin_security.CRITICAL_PERMISSIONS),
    }


def grant(security: admin_security.AdminSecurity, user: Any, role: str) -> str:
    if role not in ASSIGNABLE_ROLES:
        raise ValueError(f"Role must be one of {', '.join(ASSIGNABLE_ROLES)}.")
    if user.disabled:
        raise PermissionError("Refused: the Firebase account is disabled.")
    if not user.email_verified:
        raise PermissionError(
            "Refused: the account's email is not verified. The owner must open "
            "the verification link Firebase sent (the app can resend it), then "
            "run this again."
        )
    if user.uid in security.bootstrap_uids:
        raise PermissionError("Refused: this account is a Super Admin through FIREBASE_ADMIN_UIDS.")
    now = datetime.now(timezone.utc).isoformat()
    with security.tx() as connection:
        account = connection.execute(
            "SELECT source FROM admin_accounts WHERE uid = ?", (user.uid,)
        ).fetchone()
        if account is not None and account["source"] == "bootstrap":
            raise PermissionError("Refused: this account was a bootstrap Super Admin; change FIREBASE_ADMIN_UIDS.")
        if account is None:
            connection.execute(
                "INSERT INTO admin_accounts(uid, email, status, source, created_at, created_by, updated_at) "
                "VALUES (?, ?, 'active', 'managed', ?, ?, ?)",
                (user.uid, user.email, now, ACTOR, now),
            )
            action = "admin.create"
        else:
            connection.execute(
                "UPDATE admin_accounts SET status = 'active', email = COALESCE(?, email), "
                "version = version + 1, updated_at = ? WHERE uid = ?",
                (user.email, now, user.uid),
            )
            connection.execute("DELETE FROM admin_account_roles WHERE uid = ?", (user.uid,))
            action = "admin.update"
        connection.execute(
            "INSERT INTO admin_account_roles(uid, role, granted_by, granted_at) VALUES (?, ?, ?, ?)",
            (user.uid, role, ACTOR, now),
        )
        security.audit(
            connection, None, actor_uid=None, actor_roles=[ACTOR], action=action,
            target_type="admin", target_id=user.uid,
            detail={"roles": [role], "email": user.email, "email_verified": True},
        )
    return action


def revoke(security: admin_security.AdminSecurity, user: Any) -> bool:
    now = datetime.now(timezone.utc).isoformat()
    with security.tx() as connection:
        changed = connection.execute(
            "UPDATE admin_accounts SET status = 'suspended', version = version + 1, updated_at = ? "
            "WHERE uid = ? AND source = 'managed' AND status = 'active'",
            (now, user.uid),
        ).rowcount
        connection.execute(
            "UPDATE admin_sessions SET revoked_at = ?, revoked_by = ?, revoke_reason = 'suspended' "
            "WHERE uid = ? AND revoked_at IS NULL",
            (now, ACTOR, user.uid),
        )
        security.audit(
            connection, None, actor_uid=None, actor_roles=[ACTOR], action="admin.update",
            target_type="admin", target_id=user.uid, detail={"status": "suspended"},
        )
    return bool(changed)


def run(argv: list[str], settings: main.Settings | None = None, lookup=_firebase_user) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("command", choices=["status", "grant", "revoke"])
    parser.add_argument("account", help="email address or Firebase UID")
    parser.add_argument("--role", default="ADMIN", help=f"one of {', '.join(ASSIGNABLE_ROLES)}")
    args = parser.parse_args(argv)

    settings = settings or main.Settings()
    try:
        user = lookup(args.account)
    except SystemExit as error:
        print(error, file=sys.stderr)
        return 2
    if user is None:
        print(
            "No Firebase account uses that address. The owner creates it in the "
            "LearnLite app (Create account), which sends the verification email.",
            file=sys.stderr,
        )
        return 3
    security = _security(settings)
    if args.command == "status":
        for key, value in status(security, user).items():
            print(f"{key}: {value}")
        return 0
    if args.command == "grant":
        try:
            action = grant(security, user, args.role.upper())
        except (PermissionError, ValueError) as error:
            print(error, file=sys.stderr)
            return 3
        print(f"{args.role.upper()} granted to {user.email or user.uid} ({action}). "
              "They sign in with their own password; the role applies at their next sign-in.")
        return 0
    changed = revoke(security, user)
    print("Administrator suspended and sessions ended." if changed else "No active managed administrator to suspend.")
    return 0


if __name__ == "__main__":
    sys.exit(run(sys.argv[1:]))
