"""Lesson passages: pieces of the learner's own LearnLite lessons that the
app finds on the device and sends with a free Tutor question, so the Tutor
answers from LearnLite material first and labels anything else as general.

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

GREETINGS = {
    "title": "Greetings 1",
    "text": "In this lesson you will learn Subanen words for: good morning. "
    "Phrase: Zorvan greet.",
    "source": "workbook",
}
RESPECT = {
    "title": "Respect for elders",
    "text": "Greet elders first and use their title.",
    "source": "lesson",
}


class TutorPassagesTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.sent: list[dict] = []

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _app(self, handler, *, auth: bool = True):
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
        if auth:
            app.dependency_overrides[main.get_current_uid] = lambda: "passages-test"
        return mock.patch.object(main.httpx, "AsyncClient", side_effect=factory), app

    def _post(self, body: dict, reply: str = "OK", *, auth: bool = True) -> httpx.Response:
        def handler(request: httpx.Request) -> httpx.Response:
            self.sent.append(json.loads(request.content))
            return httpx.Response(200, json={"message": {"content": reply}, "done_reason": "stop"})

        patch, app = self._app(handler, auth=auth)
        with patch, TestClient(app) as client:
            return client.post("/ai/chat", json=body)

    @staticmethod
    def _ask(text: str, **extra) -> dict:
        return {"messages": [{"role": "user", "content": text}], **extra}

    def _system(self) -> str:
        return self.sent[-1]["messages"][0]["content"]

    def test_passages_are_given_to_the_tutor_with_their_source(self) -> None:
        response = self._post(self._ask("How do I greet an elder?", passages=[GREETINGS, RESPECT]))
        self.assertEqual(response.status_code, 200, response.text)
        system = self._system()
        self.assertIn(main.PASSAGE_RULE.strip(), system)
        self.assertIn("[1] Greetings 1 (workbook, pending review): In this lesson", system)
        self.assertIn("[2] Respect for elders (teacher's lesson): Greet elders first", system)
        # Subanen words may come from the passages, but with no workbook
        # word the answer pattern is not shown (it made the model invent one).
        self.assertIn("unless it appears in the LearnLite lesson material", system)
        self.assertNotIn("do not write any Subanen word at all", system)
        self.assertIn(main.TEACHING_RULE.strip(), system)

    def test_requests_without_passages_work_as_before(self) -> None:
        response = self._post(self._ask("What is a flashcard?"))
        self.assertEqual(response.status_code, 200, response.text)
        system = self._system()
        self.assertNotIn("LearnLite lesson material", system)
        self.assertIn("No workbook words were found", system)
        # The teaching rule applies to every free question.
        self.assertIn(main.TEACHING_RULE.strip(), system)

    def test_small_talk_gets_no_passages_and_no_teaching_rule(self) -> None:
        self._post(self._ask("Good morning!", passages=[GREETINGS]))
        system = self._system()
        self.assertIn("small talk", system)
        self.assertNotIn("Zorvan", system)
        self.assertNotIn(main.TEACHING_RULE.strip(), system)

    def test_learning_room_steps_keep_their_own_rule(self) -> None:
        self._post(self._ask("Teach me", lesson={"title": "Greetings 1", "step": "explanation"}))
        system = self._system()
        self.assertIn(main.LESSON_STEP_RULES["explanation"], system)
        self.assertNotIn(main.TEACHING_RULE.strip(), system)

    def test_quotes_in_a_passage_cannot_break_the_prompt(self) -> None:
        passage = {"title": 'Say "hi"', "text": 'Say "hello" first.', "source": "lesson"}
        self._post(self._ask("How do I say hello?", passages=[passage]))
        system = self._system()
        self.assertIn("[1] Say hi (teacher's lesson): Say 'hello' first.", system)

    def test_malformed_passages_are_rejected(self) -> None:
        good = {"title": "T", "text": "Text.", "source": "lesson"}
        for passages in (
            "Greetings",
            [good] * 4,
            ["text"],
            [{**good, "title": ""}],
            [{**good, "title": "x" * 81}],
            [{**good, "text": "x" * 801}],
            [{**good, "text": "   "}],
            [{**good, "source": "verified"}],
            [{**good, "source": None}],
            [{"title": '""', "text": "Text.", "source": "lesson"}],
        ):
            response = self._post(self._ask("Explain greetings", passages=passages))
            self.assertEqual(response.status_code, 422, passages)
        self.assertEqual(self.sent, [])

    def test_a_subanen_phrase_from_a_passage_may_be_quoted(self) -> None:
        reply = 'From your lessons: in Subanen you can say "Zorvan greet" in the morning.'
        response = self._post(self._ask("Give me an example", passages=[GREETINGS]), reply=reply)
        self.assertEqual(response.json()["response"], reply)

    def test_an_invented_subanen_word_is_still_blocked(self) -> None:
        reply = 'In Subanen you say "Kalamba toy" to an elder.'
        response = self._post(self._ask("How do I greet an elder?", passages=[RESPECT]), reply=reply)
        self.assertEqual(response.json()["response"], main.NO_VERIFIED_WORD["English"])

    def test_with_passages_made_up_quoted_words_are_dropped(self) -> None:
        # Seen live: invented example words quoted without saying "Subanen".
        reply = (
            "From your lessons: greet elders first and use their title. "
            'For example, say "Kamatay, Mr. Lopez." to your teacher.'
        )
        response = self._post(self._ask("How do I greet an elder?", passages=[RESPECT]), reply=reply)
        text = response.json()["response"]
        self.assertIn("greet elders first", text)
        self.assertNotIn("Kamatay", text)

    def test_with_passages_plain_quotes_are_kept(self) -> None:
        reply = 'From your lessons: greet elders first. Say "good morning" to them.'
        response = self._post(self._ask("How do I greet an elder?", passages=[RESPECT]), reply=reply)
        self.assertEqual(response.json()["response"], reply)

    def test_cebuano_replies_are_not_guarded_strictly(self) -> None:
        reply = 'Gikan sa imong leksyon: una sa tanan, ingna og "maayong buntag" ang tigulang.'
        response = self._post(
            self._ask("Unsaon nako pagtimbaya sa tigulang?", passages=[RESPECT], language="Cebuano"),
            reply=reply,
        )
        self.assertEqual(response.json()["response"], reply)

    def test_a_title_does_not_split_a_sentence(self) -> None:
        self.assertEqual(
            main._SENTENCE_BREAK.split('Say "Ama, Mr. Cruz." Then sit. Done!'),
            ['Say "Ama, Mr. Cruz." Then sit.', "Done!"],
        )

    def test_a_question_no_lesson_covers_gets_a_general_answer(self) -> None:
        self._post(self._ask("Explain photosynthesis."))
        self.assertIn(main.GENERAL_RULE.strip(), self._system())
        # Not for questions about Subanen, matched lessons or workbook words.
        self._post(self._ask("What is the Subanen word for leaf?"))
        self.assertNotIn(main.GENERAL_RULE.strip(), self._system())
        self._post(self._ask("How do I greet an elder?", passages=[RESPECT]))
        self.assertNotIn(main.GENERAL_RULE.strip(), self._system())

    def test_passages_need_a_signed_in_learner(self) -> None:
        response = self._post(
            self._ask("Explain greetings", passages=[GREETINGS]), auth=False
        )
        self.assertEqual(response.status_code, 401)
        self.assertEqual(self.sent, [])

    def test_the_stream_route_accepts_passages(self) -> None:
        def handler(request: httpx.Request) -> httpx.Response:
            self.sent.append(json.loads(request.content))
            chunks = [
                {"message": {"content": "Greet elders first."}, "done": False},
                {"message": {"content": ""}, "done": True, "done_reason": "stop"},
            ]
            return httpx.Response(200, content="".join(json.dumps(c) + "\n" for c in chunks).encode())

        patch, app = self._app(handler)
        with patch, TestClient(app) as client:
            response = client.post(
                "/ai/chat/stream", json=self._ask("How do I greet an elder?", passages=[RESPECT])
            )
        events = [json.loads(line) for line in response.text.splitlines() if line.strip()]
        self.assertEqual(events[-1]["type"], "done", events)
        self.assertIn("Respect for elders", self._system())


if __name__ == "__main__":
    unittest.main()
