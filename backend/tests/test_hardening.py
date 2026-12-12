"""Security hardening (2026-12-12): recent sign-in for admin sessions,
upload file signatures, the admin, learner-account and username-check rate
limits, CORS "*" refusal and the Firebase Auth emulator guard.

Run from the `backend` folder:  python -m pytest tests/test_hardening.py
"""

import os
import sqlite3
from contextlib import closing
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from learnlite_api import admin_security, main

SUPER_UID = "super-uid"
PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 32


def _claims_factory(auth_times: dict[str, object]):
    def claims(_settings, token: str) -> dict:
        if token not in auth_times:
            raise ValueError("bad token")
        value = auth_times[token]
        base = {"uid": SUPER_UID, "email_verified": True, "email": "super@learnlite.test"}
        return base if value is None else {**base, "auth_time": value}

    return claims


class _Base(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.db_path = Path(self._tmp.name) / "learnlite.sqlite3"
        now = int(time.time())
        self.auth_times: dict[str, object] = {
            "fresh": now - 30,
            "stale": now - admin_security.DEFAULT_REAUTH_SECONDS - 60,
            "missing": None,
            "text": str(now),
            "far-future": now + 3600,
        }
        patcher = mock.patch.object(
            main, "verify_firebase_token", side_effect=_claims_factory(self.auth_times)
        )
        patcher.start()
        self.addCleanup(patcher.stop)

    def _settings(self, **overrides) -> main.Settings:
        values = dict(
            database_path=self.db_path,
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            firebase_admin_uids=frozenset({SUPER_UID}),
            admin_routes=True,
            ollama_base_url="http://ollama.test",
        )
        values.update(overrides)
        return main.Settings(**values)

    def _client(self, **overrides) -> TestClient:
        client = TestClient(main._make_app(self._settings(**overrides)))
        client.__enter__()
        self.addCleanup(client.__exit__, None, None, None)
        return client

    @staticmethod
    def _bearer(token: str) -> dict[str, str]:
        return {"Authorization": f"Bearer {token}"}

    def _session(self, client: TestClient, token: str = "fresh") -> dict[str, str]:
        response = client.post("/admin/sessions", headers=self._bearer(token))
        self.assertEqual(response.status_code, 201, response.text)
        return {**self._bearer(token), admin_security.SESSION_HEADER: response.json()["session"]}


class RecentSignInTest(_Base):
    def test_fresh_sign_in_starts_a_session(self) -> None:
        client = self._client()
        headers = self._session(client)
        self.assertEqual(client.get("/admin/session", headers=headers).status_code, 200)

    def test_old_missing_or_malformed_sign_in_time_is_refused(self) -> None:
        client = self._client()
        for token in ("stale", "missing", "text", "far-future"):
            with self.subTest(token=token):
                response = client.post("/admin/sessions", headers=self._bearer(token))
                self.assertEqual(response.status_code, 401, response.text)
                self.assertEqual(response.json()["detail"], admin_security.REAUTH_REQUIRED)
                self.assertEqual(
                    response.headers.get(admin_security.ERROR_CODE_HEADER),
                    admin_security.REAUTH_REQUIRED_CODE,
                )
        with closing(sqlite3.connect(self.db_path)) as connection:
            sessions = connection.execute("SELECT COUNT(*) FROM admin_sessions").fetchone()[0]
            denied = connection.execute(
                "SELECT COUNT(*) FROM admin_audit_logs WHERE action = 'session.denied' "
                "AND detail LIKE '%stale_sign_in%'"
            ).fetchone()[0]
        self.assertEqual(sessions, 0)
        self.assertEqual(denied, 4)

    def test_an_existing_session_keeps_working_after_the_window(self) -> None:
        # Only starting a session needs a recent sign-in; later requests are
        # governed by the session's idle and maximum time.
        client = self._client()
        headers = self._session(client)
        self.auth_times["fresh"] = int(time.time()) - 3 * admin_security.DEFAULT_REAUTH_SECONDS
        self.assertEqual(client.get("/admin/session", headers=headers).status_code, 200)

    def test_window_is_clamped(self) -> None:
        low, high = admin_security.REAUTH_SECONDS_LIMITS
        for value, expected in ((0, low), (10**6, high), (600, 600)):
            app = main._make_app(self._settings(admin_reauth_seconds=value))
            with TestClient(app):
                pass
            security = admin_security.AdminSecurity(
                database_path=self.db_path, bootstrap_uids=frozenset(), audit_key=None,
                connect=main.connect_db, reauth_seconds=value,
            )
            self.assertEqual(security.reauth_seconds, expected)

    def test_cors_exposes_the_error_code_header(self) -> None:
        site = "https://learnlite-f1dd5.web.app"
        client = self._client(cors_origins=(site,))
        response = client.post(
            "/admin/sessions", headers={**self._bearer("stale"), "Origin": site}
        )
        self.assertEqual(response.status_code, 401)
        exposed = response.headers.get("access-control-expose-headers", "").lower()
        self.assertIn(admin_security.ERROR_CODE_HEADER.lower(), exposed)


class UploadSignatureTest(_Base):
    def _upload(self, name: str, data: bytes):
        client = self._client()
        return client.post(
            "/admin/resources", headers=self._session(client), files={"file": (name, data)}
        )

    def test_real_files_are_accepted(self) -> None:
        response = self._upload("picture.png", PNG)
        self.assertEqual(response.status_code, 201, response.text)

    def test_renamed_files_are_refused_and_not_stored(self) -> None:
        response = self._upload("page.png", b"<html><script>alert(1)</script></html>")
        self.assertEqual(response.status_code, 415, response.text)
        resources = Path(self._tmp.name) / "resources"
        self.assertFalse(resources.exists() and any(resources.iterdir()))

    def test_signatures(self) -> None:
        good = {
            ".pdf": b"%PDF-1.7\n",
            ".mp3": b"ID3\x04\x00",
            ".wav": b"RIFF\x24\x00\x00\x00WAVEfmt ",
            ".webp": b"RIFF\x24\x00\x00\x00WEBPVP8 ",
            ".m4a": b"\x00\x00\x00\x20ftypM4A ",
            ".ogg": b"OggS\x00\x02",
            ".png": PNG,
            ".jpg": b"\xff\xd8\xff\xe0\x00\x10JFIF",
            ".jpeg": b"\xff\xd8\xff\xe1",
        }
        for suffix, data in good.items():
            with self.subTest(suffix=suffix):
                self.assertTrue(main._matches_file_type(suffix, data))
                self.assertFalse(main._matches_file_type(suffix, b"<svg onload=alert(1)>"))
        self.assertTrue(main._matches_file_type(".mp3", b"\xff\xfb\x90\x00"))
        self.assertFalse(main._matches_file_type(".wav", good[".webp"]))
        self.assertFalse(main._matches_file_type(".exe", b"MZ"))


class AdminRateLimitTest(_Base):
    def test_admin_routes_are_limited_per_address(self) -> None:
        client = self._client(admin_requests_per_minute=3)
        codes = [client.get("/admin/session").status_code for _ in range(4)]
        self.assertEqual(codes[:3], [401, 401, 401])
        self.assertEqual(codes[3], 429)
        refused = client.get("/admin/session")
        self.assertEqual(refused.status_code, 429)
        self.assertTrue(refused.headers.get("retry-after", "").isdigit())

    def test_other_routes_are_not_counted(self) -> None:
        client = self._client(admin_requests_per_minute=1)
        for _ in range(5):
            self.assertEqual(client.get("/health").status_code, 200)
        self.assertEqual(client.get("/admin/session").status_code, 401)

    def test_zero_turns_it_off(self) -> None:
        client = self._client(admin_requests_per_minute=0)
        for _ in range(20):
            self.assertEqual(client.get("/admin/session").status_code, 401)


class LearnerRateLimitTest(_Base):
    def _accounts(self):
        def claims(_settings, token: str) -> dict:
            if token not in {"ana", "ben"}:
                raise ValueError("bad token")
            return {"uid": f"{token}-uid", "email_verified": True, "auth_time": int(time.time())}

        patcher = mock.patch.object(main, "verify_firebase_token", side_effect=claims)
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_learner_routes_are_limited_per_account(self) -> None:
        self._accounts()
        client = self._client(learner_requests_per_minute=3)
        codes = [client.get("/content/sync", headers=self._bearer("ana")).status_code for _ in range(4)]
        self.assertNotIn(429, codes[:3])
        self.assertEqual(codes[3], 429)
        refused = client.get("/content/sync", headers=self._bearer("ana"))
        self.assertTrue(refused.headers.get("retry-after", "").isdigit())
        # Another learner on the same address is not affected.
        self.assertNotEqual(client.get("/content/sync", headers=self._bearer("ben")).status_code, 429)

    def test_signed_out_requests_are_refused_before_counting(self) -> None:
        self._accounts()
        client = self._client(learner_requests_per_minute=1)
        for _ in range(3):
            self.assertEqual(client.get("/content/sync").status_code, 401)
        self.assertNotEqual(client.get("/content/sync", headers=self._bearer("ana")).status_code, 429)

    def test_zero_turns_it_off(self) -> None:
        self._accounts()
        client = self._client(learner_requests_per_minute=0)
        for _ in range(20):
            self.assertNotEqual(client.get("/content/sync", headers=self._bearer("ana")).status_code, 429)


class UsernameCheckLimitTest(_Base):
    def test_username_checks_are_limited_per_address(self) -> None:
        client = self._client(legacy_routes=True, admin_routes=False, username_checks_per_minute=2)
        codes = [client.get("/auth/username-availability?username=someone").status_code for _ in range(3)]
        self.assertEqual(codes, [200, 200, 429])

    def test_route_is_not_served_without_legacy_routes(self) -> None:
        client = self._client()
        self.assertEqual(client.get("/auth/username-availability?username=someone").status_code, 404)


class AuthEmulatorGuardTest(unittest.TestCase):
    """FIREBASE_AUTH_EMULATOR_HOST makes Firebase Admin accept unsigned
    tokens; the server must never pick that up by accident."""

    def _settings(self, **overrides) -> main.Settings:
        values = dict(
            database_path=Path(tempfile.gettempdir()) / "unused.sqlite3",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            allow_auth_emulator=False,
            require_revocation_check=False,
        )
        values.update(overrides)
        return main.Settings(**values)

    def _env(self, host: str | None):
        env = {k: v for k, v in os.environ.items() if k != "FIREBASE_AUTH_EMULATOR_HOST"}
        if host is not None:
            env["FIREBASE_AUTH_EMULATOR_HOST"] = host
        return mock.patch.dict(os.environ, env, clear=True)

    def test_no_emulator_starts_normally(self) -> None:
        with self._env(None):
            main._check_auth_emulator(self._settings())

    def test_emulator_variable_without_opt_in_refuses_to_start(self) -> None:
        with self._env("127.0.0.1:9099"), self.assertLogs("learnlite", level="ERROR"):
            with self.assertRaises(RuntimeError):
                main._check_auth_emulator(self._settings())

    def test_emulator_must_be_on_this_computer(self) -> None:
        for host in ("10.0.0.5:9099", "emulator.example.org:9099", "9099"):
            with self.subTest(host=host), self._env(host):
                with self.assertLogs("learnlite", level="ERROR"), self.assertRaises(RuntimeError):
                    main._check_auth_emulator(self._settings(allow_auth_emulator=True))

    def test_emulator_is_refused_in_the_internet_setup(self) -> None:
        with self._env("127.0.0.1:9099"), self.assertLogs("learnlite", level="ERROR"):
            with self.assertRaises(RuntimeError):
                main._check_auth_emulator(
                    self._settings(allow_auth_emulator=True, require_revocation_check=True)
                )

    def test_local_emulator_with_opt_in_starts_with_a_warning(self) -> None:
        for host in ("127.0.0.1:9099", "localhost:9099"):
            with self.subTest(host=host), self._env(host):
                with self.assertLogs("learnlite", level="WARNING") as logs:
                    main._check_auth_emulator(self._settings(allow_auth_emulator=True))
                self.assertIn("TEST MODE", "\n".join(logs.output))

    def test_tokens_are_refused_while_the_variable_is_set_without_opt_in(self) -> None:
        # Also after start-up (the variable set later): Firebase Admin is
        # never asked, so no unsigned token can pass.
        with self._env("127.0.0.1:9099"), mock.patch.object(main, "firebase_auth") as admin:
            with self.assertRaises(main.HTTPException) as refused:
                main.verify_firebase_token(self._settings(), "unsigned-token")
        self.assertEqual(refused.exception.status_code, 503)
        admin.assert_not_called()

    def test_opted_in_tokens_go_to_firebase_admin_with_revocation_check(self) -> None:
        with self._env("127.0.0.1:9099"), mock.patch.object(main, "firebase_auth") as admin:
            admin.return_value.verify_id_token.return_value = {"uid": "u"}
            claims = main.verify_firebase_token(self._settings(allow_auth_emulator=True), "t")
        self.assertEqual(claims, {"uid": "u"})
        admin.return_value.verify_id_token.assert_called_once_with("t", check_revoked=True)


class CorsWildcardTest(_Base):
    def test_wildcard_with_admin_routes_refuses_to_start(self) -> None:
        app = main._make_app(self._settings(cors_origins=("*",)))
        with self.assertLogs("learnlite", level="ERROR"):
            with self.assertRaises(RuntimeError):
                with TestClient(app):
                    pass

    def test_wildcard_without_admin_routes_still_starts(self) -> None:
        app = main._make_app(self._settings(cors_origins=("*",), admin_routes=False))
        with TestClient(app) as client:
            self.assertEqual(client.get("/health").status_code, 200)


if __name__ == "__main__":
    unittest.main()
