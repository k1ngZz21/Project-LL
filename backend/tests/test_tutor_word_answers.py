"""Subanen word questions: the Tutor gives the workbook word and its
fluent-speaker review note and nothing else, and with no workbook word it
says so and points to the Dictionary or a fluent speaker.

Run from the `backend` folder:  python -m unittest discover -s tests -v
"""

import unittest

from learnlite_api import main

GOOD_MORNING = {
    "english": "good morning",
    "cebuano": "maayong buntag",
    "subanen": "gempya seselem",
    "status": "Pending review",
}
NOTE = "pending review by a fluent speaker"


def chat(text: str, context: list | None = None, **extra) -> main.TutorChat:
    body = {"messages": [{"role": "user", "content": text}], **extra}
    if context is not None:
        body["context"] = context
    return main.prepare_tutor_chat(body, main.Settings(), stream=False)


def system_of(tutor_chat: main.TutorChat) -> str:
    return tutor_chat.payload["messages"][0]["content"]


class WordAnswerPromptTest(unittest.TestCase):
    def test_workbook_word_asks_for_the_answer_only(self) -> None:
        system = system_of(chat("How do I say good morning in Subanen?", [GOOD_MORNING]))
        self.assertIn(main.VOCAB_ANSWER_RULE.strip(), system)
        self.assertNotIn(main.TEACHING_RULE.strip(), system)

    def test_no_workbook_word_gives_the_fixed_reply(self) -> None:
        system = system_of(chat("How do I say airplane in Subanen?"))
        self.assertIn(main.NO_VERIFIED_WORD["English"], system)
        self.assertIn("Never say that Subanen has no word", system)
        self.assertNotIn(main.GENERAL_RULE.strip(), system)

    def test_general_question_is_unchanged(self) -> None:
        system = system_of(chat("Explain photosynthesis"))
        self.assertIn(main.GENERAL_RULE.strip(), system)
        self.assertNotIn(main.VOCAB_ANSWER_RULE.strip(), system)


class WordAnswerReplyTest(unittest.TestCase):
    def test_extra_sentences_after_the_note_are_dropped(self) -> None:
        reply = chat("How do I say good morning in Subanen?", [GOOD_MORNING]).finish(
            'In Subanen, "good morning" is "gempya seselem" (pending review by a '
            'fluent speaker). Practice by saying it: "Gempya seselem, kumusta?"'
        )
        self.assertEqual(reply, f'In Subanen, "good morning" is "gempya seselem" ({NOTE}).')

    def test_short_label_becomes_the_fluent_speaker_note(self) -> None:
        reply = chat("How do I say good morning in Subanen?", [GOOD_MORNING]).finish(
            'In Subanen, "good morning" is "gempya seselem" (Pending review).'
        )
        self.assertEqual(reply, f'In Subanen, "good morning" is "gempya seselem" ({NOTE}).')

    def test_missing_note_is_added(self) -> None:
        reply = chat("How do I say good morning in Subanen?", [GOOD_MORNING]).finish(
            'In Subanen, "good morning" is "gempya seselem".'
        )
        self.assertEqual(reply, f'In Subanen, "good morning" is "gempya seselem" ({NOTE}).')

    def test_cebuano_note(self) -> None:
        note = main.PENDING_NOTE["Cebuano"]
        reply = chat("Unsa ang maayong buntag sa Subanen?", [GOOD_MORNING]).finish(
            f'Sa Subanen, ang "maayong buntag" kay "gempya seselem" ({note}). Dugang pa.'
        )
        self.assertEqual(reply, f'Sa Subanen, ang "maayong buntag" kay "gempya seselem" ({note}).')

    def test_verified_word_gets_no_review_note(self) -> None:
        verified = {**GOOD_MORNING, "status": "Verified"}
        tutor_chat = chat("How do I say good morning in Subanen?", [verified])
        self.assertEqual(tutor_chat.answer_ends_with, "")

    def test_word_with_lesson_passage_is_answer_only(self) -> None:
        love = {"english": "To love", "cebuano": "", "subanen": "mekpetail", "status": "Pending review"}
        passage = {"title": "Common actions", "text": "To love: mekpetail.", "source": "workbook"}
        tutor_chat = chat("How do I say love in Subanen?", [love], passages=[passage])
        system = system_of(tutor_chat)
        self.assertIn(main.VOCAB_ANSWER_RULE.strip(), system)
        self.assertNotIn(main.TEACHING_RULE.strip(), system)
        self.assertNotIn(main.PASSAGE_RULE.strip(), system)
        reply = tutor_chat.finish(
            'In Subanen, "love" is "mekpetail". Practice saying it out loud. '
            "Can you say it with a friend?"
        )
        self.assertEqual(reply, f'In Subanen, "love" is "mekpetail" ({NOTE}).')

    def test_reply_without_the_word_gets_no_note(self) -> None:
        reply = chat("How do I say good morning in Subanen?", [GOOD_MORNING]).finish(
            main.NO_VERIFIED_WORD["English"]
        )
        self.assertNotIn(NOTE, reply)


if __name__ == "__main__":
    unittest.main()
