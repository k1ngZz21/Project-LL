"""Tutor bridge reliability, conversation handling and streaming.

Run from the `backend` folder:  python -m unittest discover -s tests -v

Covers the fixes that keep the Tutor from stalling on a CPU-only classroom
PC (history budget, keep_alive, context window, one overall deadline), clear
errors for a missing model or odd Ollama replies, how the Tutor follows a
conversation (language, small talk, cut-off replies, earlier quotes), and the
/ai/chat/stream endpoint.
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

    def test_old_classroom_requests_are_answered_as_chat(self) -> None:
        # Older app builds may still send the removed Classroom mode.
        response = self._post({**self._ask("Teach us this lesson."), "mode": "classroom",
                               "topic": "Greetings"})
        self.assertEqual(response.status_code, 200, response.text)
        system = self.sent[-1]["messages"][0]["content"]
        self.assertNotIn("Classroom", system)
        self.assertIn("never invent Subanen words", system)

    def test_follow_up_keeps_the_conversation_language(self) -> None:
        messages = [
            {"role": "user", "content": "Unsa ang flashcard?"},
            {"role": "assistant", "content": "Ang flashcard usa ka gamay nga kard."},
            {"role": "user", "content": "ok"},
        ]
        response = self._post({"messages": messages})
        self.assertEqual(response.json()["language"], "Cebuano")
        sent = self.sent[-1]["messages"]
        self.assertIn("Reply only in Cebuano", sent[0]["content"])
        # Later turns already show the language; no extra worked example.
        self.assertEqual([m["role"] for m in sent], ["system", "user", "assistant", "user"])

    def test_switching_language_adds_the_example_again(self) -> None:
        messages = [
            {"role": "user", "content": "What is a flashcard?"},
            {"role": "assistant", "content": "A small card."},
            {"role": "user", "content": "Ano ang ibig sabihin nito?"},
        ]
        self._post({"messages": messages})
        sent = self.sent[-1]["messages"]
        self.assertEqual(sent[1]["content"], main.TUTOR_EXAMPLES["Filipino"][0])

    def test_small_talk_gets_a_short_friendly_rule(self) -> None:
        self._post(self._ask("Hi!"))
        self.assertIn("small talk", self.sent[-1]["messages"][0]["content"])
        self._post(self._ask("How do I say hello?"))
        self.assertNotIn("small talk", self.sent[-1]["messages"][0]["content"])

    def test_cut_off_reply_is_trimmed_to_a_full_sentence(self) -> None:
        response = self._post(
            self._ask(),
            handler=lambda request: httpx.Response(200, json={
                "message": {"content": "A greeting is a friendly word. You say it when you me"},
                "done_reason": "length",
            }),
        )
        self.assertEqual(response.json()["response"], "A greeting is a friendly word.")

    def test_learner_quote_from_an_earlier_turn_is_not_blocked(self) -> None:
        messages = [
            {"role": "user", "content": 'What does "kardo" mean?'},
            {"role": "assistant", "content": "I am not sure."},
            {"role": "user", "content": "Is it a Subanen word?"},
        ]
        reply = 'I do not have "kardo" as a verified Subanen word.'
        response = self._post(
            {"messages": messages},
            handler=lambda request: httpx.Response(200, json={"message": {"content": reply}}),
        )
        self.assertEqual(response.json()["response"], reply)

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


class ReplyTextTest(unittest.TestCase):
    def test_trim_cut_off_reply(self) -> None:
        self.assertEqual(main.trim_cut_off_reply("One full sentence here. And then a half"),
                         "One full sentence here.")
        self.assertEqual(main.trim_cut_off_reply('The teacher said "hello." Then'),
                         'The teacher said "hello."')
        self.assertEqual(main.trim_cut_off_reply("Steps:\n- read each card\n- say the wo"),
                         "Steps:\n- read each card")
        self.assertEqual(main.trim_cut_off_reply("Too short"), "Too short…")

    def test_visible_partial_reply_hides_reasoning(self) -> None:
        self.assertEqual(main.visible_partial_reply("<think>pla"), "")
        self.assertEqual(main.visible_partial_reply("<think>a</think>Hello"), "Hello")
        self.assertEqual(main.visible_partial_reply("Hello <thi"), "Hello")
        self.assertEqual(main.visible_partial_reply("Hello <"), "Hello")
        self.assertEqual(main.visible_partial_reply("a < b"), "a < b")

    def test_conversation_language_and_small_talk(self) -> None:
        cebuano = [{"role": "user", "content": "Unsa ang flashcard?"},
                   {"role": "assistant", "content": "x"},
                   {"role": "user", "content": "gempya"}]
        self.assertEqual(main.conversation_language(cebuano), "Cebuano")
        self.assertEqual(main.conversation_language([{"role": "user", "content": "ok"}]), "English")
        for text in ("hi", "Thank you!", "salamat kaayo", "Magandang umaga po"):
            self.assertTrue(main.is_small_talk(text), text)
        for text in ("hi, what is a flashcard", "good?", "", "how do I say hello"):
            self.assertFalse(main.is_small_talk(text), text)


class StreamTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.sent: list[dict] = []

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _stream(self, body: dict, chunks=None, handler=None, **settings):
        def default_handler(request: httpx.Request) -> httpx.Response:
            self.sent.append(json.loads(request.content))
            text = "".join(json.dumps(chunk) + "\n" for chunk in chunks)
            return httpx.Response(200, content=text.encode())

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
        app.dependency_overrides[main.get_current_uid] = lambda: "stream-test"
        with mock.patch.object(main.httpx, "AsyncClient", side_effect=factory), TestClient(app) as client:
            response = client.post("/ai/chat/stream", json=body)
        events = [json.loads(line) for line in response.text.splitlines() if line.strip()]
        return response, events

    @staticmethod
    def _piece(text: str, done: bool = False, **extra) -> dict:
        return {"message": {"role": "assistant", "content": text}, "done": done, **extra}

    def test_streams_pieces_then_the_final_reply(self) -> None:
        response, events = self._stream(
            {"messages": [{"role": "user", "content": "What is a greeting?"}]},
            chunks=[self._piece("<think>plan</think>"), self._piece("A greeting "),
                    self._piece("is a kind word."), self._piece("", done=True, done_reason="stop")],
        )
        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.headers["content-type"].startswith("application/x-ndjson"))
        self.assertTrue(self.sent[-1]["stream"])
        self.assertEqual(events[0], {"type": "start", "model": "qwen2.5:3b", "language": "English"})
        streamed = "".join(e["text"] for e in events if e["type"] == "delta")
        self.assertEqual(streamed, "A greeting is a kind word.")
        self.assertNotIn("think", streamed)
        self.assertEqual(events[-1]["type"], "done")
        self.assertEqual(events[-1]["response"], "A greeting is a kind word.")

    def test_final_reply_is_guarded(self) -> None:
        _, events = self._stream(
            {"messages": [{"role": "user", "content": "What is a flashcard?"}]},
            chunks=[self._piece('Subanen: "kamatokan"'), self._piece("", done=True)],
        )
        self.assertEqual(events[-1]["response"], main.NO_VERIFIED_WORD["English"])

    def test_cut_off_stream_is_trimmed(self) -> None:
        _, events = self._stream(
            {"messages": [{"role": "user", "content": "What is a greeting?"}]},
            chunks=[self._piece("A greeting is a kind word. You say it wh"),
                    self._piece("", done=True, done_reason="length")],
        )
        self.assertEqual(events[-1]["response"], "A greeting is a kind word.")

    def test_ollama_error_mid_stream_is_an_error_event(self) -> None:
        _, events = self._stream(
            {"messages": [{"role": "user", "content": "Hi there friend, help"}]},
            chunks=[self._piece("Hel"), {"error": "out of memory"}],
        )
        self.assertEqual(events[-1]["type"], "error")
        self.assertNotIn("memory", events[-1]["detail"])

    def test_empty_stream_is_an_error_event(self) -> None:
        _, events = self._stream(
            {"messages": [{"role": "user", "content": "What is a greeting?"}]},
            chunks=[self._piece("<think>only</think>", done=True)],
        )
        self.assertEqual(events[-1], {"type": "error", "detail": "Ollama returned an empty tutor response."})

    def test_errors_before_the_stream_are_http_errors(self) -> None:
        response, _ = self._stream({"messages": []}, chunks=[])
        self.assertEqual(response.status_code, 422)
        response, _ = self._stream(
            {"messages": [{"role": "user", "content": "Hi"}]},
            handler=lambda request: httpx.Response(404, json={"error": "model not found"}),
        )
        self.assertEqual(response.status_code, 503)
        self.assertIn("ollama pull", response.json()["detail"])

        def refuse(request: httpx.Request) -> httpx.Response:
            raise httpx.ConnectError("refused", request=request)

        response, _ = self._stream({"messages": [{"role": "user", "content": "Hi"}]}, handler=refuse)
        self.assertEqual(response.status_code, 503)
        self.assertIn("unavailable", response.json()["detail"])

    def test_capacity_slot_is_released_after_each_stream(self) -> None:
        # One app, one Tutor slot and no queue: each reply must free the slot
        # or the next learner would get "busy".
        body = json.dumps(self._piece("A greeting is a kind word.", done=True)) + "\n"

        def factory(**kwargs):
            return REAL_ASYNC_CLIENT(
                transport=httpx.MockTransport(lambda r: httpx.Response(200, content=body.encode())),
                **kwargs,
            )

        app = main._make_app(main.Settings(
            database_path=Path(self._tmp.name) / "d.sqlite3",
            resource_dir=Path(self._tmp.name) / "r",
            firebase_enabled=True,
            ollama_base_url="http://ollama.test",
            tutor_max_concurrent=1,
            tutor_max_waiting=0,
            tutor_requests_per_minute=0,
        ))
        app.dependency_overrides[main.get_current_uid] = lambda: "stream-test"
        with mock.patch.object(main.httpx, "AsyncClient", side_effect=factory), TestClient(app) as client:
            for _ in range(4):
                response = client.post(
                    "/ai/chat/stream",
                    json={"messages": [{"role": "user", "content": "What is a greeting?"}]},
                )
                self.assertEqual(response.status_code, 200, response.text)
                last = json.loads(response.text.splitlines()[-1])
                self.assertEqual(last["type"], "done", response.text)


if __name__ == "__main__":
    unittest.main()
