"""Request-ID deduplication, trusted proxy addresses and the revoked-token
startup check, for the bridge reached through a Cloudflare Tunnel.

Run from the `backend` folder:  python -m pytest tests/test_hybrid_bridge.py
"""

import asyncio
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import httpx
from fastapi.testclient import TestClient

from learnlite_api import main

MESSAGES = [{"role": "user", "content": "What is a flashcard?"}]
REAL_ASYNC_CLIENT = httpx.AsyncClient


class _BridgeTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.uid = "learner-1"
        self.ollama_status = 200

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _settings(self, **overrides) -> main.Settings:
        values = dict(
            database_path=Path(self._tmp.name) / "learnlite.sqlite3",
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            ollama_base_url="http://ollama.test",
        )
        values.update(overrides)
        return main.Settings(**values)

    def _app(self, signed_in: bool = True, **overrides):
        app = main._make_app(self._settings(**overrides))
        if signed_in:
            app.dependency_overrides[main.get_current_uid] = lambda: self.uid
        return app

    def _fake_ollama(self):
        real = REAL_ASYNC_CLIENT

        async def handler(request: httpx.Request) -> httpx.Response:
            if self.ollama_status != 200:
                return httpx.Response(self.ollama_status, json={"error": "boom"})
            if request.url.path == "/api/chat" and b'"stream": true' in request.content.replace(b'"stream":true', b'"stream": true'):
                lines = (
                    b'{"message":{"content":"Hello."},"done":false}\n'
                    b'{"message":{"content":""},"done":true,"done_reason":"stop"}\n'
                )
                return httpx.Response(200, content=lines)
            return httpx.Response(200, json={"message": {"content": "Hello."}})

        def factory(**kwargs):
            return real(transport=httpx.MockTransport(handler), **kwargs)

        return mock.patch.object(main.httpx, "AsyncClient", side_effect=factory)


class RequestIdTest(_BridgeTest):
    def _ask(self, client, request_id=None, path="/ai/chat"):
        headers = {} if request_id is None else {main.REQUEST_ID_HEADER: request_id}
        return client.post(path, json={"messages": MESSAGES}, headers=headers)

    def test_same_request_id_is_answered_once(self) -> None:
        with self._fake_ollama(), TestClient(self._app()) as client:
            first = self._ask(client, "q-0001-aaaa")
            second = self._ask(client, "q-0001-aaaa")
            other = self._ask(client, "q-0002-bbbb")
        self.assertEqual(first.status_code, 200)
        self.assertEqual(second.status_code, 409)
        self.assertEqual(second.json()["detail"], main.DUPLICATE_REQUEST_MESSAGE)
        self.assertEqual(other.status_code, 200)

    def test_requests_without_an_id_still_work(self) -> None:
        # Older app builds send no X-Request-ID.
        with self._fake_ollama(), TestClient(self._app()) as client:
            codes = [self._ask(client).status_code for _ in range(2)]
        self.assertEqual(codes, [200, 200])

    def test_ids_are_per_learner(self) -> None:
        with self._fake_ollama(), TestClient(self._app()) as client:
            self.assertEqual(self._ask(client, "shared-id-1234").status_code, 200)
            self.uid = "learner-2"
            self.assertEqual(self._ask(client, "shared-id-1234").status_code, 200)

    def test_failed_request_frees_its_id(self) -> None:
        with self._fake_ollama(), TestClient(self._app()) as client:
            self.ollama_status = 500
            self.assertEqual(self._ask(client, "q-retry-0001").status_code, 503)
            self.ollama_status = 200
            self.assertEqual(self._ask(client, "q-retry-0001").status_code, 200)

    def test_invalid_id_is_refused(self) -> None:
        with self._fake_ollama(), TestClient(self._app()) as client:
            for bad in ("short", "has spaces in it", "x" * 65, "semi;colon-1234"):
                self.assertEqual(self._ask(client, bad).status_code, 422, bad)

    def test_stream_duplicate_is_refused(self) -> None:
        with self._fake_ollama(), TestClient(self._app()) as client:
            first = self._ask(client, "s-0001-aaaa", path="/ai/chat/stream")
            second = self._ask(client, "s-0001-aaaa", path="/ai/chat/stream")
        self.assertEqual(first.status_code, 200)
        self.assertIn('"type": "done"', first.text.replace('"type":"done"', '"type": "done"'))
        self.assertEqual(second.status_code, 409)

    def test_stream_failure_before_start_frees_its_id(self) -> None:
        with self._fake_ollama(), TestClient(self._app()) as client:
            self.ollama_status = 500
            self.assertEqual(self._ask(client, "s-retry-0001", path="/ai/chat/stream").status_code, 503)
            self.ollama_status = 200
            self.assertEqual(self._ask(client, "s-retry-0001", path="/ai/chat/stream").status_code, 200)

    def test_ids_expire(self) -> None:
        clock = [1000.0]
        dedupe = main.RequestDeduplicator(ttl=300, clock=lambda: clock[0])
        self.assertTrue(dedupe.claim("u", "id-00000001"))
        self.assertFalse(dedupe.claim("u", "id-00000001"))
        clock[0] += 301
        self.assertTrue(dedupe.claim("u", "id-00000001"))

    def test_memory_is_bounded(self) -> None:
        dedupe = main.RequestDeduplicator(max_entries=10)
        for i in range(50):
            dedupe.claim("u", f"id-{i:08d}")
        self.assertLessEqual(len(dedupe._seen), 10)

    def test_cors_allows_the_request_id_header(self) -> None:
        app = self._app(cors_origins=("https://learnlite.example",))
        with TestClient(app) as client:
            response = client.options(
                "/ai/chat",
                headers={
                    "Origin": "https://learnlite.example",
                    "Access-Control-Request-Method": "POST",
                    "Access-Control-Request-Headers": "authorization,content-type,x-request-id",
                },
            )
        self.assertEqual(response.status_code, 200)
        self.assertIn("x-request-id", response.headers["access-control-allow-headers"].lower())


