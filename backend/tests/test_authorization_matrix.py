"""Authorization across every route and all five administrator roles
(IT311 PIT stage 3: requirements 1, 3, 4, 8, 10 and 20).

The routes are read from the app itself, so a route added later without a
sign-in check or a permission fails here instead of shipping open:

* every route needs a verified Firebase sign-in, except a short public list;
* every /admin route needs an admin session, and names one permission or
  none (session routes); learners and signed-out requests are refused;
* each of the five roles gets exactly the routes its permissions allow;
* a deactivated account and a signed-out sign-in are refused everywhere;
* role changes and suspension take effect on the next request, with the
  same session;
* one learner cannot reach another learner's records.

Run from the `backend` folder:  python -m pytest tests/test_authorization_matrix.py
"""

import inspect
import re
import sqlite3
import tempfile
import time
import unittest
from contextlib import closing
from pathlib import Path
from unittest import mock

from fastapi.routing import APIRoute
from fastapi.testclient import TestClient

from learnlite_api import admin_security, learner_security, main

SIGNED_IN = int(time.time()) - 60
SUPER_UID = "super-uid"

ROLE_TOKENS = {
    "SUPER_ADMIN": "super",
    "ADMIN": "admin",
    "CONTENT_MANAGER": "editor",
    "MODERATOR": "moderator",
    "ANALYST": "analyst",
}
ACCOUNTS = {
    token: {"uid": f"{token}-uid", "email_verified": True, "auth_time": SIGNED_IN}
    for token in ROLE_TOKENS.values()
}
ACCOUNTS.update({
    "ana": {"uid": "ana-uid", "email_verified": True, "auth_time": SIGNED_IN,
            "email": "ana@learnlite.test"},
    "ana-new": {"uid": "ana-uid", "email_verified": True, "auth_time": SIGNED_IN + 120},
    "ben": {"uid": "ben-uid", "email_verified": True, "auth_time": SIGNED_IN},
})

# Routes that need no sign-in. Everything else must verify one.
PUBLIC_ROUTES = {
    ("GET", "/"),
    ("GET", "/health"),
    ("GET", "/auth/username-availability"),
    # Legacy password routes (off unless LEARNLITE_LEGACY_ROUTES): they create
    # or check a Firebase account, so they cannot need one first.
    ("POST", "/auth/register"),
    ("POST", "/auth/login"),
}
FRAMEWORK_PATHS = {"/openapi.json", "/docs", "/docs/oauth2-redirect", "/redoc"}


def _claims(token: str) -> dict:
    if token not in ACCOUNTS:
        raise ValueError("bad token")
    return ACCOUNTS[token]


