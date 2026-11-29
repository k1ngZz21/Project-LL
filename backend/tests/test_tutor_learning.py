"""Tutor learning features: Learning Room lessons, learner levels, explicit
language switches, greetings, quoted examples and cut-off replies.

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

GREETING = {"english": "good morning", "subanen": "Zorvan greet", "status": "Pending review"}


class LanguageSwitchTest(unittest.TestCase):
    def test_explicit_requests_switch_the_language(self) -> None:
        for text, language in (
            ("Please explain it in Cebuano", "Cebuano"),
            ("sa bisaya lang", "Cebuano"),
            ("English please", "English"),
            ("Can you answer in Tagalog?", "Filipino"),
            ("Ipaliwanag mo sa Filipino", "Filipino"),
        ):
            self.assertEqual(main.requested_language_switch(text), language, text)

    def test_word_questions_are_not_switch_requests(self) -> None:
        for text in (
            "How do I say thank you in Cebuano?",
            "What is good morning in Tagalog and Cebuano?",
            "What is a flashcard?",
        ):
            self.assertIsNone(main.requested_language_switch(text), text)

    def test_switch_wins_and_then_sticks_for_follow_ups(self) -> None:
        messages = [
            {"role": "user", "content": "Unsa ang flashcard?"},
            {"role": "assistant", "content": "Ang flashcard usa ka gamay nga kard."},
            {"role": "user", "content": "Please answer in English"},
            {"role": "assistant", "content": "A flashcard is a small card."},
            {"role": "user", "content": "ok, why?"},
        ]
        self.assertEqual(main.conversation_language(messages), "English")
        self.assertEqual(main.conversation_language(messages[:3]), "English")
        self.assertEqual(main.conversation_language(messages[:1]), "Cebuano")


class SmallTalkTest(unittest.TestCase):
    def test_greeting_questions_are_small_talk(self) -> None:
        for text in ("How are you?", "Kumusta?", "hello teacher, how are you?"):
            self.assertTrue(main.is_small_talk(text), text)
        for text in ("good?", "How are verbs used?", "how do I say hello"):
            self.assertFalse(main.is_small_talk(text), text)


class BridgeLearningTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.sent: list[dict] = []

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _client(self, handler):
        def factory(**kwargs):
            return REAL_ASYNC_CLIENT(transport=httpx.MockTransport(handler), **kwargs)

        app = main._make_app(
            main.Settings(
                database_path=Path(self._tmp.name) / "d.sqlite3",
                resource_dir=Path(self._tmp.name) / "r",
                firebase_enabled=True,
                ollama_base_url="http://ollama.test",
                tutor_requests_per_minute=0,
            )
        )
        app.dependency_overrides[main.get_current_uid] = lambda: "learning-test"
        return mock.patch.object(main.httpx, "AsyncClient", side_effect=factory), app

    def _post(self, body: dict, reply: str = "OK", done_reason: str | None = None) -> httpx.Response:
        def handler(request: httpx.Request) -> httpx.Response:
            self.sent.append(json.loads(request.content))
            return httpx.Response(
                200, json={"message": {"content": reply}, "done_reason": done_reason}
            )

        patch, app = self._client(handler)
        with patch, TestClient(app) as client:
            return client.post("/ai/chat", json=body)

    @staticmethod
    def _ask(text: str, **extra) -> dict:
        return {"messages": [{"role": "user", "content": text}], **extra}

    def _system(self) -> str:
        return self.sent[-1]["messages"][0]["content"]

    def test_greeting_that_matches_the_workbook_is_still_small_talk(self) -> None:
        response = self._post(self._ask("Good morning!", context=[GREETING]))
        self.assertEqual(response.status_code, 200, response.text)
        system = self._system()
        self.assertIn("small talk", system)
        self.assertNotIn("Zorvan greet", system)

    def test_asking_about_the_subanen_greeting_keeps_the_workbook_words(self) -> None:
        self._post(self._ask("good morning in subanen", context=[GREETING]))
        system = self._system()
        self.assertNotIn("small talk", system)
        self.assertIn("Zorvan greet", system)

    def test_level_adds_its_rule_and_is_validated(self) -> None:
        self._post(self._ask("What is a greeting?", level="beginner"))
        self.assertIn(main.LEVEL_RULES["beginner"], self._system())
        self.assertEqual(self._post(self._ask("Hi", level="expert")).status_code, 422)

    def test_lesson_adds_the_learning_room_rule(self) -> None:
        body = self._ask(
            "Teach me this lesson.",
            context=[GREETING],
            lesson={"title": 'Basic "Greetings"', "step": "explanation"},
            language="English",
        )
        response = self._post(body)
        self.assertEqual(response.status_code, 200, response.text)
        system = self._system()
        self.assertIn('workbook lesson "Basic Greetings"', system)
        self.assertIn(main.LESSON_STEP_RULES["explanation"], system)
        self.assertIn("Zorvan greet", system)
        # The lesson keeps the workbook rules.
        self.assertIn("never invent Subanen words", system)

    def test_greeting_inside_a_lesson_is_not_small_talk(self) -> None:
        self._post(self._ask("hello", context=[GREETING], lesson={"title": "Greetings"}))
        self.assertNotIn("small talk", self._system())
        self.assertIn(main.LESSON_STEP_RULES["question"], self._system())

    def test_lesson_is_validated(self) -> None:
        for lesson in ("Greetings", {"title": ""}, {"title": "x" * 81},
                       {"title": '""'}, {"title": "Greetings", "step": "dance"}):
            response = self._post(self._ask("Teach me", lesson=lesson))
            self.assertEqual(response.status_code, 422, lesson)

    def test_quoted_plain_examples_in_a_lesson_are_kept(self) -> None:
        reply = ('In Subanen greetings show "respect for elders". '
                 'You can say "Zorvan greet" in the morning.')
        response = self._post(
            self._ask("Give me an example", context=[GREETING], lesson={"title": "Greetings"}),
            reply=reply,
        )
        self.assertEqual(response.json()["response"], reply)

    def test_cebuano_passed_off_as_subanen_is_still_blocked(self) -> None:
        response = self._post(
            self._ask("What is good morning?"), reply='In Subanen it is "maayong buntag".'
        )
        self.assertEqual(response.json()["response"], main.NO_VERIFIED_WORD["English"])

    def test_cut_off_reply_is_flagged(self) -> None:
        response = self._post(
            self._ask("What is a greeting?"),
            reply="A greeting is a friendly word. You say it when you me",
            done_reason="length",
        )
        self.assertEqual(response.json()["response"], "A greeting is a friendly word.")
        self.assertTrue(response.json()["truncated"])
        finished = self._post(self._ask("What is a greeting?"), reply="A kind word.")
        self.assertNotIn("truncated", finished.json())

    def test_cut_off_stream_is_flagged(self) -> None:
        chunks = [
            {"message": {"content": "A greeting is a kind word. You say it wh"}, "done": False},
            {"message": {"content": ""}, "done": True, "done_reason": "length"},
        ]
        body = "".join(json.dumps(chunk) + "\n" for chunk in chunks).encode()
        patch, app = self._client(lambda request: httpx.Response(200, content=body))
        with patch, TestClient(app) as client:
            response = client.post("/ai/chat/stream", json=self._ask("What is a greeting?"))
        done = json.loads(response.text.splitlines()[-1])
        self.assertEqual(done["type"], "done")
        self.assertEqual(done["response"], "A greeting is a kind word.")
        self.assertTrue(done["truncated"])


class LanguageMixingTest(unittest.TestCase):
    def test_tagalog_in_cebuano_and_cebuano_in_filipino_are_found(self) -> None:
        live = "Ang flashcard ay isang kard sa pulong, ug may salita sa unga halip."
        self.assertEqual(main.language_mixing(live, "Cebuano"), ["ay", "isang", "salita"])
        self.assertEqual(
            main.language_mixing("Ang flashcard ay isang kard. Dili ito mahal, kini usa ka kard.", "Filipino"),
            ["dili", "kini", "usa"],
        )

    def test_clean_replies_quotes_and_single_loans_pass(self) -> None:
        self.assertEqual(main.language_mixing("Ang flashcard usa ka gamay nga kard.", "Cebuano"), [])
        self.assertEqual(main.language_mixing("Ang flashcard ay isang maliit na kard.", "Filipino"), [])
        self.assertEqual(main.language_mixing('In Cebuano you say "unsa ni, dili".', "English"), [])
        self.assertEqual(main.language_mixing("Basaha ang salita.", "Cebuano"), [])

    def test_mixed_reply_carries_an_honest_note(self) -> None:
        test = BridgeLearningTest("test_level_adds_its_rule_and_is_validated")
        test.setUp()
        try:
            response = test._post(
                {"messages": [{"role": "user", "content": "Unsa ang flashcard?"}]},
                reply="Ang flashcard ay isang kard sa pulong.",
            )
            self.assertEqual(response.json()["language_note"], main.LANGUAGE_NOTE["Cebuano"])
            clean = test._post(
                {"messages": [{"role": "user", "content": "Unsa ang flashcard?"}]},
                reply="Ang flashcard usa ka gamay nga kard.",
            )
            self.assertNotIn("language_note", clean.json())
        finally:
            test.tearDown()


class SystemPromptTest(unittest.TestCase):
    def test_no_rule_line_starts_with_the_subanen_label(self) -> None:
        # "Subanen: never invent ..." made qwen2.5:3b answer "Subanen: <word>".
        for words in (True, False):
            for language in main.TUTOR_LANGUAGES:
                system = main.tutor_system_message(language, has_workbook_words=words)
                self.assertNotIn("Subanen: never", system)
                self.assertIn("never invent Subanen words", system)
        self.assertNotIn(
            'the one after "Subanen" in the list',
            main.tutor_system_message("English", has_workbook_words=False),
        )


class TrimTest(unittest.TestCase):
    def test_a_long_unfinished_tail_is_kept(self) -> None:
        long_tail = "and then " + "you practise every word with a friend " * 8
        text = "Start with the cards. " + long_tail
        self.assertEqual(main.trim_cut_off_reply(text), text.rstrip() + "…")

    def test_a_short_unfinished_tail_is_dropped(self) -> None:
        self.assertEqual(
            main.trim_cut_off_reply("Start with the cards. Then say each wo"),
            "Start with the cards.",
        )


if __name__ == "__main__":
    unittest.main()