class TrustedProxyTest(_BridgeTest):
    def _codes(self, app, peer: str, forwarded: list[str | None]) -> list[int]:
        async def run() -> list[int]:
            transport = httpx.ASGITransport(app=app, client=(peer, 50000))
            async with REAL_ASYNC_CLIENT(transport=transport, base_url="http://bridge") as client:
                codes = []
                for value in forwarded:
                    headers = {"Authorization": "Bearer not-a-token"}
                    if value is not None:
                        headers["X-Forwarded-For"] = value
                    response = await client.get("/ai/status", headers=headers)
                    codes.append(response.status_code)
                return codes

        with TestClient(app):  # runs the lifespan once (database setup)
            pass
        return asyncio.run(run())

    def test_default_ignores_forwarded_addresses_even_from_this_computer(self) -> None:
        # No proxy is configured by default, so a program on the server PC
        # cannot pick an address to dodge the limit or mislead the audit log.
        app = self._app(signed_in=False, tutor_ip_requests_per_minute=2)
        self.assertEqual(app.state.settings.trusted_proxies, ())
        codes = self._codes(app, "127.0.0.1", ["203.0.113.5", "198.51.100.7", "192.0.2.9"])
        self.assertEqual(codes, [401, 401, 429])

    def test_proxy_clients_get_their_own_limit(self) -> None:
        # A configured local proxy connects from 127.0.0.1 and passes
        # X-Forwarded-For; each client is limited separately.
        app = self._app(
            signed_in=False, tutor_ip_requests_per_minute=2, trusted_proxies=("127.0.0.1", "::1")
        )
        codes = self._codes(
            app,
            "127.0.0.1",
            ["203.0.113.5", "203.0.113.5", "198.51.100.7", "198.51.100.7", "203.0.113.5"],
        )
        self.assertEqual(codes, [401, 401, 401, 401, 429])

    def test_spoofed_entries_before_the_proxy_are_ignored(self) -> None:
        # A client may send its own X-Forwarded-For; the proxy appends the
        # real address, which is the one used.
        app = self._app(
            signed_in=False, tutor_ip_requests_per_minute=2, trusted_proxies=("127.0.0.1", "::1")
        )
        codes = self._codes(
            app,
            "127.0.0.1",
            ["1.1.1.1, 203.0.113.5", "2.2.2.2, 203.0.113.5", "3.3.3.3, 203.0.113.5"],
        )
        self.assertEqual(codes, [401, 401, 429])

    def test_lan_clients_cannot_choose_their_address(self) -> None:
        # A phone on the classroom Wi-Fi is not a trusted proxy.
        app = self._app(signed_in=False, tutor_ip_requests_per_minute=2)
        codes = self._codes(app, "192.168.1.20", ["10.0.0.1", "10.0.0.2", "10.0.0.3"])
        self.assertEqual(codes, [401, 401, 429])

    def test_empty_trusted_list_ignores_forwarded_headers(self) -> None:
        app = self._app(signed_in=False, tutor_ip_requests_per_minute=2, trusted_proxies=())
        codes = self._codes(app, "127.0.0.1", ["203.0.113.5", "198.51.100.7", "192.0.2.9"])
        self.assertEqual(codes, [401, 401, 429])


class RevocationCheckTest(_BridgeTest):
    def test_required_check_without_credentials_refuses_to_start(self) -> None:
        app = self._app(signed_in=False, require_revocation_check=True)
        with self.assertRaises(RuntimeError) as caught:
            with TestClient(app):
                pass
        self.assertIn("FIREBASE_ADMIN_CREDENTIALS", str(caught.exception))

    def test_required_check_with_missing_file_refuses_to_start(self) -> None:
        missing = str(Path(self._tmp.name) / "nope.json")
        app = self._app(
            signed_in=False, require_revocation_check=True, firebase_admin_credentials=missing
        )
        with self.assertRaises(RuntimeError):
            with TestClient(app):
                pass

    def test_required_check_with_credentials_file_starts(self) -> None:
        key = Path(self._tmp.name) / "service-account.json"
        key.write_text("{}", encoding="utf-8")
        app = self._app(
            signed_in=False, require_revocation_check=True, firebase_admin_credentials=str(key)
        )
        with TestClient(app) as client:
            self.assertEqual(client.get("/health").status_code, 200)

    def test_default_starts_without_credentials(self) -> None:
        with TestClient(self._app(signed_in=False)) as client:
            self.assertEqual(client.get("/health").status_code, 200)

    def test_settings_read_the_environment(self) -> None:
        with mock.patch.dict(
            "os.environ",
            {"LEARNLITE_TRUSTED_PROXIES": " 127.0.0.1 , ::1,", "LEARNLITE_REQUIRE_REVOCATION_CHECK": "true"},
        ):
            settings = main.Settings()
        self.assertEqual(settings.trusted_proxies, ("127.0.0.1", "::1"))
        self.assertTrue(settings.require_revocation_check)


if __name__ == "__main__":
    unittest.main()
