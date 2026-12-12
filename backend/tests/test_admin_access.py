"""Admin routes: only verified accounts listed in FIREBASE_ADMIN_UIDS get in.

The admin interface (web build of the LearnLite app) and the student
interface share one Firebase project; this server decides who is an
administrator.

Run from the `backend` folder:  python -m unittest discover -s tests -v
"""

import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from learnlite_api import main

ADMIN_UID = "admin-uid"
LEARNER_UID = "learner-uid"

# Every admin route, with a body where one is required.
ADMIN_REQUESTS = [
    ("get", "/admin/session", None),
    ("get", "/admin/summary", None),
    ("get", "/admin/modules", None),
    ("post", "/admin/modules", {"title": "T", "description": "D", "lessons": []}),
    ("patch", "/admin/modules/1/publication", {"is_published": True}),
    ("delete", "/admin/modules/1", None),
    ("get", "/admin/dictionary", None),
    ("post", "/admin/dictionary", {"subanen_word": "a", "english_translation": "b"}),
    ("patch", "/admin/dictionary/1", {"is_verified": True}),
    ("delete", "/admin/dictionary/1", None),
]


def _claims(token: str) -> dict:
    """Fake Firebase verification: the token text names the account."""
    table = {
        "admin": {"uid": ADMIN_UID, "email_verified": True},
        "learner": {"uid": LEARNER_UID, "email_verified": True},
        "admin-unverified": {"uid": ADMIN_UID, "email_verified": False},
    }
    if token not in table:
        raise ValueError("bad token")
    # A fresh sign-in, as after typing the password (admin sessions need one).
    return {"auth_time": int(time.time()), **table[token]}


class AdminAccessTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        settings = main.Settings(
            database_path=Path(self._tmp.name) / "learnlite.sqlite3",
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            firebase_admin_uids=frozenset({ADMIN_UID}),
            legacy_routes=True,
            ollama_base_url="http://ollama.test",
        )
        patcher = mock.patch.object(
            main, "verify_firebase_token", side_effect=lambda _s, token: _claims(token)
        )
        patcher.start()
        self.addCleanup(patcher.stop)
        self.client = TestClient(main._make_app(settings))
        self.client.__enter__()
        self.addCleanup(self.client.__exit__, None, None, None)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _session(self, token: str) -> str:
        response = self.client.post("/admin/sessions", headers={"Authorization": f"Bearer {token}"})
        self.assertEqual(response.status_code, 201, response.text)
        return response.json()["session"]

    def _call(self, method: str, path: str, body, token: str | None, session: str | None = None):
        headers = {"Authorization": f"Bearer {token}"} if token else {}
        if session:
            headers[main.admin_security.SESSION_HEADER] = session
        kwargs = {"headers": headers}
        if body is not None:
            kwargs["json"] = body
        return getattr(self.client, method)(path, **kwargs)

    def test_learner_is_refused_on_every_admin_route(self) -> None:
        for method, path, body in ADMIN_REQUESTS:
            response = self._call(method, path, body, "learner")
            self.assertEqual(response.status_code, 403, f"{method} {path}")
            self.assertEqual(response.json()["detail"], "Administrator access is required.")

    def test_missing_or_invalid_token_is_refused(self) -> None:
        for method, path, body in ADMIN_REQUESTS:
            self.assertEqual(self._call(method, path, body, None).status_code, 401, path)
            self.assertEqual(self._call(method, path, body, "forged").status_code, 401, path)

    def test_unverified_admin_is_refused(self) -> None:
        response = self._call("get", "/admin/session", None, "admin-unverified")
        self.assertEqual(response.status_code, 403)
        self.assertEqual(response.json()["detail"], "Verify your email before continuing.")

    def test_admin_without_session_is_refused(self) -> None:
        response = self._call("get", "/admin/summary", None, "admin")
        self.assertEqual(response.status_code, 401)
        self.assertEqual(response.json()["detail"], main.admin_security.SESSION_ENDED)

    def test_listed_admin_is_allowed(self) -> None:
        session = self._session("admin")
        who = self._call("get", "/admin/session", None, "admin", session).json()
        self.assertTrue(who["is_admin"])
        self.assertEqual(who["uid"], ADMIN_UID)
        self.assertEqual(self._call("get", "/admin/summary", None, "admin", session).status_code, 200)
        created = self._call(
            "post",
            "/admin/modules",
            {"title": "T", "description": "D", "lessons": [{"title": "L", "content": "C"}]},
            "admin",
            session,
        )
        self.assertEqual(created.status_code, 201, created.text)


if __name__ == "__main__":
    unittest.main()
