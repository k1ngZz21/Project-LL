"""Admin session lifetime and binding (admin_security.AdminSecurity).

A session started with POST /admin/sessions is refused, and closed for good,
when it is past its maximum age, idle too long, presented with another
account's Firebase token, ended by logout, or unknown. Only a hash of the
session secret is stored.

Run from the `backend` folder:  python -m pytest tests/test_admin_sessions.py
"""

import sqlite3
import tempfile
import time
import unittest
from contextlib import closing
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from learnlite_api import admin_security, main

SESSION = admin_security.SESSION_HEADER
SIGNED_IN = int(time.time()) - 30
ACCOUNTS = {
    "super": {"uid": "super-uid", "email_verified": True, "auth_time": SIGNED_IN},
    "other": {"uid": "other-uid", "email_verified": True, "auth_time": SIGNED_IN},
    "learner": {"uid": "learner-uid", "email_verified": True, "auth_time": SIGNED_IN},
}
# Needs only a valid session (no permission).
SESSION_ROUTE = "/admin/sessions"


def _claims(_settings, token: str) -> dict:
    if token not in ACCOUNTS:
        raise ValueError("bad token")
    return ACCOUNTS[token]


def _bearer(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


class AdminSessionTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.db_path = Path(self._tmp.name) / "learnlite.sqlite3"
        patcher = mock.patch.object(main, "verify_firebase_token", side_effect=_claims)
        patcher.start()
        self.addCleanup(patcher.stop)
        settings = main.Settings(
            database_path=self.db_path,
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            firebase_admin_uids=frozenset({"super-uid", "other-uid"}),
            admin_routes=True,
            ollama_base_url="http://ollama.test",
        )
        self.client = TestClient(main._make_app(settings))
        self.client.__enter__()
        self.addCleanup(self.client.__exit__, None, None, None)

    def session(self, token: str = "super") -> dict[str, str]:
        response = self.client.post("/admin/sessions", headers=_bearer(token))
        self.assertEqual(response.status_code, 201, response.text)
        return {**_bearer(token), SESSION: response.json()["session"]}

    def get(self, headers: dict[str, str]):
        return self.client.get(SESSION_ROUTE, headers=headers)

    def move_back(self, secret: str, column: str, minutes: int) -> None:
        """Moves a session timestamp into the past, as if time had passed."""
        assert column in {"last_seen_at", "expires_at"}
        with closing(sqlite3.connect(self.db_path)) as connection:
            connection.execute(
                f"UPDATE admin_sessions SET {column} = "
                f"strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-{int(minutes)} minutes') "
                "WHERE token_hash = ?",
                (admin_security._hash_secret(secret),),
            )
            connection.commit()

    def revoke_reason(self, secret: str) -> str | None:
        with closing(sqlite3.connect(self.db_path)) as connection:
            row = connection.execute(
                "SELECT revoke_reason FROM admin_sessions WHERE token_hash = ?",
                (admin_security._hash_secret(secret),),
            ).fetchone()
        return row[0]

    def test_a_fresh_session_works(self) -> None:
        self.assertEqual(self.get(self.session()).status_code, 200)

    def test_idle_session_is_refused_and_closed(self) -> None:
        headers = self.session()
        self.move_back(headers[SESSION], "last_seen_at", 61)  # idle limit: 60
        self.assertEqual(self.get(headers).status_code, 401)
        self.assertEqual(self.revoke_reason(headers[SESSION]), "idle")

    def test_expired_session_is_refused_and_closed(self) -> None:
        headers = self.session()
        self.move_back(headers[SESSION], "expires_at", 1)
        self.assertEqual(self.get(headers).status_code, 401)
        self.assertEqual(self.revoke_reason(headers[SESSION]), "expired")

    def test_session_with_another_admins_token_is_closed_for_both(self) -> None:
        headers = self.session("super")
        stolen = {**_bearer("other"), SESSION: headers[SESSION]}
        self.assertEqual(self.get(stolen).status_code, 401)
        # Treated as stolen: the owner cannot use it any more either.
        self.assertEqual(self.get(headers).status_code, 401)
        self.assertEqual(self.revoke_reason(headers[SESSION]), "uid_mismatch")

    def test_learner_token_with_an_admin_session_is_refused(self) -> None:
        headers = self.session("super")
        response = self.get({**_bearer("learner"), SESSION: headers[SESSION]})
        self.assertIn(response.status_code, (401, 403))

    def test_session_cannot_be_reused_after_logout(self) -> None:
        headers = self.session()
        self.assertEqual(
            self.client.delete("/admin/sessions/current", headers=headers).status_code, 204
        )
        self.assertEqual(self.get(headers).status_code, 401)

    def test_unknown_empty_or_missing_session_is_refused(self) -> None:
        for value in ("A" * 43, "x", ""):
            with self.subTest(value=value):
                response = self.get({**_bearer("super"), SESSION: value})
                self.assertIn(response.status_code, (401, 403))
        self.assertIn(self.get(_bearer("super")).status_code, (401, 403))

    def test_session_without_a_firebase_token_is_refused(self) -> None:
        headers = self.session()
        self.assertEqual(self.get({SESSION: headers[SESSION]}).status_code, 401)

    def test_only_a_hash_of_the_secret_is_stored(self) -> None:
        secret = self.session()[SESSION]
        with closing(sqlite3.connect(self.db_path)) as connection:
            dump = "\n".join(connection.iterdump())
        self.assertNotIn(secret, dump)
        self.assertIn(admin_security._hash_secret(secret), dump)


if __name__ == "__main__":
    unittest.main()