def _bearer(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


def _calls(dependant) -> list:
    found = []
    for dependency in dependant.dependencies:
        found.append(dependency.call)
        found.extend(_calls(dependency))
    return found


def _route_guard(route: APIRoute) -> tuple[bool, bool, str | None]:
    """(needs sign-in, needs admin session, permission) from the route's
    dependency tree."""
    signed_in = admin = False
    permission = None
    for call in _calls(route.dependant):
        name = getattr(call, "__qualname__", "")
        if call is main.get_current_uid:
            signed_in = True
        if name.endswith("context_dependency.<locals>.admin_context"):
            admin = True
        if name.endswith("require.<locals>.dependency"):
            permission = inspect.getclosurevars(call).nonlocals["permission"]
    return signed_in, admin, permission


def _concrete(path: str) -> str:
    return re.sub(r"\{[^}]+\}", "1", path)


def _role_permissions(role: str) -> frozenset[str]:
    if role == "SUPER_ADMIN":
        return admin_security.ALL_PERMISSIONS
    return admin_security.ROLES[role][1]


class AuthorizationTestCase(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.db_path = Path(self._tmp.name) / "learnlite.sqlite3"
        settings = main.Settings(
            database_path=self.db_path,
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            firebase_admin_uids=frozenset({SUPER_UID}),
            legacy_routes=True,
            admin_routes=True,
            progress_reports=True,
            ollama_base_url="http://ollama.test",
            # Fixed sign-in times are set once at import; the whole run must
            # stay inside the recent-sign-in window for admin sessions.
            admin_reauth_seconds=3600,
            # Hundreds of admin calls from one address; the admin rate limit
            # has its own test (test_hardening.py).
            admin_requests_per_minute=0,
        )
        patcher = mock.patch.object(
            main, "verify_firebase_token", side_effect=lambda _s, token: _claims(token)
        )
        patcher.start()
        self.addCleanup(patcher.stop)
        self.app = main._make_app(settings)
        self.client = TestClient(self.app)
        self.client.__enter__()
        self.addCleanup(self.client.__exit__, None, None, None)
        for role, token in ROLE_TOKENS.items():
            if role != "SUPER_ADMIN":
                response = self.client.post(
                    "/admin/admins",
                    json={"uid": ACCOUNTS[token]["uid"], "roles": [role]},
                    headers=self.session("super"),
                )
                self.assertEqual(response.status_code, 201, response.text)

    def session(self, token: str) -> dict:
        """A fresh admin session, so a route that ends its session (logout)
        cannot affect the next call."""
        response = self.client.post("/admin/sessions", headers=_bearer(token))
        self.assertEqual(response.status_code, 201, response.text)
        return {**_bearer(token), admin_security.SESSION_HEADER: response.json()["session"]}

    def routes(self) -> list[tuple[str, str, APIRoute]]:
        found = []
        for route in self.app.routes:
            if not isinstance(route, APIRoute) or route.path in FRAMEWORK_PATHS:
                continue
            for method in sorted(route.methods - {"HEAD", "OPTIONS"}):
                found.append((method, route.path, route))
        self.assertGreater(len(found), 40)
        return found

    def call(self, method: str, path: str, headers: dict | None = None):
        body = {} if method in {"POST", "PUT", "PATCH"} else None
        return self.client.request(method, _concrete(path), json=body, headers=headers or {})


class RouteCoverageTests(AuthorizationTestCase):
    def test_every_route_needs_a_sign_in_except_the_public_ones(self) -> None:
        for method, path, route in self.routes():
            signed_in, _, _ = _route_guard(route)
            with self.subTest(route=f"{method} {path}"):
                if (method, path) in PUBLIC_ROUTES:
                    self.assertFalse(signed_in, "public route unexpectedly needs a sign-in")
                else:
                    self.assertTrue(signed_in, "route has no sign-in check")
                    self.assertEqual(self.call(method, path).status_code, 401)

    def test_every_admin_route_needs_an_admin_session(self) -> None:
        for method, path, route in self.routes():
            if not path.startswith("/admin"):
                continue
            _, admin, permission = _route_guard(route)
            with self.subTest(route=f"{method} {path}"):
                # POST /admin/sessions starts the session; it checks the role
                # itself and is covered below.
                if (method, path) == ("POST", "/admin/sessions"):
                    continue
                self.assertTrue(admin, "admin route without an admin session check")
                if permission is not None:
                    self.assertIn(permission, admin_security.ALL_PERMISSIONS)
                # A valid learner sign-in is refused, with or without a session header.
                self.assertEqual(self.call(method, path, _bearer("ana")).status_code, 403)

    def test_learners_cannot_start_an_admin_session(self) -> None:
        self.assertEqual(self.client.post("/admin/sessions", headers=_bearer("ana")).status_code, 403)
        # An admin token without a session header is refused.
        self.assertEqual(self.client.get("/admin/summary", headers=_bearer("admin")).status_code, 401)


class RoleMatrixTests(AuthorizationTestCase):
    def test_each_role_gets_exactly_its_permissions(self) -> None:
        checked = 0
        for method, path, route in self.routes():
            _, admin, permission = _route_guard(route)
            if not admin or (method, path) == ("POST", "/admin/sessions"):
                continue
            for role, token in ROLE_TOKENS.items():
                allowed = permission is None or permission in _role_permissions(role)
                with self.subTest(route=f"{method} {path}", role=role, permission=permission):
                    status = self.call(method, path, self.session(token)).status_code
                    if allowed:
                        self.assertNotIn(status, (401, 403))
                        self.assertLess(status, 500)
                    else:
                        self.assertEqual(status, 403)
                    checked += 1
        self.assertGreater(checked, 150)

    def test_denials_are_audited(self) -> None:
        self.call("POST", "/admin/learner-accounts/{uid}/deactivate", self.session("analyst"))
        with closing(sqlite3.connect(self.db_path)) as db:
            rows = db.execute(
                "SELECT actor_uid, target_id, outcome FROM admin_audit_logs "
                "WHERE action = 'permission.denied'"
            ).fetchall()
        self.assertIn(("analyst-uid", "learners.manage", "denied"), rows)


class AccessChangeTests(AuthorizationTestCase):
    """Requirement 20: role changes take effect on the next request."""

    def change(self, token: str, **body) -> None:
        uid = ACCOUNTS[token]["uid"]
        admins = self.client.get("/admin/admins", headers=self.session("super")).json()
        version = next(a["version"] for a in admins if a["uid"] == uid)
        response = self.client.patch(
            f"/admin/admins/{uid}", json={"expected_version": version, **body},
            headers=self.session("super"),
        )
        self.assertEqual(response.status_code, 200, response.text)

    def test_demotion_applies_to_the_open_session(self) -> None:
        headers = self.session("admin")
        self.assertEqual(self.client.post("/admin/dictionary", json={}, headers=headers).status_code, 422)
        self.change("admin", roles=["ANALYST"])
        self.assertEqual(self.client.post("/admin/dictionary", json={}, headers=headers).status_code, 403)
        # Read-only permissions of the new role still work in the same session.
        self.assertEqual(self.client.get("/admin/learners", headers=headers).status_code, 200)

    def test_promotion_applies_to_the_open_session(self) -> None:
        headers = self.session("analyst")
        self.assertEqual(self.client.post("/admin/dictionary", json={}, headers=headers).status_code, 403)
        self.change("analyst", roles=["CONTENT_MANAGER"])
        self.assertEqual(self.client.post("/admin/dictionary", json={}, headers=headers).status_code, 422)

    def test_suspension_ends_sessions_and_is_not_a_silent_downgrade(self) -> None:
        headers = self.session("moderator")
        self.change("moderator", status="suspended")
        response = self.client.get("/admin/summary", headers=headers)
        self.assertEqual(response.status_code, 403)
        self.assertEqual(response.json()["detail"], "This administrator account is suspended.")
        response = self.client.post("/admin/sessions", headers=_bearer("moderator"))
        self.assertEqual(response.status_code, 403)
        role = self.client.get("/auth/role", headers=_bearer("moderator")).json()
        # Reported as a suspended administrator, not quietly as a learner.
        self.assertEqual(role["status"], "suspended")
        self.assertFalse(role["is_admin"])
        self.assertEqual(role["permissions"], [])


class SignOutTests(AuthorizationTestCase):
    """Requirement 10: signing out ends the sign-in on the server too."""

    def test_token_of_a_signed_out_sign_in_is_refused(self) -> None:
        self.assertEqual(self.client.get("/content/sync", headers=_bearer("ana")).status_code, 200)
        response = self.client.post(
            "/auth/sign-in-events", json={"kind": "sign_out"}, headers=_bearer("ana")
        )
        self.assertEqual(response.status_code, 200)
        for method, path in (
            ("GET", "/content/sync"),
            ("GET", "/auth/role"),
            ("POST", "/auth/sign-in-events"),
        ):
            with self.subTest(path=path):
                response = self.client.request(
                    method, path, json={"kind": "sign_in"} if method == "POST" else None,
                    headers=_bearer("ana"),
                )
                self.assertEqual(response.status_code, 401)
                self.assertEqual(response.json()["detail"], learner_security.SIGNED_OUT_MESSAGE)
        # A new sign-in of the same account works; other accounts are unaffected.
        self.assertEqual(self.client.get("/content/sync", headers=_bearer("ana-new")).status_code, 200)
        self.assertEqual(self.client.get("/content/sync", headers=_bearer("ben")).status_code, 200)

    def test_admin_sign_out_also_ends_admin_access(self) -> None:
        headers = self.session("admin")
        self.client.post("/auth/sign-in-events", json={"kind": "sign_out"}, headers=_bearer("admin"))
        self.assertEqual(self.client.get("/admin/summary", headers=headers).status_code, 401)


class DeactivatedEverywhereTests(AuthorizationTestCase):
    def test_deactivated_account_is_refused_on_every_signed_in_route(self) -> None:
        self.client.post("/auth/sign-in-events", json={"kind": "sign_in"}, headers=_bearer("ana"))
        response = self.client.post(
            "/admin/learner-accounts/ana-uid/deactivate",
            json={"reason": "Account shared with others.", "expected_version": 1},
            headers=self.session("admin"),
        )
        self.assertEqual(response.status_code, 200, response.text)
        for method, path, route in self.routes():
            if not _route_guard(route)[0]:
                continue
            with self.subTest(route=f"{method} {path}"):
                response = self.call(method, path, _bearer("ana"))
                self.assertEqual(response.status_code, 403)
                self.assertEqual(
                    response.headers.get(learner_security.ACCOUNT_STATUS_HEADER), "deactivated"
                )


class LearnerIsolationTests(AuthorizationTestCase):
    """Requirement 4: one learner cannot reach another learner's records."""

    def setUp(self) -> None:
        super().setUp()
        now = "2026-12-09T00:00:00+00:00"
        with closing(sqlite3.connect(self.db_path)) as db:
            for uid, name in (("ana-uid", "ana"), ("ben-uid", "ben")):
                db.execute(
                    "INSERT INTO learners(uid, username, full_name, email, learning_preference, created_at) "
                    "VALUES (?, ?, ?, ?, 'visual', ?)",
                    (uid, name, name.title(), f"{name}@learnlite.test", now),
                )
            module = db.execute(
                "INSERT INTO modules(title, description, lessons_json, is_published, created_at, updated_at) "
                "VALUES ('Greetings', 'Basics', '[]', 1, ?, ?)", (now, now)
            ).lastrowid
            db.execute(
                "INSERT INTO certificates(certificate_id, uid, module_id, issued_at) VALUES ('cert-ana', 'ana-uid', ?, ?)",
                (module, now),
            )
            db.commit()

    def test_certificate_of_another_learner_is_not_found(self) -> None:
        self.assertEqual(
            self.client.get("/rewards/certificates/cert-ana/pdf", headers=_bearer("ana")).status_code, 200
        )
        self.assertEqual(
            self.client.get("/rewards/certificates/cert-ana/pdf", headers=_bearer("ben")).status_code, 404
        )

    def test_progress_report_is_stored_under_the_token_account_only(self) -> None:
        report = {
            "display_name": "Ben", "username": "ben", "xp": 5, "streak_days": 0,
            "lessons_completed": 0, "quiz_attempts": 0, "quiz_average_percent": None,
            "vocabulary_quizzes": 0, "modules": [], "missed_words": [],
        }
        self.assertEqual(
            self.client.post("/content/progress", json={**report, "uid": "ana-uid"},
                             headers=_bearer("ben")).status_code,
            422,
        )
        self.assertEqual(
            self.client.post("/content/progress", json=report, headers=_bearer("ben")).status_code, 200
        )
        with closing(sqlite3.connect(self.db_path)) as db:
            self.assertEqual(db.execute("SELECT uid FROM learner_reports").fetchall(), [("ben-uid",)])

    def test_learners_cannot_read_other_learners_through_admin_routes(self) -> None:
        for path in ("/admin/learners", "/admin/learners/ana-uid", "/admin/learner-accounts",
                     "/admin/reports/class", "/admin/audit"):
            with self.subTest(path=path):
                self.assertEqual(self.client.get(path, headers=_bearer("ben")).status_code, 403)


if __name__ == "__main__":
    unittest.main()
