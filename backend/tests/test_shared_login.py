"""Shared sign-in: role detection (GET /auth/role) and the admin route mode.

Students and administrators sign in with the same Firebase account system.
After sign-in the app asks this server which roles the account has; only the
server's registry decides (FIREBASE_ADMIN_UIDS for Super Admins, managed
accounts for the other roles). LEARNLITE_ADMIN_ROUTES serves the admin console
without the legacy password and registration routes.

Run from the `backend` folder:  python -m unittest discover -s tests -v
"""

import sqlite3
import time
import tempfile
import unittest
from contextlib import closing
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from learnlite_api import admin_security, main

SUPER_UID = "super-uid"

ACCOUNTS = {
    "super": {"uid": SUPER_UID, "email_verified": True, "email": "super@learnlite.test"},
    "admin1": {"uid": "admin1-uid", "email_verified": True, "email": "admin1@learnlite.test"},
    "admin2": {"uid": "admin2-uid", "email_verified": True, "email": "admin2@learnlite.test"},
    "analyst": {"uid": "analyst-uid", "email_verified": True},
    "learner": {"uid": "learner-uid", "email_verified": True},
    "unverified": {"uid": "unverified-uid", "email_verified": False},
}


def _claims(token: str) -> dict:
    if token not in ACCOUNTS:
        raise ValueError("bad token")
    # A fresh sign-in, as after typing the password (admin sessions need one).
    return {"auth_time": int(time.time()), **ACCOUNTS[token]}


