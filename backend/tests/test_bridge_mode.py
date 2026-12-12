"""Bridge-only mode (D1) and email verification on the Tutor bridge.

Run from the `backend` folder:  python -m unittest discover -s tests -v
"""

import tempfile
import unittest
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from learnlite_api import main

MESSAGES = [{"role": "user", "content": "What is a flashcard?"}]

# Routes the app never calls; they must not be reachable by default.
LEGACY_REQUESTS = [
    ("get", "/auth/username-availability?username=someone"),
    ("post", "/auth/register"),
    ("post", "/auth/login"),
    ("get", "/modules"),
    ("get", "/rewards"),
    ("post", "/offline-sync/events"),
    ("get", "/admin/summary"),
    ("delete", "/admin/modules/1"),
]


class BridgeModeTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = self._tmp.name

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _client(self, **overrides) -> TestClient:
        settings = main.Settings(
            database_path=Path(self.tmp) / "learnlite.sqlite3",
            resource_dir=Path(self.tmp) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            ollama_base_url="http://ollama.test",
            **overrides,
        )
        return TestClient(main._make_app(settings))

    def test_default_serves_only_the_bridge(self) -> None:
        with self._client() as client:
            for method, path in LEGACY_REQUESTS:
                response = getattr(client, method)(path)
                self.assertEqual(response.status_code, 404, f"{method} {path}")
            self.assertEqual(client.get("/health").status_code, 200)
            # The root address says what the service is, with no data.
            root = client.get("/")
            self.assertEqual(root.status_code, 200)
            self.assertEqual(
                root.json(),
                {"service": "LearnLite API", "status": "running", "health": "/health"},
            )
            # The Tutor route exists and still demands a Firebase token.
            self.assertEqual(
                client.post("/ai/chat", json={"messages": MESSAGES}).status_code,
                401,
            )
            # Content sync is served too, and also demands a token.
            self.assertEqual(client.get("/content/sync").status_code, 401)

    def test_schema_lists_only_bridge_routes(self) -> None:
        # The schema page is off unless LEARNLITE_API_DOCS is enabled.
        with self._client(api_docs=True) as client:
            paths = set(client.get("/openapi.json").json()["paths"])
        self.assertEqual(
            paths,
            {
                "/health",
                "/auth/role",
                "/auth/sign-in-events",
                # In-app announcements (stage 5).
                "/notifications",
                "/notifications/{notification_id}/read",
                # Security reports from learners (stage 6).
                "/security-reports",
                "/ai/status",
                "/ai/prepare",
                "/ai/chat",
                "/ai/chat/stream",
                "/content/sync",
                "/content/resources/{resource_id}",
            },
        )

    def test_progress_reports_are_off_by_default(self) -> None:
        # No learner progress leaves the phone in this release (privacy):
        # the route is not served unless LEARNLITE_PROGRESS_REPORTS is set.
        with self._client() as client:
            self.assertEqual(client.post("/content/progress", json={}).status_code, 404)
        with self._client(legacy_routes=True) as client:
            self.assertEqual(client.post("/content/progress", json={}).status_code, 404)
        with self._client(progress_reports=True) as client:
            self.assertNotEqual(client.post("/content/progress", json={}).status_code, 404)

    def test_legacy_routes_return_when_enabled(self) -> None:
        with self._client(legacy_routes=True) as client:
            response = client.get("/auth/username-availability?username=someone")
        self.assertEqual(response.status_code, 200, response.text)

    def test_token_without_email_verified_claim_is_refused(self) -> None:
        claims = {
            "iss": "https://securetoken.google.com/learnlite-f1dd5",
            "sub": "learner-uid",
        }
        with mock.patch(
            "google.oauth2.id_token.verify_firebase_token", return_value=claims
        ), self._client() as client:
            response = client.post(
                "/ai/chat",
                headers={"Authorization": "Bearer token"},
                json={"messages": MESSAGES},
            )
        self.assertEqual(response.status_code, 403)


if __name__ == "__main__":
    unittest.main()
