"""Tutor rate limits and Ollama capacity on the bridge.

Run from the `backend` folder:  python -m unittest discover -s tests -v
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
# Captured before any test patches httpx.AsyncClient for the fake Ollama.
REAL_ASYNC_CLIENT = httpx.AsyncClient


class FakeClock:
    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now


class LimiterTest(unittest.TestCase):
    def test_window_allows_limit_then_blocks_then_recovers(self) -> None:
        clock = FakeClock()
        limiter = main.SlidingWindowLimiter(3, window=60, clock=clock)
        self.assertEqual([limiter.retry_after("a") for _ in range(3)], [None] * 3)
        self.assertEqual(limiter.retry_after("a"), 60)
        self.assertIsNone(limiter.retry_after("b"), "other keys are independent")
        clock.now += 30
        self.assertEqual(limiter.retry_after("a"), 30)
        clock.now += 31
        self.assertIsNone(limiter.retry_after("a"))

    def test_zero_disables_the_limit(self) -> None:
        limiter = main.SlidingWindowLimiter(0)
        self.assertTrue(all(limiter.retry_after("a") is None for _ in range(100)))

    def test_idle_keys_are_dropped(self) -> None:
        clock = FakeClock()
        limiter = main.SlidingWindowLimiter(5, window=60, clock=clock)
        for i in range(1001):
            limiter.retry_after(f"k{i}")
        clock.now += 61
        limiter.retry_after("fresh")
        self.assertLessEqual(len(limiter._events), 2)


class BridgeRateLimitTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.uid = "learner-1"

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _app(self, signed_in: bool = True, **limits):
        settings = main.Settings(
            database_path=Path(self._tmp.name) / "learnlite.sqlite3",
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            ollama_base_url="http://ollama.test",
            **limits,
        )
        # Requests below are sent without the app's startup, so the tables it
        # would create are made here (the account status check needs them).
        main.initialize_databases(settings.database_path)
        app = main._make_app(settings)
        if signed_in:
            app.dependency_overrides[main.get_current_uid] = lambda: self.uid
        return app

    def _fake_ollama(self, delay: float = 0.0):
        real = REAL_ASYNC_CLIENT

        async def handler(request: httpx.Request) -> httpx.Response:
            await asyncio.sleep(delay)
            return httpx.Response(200, json={"message": {"content": "Hello."}})

        def factory(**kwargs):
            return real(transport=httpx.MockTransport(handler), **kwargs)

        return mock.patch.object(main.httpx, "AsyncClient", side_effect=factory)

    def test_normal_use_is_not_blocked(self) -> None:
        with self._fake_ollama(), TestClient(self._app()) as client:
            codes = [client.post("/ai/chat", json={"messages": MESSAGES}).status_code for _ in range(12)]
        self.assertEqual(codes, [200] * 12)

    def test_a_learner_over_the_limit_gets_429_with_retry_after(self) -> None:
        with self._fake_ollama(), TestClient(self._app(tutor_requests_per_minute=3)) as client:
            for _ in range(3):
                self.assertEqual(client.post("/ai/chat", json={"messages": MESSAGES}).status_code, 200)
            response = client.post("/ai/chat", json={"messages": MESSAGES})
            self.assertEqual(response.status_code, 429)
            self.assertIsInstance(response.json()["detail"], str)
            self.assertGreater(int(response.headers["retry-after"]), 0)
            # Another learner on the same device is unaffected.
            self.uid = "learner-2"
            self.assertEqual(client.post("/ai/chat", json={"messages": MESSAGES}).status_code, 200)

    def test_address_limit_applies_before_the_token_check(self) -> None:
        app = self._app(signed_in=False, tutor_ip_requests_per_minute=3)
        with TestClient(app) as client:
            codes = [
                client.post(
                    "/ai/chat",
                    headers={"Authorization": "Bearer not-a-token"},
                    json={"messages": MESSAGES},
                ).status_code
                for _ in range(4)
            ]
        self.assertEqual(codes, [401, 401, 401, 429])

    def test_health_is_not_rate_limited(self) -> None:
        with TestClient(self._app(tutor_ip_requests_per_minute=1)) as client:
            self.assertEqual([client.get("/health").status_code for _ in range(5)], [200] * 5)

    def test_busy_tutor_refuses_beyond_the_queue(self) -> None:
        app = self._app(tutor_max_concurrent=1, tutor_max_waiting=1)

        async def run() -> list[int]:
            transport = httpx.ASGITransport(app=app)
            async with REAL_ASYNC_CLIENT(transport=transport, base_url="http://bridge") as client:
                async def ask() -> int:
                    response = await client.post("/ai/chat", json={"messages": MESSAGES})
                    return response.status_code

                return sorted(await asyncio.gather(ask(), ask(), ask()))

        with self._fake_ollama(delay=0.3):
            codes = asyncio.run(run())
        # One answering, one waiting, the third told the Tutor is busy.
        self.assertEqual(codes, [200, 200, 503])


if __name__ == "__main__":
    unittest.main()
