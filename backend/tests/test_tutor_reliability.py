"""Tutor bridge reliability and Classroom mode.

Run from the `backend` folder:  python -m unittest discover -s tests -v

Covers the fixes that keep the Tutor from stalling on a CPU-only classroom
PC (history budget, keep_alive, context window, one overall deadline), clear
errors for a missing model or odd Ollama replies, and the Classroom mode the
app's Tutor Classroom uses.
"""

import asyncio
import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import httpx
from fastapi.testclient import TestClient

from learnlite_api import main

REAL_ASYNC_CLIENT = httpx.AsyncClient


class TrimHistoryTest(unittest.TestCase):
    def test_keeps_latest_message_even_when_over_budget(self) -> None:
        messages = [{"role": "user", "content": "x" * 50}]
        self.assertEqual(main.trim_history(messages, 10), messages)

    def test_drops_oldest_and_starts_with_learner(self) -> None:
        messages = [
            {"role": "user", "content": "a" * 40},
            {"role": "assistant", "content": "b" * 40},
            {"role": "user", "content": "c" * 40},
            {"role": "assistant", "content": "d" * 40},
            {"role": "user", "content": "e" * 40},
        ]
        kept = main.trim_history(messages, 130)
        self.assertEqual([m["content"][0] for m in kept], ["c", "d", "e"])
        kept = main.trim_history(messages, 170)
        self.assertEqual(kept[0]["role"], "user")

    def test_zero_budget_keeps_everything(self) -> None:
        messages = [{"role": "user", "content": "a"}, {"role": "assistant", "content": "b"},
                    {"role": "user", "content": "c"}]
        self.assertEqual(main.trim_history(messages, 0), messages)


class CleanReplyTest(unittest.TestCase):
    def test_removes_think_blocks(self) -> None:
        self.assertEqual(main.clean_tutor_reply("<think>hmm</think>\nHello!"), "Hello!")
        self.assertEqual(main.clean_tutor_reply("Hi <THINK>a\nb</THINK>there"), "Hi there")

    def test_unclosed_think_block_is_cut(self) -> None:
        self.assertEqual(main.clean_tutor_reply("Answer. <think>still going"), "Answer.")
        self.assertEqual(main.clean_tutor_reply("<think>only thinking"), "")


class SubanenGuardTest(unittest.TestCase):
    def guard(self, reply, forms=(), other=(), learner="", language="English"):
        return main.guard_subanen_words(reply, set(forms), set(other), learner, language)

    def test_invented_word_without_context_is_replaced(self) -> None:
        # The live model really answered "what is a flashcard?" like this.
        reply = 'Subanen: "kamatokan" (pending review by a fluent speaker)'
        self.assertEqual(self.guard(reply), main.NO_VERIFIED_WORD["English"])

    def test_workbook_word_is_kept(self) -> None:
        reply = 'In Subanen, "hello" is "Kumusta" (pending review by a fluent speaker).'
        self.assertEqual(self.guard(reply, forms={"Kumusta"}, other={"Hello"}), reply)

    def test_translated_learner_phrase_with_real_form_is_kept(self) -> None:
        reply = 'Sa Subanen, ang "magandang umaga" ay "Maayad".'
        self.assertEqual(self.guard(reply, forms={"Maayad"}, other={"Good morning"},
                                     language="Filipino"), reply)

    def test_only_the_bad_sentence_is_dropped(self) -> None:
        reply = ("A flashcard is a small card with a word on one side. "
                 'In Subanen it is "kardo".')
        out = self.guard(reply)
        self.assertTrue(out.startswith("A flashcard is a small card"))
        self.assertNotIn("kardo", out)
        self.assertIn(main.NO_VERIFIED_WORD["English"], out)

    def test_learner_quoted_words_and_plain_replies_pass(self) -> None:
        reply = 'I do not have a verified Subanen form for "thank you" yet.'
        self.assertEqual(self.guard(reply, learner="How do I say thank you in Subanen?"), reply)
        self.assertEqual(self.guard("Study a little every day."), "Study a little every day.")

    def test_unquoted_label_form_is_checked(self) -> None:
        # Also a real live reply.
        self.assertEqual(self.guard("Subanen: Kalkas"), main.NO_VERIFIED_WORD["English"])
        self.assertEqual(self.guard("Subanen: gempya seselem (pending review)",
                                    forms={"gempya seselem"}),
                         "Subanen: gempya seselem (pending review)")

    def test_curly_quotes_are_checked(self) -> None:
        self.assertEqual(self.guard("In Subanen it is “madakel”."),
                         main.NO_VERIFIED_WORD["English"])


class BridgeTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.sent: list[dict] = []

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _post(self, body: dict, handler=None, **settings) -> httpx.Response:
        def default_handler(request: httpx.Request) -> httpx.Response:
            self.sent.append(json.loads(request.content))
            return httpx.Response(200, json={"message": {"content": "OK"}})

        def factory(**kwargs):
            return REAL_ASYNC_CLIENT(
                transport=httpx.MockTransport(handler or default_handler), **kwargs
            )

        app = main._make_app(
            main.Settings(
                database_path=Path(self._tmp.name) / "d.sqlite3",
                resource_dir=Path(self._tmp.name) / "r",
                firebase_enabled=True,
                ollama_base_url="http://ollama.test",
                **settings,
            )
        )
        app.dependency_overrides[main.get_current_uid] = lambda: "reliability-test"
        with mock.patch.object(main.httpx, "AsyncClient", side_effect=factory), TestClient(app) as client:
            return client.post("/ai/chat", json=body)

    @staticmethod
    def _ask(text: str = "What is a greeting?") -> dict:
        return {"messages": [{"role": "user", "content": text}]}

    def test_payload_keeps_model_loaded_and_sets_context_window(self) -> None:
        response = self._post(self._ask(), ollama_keep_alive="45m", ollama_num_ctx=3072)
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual(self.sent[-1]["keep_alive"], "45m")
        self.assertEqual(self.sent[-1]["options"]["num_ctx"], 3072)
        self.assertEqual(response.json()["language"], "English")

    def test_long_history_is_trimmed_before_ollama(self) -> None:
        messages = []
        for index in range(4):
            messages.append({"role": "user", "content": f"q{index} " + "x" * 1500})
            messages.append({"role": "assistant", "content": f"a{index} " + "y" * 1500})
        messages.append({"role": "user", "content": "last question"})
        response = self._post({"messages": messages}, tutor_history_chars=4000)
        self.assertEqual(response.status_code, 200, response.text)
        chat = [m for m in self.sent[-1]["messages"] if m["role"] != "system"]
        self.assertEqual(chat[-1]["content"], "last question")
        self.assertLessEqual(sum(len(m["content"]) for m in chat), 4000)
        self.assertEqual(chat[0]["role"], "user")

    def test_missing_model_names_the_pull_command(self) -> None:
        response = self._post(
            self._ask(),
            handler=lambda request: httpx.Response(404, json={"error": "model not found"}),
            ollama_model="qwen2.5:3b",
        )
        self.assertEqual(response.status_code, 503)
        self.assertIn("ollama pull qwen2.5:3b", response.json()["detail"])

    def test_unexpected_ollama_shapes_are_502_not_500(self) -> None:
        for reply in ([1, 2], {"message": "text"}, {"message": {"content": 5}},
                      {"message": {"content": "<think>x</think>"}}):
            response = self._post(self._ask(), handler=lambda request, r=reply: httpx.Response(200, json=r))
            self.assertEqual(response.status_code, 502, reply)

    def test_think_block_is_removed_from_reply(self) -> None:
        response = self._post(
            self._ask(),
            handler=lambda request: httpx.Response(
                200, json={"message": {"content": "<think>plan</think>Hello class!"}}
            ),
        )
        self.assertEqual(response.json()["response"], "Hello class!")

    def test_overall_deadline_covers_queue_and_generation(self) -> None:
        async def slow(request: httpx.Request) -> httpx.Response:
            await asyncio.sleep(3)
            return httpx.Response(200, json={"message": {"content": "late"}})

        response = self._post(self._ask(), handler=slow, ollama_timeout_seconds=0.5)
        self.assertEqual(response.status_code, 503)
        self.assertIn("timed out", response.json()["detail"])

    def test_classroom_mode_adds_teaching_rules(self) -> None:
        response = self._post({**self._ask("Teach us this lesson."), "mode": "classroom",
                               "topic": 'Greetings "now"'})
        self.assertEqual(response.status_code, 200, response.text)
        system = self.sent[-1]["messages"][0]["content"]
        self.assertIn('Classroom mode', system)
        self.assertIn('"Greetings now"', system)
        self.assertIn("never invent Subanen words", system)

    def test_classroom_needs_a_short_topic(self) -> None:
        for topic in (None, "", '""', "x" * 81, 5):
            body = {**self._ask(), "mode": "classroom"}
            if topic is not None:
                body["topic"] = topic
            self.assertEqual(self._post(body).status_code, 422, topic)
        self.assertEqual(self._post({**self._ask(), "mode": "lecture"}).status_code, 422)

    def test_no_context_prompt_forbids_any_subanen_word(self) -> None:
        self._post(self._ask("What is a flashcard?"))
        system = self.sent[-1]["messages"][0]["content"]
        self.assertIn("do not write any Subanen word at all", system)
        self.assertNotIn(main.ANSWER_PATTERN["English"], system)

    def test_invented_word_in_reply_is_blocked(self) -> None:
        response = self._post(
            self._ask("What is a flashcard?"),
            handler=lambda request: httpx.Response(
                200, json={"message": {"content": 'Subanen: "kamatokan" (pending review)'}}
            ),
        )
        self.assertEqual(response.json()["response"], main.NO_VERIFIED_WORD["English"])

    def test_requested_language_overrides_detection(self) -> None:
        response = self._post({**self._ask("What is a greeting?"), "language": "Cebuano"})
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual(response.json()["language"], "Cebuano")
        self.assertIn("Reply only in Cebuano", self.sent[-1]["messages"][0]["content"])
        self.assertEqual(self._post({**self._ask(), "language": "Spanish"}).status_code, 422)


if __name__ == "__main__":
    unittest.main()
