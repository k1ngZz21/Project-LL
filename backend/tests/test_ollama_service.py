"""Tests for starting and checking Ollama (ollama_service.py).

Run from the `backend` folder:  python -m unittest discover -s tests -v

A fake Ollama (httpx.MockTransport) and a fake process launcher stand in for
the real ones, so no Ollama is ever started by these tests.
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
from learnlite_api.ollama_service import (
    LOADING_MODEL,
    MODEL_MISSING,
    READY,
    STARTING,
    UNAVAILABLE,
    OllamaSupervisor,
)

REAL_ASYNC_CLIENT = httpx.AsyncClient
LOCAL_URL = "http://127.0.0.1:11434"
MODEL = "qwen2.5:3b"


class FakeOllama:
    """The HTTP side of Ollama: answers only while `running` is True."""

    def __init__(self, *, running=False, models=(MODEL,), loaded=()):
        self.running = running
        self.models = list(models)
        self.loaded = list(loaded)
        self.paths: list[str] = []
        self.generate_bodies: list[dict] = []
        self.chat_reply = "Hello!"

    def handler(self, request: httpx.Request) -> httpx.Response:
        self.paths.append(request.url.path)
        if not self.running:
            raise httpx.ConnectError("refused", request=request)
        path = request.url.path
        if path == "/api/version":
            return httpx.Response(200, json={"version": "0.9.0"})
        if path == "/api/tags":
            return httpx.Response(200, json={"models": [{"name": m} for m in self.models]})
        if path == "/api/ps":
            return httpx.Response(200, json={"models": [{"name": m} for m in self.loaded]})
        if path == "/api/generate":
            body = json.loads(request.content)
            self.generate_bodies.append(body)
            if body["model"] not in self.models:
                return httpx.Response(404, json={"error": "model not found"})
            self.loaded.append(body["model"])
            return httpx.Response(200, json={"done": True})
        if path == "/api/chat":
            return httpx.Response(200, json={"message": {"content": self.chat_reply}})
        return httpx.Response(404)

    def patch(self):
        def factory(**kwargs):
            return REAL_ASYNC_CLIENT(transport=httpx.MockTransport(self.handler), **kwargs)

        return mock.patch.object(httpx, "AsyncClient", side_effect=factory)


class FakeProcess:
    def __init__(self, ollama: FakeOllama, *, answers: bool, exits: bool = False):
        self.exit_code = 1 if exits else None
        self.terminated = False
        if answers:
            ollama.running = True

    def poll(self):
        return self.exit_code

    def terminate(self):
        self.terminated = True
        self.exit_code = 0

    def wait(self, timeout=None):
        return self.exit_code

    def kill(self):
        self.exit_code = -9


class FakeTime:
    def __init__(self):
        self.now = 1000.0

    def clock(self) -> float:
        return self.now

    async def sleep(self, seconds: float) -> None:
        self.now += seconds
        await asyncio.sleep(0)


def make_supervisor(ollama: FakeOllama, *, answers=True, exits=False, executable="ollama", **kwargs):
    fake_time = FakeTime()
    launches: list[tuple[list[str], dict]] = []
    processes: list[FakeProcess] = []

    def launcher(command, env):
        launches.append((command, env))
        process = FakeProcess(ollama, answers=answers, exits=exits)
        processes.append(process)
        return process

    supervisor = OllamaSupervisor(
        kwargs.pop("base_url", LOCAL_URL),
        MODEL,
        launcher=launcher,
        find_executable=lambda: executable,
        clock=fake_time.clock,
        sleep=fake_time.sleep,
        **kwargs,
    )
    return supervisor, launches, processes, fake_time


async def settle(supervisor: OllamaSupervisor) -> None:
    for task in (supervisor._start_task, supervisor._load_task):
        if task is not None:
            await task


class SupervisorTest(unittest.IsolatedAsyncioTestCase):
    async def test_running_ollama_is_reused(self) -> None:
        ollama = FakeOllama(running=True, loaded=[MODEL])
        supervisor, launches, _, _ = make_supervisor(ollama)
        with ollama.patch():
            status = await supervisor.status(prepare=True)
            self.assertTrue(await supervisor.ensure_running())
        self.assertEqual(status.state, READY)
        self.assertEqual(launches, [])

    async def test_stopped_ollama_is_started_on_loopback(self) -> None:
        ollama = FakeOllama(running=False)
        supervisor, launches, _, _ = make_supervisor(ollama, base_url="http://localhost:11500")
        with ollama.patch():
            first = await supervisor.status(prepare=True)
            await settle(supervisor)
            second = await supervisor.status(prepare=True)
            await settle(supervisor)
            third = await supervisor.status(prepare=True)
        self.assertEqual(first.state, STARTING)
        self.assertEqual(second.state, LOADING_MODEL)
        self.assertEqual(third.state, READY)
        self.assertEqual(len(launches), 1)
        command, env = launches[0]
        self.assertEqual(command, ["ollama", "serve"])
        # Always bound to loopback, never to the classroom network.
        self.assertEqual(env["OLLAMA_HOST"], "127.0.0.1:11500")
        self.assertEqual(ollama.generate_bodies[0]["keep_alive"], "30m")
        self.assertEqual(ollama.generate_bodies[0]["prompt"], "")

    async def test_status_without_prepare_starts_nothing(self) -> None:
        ollama = FakeOllama(running=False)
        supervisor, launches, _, _ = make_supervisor(ollama)
        with ollama.patch():
            status = await supervisor.status()
        self.assertEqual(status.state, UNAVAILABLE)
        self.assertEqual(launches, [])

    async def test_start_timeout_is_reported_and_not_relaunched(self) -> None:
        ollama = FakeOllama(running=False)
        supervisor, launches, _, fake_time = make_supervisor(
            ollama, answers=False, start_timeout=5, failure_cooldown=60
        )
        with ollama.patch():
            await supervisor.status(prepare=True)
            await settle(supervisor)
            failed = await supervisor.status(prepare=True)
            self.assertEqual(failed.state, UNAVAILABLE)
            self.assertIn("too long", failed.message)
            # Inside the cooldown: no new attempt.
            self.assertFalse(await supervisor.ensure_running())
            self.assertEqual(len(launches), 1)
            # After the cooldown the still-running process is waited for
            # again, never launched a second time.
            fake_time.now += 120
            await supervisor.status(prepare=True)
            await settle(supervisor)
        self.assertEqual(len(launches), 1)

    async def test_process_that_exits_is_a_start_failure(self) -> None:
        ollama = FakeOllama(running=False)
        supervisor, launches, _, _ = make_supervisor(ollama, answers=False, exits=True)
        with ollama.patch():
            self.assertFalse(await supervisor.ensure_running())
            status = await supervisor.status(prepare=True)
        self.assertEqual(status.state, UNAVAILABLE)
        self.assertIn("could not be started", status.message)
        self.assertEqual(len(launches), 1)

    async def test_missing_executable_explains_install(self) -> None:
        ollama = FakeOllama(running=False)
        supervisor, launches, _, _ = make_supervisor(ollama, executable=None)
        with ollama.patch():
            self.assertFalse(await supervisor.ensure_running())
            status = await supervisor.status(prepare=True)
        self.assertEqual(status.state, UNAVAILABLE)
        self.assertIn("not installed", status.message)
        self.assertEqual(launches, [])

    async def test_missing_model_is_explained_and_never_downloaded(self) -> None:
        ollama = FakeOllama(running=True, models=["llama3:8b"])
        supervisor, _, _, _ = make_supervisor(ollama)
        with ollama.patch():
            status = await supervisor.status(prepare=True)
        self.assertEqual(status.state, MODEL_MISSING)
        self.assertIn(f"ollama pull {MODEL}", status.message)
        self.assertNotIn("/api/pull", ollama.paths)
        self.assertEqual(ollama.generate_bodies, [])

    async def test_simultaneous_requests_start_one_ollama(self) -> None:
        ollama = FakeOllama(running=False)
        supervisor, launches, _, _ = make_supervisor(ollama)
        with ollama.patch():
            results = await asyncio.gather(*(supervisor.ensure_running() for _ in range(10)))
            statuses = await asyncio.gather(*(supervisor.status(prepare=True) for _ in range(5)))
            await settle(supervisor)
        self.assertTrue(all(results))
        self.assertEqual(len(launches), 1)
        self.assertEqual(len(ollama.generate_bodies), 1)
        self.assertTrue(all(s.state == LOADING_MODEL for s in statuses))

    async def test_remote_ollama_is_never_started(self) -> None:
        ollama = FakeOllama(running=False)
        supervisor, launches, _, _ = make_supervisor(ollama, base_url="http://192.168.1.20:11434")
        with ollama.patch():
            self.assertFalse(supervisor.can_autostart)
            self.assertFalse(await supervisor.ensure_running())
            status = await supervisor.status(prepare=True)
        self.assertEqual(status.state, UNAVAILABLE)
        self.assertEqual(launches, [])

    async def test_autostart_off_starts_nothing(self) -> None:
        ollama = FakeOllama(running=False)
        supervisor, launches, _, _ = make_supervisor(ollama, autostart=False)
        with ollama.patch():
            self.assertFalse(await supervisor.ensure_running())
            await supervisor.status(prepare=True)
        self.assertEqual(launches, [])

    async def test_reconnects_after_failure(self) -> None:
        ollama = FakeOllama(running=False)
        supervisor, _, _, _ = make_supervisor(ollama, executable=None)
        with ollama.patch():
            self.assertEqual((await supervisor.status(prepare=True)).state, STARTING)
            await settle(supervisor)
            self.assertEqual((await supervisor.status(prepare=True)).state, UNAVAILABLE)
            # The teacher starts Ollama by hand: the next check finds it at
            # once, even inside the failure cooldown.
            ollama.running = True
            ollama.loaded = [MODEL]
            self.assertEqual((await supervisor.status(prepare=True)).state, READY)

    async def test_shutdown_stops_only_its_own_process(self) -> None:
        ollama = FakeOllama(running=False)
        supervisor, _, processes, _ = make_supervisor(ollama)
        with ollama.patch():
            await supervisor.ensure_running()
        await supervisor.shutdown()
        self.assertTrue(processes[0].terminated)

        running = FakeOllama(running=True)
        other, launches, _, _ = make_supervisor(running)
        with running.patch():
            await other.ensure_running()
        await other.shutdown()
        self.assertEqual(launches, [])


class RoutesTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _app(self, ollama: FakeOllama, *, executable="ollama", answers=True, uid=True):
        app = main._make_app(main.Settings(
            database_path=Path(self._tmp.name) / "d.sqlite3",
            resource_dir=Path(self._tmp.name) / "r",
            firebase_enabled=True,
            ollama_base_url=LOCAL_URL,
            ollama_start_timeout_seconds=1,
            tutor_requests_per_minute=0,
        ))
        if uid:
            app.dependency_overrides[main.get_current_uid] = lambda: "status-test"
        supervisor = app.state.ollama
        self.launches = []

        def launcher(command, env):
            self.launches.append(command)
            return FakeProcess(ollama, answers=answers)

        supervisor._launch = launcher
        supervisor._find = lambda: executable

        async def fast_sleep(seconds):
            await asyncio.sleep(0)

        supervisor._sleep = fast_sleep
        return app

    def test_status_routes_need_sign_in(self) -> None:
        ollama = FakeOllama(running=True)
        with ollama.patch(), TestClient(self._app(ollama, uid=False)) as client:
            self.assertEqual(client.get("/ai/status").status_code, 401)
            self.assertEqual(client.post("/ai/prepare").status_code, 401)
        self.assertEqual(self.launches, [])

    def test_status_and_prepare(self) -> None:
        ollama = FakeOllama(running=False)
        with ollama.patch(), TestClient(self._app(ollama)) as client:
            status = client.get("/ai/status").json()
            self.assertEqual(status["state"], UNAVAILABLE)
            self.assertEqual(status["model"], MODEL)
            self.assertEqual(self.launches, [])
            prepared = client.post("/ai/prepare").json()
            self.assertEqual(prepared["state"], STARTING)
            # The app asks again until ready; each answer comes at once.
            states = []
            for _ in range(20):
                state = client.post("/ai/prepare").json()["state"]
                states.append(state)
                if state == READY:
                    break
        self.assertEqual(states[-1], READY)
        self.assertEqual(len(self.launches), 1)

    def test_chat_starts_stopped_ollama_and_answers(self) -> None:
        ollama = FakeOllama(running=False)
        with ollama.patch(), TestClient(self._app(ollama)) as client:
            response = client.post(
                "/ai/chat", json={"messages": [{"role": "user", "content": "Hi"}]}
            )
            stream = client.post(
                "/ai/chat/stream", json={"messages": [{"role": "user", "content": "Hi"}]}
            )
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual(response.json()["response"], "Hello!")
        self.assertEqual(stream.status_code, 200, stream.text)
        self.assertEqual(len(self.launches), 1)

    def test_stream_starts_stopped_ollama(self) -> None:
        ollama = FakeOllama(running=False)
        with ollama.patch(), TestClient(self._app(ollama)) as client:
            stream = client.post(
                "/ai/chat/stream", json={"messages": [{"role": "user", "content": "Hi"}]}
            )
        self.assertEqual(stream.status_code, 200, stream.text)
        self.assertEqual(len(self.launches), 1)

    def test_chat_explains_a_failed_start(self) -> None:
        ollama = FakeOllama(running=False)
        with ollama.patch(), TestClient(self._app(ollama, executable=None)) as client:
            response = client.post(
                "/ai/chat", json={"messages": [{"role": "user", "content": "Hi"}]}
            )
        self.assertEqual(response.status_code, 503)
        self.assertIn("not installed", response.json()["detail"])
        self.assertEqual(self.launches, [])


if __name__ == "__main__":
    unittest.main()