def _bearer(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


class SharedLoginTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        patcher = mock.patch.object(
            main, "verify_firebase_token", side_effect=lambda _s, token: _claims(token)
        )
        patcher.start()
        self.addCleanup(patcher.stop)
        self.client = self._start(admin_routes=True)

    def _start(self, **overrides) -> TestClient:
        settings = main.Settings(
            database_path=Path(self._tmp.name) / "learnlite.sqlite3",
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            firebase_admin_uids=frozenset({SUPER_UID}),
            ollama_base_url="http://ollama.test",
            **overrides,
        )
        client = TestClient(main._make_app(settings))
        client.__enter__()
        self.addCleanup(client.__exit__, None, None, None)
        return client

    def _session(self, token: str) -> dict:
        response = self.client.post("/admin/sessions", headers=_bearer(token))
        self.assertEqual(response.status_code, 201, response.text)
        return {**_bearer(token), admin_security.SESSION_HEADER: response.json()["session"]}

    def _grant(self, token: str, role: str) -> None:
        uid = ACCOUNTS[token]["uid"]
        response = self.client.post(
            "/admin/admins",
            json={"uid": uid, "email": ACCOUNTS[token].get("email"), "roles": [role]},
            headers=self._session("super"),
        )
        self.assertEqual(response.status_code, 201, response.text)

    def _role(self, token: str) -> dict:
        response = self.client.get("/auth/role", headers=_bearer(token))
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()

    # ---- Role detection ----

    def test_learner_has_no_roles(self) -> None:
        role = self._role("learner")
        self.assertEqual(role["uid"], "learner-uid")
        self.assertFalse(role["is_admin"])
        self.assertEqual(role["status"], "learner")
        self.assertEqual(role["roles"], [])
        self.assertEqual(role["permissions"], [])

    def test_role_detection_needs_a_verified_token(self) -> None:
        self.assertEqual(self.client.get("/auth/role").status_code, 401)
        self.assertEqual(self.client.get("/auth/role", headers=_bearer("forged")).status_code, 401)
        self.assertEqual(self.client.get("/auth/role", headers=_bearer("unverified")).status_code, 403)

    def test_role_detection_writes_no_audit_records(self) -> None:
        def count() -> int:
            with closing(sqlite3.connect(Path(self._tmp.name) / "learnlite.sqlite3")) as db:
                return db.execute("SELECT COUNT(*) FROM admin_audit_logs").fetchone()[0]

        before = count()
        self._role("learner")
        self._role("super")
        self.assertEqual(count(), before)

    def test_bootstrap_uid_is_super_admin(self) -> None:
        role = self._role("super")
        self.assertTrue(role["is_admin"])
        self.assertEqual(role["roles"], ["SUPER_ADMIN"])
        self.assertIn("roles.manage", role["permissions"])
        self.assertIn("security.configure", role["permissions"])

    def test_two_independent_admins_get_admin_not_super_admin(self) -> None:
        self._grant("admin1", "ADMIN")
        self._grant("admin2", "ADMIN")
        for token in ("admin1", "admin2"):
            role = self._role(token)
            self.assertTrue(role["is_admin"])
            self.assertEqual(role["roles"], ["ADMIN"])
            self.assertIn("learners.view", role["permissions"])
            self.assertIn("dashboard.view", role["permissions"])
            self.assertNotIn("roles.manage", role["permissions"])
            self.assertNotIn("security.configure", role["permissions"])
            # Each admin gets their own session and reaches the dashboard.
            headers = self._session(token)
            who = self.client.get("/admin/session", headers=headers).json()
            self.assertEqual(who["uid"], ACCOUNTS[token]["uid"])
            self.assertEqual(self.client.get("/admin/summary", headers=headers).status_code, 200)
            # Super Admin functions stay closed.
            self.assertEqual(
                self.client.put(
                    "/admin/security/config",
                    json={"session_idle_minutes": 30, "session_max_hours": 8},
                    headers=headers,
                ).status_code,
                403,
            )
            self.assertEqual(
                self.client.put(
                    "/admin/roles/ANALYST/permissions",
                    json={"permissions": ["dashboard.view"]},
                    headers=headers,
                ).status_code,
                403,
            )
            self.assertEqual(
                self.client.post(
                    "/admin/admins",
                    json={"uid": "someone-else", "roles": ["SUPER_ADMIN"]},
                    headers=headers,
                ).status_code,
                403,
            )
        # One admin's session does not work for the other account.
        admin1 = self._session("admin1")
        stolen = {**_bearer("admin2"), admin_security.SESSION_HEADER: admin1[admin_security.SESSION_HEADER]}
        self.assertEqual(self.client.get("/admin/session", headers=stolen).status_code, 401)

    def test_analyst_is_read_only_with_learners_view(self) -> None:
        self._grant("analyst", "ANALYST")
        role = self._role("analyst")
        self.assertEqual(role["roles"], ["ANALYST"])
        self.assertIn("learners.view", role["permissions"])
        self.assertNotIn("modules.edit", role["permissions"])
        headers = self._session("analyst")
        self.assertEqual(self.client.get("/admin/learners", headers=headers).status_code, 200)
        self.assertEqual(
            self.client.post(
                "/admin/modules", json={"title": "T", "description": "D", "lessons": []},
                headers=headers,
            ).status_code,
            403,
        )

    def test_suspended_admin_is_reported_and_refused(self) -> None:
        self._grant("admin1", "ADMIN")
        listing = self.client.get("/admin/admins", headers=self._session("super")).json()
        version = next(a["version"] for a in listing if a["uid"] == "admin1-uid")
        response = self.client.patch(
            "/admin/admins/admin1-uid",
            json={"expected_version": version, "status": "suspended"},
            headers=self._session("super"),
        )
        self.assertEqual(response.status_code, 200, response.text)
        role = self._role("admin1")
        self.assertFalse(role["is_admin"])
        self.assertEqual(role["status"], "suspended")
        self.assertEqual(self.client.post("/admin/sessions", headers=_bearer("admin1")).status_code, 403)

    def test_learner_cannot_start_an_admin_session(self) -> None:
        self.assertEqual(self.client.post("/admin/sessions", headers=_bearer("learner")).status_code, 403)

    # ---- Admin route mode ----

    def test_admin_mode_serves_admin_routes_but_not_legacy_password_routes(self) -> None:
        for method, path in [
            ("post", "/auth/login"),
            ("post", "/auth/register"),
            ("get", "/auth/username-availability?username=someone"),
            ("get", "/modules"),
            ("get", "/rewards"),
            ("post", "/offline-sync/events"),
        ]:
            self.assertEqual(getattr(self.client, method)(path).status_code, 404, f"{method} {path}")
        # Admin and bridge routes are served (and demand a token).
        self.assertEqual(self.client.get("/admin/summary").status_code, 401)
        self.assertEqual(self.client.post("/admin/sessions").status_code, 401)
        self.assertEqual(self.client.get("/content/sync").status_code, 401)
        self.assertEqual(self.client.get("/health").status_code, 200)

    def test_a_new_session_ends_the_one_it_replaces_for_the_same_account_only(self) -> None:
        first = self.client.post("/admin/sessions", headers=_bearer("super")).json()
        first_headers = {**_bearer("super"), admin_security.SESSION_HEADER: first["session"]}
        self.assertEqual(self.client.get("/admin/session", headers=first_headers).status_code, 200)

        # After a reload the page sends the old session's id (never its secret).
        second = self.client.post(
            "/admin/sessions", headers=_bearer("super"), json={"replaces": first["session_id"]}
        )
        self.assertEqual(second.status_code, 201, second.text)
        self.assertEqual(self.client.get("/admin/session", headers=first_headers).status_code, 401)
        second_headers = {**_bearer("super"), admin_security.SESSION_HEADER: second.json()["session"]}
        self.assertEqual(self.client.get("/admin/session", headers=second_headers).status_code, 200)
        audit = self.client.get("/admin/audit", headers=second_headers).json()
        records = audit["items"]
        self.assertTrue(
            any(r.get("action") == "session.replace" and r.get("target_id") == first["session_id"] for r in records),
            records,
        )

        # Another account cannot end it: the id alone is not a credential.
        self._grant("admin1", "ADMIN")
        admin1 = self.client.post("/admin/sessions", headers=_bearer("admin1")).json()
        other = self.client.post(
            "/admin/sessions", headers=_bearer("super"), json={"replaces": admin1["session_id"]}
        )
        self.assertEqual(other.status_code, 201, other.text)
        admin1_headers = {**_bearer("admin1"), admin_security.SESSION_HEADER: admin1["session"]}
        self.assertEqual(self.client.get("/admin/session", headers=admin1_headers).status_code, 200)

        # Only a well-formed id, and no other fields, are accepted.
        for body in ({"replaces": "not-an-id"}, {"replaces": first["session_id"], "role": "SUPER_ADMIN"}):
            self.assertEqual(
                self.client.post("/admin/sessions", headers=_bearer("super"), json=body).status_code, 422, body
            )

    def test_registration_cannot_ask_for_a_role(self) -> None:
        # Off by default: no public sign-up route on this server at all.
        for client in (self.client, self._start()):
            self.assertEqual(client.post("/auth/register", json={}).status_code, 404)
        # Even with the legacy routes on, role fields in the request are
        # ignored: the new account is a learner, and it cannot start an
        # admin session.
        client = self._start(legacy_routes=True, admin_routes=True)
        auth = mock.Mock()
        auth.create_user.return_value = mock.Mock(uid="learner-uid")
        auth.create_custom_token.return_value = b"custom-token"
        with mock.patch.object(main, "firebase_auth", return_value=auth):
            response = client.post(
                "/auth/register",
                json={
                    "full_name": "New Learner",
                    "username": "new_learner",
                    "email": "new@learnlite.test",
                    "password": "Long-password-1",
                    "learning_preference": "Both",
                    "role": "SUPER_ADMIN",
                    "roles": ["SUPER_ADMIN"],
                    "is_admin": True,
                    "custom_claims": {"admin": True},
                },
            )
        self.assertEqual(response.status_code, 200, response.text)
        # Only the plain account was created: no claims, no role.
        auth.create_user.assert_called_once()
        self.assertNotIn("custom_claims", auth.create_user.call_args.kwargs)
        auth.set_custom_user_claims.assert_not_called()
        role = client.get("/auth/role", headers=_bearer("learner")).json()
        self.assertFalse(role["is_admin"])
        self.assertEqual(role["roles"], [])
        self.assertEqual(role["permissions"], [])
        self.assertEqual(client.post("/admin/sessions", headers=_bearer("learner")).status_code, 403)

    def test_role_detection_ignores_role_hints_from_the_request(self) -> None:
        # The answer comes from the token's uid and the server registry only.
        for extra in (
            {"params": {"role": "SUPER_ADMIN", "is_admin": "true"}},
            {"headers": {"X-LearnLite-Role": "SUPER_ADMIN", "X-Admin": "true"}},
        ):
            headers = {**_bearer("learner"), **extra.get("headers", {})}
            response = self.client.get("/auth/role", headers=headers, params=extra.get("params"))
            self.assertEqual(response.status_code, 200, response.text)
            self.assertFalse(response.json()["is_admin"], extra)
            self.assertEqual(response.json()["roles"], [], extra)

    def test_bridge_only_mode_has_role_detection_but_no_admin_routes(self) -> None:
        client = self._start()
        self.assertEqual(client.get("/admin/summary").status_code, 404)
        self.assertEqual(client.post("/admin/sessions").status_code, 404)
        role = client.get("/auth/role", headers=_bearer("super"))
        self.assertEqual(role.status_code, 200, role.text)
        self.assertEqual(role.json()["roles"], ["SUPER_ADMIN"])

    def test_admin_mode_accepts_resource_uploads_over_one_megabyte(self) -> None:
        headers = self._session("super")
        response = self.client.post(
            "/admin/resources",
            headers=headers,
            files={"file": ("tone.mp3", b"ID3" + b"\x00" * (1024 * 1024 + 10), "audio/mpeg")},
            data={"title": "Tone"},
        )
        self.assertEqual(response.status_code, 201, response.text)


if __name__ == "__main__":
    unittest.main()
