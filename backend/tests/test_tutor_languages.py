"""English, Cebuano and Filipino support in the Tutor bridge.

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


class DetectLanguageTest(unittest.TestCase):
    def test_each_language(self) -> None:
        cases = {
            "How do I greet someone in the morning?": "English",
            "Unsaon nako pag-ingon og maayong buntag sa Subanen?": "Cebuano",
            "Unsa ang flashcard ug unsaon nako paggamit niini?": "Cebuano",
            "Paano ko sasabihin ang magandang umaga sa Subanen?": "Filipino",
            "Ano ang ibig sabihin ng flashcard?": "Filipino",
        }
        for text, language in cases.items():
            self.assertEqual(main.detect_learner_language(text), language, text)

    def test_mixed_and_edge_cases(self) -> None:
        # Taglish counts as Filipino; an English question quoting a Cebuano
        # phrase stays English; no markers at all falls back to English.
        self.assertEqual(main.detect_learner_language("Ano ang meaning ng flashcard?"), "Filipino")
        self.assertEqual(main.detect_learner_language("How do I say maayong buntag in Subanen?"), "English")
        self.assertEqual(main.detect_learner_language("gempya"), "English")
        self.assertEqual(main.detect_learner_language(""), "English")


class SystemMessageTest(unittest.TestCase):
    def test_reply_language_rule(self) -> None:
        self.assertIn("Reply in English.", main.tutor_system_message("English"))
        for language in ("Cebuano", "Filipino"):
            message = main.tutor_system_message(language)
            self.assertIn(f"Reply only in {language}.", message)
            self.assertIn("never use Spanish", message)

    def test_subanen_safety_and_pending_note_per_language(self) -> None:
        for language, note in main.PENDING_NOTE.items():
            message = main.tutor_system_message(language)
            self.assertIn("never invent Subanen words", message)
            self.assertIn(note, message)
            self.assertIn(main.ANSWER_PATTERN[language], message)

    def test_cebuano_gets_the_tagalog_word_guard(self) -> None:
        self.assertIn('"pulong" (not "salita")', main.tutor_system_message("Cebuano"))
        self.assertNotIn('"pulong"', main.tutor_system_message("Filipino"))

    def test_examples_contain_no_subanen(self) -> None:
        for question, answer in main.TUTOR_EXAMPLES.values():
            self.assertNotIn("Subanen", question + answer)


class ChatPayloadTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.sent: list[dict] = []

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ask(self, question: str, context: list | None = None, **settings) -> dict:
        def handler(request: httpx.Request) -> httpx.Response:
            self.sent.append(json.loads(request.content))
            return httpx.Response(200, json={"message": {"content": "OK"}})

        def factory(**kwargs):
            return REAL_ASYNC_CLIENT(transport=httpx.MockTransport(handler), **kwargs)

        app = main._make_app(
            main.Settings(
                database_path=Path(self._tmp.name) / "d.sqlite3",
                resource_dir=Path(self._tmp.name) / "r",
                firebase_enabled=True,
                ollama_base_url="http://ollama.test",
                **settings,
            )
        )
        app.dependency_overrides[main.get_current_uid] = lambda: "lang-test"
        body = {"messages": [{"role": "user", "content": question}]}
        if context is not None:
            body["context"] = context
        with mock.patch.object(main.httpx, "AsyncClient", side_effect=factory), TestClient(app) as client:
            response = client.post("/ai/chat", json=body)
        self.assertEqual(response.status_code, 200, response.text)
        return self.sent[-1]

    def test_cebuano_question_gets_cebuano_rule_and_example(self) -> None:
        payload = self._ask("Unsa ang flashcard ug unsaon nako paggamit niini?")
        roles = [m["role"] for m in payload["messages"]]
        self.assertEqual(roles, ["system", "user", "assistant", "user"])
        self.assertIn("Reply only in Cebuano.", payload["messages"][0]["content"])
        self.assertEqual(payload["messages"][1]["content"], main.TUTOR_EXAMPLES["Cebuano"][0])
        self.assertEqual(payload["messages"][-1]["content"], "Unsa ang flashcard ug unsaon nako paggamit niini?")

    def test_english_question_has_no_example(self) -> None:
        payload = self._ask("What is a flashcard?")
        self.assertEqual([m["role"] for m in payload["messages"]], ["system", "user"])

    def test_reply_length_and_temperature_are_bounded(self) -> None:
        payload = self._ask("What is a flashcard?", tutor_max_reply_tokens=200)
        self.assertEqual(payload["options"], {"num_predict": 200, "num_ctx": 4096, "temperature": 0.3})
        self.assertEqual(payload["model"], "qwen2.5:3b", "the model is unchanged")

    def test_context_includes_the_cebuano_meaning(self) -> None:
        payload = self._ask(
            "Paano ko sasabihin ang magandang umaga?",
            context=[
                {"english": "Good morning", "cebuano": "Maayong buntag",
                 "subanen": "gempya seselem", "status": "Pending review"},
                {"english": "Thank you", "subanen": "salamat"},
            ],
        )
        system = payload["messages"][0]["content"]
        self.assertIn('English "Good morning" / Cebuano "Maayong buntag" -> Subanen "gempya seselem" (Pending review)', system)
        self.assertIn('English "Thank you" -> Subanen "salamat" (Pending review)', system)

    def test_cebuano_field_is_validated(self) -> None:
        app_settings = dict(
            database_path=Path(self._tmp.name) / "v.sqlite3",
            resource_dir=Path(self._tmp.name) / "rv",
            firebase_enabled=True,
            ollama_base_url="http://ollama.test",
        )
        app = main._make_app(main.Settings(**app_settings))
        app.dependency_overrides[main.get_current_uid] = lambda: "lang-test"
        with TestClient(app) as client:
            response = client.post(
                "/ai/chat",
                json={
                    "messages": [{"role": "user", "content": "hi"}],
                    "context": [{"english": "a", "cebuano": "x" * 201, "subanen": "b"}],
                },
            )
        self.assertEqual(response.status_code, 422)


if __name__ == "__main__":
    unittest.main()
