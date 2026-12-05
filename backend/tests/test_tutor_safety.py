"""The Tutor's age-appropriateness rule: learners may be children, so every
Tutor system message, in every mode and reply language, tells the model to
keep answers age-appropriate and to decline harmful or adult topics.

Run from the `backend` folder:  python -m unittest discover -s tests -v
"""

import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import httpx
from fastapi.testclient import TestClient

from learnlite_api import main

REAL_ASYNC_CLIENT = httpx.AsyncClient
RULE = main.SAFETY_RULE.strip()


class TutorSafetyRuleTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.sent: list[dict] = []

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _client(self):
        def handler(request: httpx.Request) -> httpx.Response:
            body = json.loads(request.content)
            self.sent.append(body)
            if body.get("stream"):
                line = json.dumps({"message": {"content": "OK"}, "done": True})
                return httpx.Response(200, content=(line + "\n").encode())
            return httpx.Response(
                200, json={"message": {"content": "OK"}, "done_reason": "stop"}
            )

        def factory(**kwargs):
            return REAL_ASYNC_CLIENT(transport=httpx.MockTransport(handler), **kwargs)

        app = main._make_app(
            main.Settings(
                database_path=Path(self._tmp.name) / "d.sqlite3",
                resource_dir=Path(self._tmp.name) / "r",
                firebase_enabled=True,
                firebase_project_id="learnlite-f1dd5",
                firebase_admin_credentials=None,
                ollama_base_url="http://ollama.test",
                tutor_requests_per_minute=0,
            )
        )
        app.dependency_overrides[main.get_current_uid] = lambda: "safety-test"
        return mock.patch.object(main.httpx, "AsyncClient", side_effect=factory), app

    def _system_for(self, body: dict, route: str = "/ai/chat") -> str:
        patch, app = self._client()
        with patch, TestClient(app) as client:
            response = client.post(route, json=body)
        self.assertEqual(response.status_code, 200, response.text)
        return self.sent[-1]["messages"][0]["content"]

    @staticmethod
    def _ask(text: str, **extra) -> dict:
        return {"messages": [{"role": "user", "content": text}], **extra}

    def test_the_rule_names_children_and_declining(self) -> None:
        self.assertIn("children", RULE)
        self.assertIn("age-appropriate", RULE)
        self.assertIn("decline harmful or adult topics", RULE)
        self.assertIn("teacher", RULE)

    def test_every_mode_carries_the_rule(self) -> None:
        cases = {
            "general question": self._ask("Explain photosynthesis."),
            "small talk": self._ask("Good morning!"),
            "Subanen question": self._ask("What is the Subanen word for water?"),
            "learning room step": self._ask(
                "Teach me", lesson={"title": "Greetings 1", "step": "explanation"}
            ),
            "lesson passages": self._ask(
                "How do I greet an elder?",
                passages=[
                    {
                        "title": "Respect for elders",
                        "text": "Greet elders first and use their title.",
                        "source": "lesson",
                    }
                ],
            ),
        }
        for name, body in cases.items():
            with self.subTest(name):
                self.assertIn(RULE, self._system_for(body))

    def test_every_reply_language_carries_the_rule(self) -> None:
        for language in ("English", "Cebuano", "Filipino"):
            with self.subTest(language):
                system = self._system_for(self._ask("Hello there", language=language))
                self.assertIn(RULE, system)

    def test_the_streaming_route_carries_the_rule(self) -> None:
        system = self._system_for(
            {**self._ask("Explain photosynthesis."), "stream": True}, "/ai/chat/stream"
        )
        self.assertIn(RULE, system)


if __name__ == "__main__":
    unittest.main()
