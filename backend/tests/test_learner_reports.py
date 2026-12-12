"""Learner progress reports (decision D8).

Phones of signed-in learners send a progress summary to POST
/content/progress; administrators with ``learners.view`` read it.

Run from the `backend` folder:  python -m unittest discover -s tests -v
"""

import sqlite3
import time
import tempfile
from contextlib import closing
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from learnlite_api import admin_security, main

ADMIN_UID = "admin-uid"
EDITOR_UID = "editor-uid"
ANALYST_UID = "analyst-uid"

ACCOUNTS = {
    "admin": {"uid": ADMIN_UID, "email_verified": True, "email": "admin@learnlite.test"},
    "editor": {"uid": EDITOR_UID, "email_verified": True},
    "analyst": {"uid": ANALYST_UID, "email_verified": True},
    "ana": {"uid": "ana-uid", "email_verified": True, "email": "ana@learnlite.test"},
    "ben": {"uid": "ben-uid", "email_verified": True, "email": "ben@learnlite.test"},
    "unverified": {"uid": "zed-uid", "email_verified": False},
}


def _claims(token: str) -> dict:
    if token not in ACCOUNTS:
        raise ValueError("bad token")
    # A fresh sign-in, as after typing the password (admin sessions need one).
    return {"auth_time": int(time.time()), **ACCOUNTS[token]}


def _report(**overrides) -> dict:
    report = {
        "display_name": "Ana Reyes",
        "username": "ana",
        "xp": 120,
        "streak_days": 3,
        "lessons_completed": 4,
        "quiz_attempts": 5,
        "quiz_average_percent": 80,
        "vocabulary_quizzes": 2,
        "last_active_at": datetime.now(timezone.utc).isoformat(),
        "modules": [
            {"title": "Basic Greetings", "server_module_id": None, "lessons_total": 4,
             "lessons_completed": 4, "best_quiz_percent": 100},
            {"title": "Numbers", "server_module_id": 7, "lessons_total": 5,
             "lessons_completed": 0, "best_quiz_percent": None},
        ],
        "missed_words": [{"word": "water", "answer": "sawa", "misses": 3}],
    }
    report.update(overrides)
    return report


class LearnerReportsTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.db_path = Path(self._tmp.name) / "learnlite.sqlite3"
        self.settings = main.Settings(
            database_path=self.db_path,
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            firebase_admin_uids=frozenset({ADMIN_UID}),
            legacy_routes=True,
            progress_reports=True,
            ollama_base_url="http://ollama.test",
        )
        patcher = mock.patch.object(
            main, "verify_firebase_token", side_effect=lambda _s, token: _claims(token)
        )
        patcher.start()
        self.addCleanup(patcher.stop)
        self.client = self._start(self.settings)

    def _start(self, settings) -> TestClient:
        client = TestClient(main._make_app(settings))
        client.__enter__()
        self.addCleanup(client.__exit__, None, None, None)
        return client

    def _send(self, token: str, report: dict):
        return self.client.post(
            "/content/progress", json=report, headers={"Authorization": f"Bearer {token}"}
        )

    def _admin_headers(self, token: str) -> dict:
        response = self.client.post("/admin/sessions", headers={"Authorization": f"Bearer {token}"})
        self.assertEqual(response.status_code, 201, response.text)
        return {
            "Authorization": f"Bearer {token}",
            admin_security.SESSION_HEADER: response.json()["session"],
        }

    def _add_admin(self, uid: str, role: str) -> None:
        response = self.client.post(
            "/admin/admins",
            json={"uid": uid, "roles": [role]},
            headers=self._admin_headers("admin"),
        )
        self.assertEqual(response.status_code, 201, response.text)

    # ---- Learners reporting ----

    def test_learner_report_is_stored_under_the_token_uid(self) -> None:
        response = self._send("ana", _report())
        self.assertEqual(response.status_code, 200, response.text)
        # A second report replaces the first (one row per learner).
        self.assertEqual(self._send("ana", _report(xp=150)).status_code, 200)
        learners = self.client.get("/admin/learners", headers=self._admin_headers("admin")).json()
        self.assertEqual(len(learners), 1)
        ana = learners[0]
        self.assertEqual(ana["uid"], "ana-uid")
        self.assertEqual(ana["email"], "ana@learnlite.test")
        self.assertEqual(ana["display_name"], "Ana Reyes")
        self.assertEqual(ana["xp"], 150)
        self.assertEqual((ana["modules_finished"], ana["modules_total"]), (1, 2))

    def test_reporting_needs_a_verified_sign_in(self) -> None:
        self.assertEqual(self.client.post("/content/progress", json=_report()).status_code, 401)
        self.assertEqual(self._send("forged", _report()).status_code, 401)
        self.assertEqual(self._send("unverified", _report()).status_code, 403)

    def test_a_learner_cannot_report_for_someone_else(self) -> None:
        response = self._send("ana", {**_report(), "uid": "ben-uid"})
        self.assertEqual(response.status_code, 422)

    def test_invalid_or_oversized_reports_are_refused(self) -> None:
        self.assertEqual(self._send("ana", _report(quiz_average_percent=140)).status_code, 422)
        self.assertEqual(self._send("ana", _report(xp=-1)).status_code, 422)
        words = [{"word": f"w{i}", "answer": "", "misses": 1} for i in range(21)]
        self.assertEqual(self._send("ana", _report(missed_words=words)).status_code, 422)

    def test_reporting_works_in_bridge_only_mode(self) -> None:
        bridge = self._start(main.Settings(**{**self.settings.__dict__, "legacy_routes": False}))
        response = bridge.post(
            "/content/progress", json=_report(), headers={"Authorization": "Bearer ana"}
        )
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual(bridge.get("/admin/learners").status_code, 404)

    # ---- Administrators reading ----

    def test_learner_detail_and_class_report(self) -> None:
        self._send("ana", _report())
        old = (datetime.now(timezone.utc) - timedelta(days=30)).isoformat()
        self._send(
            "ben",
            _report(
                display_name="Ben", username="ben", quiz_average_percent=60, last_active_at=old,
                modules=[{"title": "Basic Greetings", "lessons_total": 4, "lessons_completed": 2}],
                missed_words=[{"word": "water", "answer": "sawa", "misses": 2},
                              {"word": "fire", "answer": "", "misses": 1}],
            ),
        )
        headers = self._admin_headers("admin")
        detail = self.client.get("/admin/learners/ana-uid", headers=headers).json()
        self.assertEqual(detail["missed_words"], [{"word": "water", "answer": "sawa", "misses": 3}])
        self.assertEqual(len(detail["modules"]), 2)
        self.assertEqual(self.client.get("/admin/learners/nobody", headers=headers).status_code, 404)

        report = self.client.get("/admin/reports/class", headers=headers).json()
        self.assertEqual(report["learners"], 2)
        self.assertEqual(report["active_last_7_days"], 1)
        self.assertEqual(report["quiz_average_percent"], 70)
        greetings = next(m for m in report["modules"] if m["title"] == "Basic Greetings")
        self.assertEqual(
            (greetings["learners"], greetings["started"], greetings["finished"],
             greetings["average_completion_percent"]),
            (2, 2, 1, 75),
        )
        self.assertEqual(report["missed_words"][0], {"word": "water", "answer": "sawa", "misses": 5})

    def test_only_roles_with_learners_view_can_read(self) -> None:
        self._send("ana", _report())
        self._add_admin(EDITOR_UID, "CONTENT_MANAGER")
        self._add_admin(ANALYST_UID, "ANALYST")
        editor = self._admin_headers("editor")
        for path in ("/admin/learners", "/admin/learners/ana-uid", "/admin/reports/class"):
            self.assertEqual(self.client.get(path, headers=editor).status_code, 403, path)
        analyst = self._admin_headers("analyst")
        self.assertEqual(self.client.get("/admin/learners", headers=analyst).status_code, 200)
        # A learner is never an administrator.
        self.assertEqual(
            self.client.get("/admin/learners", headers={"Authorization": "Bearer ana"}).status_code, 403
        )

    def test_servers_seeded_before_the_permission_get_it_once(self) -> None:
        # Simulate a server seeded before learners.view existed.
        with closing(sqlite3.connect(self.db_path)) as connection, connection:
            connection.execute(
                "DELETE FROM admin_role_permissions WHERE permission = 'learners.view'"
            )
            connection.execute("DELETE FROM admin_settings WHERE key LIKE 'seeded_permission:%'")
        self._start(self.settings)  # restart
        with closing(sqlite3.connect(self.db_path)) as connection, connection:
            roles = {
                row[0] for row in connection.execute(
                    "SELECT role FROM admin_role_permissions WHERE permission = 'learners.view'"
                )
            }
        self.assertEqual(roles, {"ADMIN", "ANALYST"})

        # Removed on purpose by a Super Admin: not granted again on restart.
        with closing(sqlite3.connect(self.db_path)) as connection, connection:
            connection.execute(
                "DELETE FROM admin_role_permissions WHERE role = 'ANALYST' AND permission = 'learners.view'"
            )
        self._start(self.settings)
        with closing(sqlite3.connect(self.db_path)) as connection, connection:
            analyst = connection.execute(
                "SELECT 1 FROM admin_role_permissions WHERE role = 'ANALYST' AND permission = 'learners.view'"
            ).fetchone()
        self.assertIsNone(analyst)


if __name__ == "__main__":
    unittest.main()
