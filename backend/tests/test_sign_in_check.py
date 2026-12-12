"""Sign-in checks when Google cannot be reached.

Verifying a Firebase ID token needs Google: the public signing keys, and
with a service-account file also the revoked-token lookup. When Google is
unreachable the server must answer 503 with a clear message, not 401
"The Firebase ID token is invalid.", which made the app refresh the token
and then blame the learner's sign-in (release-readiness review 2026-12-05).
A token that is actually bad must still get 401.
"""

import tempfile
import unittest
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient
from firebase_admin import auth as firebase_admin_auth
from firebase_admin import exceptions as firebase_exceptions
from google.auth import exceptions as google_exceptions

from learnlite_api import main

MESSAGES = [{"role": "user", "content": "What is a noun?"}]


class SignInCheckTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = self._tmp.name

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _client(self, *, credentials: str | None = None) -> TestClient:
        settings = main.Settings(
            database_path=Path(self.tmp) / "learnlite.sqlite3",
            resource_dir=Path(self.tmp) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=credentials,
            ollama_base_url="http://ollama.test",
        )
        return TestClient(main._make_app(settings))

    def _ask(self, client: TestClient):
        return client.post(
            "/ai/chat",
            headers={"Authorization": "Bearer token"},
            json={"messages": MESSAGES},
        )

    def test_unreachable_signing_keys_give_503_not_401(self) -> None:
        error = google_exceptions.TransportError("Could not fetch certificates")
        with mock.patch(
            "google.oauth2.id_token.verify_firebase_token", side_effect=error
        ), self._client() as client:
            chat = self._ask(client)
            role = client.get("/auth/role", headers={"Authorization": "Bearer token"})
        for response in (chat, role):
            self.assertEqual(response.status_code, 503)
            self.assertEqual(response.json()["detail"], main.SIGN_IN_CHECK_UNAVAILABLE)
            self.assertNotIn("invalid", response.json()["detail"].lower())

    def test_bad_token_still_gives_401(self) -> None:
        with mock.patch(
            "google.oauth2.id_token.verify_firebase_token",
            side_effect=ValueError("Token expired"),
        ), self._client() as client:
            response = self._ask(client)
        self.assertEqual(response.status_code, 401)
        self.assertEqual(response.json()["detail"], "The Firebase ID token is invalid.")

    def test_service_account_path_network_failures_give_503(self) -> None:
        for error in (
            firebase_admin_auth.CertificateFetchError("no certificates", cause=None),
            firebase_exceptions.UnavailableError("revocation lookup failed"),
            firebase_exceptions.DeadlineExceededError("revocation lookup timed out"),
        ):
            with self.subTest(error=type(error).__name__):
                verifier = mock.Mock()
                verifier.verify_id_token.side_effect = error
                with mock.patch.object(main, "firebase_auth", return_value=verifier), \
                        self._client(credentials="service-account.json") as client:
                    response = self._ask(client)
                self.assertEqual(response.status_code, 503)
                self.assertEqual(response.json()["detail"], main.SIGN_IN_CHECK_UNAVAILABLE)

    def test_service_account_path_bad_or_revoked_token_gives_401(self) -> None:
        for error in (
            firebase_admin_auth.InvalidIdTokenError("bad token"),
            firebase_admin_auth.RevokedIdTokenError("revoked"),
            firebase_admin_auth.ExpiredIdTokenError("expired", cause=None),
        ):
            with self.subTest(error=type(error).__name__):
                verifier = mock.Mock()
                verifier.verify_id_token.side_effect = error
                with mock.patch.object(main, "firebase_auth", return_value=verifier), \
                        self._client(credentials="service-account.json") as client:
                    response = self._ask(client)
                self.assertEqual(response.status_code, 401)


if __name__ == "__main__":
    unittest.main()
