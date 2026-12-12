"""Quiz questions in admin module editing (IT311 PIT stage 4, requirement 7).

Quiz questions are part of a lesson (``LessonInput.quiz``). The server
refuses incomplete or duplicate questions and choices, refuses a save over
someone else's newer change, audits how many questions changed, and sends
the saved questions to learners' phones through /content/sync.

Run from the `backend` folder:  python -m pytest tests/test_module_quiz.py
"""

import json
import time
import sqlite3
import tempfile
import unittest
from contextlib import closing
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from learnlite_api import admin_security, main

ACCOUNTS = {
    "super": {"uid": "super-uid", "email_verified": True},
    "editor": {"uid": "editor-uid", "email_verified": True},
    "ana": {"uid": "ana-uid", "email_verified": True},
}


def _claims(token: str) -> dict:
    if token not in ACCOUNTS:
        raise ValueError("bad token")
    # A fresh sign-in, as after typing the password (admin sessions need one).
    return {"auth_time": int(time.time()), **ACCOUNTS[token]}


def _question(**overrides) -> dict:
    question = {
        "question": "What does 'gempia' mean?",
        "choices": ["Good", "Water", "House"],
        "correct_answer_index": 0,
        "explanation": "Gempia means good.",
    }
    question.update(overrides)
    return question


def _module(quiz: list[dict], **overrides) -> dict:
    module = {
        "title": "Greetings",
        "description": "Everyday greetings.",
        "lessons": [{"title": "Hello", "content": "Saying hello.", "quiz": quiz}],
    }
    module.update(overrides)
    return module


class ModuleQuizTest(unittest.TestCase):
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
            firebase_admin_uids=frozenset({"super-uid"}),
            admin_routes=True,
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
        self.super = self._session("super")
        response = self.client.post(
            "/admin/admins", json={"uid": "editor-uid", "roles": ["CONTENT_MANAGER"]}, headers=self.super
        )
        self.assertEqual(response.status_code, 201, response.text)
        self.editor = self._session("editor")

    def _session(self, token: str) -> dict:
        response = self.client.post("/admin/sessions", headers={"Authorization": f"Bearer {token}"})
        self.assertEqual(response.status_code, 201, response.text)
        return {
            "Authorization": f"Bearer {token}",
            admin_security.SESSION_HEADER: response.json()["session"],
        }

    def create(self, quiz: list[dict]):
        return self.client.post("/admin/modules", json=_module(quiz), headers=self.editor)

    def test_valid_quiz_is_saved_with_answers_for_admins(self) -> None:
        response = self.create([_question(), _question(question="What is 'danum'?", correct_answer_index=1)])
        self.assertEqual(response.status_code, 201, response.text)
        quiz = response.json()["lessons"][0]["quiz"]
        self.assertEqual(len(quiz), 2)
        self.assertEqual(quiz[1]["correct_answer_index"], 1)
        self.assertIn("updated_at", response.json())

    def test_incomplete_or_duplicate_questions_are_refused(self) -> None:
        cases = {
            "blank choice": [_question(choices=["Good", "  ", "House"])],
            "same choice twice": [_question(choices=["Good", " good ", "House"])],
            "one choice": [_question(choices=["Good"])],
            "seven choices": [_question(choices=[f"Choice {i}" for i in range(7)])],
            "answer outside the choices": [_question(correct_answer_index=3)],
            "negative answer": [_question(correct_answer_index=-1)],
            "blank question": [_question(question="   ")],
            "same question twice": [_question(), _question(question="  WHAT does 'gempia'  mean? ")],
        }
        for name, quiz in cases.items():
            with self.subTest(case=name):
                response = self.create(quiz)
                self.assertEqual(response.status_code, 422, response.text)
                self.assertIsInstance(response.json()["detail"], str)
        with closing(sqlite3.connect(self.db_path)) as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM modules").fetchone()[0], 0)

    def test_stale_save_is_refused_and_changes_nothing(self) -> None:
        created = self.create([_question()]).json()
        module_id, opened_at = created["id"], created["updated_at"]
        first = self.client.put(
            f"/admin/modules/{module_id}",
            json=_module([_question(), _question(question="Second?")], expected_updated_at=opened_at),
            headers=self.editor,
        )
        self.assertEqual(first.status_code, 200, first.text)
        # A second editor who opened the module before that save.
        stale = self.client.put(
            f"/admin/modules/{module_id}",
            json=_module([], expected_updated_at=opened_at),
            headers=self.super,
        )
        self.assertEqual(stale.status_code, 409)
        saved = self.client.get("/admin/modules", headers=self.editor).json()[0]
        self.assertEqual(len(saved["lessons"][0]["quiz"]), 2)
        # Without expected_updated_at (older consoles) the save still works.
        response = self.client.put(f"/admin/modules/{module_id}", json=_module([]), headers=self.super)
        self.assertEqual(response.status_code, 200)

    def test_publishing_returns_the_new_updated_at_for_the_next_save(self) -> None:
        created = self.create([_question()]).json()
        published = self.client.patch(
            f"/admin/modules/{created['id']}/publication", json={"is_published": True}, headers=self.super
        )
        self.assertEqual(published.status_code, 200, published.text)
        updated_at = published.json()["updated_at"]
        listed = self.client.get("/admin/modules", headers=self.editor).json()[0]
        self.assertEqual(listed["updated_at"], updated_at)
        # The console keeps that value, so its next save is not a false conflict.
        saved = self.client.put(
            f"/admin/modules/{created['id']}",
            json=_module([_question()], expected_updated_at=updated_at),
            headers=self.editor,
        )
        self.assertEqual(saved.status_code, 200, saved.text)

    def test_quiz_changes_are_audited(self) -> None:
        created = self.create([_question()]).json()
        self.client.put(
            f"/admin/modules/{created['id']}",
            json=_module([_question(), _question(question="Second?")]),
            headers=self.editor,
        )
        with closing(sqlite3.connect(self.db_path)) as db:
            detail = db.execute(
                "SELECT detail FROM admin_audit_logs WHERE action = 'module.update' ORDER BY seq DESC LIMIT 1"
            ).fetchone()[0]
        detail = json.loads(detail)
        self.assertEqual(detail["quiz_questions_before"], 1)
        self.assertEqual(detail["quiz_questions"], 2)

    def test_published_quiz_reaches_learners_for_offline_grading(self) -> None:
        created = self.create([_question()]).json()
        self.client.patch(
            f"/admin/modules/{created['id']}/publication", json={"is_published": True}, headers=self.super
        )
        modules = self.client.get(
            "/content/sync", headers={"Authorization": "Bearer ana"}
        ).json()["modules"]
        quiz = modules[0]["lessons"][0]["quiz"]
        self.assertEqual(quiz[0]["question"], "What does 'gempia' mean?")
        self.assertEqual(quiz[0]["correct_answer_index"], 0)


if __name__ == "__main__":
    unittest.main()
