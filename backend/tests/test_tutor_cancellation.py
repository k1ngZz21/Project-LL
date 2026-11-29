"""Stopping a Tutor reply really stops the generation.

Runs the bridge under uvicorn on a real socket in front of a fake Ollama
that streams slowly and records when the bridge hangs up on it. Ollama stops
generating when its client disconnects, so the bridge closing that
connection promptly is what frees the classroom computer.

Run from the `backend` folder:  python -m pytest tests -q
"""

import asyncio
import json
import socket
import tempfile
import threading
import time
import unittest
from pathlib import Path

import httpx
import uvicorn

from learnlite_api import main


def _free_port() -> int:
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


class FakeOllama:
    """An ASGI app answering /api/chat like a slow Ollama.

    It notes how many pieces it sent and when its client disconnected.
    """

    def __init__(self, header_delay: float = 0.0, pieces: int = 400) -> None:
        self.header_delay = header_delay
        self.pieces = pieces
        self.sent = 0
        self.disconnected_at: float | None = None
        self.finished = False

    async def __call__(self, scope, receive, send) -> None:
        if scope["type"] == "lifespan":
            while True:
                message = await receive()
                if message["type"] == "lifespan.startup":
                    await send({"type": "lifespan.startup.complete"})
                elif message["type"] == "lifespan.shutdown":
                    await send({"type": "lifespan.shutdown.complete"})
                    return
        while (await receive()).get("more_body"):
            pass

        async def watch() -> None:
            while (await receive())["type"] != "http.disconnect":
                pass
            self.disconnected_at = time.monotonic()

        watcher = asyncio.ensure_future(watch())
        try:
            # "Reading the prompt": nothing is sent yet.
            waited = 0.0
            while waited < self.header_delay and self.disconnected_at is None:
                await asyncio.sleep(0.05)
                waited += 0.05
            if self.disconnected_at is not None:
                return
            await send({"type": "http.response.start", "status": 200,
                        "headers": [(b"content-type", b"application/x-ndjson")]})
            for index in range(self.pieces):
                if self.disconnected_at is not None:
                    return
                chunk = {"message": {"content": f"word{index} "}, "done": False}
                await send({"type": "http.response.body",
                            "body": (json.dumps(chunk) + "\n").encode(), "more_body": True})
                self.sent += 1
                await asyncio.sleep(0.05)
            done = {"message": {"content": ""}, "done": True, "done_reason": "stop"}
            await send({"type": "http.response.body", "body": (json.dumps(done) + "\n").encode()})
            self.finished = True
        except OSError:
            self.disconnected_at = self.disconnected_at or time.monotonic()
        finally:
            watcher.cancel()


class _Server:
    def __init__(self, app, port: int) -> None:
        self.server = uvicorn.Server(uvicorn.Config(app, host="127.0.0.1", port=port, log_level="warning"))
        self.thread = threading.Thread(target=self.server.run, daemon=True)

    def __enter__(self):
        self.thread.start()
        deadline = time.monotonic() + 10
        while not self.server.started:
            if time.monotonic() > deadline:
                raise RuntimeError("server did not start")
            time.sleep(0.05)
        return self

    def __exit__(self, *exc) -> None:
        self.server.should_exit = True
        self.thread.join(timeout=10)


class CancellationTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _bridge(self, ollama_port: int):
        app = main._make_app(main.Settings(
            database_path=Path(self._tmp.name) / "d.sqlite3",
            resource_dir=Path(self._tmp.name) / "r",
            firebase_enabled=True,
            ollama_base_url=f"http://127.0.0.1:{ollama_port}",
            tutor_requests_per_minute=0,
            tutor_ip_requests_per_minute=0,
            tutor_max_concurrent=1,
            tutor_max_waiting=0,
        ))
        app.dependency_overrides[main.get_current_uid] = lambda: "cancel-test"
        return app

    BODY = {"messages": [{"role": "user", "content": "Tell me a long story."}]}

    def test_stopping_a_stream_hangs_up_on_ollama(self) -> None:
        fake, ollama_port, bridge_port = FakeOllama(), _free_port(), _free_port()
        with _Server(fake, ollama_port), _Server(self._bridge(ollama_port), bridge_port):
            url = f"http://127.0.0.1:{bridge_port}/ai/chat/stream"
            with httpx.Client(timeout=10) as client:
                with client.stream("POST", url, json=self.BODY) as response:
                    self.assertEqual(response.status_code, 200)
                    for line in response.iter_lines():
                        if json.loads(line)["type"] == "delta":
                            break
                closed_at = time.monotonic()
            deadline = closed_at + 3
            while fake.disconnected_at is None and time.monotonic() < deadline:
                time.sleep(0.05)
            self.assertIsNotNone(fake.disconnected_at, "the bridge kept Ollama generating")
            self.assertLess(fake.disconnected_at - closed_at, 2.0)
            self.assertFalse(fake.finished)
            self.assertLess(fake.sent, fake.pieces // 2)

            # The Tutor slot was freed: the next question is not "busy".
            fake.disconnected_at, fake.pieces = None, 3
            with httpx.Client(timeout=10) as client:
                response = client.post(url, json=self.BODY)
            self.assertEqual(response.status_code, 200, response.text)
            self.assertEqual(json.loads(response.text.splitlines()[-1])["type"], "done")

    def test_stopping_while_ollama_reads_the_prompt(self) -> None:
        # Nothing has been written yet, so only the bridge's own watcher can
        # notice the learner left.
        fake = FakeOllama(header_delay=8.0)
        ollama_port, bridge_port = _free_port(), _free_port()
        with _Server(fake, ollama_port), _Server(self._bridge(ollama_port), bridge_port):
            url = f"http://127.0.0.1:{bridge_port}/ai/chat/stream"
            with httpx.Client(timeout=0.8) as client:
                with self.assertRaises(httpx.ReadTimeout):
                    client.post(url, json=self.BODY)
            closed_at = time.monotonic()
            deadline = closed_at + 3
            while fake.disconnected_at is None and time.monotonic() < deadline:
                time.sleep(0.05)
            self.assertIsNotNone(fake.disconnected_at, "Ollama was left reading the prompt")
            self.assertLess(fake.disconnected_at - closed_at, 2.0)
            self.assertEqual(fake.sent, 0)

    def test_leaving_a_plain_chat_request_hangs_up_on_ollama(self) -> None:
        fake = FakeOllama(header_delay=8.0)
        ollama_port, bridge_port = _free_port(), _free_port()
        with _Server(fake, ollama_port), _Server(self._bridge(ollama_port), bridge_port):
            with httpx.Client(timeout=0.8) as client:
                with self.assertRaises(httpx.ReadTimeout):
                    client.post(f"http://127.0.0.1:{bridge_port}/ai/chat", json=self.BODY)
            closed_at = time.monotonic()
            deadline = closed_at + 3
            while fake.disconnected_at is None and time.monotonic() < deadline:
                time.sleep(0.05)
            self.assertIsNotNone(fake.disconnected_at)
            self.assertLess(fake.disconnected_at - closed_at, 2.0)


if __name__ == "__main__":
    unittest.main()
