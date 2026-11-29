"""Off-device progress backup (tester report: reinstall reset progress).

Run from the `backend` folder:  python -m unittest discover -s tests -v
"""

import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from learnlite_api import main, progress_backup

ACCOUNTS = {
    "ana": {"uid": "ana-uid", "email_verified": True, "email": "ana@learnlite.test"},
    "ben": {"uid": "ben-uid", "email_verified": True, "email": "ben@learnlite.test"},
    "unverified": {"uid": "zed-uid", "email_verified": False},
}

PHONE_A = "device-aaaa-1111"
PHONE_B = "device-bbbb-2222"


def _claims(token: str) -> dict:
    if token not in ACCOUNTS:
        raise ValueError("bad token")
    return ACCOUNTS[token]


def _profile(name="Ana Reyes", at="2026-11-20T08:00:00Z", completed=True) -> dict:
    return {
        "full_name": name,
        "nickname": "Ana",
        "avatar_id": "weaver",
        "outfit_color": "red",
        "avatar_completed": completed,
        "learning_preference": "both",
        "updated_at": at,
    }


class LearnerBackupRoutesTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        settings = main.Settings(
            database_path=Path(tmp.name) / "learnlite.sqlite3",
            resource_dir=Path(tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            firebase_admin_uids=frozenset(),
            ollama_base_url="http://ollama.test",
        )
        patcher = mock.patch.object(
            main, "verify_firebase_token", side_effect=lambda _s, token: _claims(token)
        )
        patcher.start()
        self.addCleanup(patcher.stop)
        # Default bridge-only mode: the route must be served there.
        self.client = TestClient(main._make_app(settings))
        self.client.__enter__()
        self.addCleanup(self.client.__exit__, None, None, None)

    def _put(self, token: str, body: dict):
        return self.client.put(
            "/learner/backup", json=body, headers={"Authorization": f"Bearer {token}"}
        )

    def _get(self, token: str):
        return self.client.get("/learner/backup", headers={"Authorization": f"Bearer {token}"})

    def test_fresh_install_restores_profile_and_progress(self) -> None:
        # Phone A: real profile and progress.
        response = self._put("ana", {
            "device_id": PHONE_A,
            "profile": _profile(),
            "xp_by_device": {PHONE_A: 140},
            "lessons": [{"module": "bundled:greetings", "lesson": 0, "completed_at": "2026-11-20T09:00:00Z"}],
            "positions": [{"module": "bundled:greetings", "last_lesson_index": 0, "updated_at": "2026-11-20T09:00:00Z"}],
        })
        self.assertEqual(response.status_code, 200, response.text)

        # Reinstall: the new phone has an empty profile and must not erase it.
        response = self._put("ana", {"device_id": PHONE_B})
        self.assertEqual(response.status_code, 200, response.text)
        backup = response.json()["backup"]
        self.assertTrue(backup["profile"]["avatar_completed"])
        self.assertEqual(backup["profile"]["full_name"], "Ana Reyes")
        self.assertEqual(backup["xp_by_device"], {PHONE_A: 140})
        self.assertEqual(len(backup["lessons"]), 1)

        got = self._get("ana").json()
        self.assertTrue(got["exists"])
        self.assertEqual(got["backup"], backup)

    def test_each_account_sees_only_its_own_backup(self) -> None:
        self._put("ana", {"device_id": PHONE_A, "profile": _profile()})
        got = self._get("ben").json()
        self.assertFalse(got["exists"])
        self.assertIsNone(got["backup"])

    def test_an_empty_first_snapshot_stores_nothing(self) -> None:
        response = self._put("ben", {"device_id": PHONE_A})
        self.assertEqual(response.status_code, 200)
        self.assertFalse(response.json()["exists"])
        self.assertFalse(self._get("ben").json()["exists"])

    def test_sign_in_is_required_and_must_be_verified(self) -> None:
        self.assertEqual(self.client.get("/learner/backup").status_code, 401)
        self.assertIn(self._get("unverified").status_code, (401, 403))
        self.assertIn(self._put("nobody", {}).status_code, (401, 403))

    def test_bad_items_are_refused(self) -> None:
        for body in [
            {"lessons": [{"module": "local:3", "lesson": 0, "completed_at": "2026-11-20T09:00:00Z"}]},
            {"xp_by_device": {PHONE_A: -5}},
            {"unexpected": True},
            {"version": 99},
        ]:
            with self.subTest(body=body):
                self.assertEqual(self._put("ana", body).status_code, 422)

    def test_concurrent_phones_both_land(self) -> None:
        errors = []

        def push(device: str, lesson: int) -> None:
            response = self._put("ana", {
                "device_id": device,
                "xp_by_device": {device: 10},
                "lessons": [{"module": "bundled:greetings", "lesson": lesson, "completed_at": "2026-11-21T09:00:00Z"}],
            })
            if response.status_code != 200:
                errors.append(response.text)

        threads = [threading.Thread(target=push, args=(d, i)) for i, d in enumerate([PHONE_A, PHONE_B])]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()
        self.assertEqual(errors, [])
        backup = self._get("ana").json()["backup"]
        self.assertEqual(backup["xp_by_device"], {PHONE_A: 10, PHONE_B: 10})
        self.assertEqual(len(backup["lessons"]), 2)


class MergeRulesTest(unittest.TestCase):
    def _b(self, **data) -> progress_backup.ProgressBackup:
        return progress_backup.ProgressBackup.model_validate(data)

    def test_newest_profile_wins_and_none_never_erases(self) -> None:
        old = self._b(profile=_profile("Old", "2026-11-01T00:00:00Z"))
        new = self._b(profile=_profile("New", "2026-11-02T00:00:00Z"))
        self.assertEqual(progress_backup.merge(old, new).profile.full_name, "New")
        self.assertEqual(progress_backup.merge(new, old).profile.full_name, "New")
        self.assertEqual(progress_backup.merge(new, self._b()).profile.full_name, "New")

    def test_offsets_compare_as_instants(self) -> None:
        utc = self._b(profile=_profile("UTC", "2026-11-02T01:00:00Z"))
        manila = self._b(profile=_profile("Manila", "2026-11-02T08:30:00+08:00"))  # 00:30Z
        self.assertEqual(progress_backup.merge(utc, manila).profile.full_name, "UTC")

    def test_xp_adds_across_phones_and_never_shrinks(self) -> None:
        stored = self._b(xp_by_device={PHONE_A: 300})
        merged = progress_backup.merge(stored, self._b(xp_by_device={PHONE_A: 120, PHONE_B: 50}))
        self.assertEqual(merged.xp_by_device, {PHONE_A: 300, PHONE_B: 50})

    def test_lessons_keep_first_completion(self) -> None:
        a = self._b(lessons=[{"module": "server:7", "lesson": 1, "completed_at": "2026-11-05T00:00:00Z"}])
        b = self._b(lessons=[{"module": "server:7", "lesson": 1, "completed_at": "2026-11-03T00:00:00Z"}])
        merged = progress_backup.merge(a, b)
        self.assertEqual(len(merged.lessons), 1)
        self.assertEqual(merged.lessons[0].completed_at.day, 3)

    def test_word_progress_newest_wins_per_word(self) -> None:
        a = self._b(words=[
            {"key": "w1", "learned": True, "updated_at": "2026-11-05T00:00:00Z"},
            {"key": "w2", "learned": False, "updated_at": "2026-11-01T00:00:00Z"},
        ])
        b = self._b(words=[
            {"key": "w1", "learned": False, "updated_at": "2026-11-04T00:00:00Z"},
            {"key": "w2", "learned": True, "updated_at": "2026-11-02T00:00:00Z"},
        ])
        merged = {w.key: w.learned for w in progress_backup.merge(a, b).words}
        self.assertEqual(merged, {"w1": True, "w2": True})

    def test_quizzes_and_bonuses_are_unions_without_duplicates(self) -> None:
        quiz = {"module": "server:7", "lesson": 0, "score": 80, "total": 5, "correct": 4,
                "completed_at": "2026-11-05T00:00:00Z"}
        bonus = {"type": "daily_bonus_awarded", "entity": "2026-11-05", "created_at": "2026-11-05T00:00:00Z"}
        a = self._b(quizzes=[quiz], bonuses=[bonus])
        b = self._b(quizzes=[quiz, {**quiz, "score": 100, "correct": 5}], bonuses=[bonus])
        merged = progress_backup.merge(a, b)
        self.assertEqual(len(merged.quizzes), 2)
        self.assertEqual(len(merged.bonuses), 1)


if __name__ == "__main__":
    unittest.main()
