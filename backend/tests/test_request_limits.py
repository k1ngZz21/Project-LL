"""Request-body size limit and consistent error bodies on the Tutor bridge.

Run from the `backend` folder:  python -m unittest discover -s tests -v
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

LIMIT = main.MAX_REQUEST_BODY_BYTES
MESSAGES = [{"role": "user", "content": "What is a flashcard?"}]


def body_of_size(size: int) -> bytes:
    """A valid Tutor request padded with an ignored field to exactly `size`."""
    base = {"messages": MESSAGES, "padding": ""}
    empty = len(json.dumps(base).encode())
    base["padding"] = "x" * (size - empty)
    encoded = json.dumps(base).encode()
    assert len(encoded) == size, (len(encoded), size)
    return encoded


class RequestLimitTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = self._tmp.name
        self.ollama_calls = 0

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _settings(self) -> main.Settings:
        return main.Settings(
            database_path=Path(self.tmp) / "learnlite.sqlite3",
            resource_dir=Path(self.tmp) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            ollama_base_url="http://ollama.test",
        )

    def _client(self, signed_in: bool = True) -> TestClient:
        app = main._make_app(self._settings())
        if signed_in:
            app.dependency_overrides[main.get_current_uid] = lambda: "limit-test-uid"
        return TestClient(app)

    def _fake_ollama(self):
        real = httpx.AsyncClient

        def handler(request: httpx.Request) -> httpx.Response:
            self.ollama_calls += 1
            return httpx.Response(200, json={"message": {"content": "Hello."}})

        def factory(**kwargs):
            return real(transport=httpx.MockTransport(handler), **kwargs)

        return mock.patch.object(main.httpx, "AsyncClient", side_effect=factory)

    def _post(self, client: TestClient, content, **headers):
        return client.post(
            "/ai/chat",
            content=content,
            headers={"Content-Type": "application/json", **headers},
        )

    def test_body_below_and_exactly_at_the_limit_is_accepted(self) -> None:
        with self._fake_ollama(), self._client() as client:
            for size in (2_000, LIMIT):
                response = self._post(client, body_of_size(size))
                self.assertEqual(response.status_code, 200, f"{size}: {response.text}")

    def test_largest_valid_tutor_request_fits(self) -> None:
        body = {
            "messages": [
                {"role": "user" if i % 2 == 0 else "assistant", "content": "é" * 4000}
                for i in range(9)
            ]
            + [{"role": "user", "content": "é" * 4000}],
            "context": [
                {"english": "é" * 200, "subanen": "é" * 200, "status": "é" * 200}
            ]
            * 12,
        }
        self.assertLess(len(json.dumps(body).encode()), LIMIT)
        with self._fake_ollama(), self._client() as client:
            response = client.post("/ai/chat", json=body)
        self.assertEqual(response.status_code, 200, response.text)

    def test_one_byte_over_the_limit_is_refused_before_the_tutor(self) -> None:
        with self._fake_ollama(), self._client() as client:
            response = self._post(client, body_of_size(LIMIT + 1))
        self.assertEqual(response.status_code, 413)
        self.assertEqual(response.json(), {"detail": "The request is too large."})
        self.assertEqual(self.ollama_calls, 0)

    def test_oversized_request_without_sign_in_gets_413(self) -> None:
        with self._client(signed_in=False) as client:
            response = self._post(client, body_of_size(5 * LIMIT))
        self.assertEqual(response.status_code, 413)
        self.assertEqual(response.json(), {"detail": "The request is too large."})

    def test_oversized_body_to_any_route_is_refused(self) -> None:
        with self._client(signed_in=False) as client:
            for path in ("/health", "/modules", "/does-not-exist"):
                response = client.post(path, content=b"x" * (LIMIT + 1))
                self.assertEqual(response.status_code, 413, path)

    def test_chunked_bodies_are_counted_while_streaming(self) -> None:
        def chunks(total: int):
            sent = 0
            while sent < total:
                piece = min(64 * 1024, total - sent)
                sent += piece
                yield b" " * piece

        with self._fake_ollama(), self._client() as client:
            over = self._post(client, chunks(LIMIT + 10))
            small = body_of_size(4_000)
            under = self._post(client, (small[i : i + 500] for i in range(0, len(small), 500)))
        self.assertEqual(over.status_code, 413, over.text)
        self.assertEqual(under.status_code, 200, under.text)

    def test_reading_stops_at_the_first_chunk_over_the_limit(self) -> None:
        """Feeds the middleware 64 KB chunks of an endless body directly."""
        chunk = b"x" * (64 * 1024)
        reads = 0
        sent: list[dict] = []

        async def receive() -> dict:
            nonlocal reads
            reads += 1
            return {"type": "http.request", "body": chunk, "more_body": True}

        async def send(message: dict) -> None:
            sent.append(message)

        async def app(scope, receive, send) -> None:  # reads until the end
            while (await receive()).get("more_body"):
                pass

        middleware = main.BodySizeLimitMiddleware(app, limit_for=lambda path: LIMIT)
        scope = {"type": "http", "path": "/ai/chat", "headers": []}
        asyncio.run(middleware(scope, receive, send))

        self.assertEqual(reads, LIMIT // len(chunk) + 1)
        self.assertEqual(sent[0]["status"], 413)

    def test_declared_oversized_length_is_refused_without_reading(self) -> None:
        reads = 0

        async def receive() -> dict:
            nonlocal reads
            reads += 1
            return {"type": "http.request", "body": b"", "more_body": False}

        sent: list[dict] = []

        async def send(message: dict) -> None:
            sent.append(message)

        async def app(scope, receive, send) -> None:
            raise AssertionError("the app must not run")

        middleware = main.BodySizeLimitMiddleware(app, limit_for=lambda path: LIMIT)
        scope = {
            "type": "http",
            "path": "/ai/chat",
            "headers": [(b"content-length", str(LIMIT + 1).encode())],
        }
        asyncio.run(middleware(scope, receive, send))
        self.assertEqual(reads, 0)
        self.assertEqual(sent[0]["status"], 413)


class ErrorShapeTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        settings = main.Settings(
            database_path=Path(self._tmp.name) / "learnlite.sqlite3",
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            ollama_base_url="http://ollama.test",
        )
        # The client below skips the app's startup, which creates the tables
        # (the account status check needs them).
        main.initialize_databases(settings.database_path)
        app = main._make_app(settings)
        app.dependency_overrides[main.get_current_uid] = lambda: "shape-test-uid"
        self.client = TestClient(app)

    def tearDown(self) -> None:
        self.client.close()
        self._tmp.cleanup()

    def test_malformed_json_gives_one_safe_sentence(self) -> None:
        response = self.client.post(
            "/ai/chat",
            content=b'{"messages": [secret-text',
            headers={"Content-Type": "application/json"},
        )
        self.assertEqual(response.status_code, 422)
        self.assertEqual(response.json(), {"detail": "The request body is not valid JSON."})
        self.assertNotIn("secret-text", response.text)

    def test_wrong_body_type_gives_one_safe_sentence(self) -> None:
        response = self.client.post("/ai/chat", json=["secret-text"])
        self.assertEqual(response.status_code, 422)
        self.assertIsInstance(response.json()["detail"], str)
        self.assertNotIn("secret-text", response.text)

    def test_every_bridge_error_is_a_detail_string(self) -> None:
        responses = [
            self.client.post("/ai/chat", json={"messages": []}),  # 422
            self.client.post("/ai/chat", content=b"{", headers={"Content-Type": "application/json"}),
            self.client.get("/ai/chat"),  # 405
            self.client.get("/missing"),  # 404
            self.client.post("/ai/chat", content=b"x" * (LIMIT + 1)),  # 413
        ]
        for response in responses:
            self.assertGreaterEqual(response.status_code, 400)
            self.assertEqual(set(response.json()), {"detail"}, response.text)
            self.assertIsInstance(response.json()["detail"], str, response.text)


if __name__ == "__main__":
    unittest.main()
