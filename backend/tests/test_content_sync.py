"""Tests for content sync (`GET /content/sync`).

Run from the `backend` folder:  python -m unittest discover -s tests -v

An administrator edits content through the admin routes (legacy mode); the
app downloads what is published through `/content/sync`, which is also
served in the default bridge-only mode.
"""

import tempfile
import time
import unittest
from pathlib import Path

from fastapi import Request
from fastapi.testclient import TestClient

from learnlite_api import main

MODULE = {
    "title": "Basic Greetings",
    "description": "Say hello",
    "lessons": [
        {
            "title": "Morning",
            "content": "Greeting someone in the morning.",
            "quiz": [
                {
                    "question": "Pick the greeting",
                    "choices": ["a", "b"],
                    "correct_answer_index": 1,
                    "explanation": "Because.",
                }
            ],
        }
    ],
}


class _AdminClient(TestClient):
    """Opens an admin session on entry; admin routes need one (admin_security.py)."""

    def __enter__(self):
        client = super().__enter__()
        response = client.post("/admin/sessions")
        assert response.status_code == 201, response.text
        client.headers[main.admin_security.SESSION_HEADER] = response.json()["session"]
        return client


class ContentSyncTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = self._tmp.name

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _client(self, legacy_routes: bool) -> TestClient:
        settings = main.Settings(
            database_path=Path(self.tmp) / "learnlite.sqlite3",
            resource_dir=Path(self.tmp) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_uids=frozenset({"admin-uid"}),
            legacy_routes=legacy_routes,
        )
        app = main._make_app(settings)

        def signed_in(request: Request) -> str:
            # A fresh, verified sign-in (admin sessions need a recent one).
            request.state.firebase_claims = {"uid": "admin-uid", "auth_time": int(time.time())}
            return "admin-uid"

        app.dependency_overrides[main.get_current_uid] = signed_in
        return _AdminClient(app) if legacy_routes else TestClient(app)

    def test_returns_only_published_modules_and_active_entries(self) -> None:
        with self._client(legacy_routes=True) as admin:
            published = admin.post("/admin/modules", json=MODULE).json()
            admin.patch(f"/admin/modules/{published['id']}/publication", json={"is_published": True})
            admin.post("/admin/modules", json={**MODULE, "title": "Draft"})
            kept = admin.post(
                "/admin/dictionary",
                json={"subanen_word": "Kumusta", "english_translation": "Hello", "source": "Elder A", "is_verified": True},
            ).json()
            hidden = admin.post(
                "/admin/dictionary",
                json={"subanen_word": "Old", "english_translation": "Old"},
            ).json()
            admin.delete(f"/admin/dictionary/{hidden['id']}")

        # The app reads with the default (bridge-only) server.
        with self._client(legacy_routes=False) as app_client:
            response = app_client.get("/content/sync")
        self.assertEqual(response.status_code, 200, response.text)
        body = response.json()

        self.assertEqual([m["title"] for m in body["modules"]], ["Basic Greetings"])
        module = body["modules"][0]
        self.assertEqual(module["id"], published["id"])
        self.assertIn("updated_at", module)
        self.assertNotIn("is_published", module)
        lesson = module["lessons"][0]
        self.assertNotIn("completed", lesson)
        self.assertEqual(lesson["quiz"][0]["correct_answer_index"], 1)

        self.assertEqual([e["id"] for e in body["dictionary"]], [kept["id"]])
        self.assertTrue(body["dictionary"][0]["is_verified"])
        self.assertIn("generated_at", body)

    def test_empty_server_returns_empty_lists(self) -> None:
        with self._client(legacy_routes=False) as client:
            body = client.get("/content/sync").json()
        self.assertEqual(body["modules"], [])
        self.assertEqual(body["dictionary"], [])
        self.assertEqual(body["resources"], [])

    def test_serves_only_media_used_by_published_content(self) -> None:
        with self._client(legacy_routes=True) as admin:
            def upload(name: str, data: bytes) -> str:
                response = admin.post(
                    "/admin/resources", files={"file": (name, data)}
                )
                self.assertEqual(response.status_code, 201, response.text)
                return response.json()["url"]

            audio = upload("hello.mp3", b"ID3-audio")
            image = upload("hello.png", b"\x89PNG\r\n\x1a\n-image")
            word_audio = upload("word.mp3", b"ID3-word")
            draft_audio = upload("draft.mp3", b"ID3-draft")

            lesson = {**MODULE["lessons"][0], "audio_url": audio, "image_url": image}
            published = admin.post(
                "/admin/modules", json={**MODULE, "lessons": [lesson]}
            ).json()
            admin.patch(f"/admin/modules/{published['id']}/publication", json={"is_published": True})
            draft_lesson = {**MODULE["lessons"][0], "audio_url": draft_audio}
            admin.post("/admin/modules", json={**MODULE, "title": "Draft", "lessons": [draft_lesson]})
            admin.post(
                "/admin/dictionary",
                json={"subanen_word": "Kumusta", "english_translation": "Hello", "audio_url": word_audio},
            )

        with self._client(legacy_routes=False) as app_client:
            body = app_client.get("/content/sync").json()
            listed = {item["url"] for item in body["resources"]}
            expected = {
                url.replace("/resources/", "/content/resources/")
                for url in (audio, image, word_audio)
            }
            self.assertEqual(listed, expected)
            by_url = {item["url"]: item for item in body["resources"]}
            image_url = image.replace("/resources/", "/content/resources/")
            self.assertEqual(by_url[image_url]["media_type"], "image/png")
            self.assertEqual(by_url[image_url]["size_bytes"], len(b"\x89PNG\r\n\x1a\n-image"))

            response = app_client.get(image_url)
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.content, b"\x89PNG\r\n\x1a\n-image")
            self.assertEqual(response.headers["content-type"], "image/png")

            draft = app_client.get(draft_audio.replace("/resources/", "/content/resources/"))
            self.assertEqual(draft.status_code, 404)
            self.assertEqual(app_client.get("/content/resources/not-a-file").status_code, 404)


if __name__ == "__main__":
    unittest.main()
