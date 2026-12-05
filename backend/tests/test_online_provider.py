"""Tests for the optional online Tutor (OmniRoute gateway, online_provider.py).

Run from the `backend` folder:  python -m unittest discover -s tests -v

The gateway and Ollama are both fake (httpx.MockTransport routed by host), so
these tests need neither the Internet nor a running model. They check that:
- the local Ollama Tutor stays the default and its replies are unchanged;
- the online Tutor is used only when it is turned on AND the learner asks;
- every gateway failure gives a clear message and never a silent switch,
  unless the fallback policy allows Ollama, and then the reply says so;
- the gateway key never appears in a reply or a log line;
- unauthenticated requests reach neither provider.
"""

import json
import logging
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import httpx
from fastapi.testclient import TestClient

from learnlite_api import main
from learnlite_api import online_provider as online

MESSAGES = [{"role": "user", "content": "Explain photosynthesis simply."}]
GATEWAY = "http://127.0.0.1:20128/v1"
GATEWAY_HOST = "127.0.0.1"
OLLAMA = "http://ollama.test"
KEY = "sk-omniroute-test-secret-123"
MODEL = "openrouter/some-model"


def make_settings(tmp: str, **overrides) -> main.Settings:
    values = dict(
        database_path=Path(tmp) / "learnlite.sqlite3",
        resource_dir=Path(tmp) / "resources",
        firebase_enabled=True,
        ollama_base_url=OLLAMA,
        ollama_autostart=False,
        online_ai_enabled=True,
        omniroute_base_url=GATEWAY,
        omniroute_model=MODEL,
        omniroute_api_key=KEY,
        online_fallback="none",
    )
    values.update(overrides)
    return main.Settings(**values)


def make_client(settings: main.Settings, *, signed_in: bool = True) -> TestClient:
    app = main._make_app(settings)
    if signed_in:
        app.dependency_overrides[main.get_current_uid] = lambda: "online-test-uid"
    return TestClient(app)


def ollama_reply(text: str = "Local answer.") -> httpx.Response:
    return httpx.Response(200, json={"message": {"content": text}, "done": True, "done_reason": "stop"})


def ollama_stream(text: str = "Local answer.") -> httpx.Response:
    lines = [
        json.dumps({"message": {"content": text}, "done": False}),
        json.dumps({"message": {"content": ""}, "done": True, "done_reason": "stop"}),
    ]
    return httpx.Response(200, content="\n".join(lines).encode())


def gateway_reply(text: str = "Online answer.", finish: str = "stop") -> httpx.Response:
    return httpx.Response(
        200,
        json={
            "id": "chatcmpl-1",
            "object": "chat.completion",
            "choices": [{"index": 0, "message": {"role": "assistant", "content": text}, "finish_reason": finish}],
        },
    )


def gateway_stream(pieces: list[str], finish: str = "stop") -> httpx.Response:
    events = [": keep-alive", ""]
    for piece in pieces:
        events.append("data: " + json.dumps({"choices": [{"index": 0, "delta": {"content": piece}, "finish_reason": None}]}))
        events.append("")
    events.append("data: " + json.dumps({"choices": [{"index": 0, "delta": {}, "finish_reason": finish}]}))
    events.append("")
    events.append("data: [DONE]")
    return httpx.Response(200, content="\n".join(events).encode(), headers={"content-type": "text/event-stream"})


class FakeNetwork:
    """Routes httpx calls: the gateway host to [gateway], Ollama to [ollama]."""

    def __init__(self, gateway=None, ollama=None) -> None:
        self.gateway = gateway
        self.ollama = ollama or (lambda request: ollama_reply())
        self.gateway_requests: list[httpx.Request] = []
        self.ollama_requests: list[httpx.Request] = []

    def handle(self, request: httpx.Request) -> httpx.Response:
        if request.url.host == GATEWAY_HOST:
            self.gateway_requests.append(request)
            if self.gateway is None:
                raise AssertionError("the online gateway must not be called")
            return self.gateway(request)
        self.ollama_requests.append(request)
        return self.ollama(request)

    def patch(self):
        real = httpx.AsyncClient

        def factory(**kwargs):
            return real(transport=httpx.MockTransport(self.handle), **kwargs)

        return mock.patch.object(main.httpx, "AsyncClient", side_effect=factory)


def stream_events(response) -> list[dict]:
    return [json.loads(line) for line in response.text.splitlines() if line.strip()]


class OnlineProviderTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = self._tmp.name

    def tearDown(self) -> None:
        self._tmp.cleanup()

    # --- Existing local behavior ------------------------------------------

    def test_local_is_the_default_and_its_reply_is_unchanged(self) -> None:
        net = FakeNetwork()
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            response = client.post("/ai/chat", json={"messages": MESSAGES})
        self.assertEqual(response.status_code, 200, response.text)
        body = response.json()
        self.assertEqual(body["response"], "Local answer.")
        self.assertEqual(body["model"], "qwen2.5:3b")
        self.assertNotIn("provider", body)
        self.assertNotIn("fallback", body)
        self.assertEqual(len(net.ollama_requests), 1)
        self.assertEqual(net.gateway_requests, [])
        self.assertEqual(net.ollama_requests[0].url.path, "/api/chat")

    def test_local_streaming_is_unchanged(self) -> None:
        net = FakeNetwork(ollama=lambda request: ollama_stream("Hi there."))
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            response = client.post("/ai/chat/stream", json={"messages": MESSAGES, "provider": "local"})
        events = stream_events(response)
        self.assertEqual([e["type"] for e in events][0], "start")
        self.assertEqual(events[-1]["type"], "done")
        self.assertEqual(events[-1]["response"], "Hi there.")
        self.assertNotIn("provider", events[0])
        self.assertEqual(net.gateway_requests, [])

    def test_online_off_by_default_settings(self) -> None:
        env = {
            name: value
            for name, value in os.environ.items()
            if not name.startswith(("LEARNLITE_ONLINE", "LEARNLITE_OMNIROUTE", "OLLAMA_"))
        }
        with mock.patch.dict("os.environ", env, clear=True):
            settings = main.Settings()
        self.assertFalse(settings.online_ai_enabled)
        self.assertEqual(settings.online_fallback, "none")
        self.assertIsNone(settings.omniroute_api_key)
        self.assertEqual(settings.ollama_model, "qwen2.5:3b")
        self.assertEqual(settings.ollama_base_url, "http://localhost:11434")

    # --- Provider choice ----------------------------------------------------

    def test_online_request_is_refused_when_turned_off(self) -> None:
        net = FakeNetwork()
        settings = make_settings(self.tmp, online_ai_enabled=False)
        with net.patch(), make_client(settings) as client:
            plain = client.post("/ai/chat", json={"messages": MESSAGES, "provider": "online"})
            streamed = client.post("/ai/chat/stream", json={"messages": MESSAGES, "provider": "online"})
        for response in (plain, streamed):
            self.assertEqual(response.status_code, 409)
            self.assertEqual(response.json()["detail"], online.MESSAGE_DISABLED)
        # Never answered locally instead.
        self.assertEqual(net.ollama_requests, [])
        self.assertEqual(net.gateway_requests, [])

    def test_unknown_provider_is_rejected(self) -> None:
        net = FakeNetwork()
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            response = client.post("/ai/chat", json={"messages": MESSAGES, "provider": "gpt"})
        self.assertEqual(response.status_code, 422)
        self.assertEqual(net.ollama_requests, [])

    def test_status_says_whether_online_can_be_chosen(self) -> None:
        net = FakeNetwork(ollama=lambda request: httpx.Response(200, json={"models": []}))
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            body = client.get("/ai/status").json()
        self.assertTrue(body["online_enabled"])
        self.assertNotIn(GATEWAY, json.dumps(body))
        self.assertNotIn(KEY, json.dumps(body))

    # --- Online success -----------------------------------------------------

    def test_online_reply(self) -> None:
        net = FakeNetwork(gateway=lambda request: gateway_reply("Plants make food from light."))
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            response = client.post(
                "/ai/chat",
                json={"messages": MESSAGES, "provider": "online"},
                headers={"X-Request-ID": "req-online-0001"},
            )
        self.assertEqual(response.status_code, 200, response.text)
        body = response.json()
        self.assertEqual(body["response"], "Plants make food from light.")
        self.assertEqual(body["provider"], "online")
        self.assertEqual(body["model"], MODEL)
        self.assertEqual(net.ollama_requests, [])
        sent = net.gateway_requests[0]
        self.assertEqual(sent.url.path, "/v1/chat/completions")
        self.assertEqual(sent.headers["Authorization"], f"Bearer {KEY}")
        self.assertEqual(sent.headers["X-Request-ID"], "req-online-0001")
        payload = json.loads(sent.content)
        self.assertEqual(payload["model"], MODEL)
        self.assertFalse(payload["stream"])
        self.assertEqual(payload["max_tokens"], main.Settings().tutor_max_reply_tokens)
        self.assertNotIn("keep_alive", payload)
        self.assertNotIn("options", payload)
        # Same Tutor rules as the local model: the system message goes first.
        self.assertEqual(payload["messages"][0]["role"], "system")
        self.assertEqual(payload["messages"][-1], MESSAGES[-1])
        self.assertNotIn(KEY, response.text)

    def test_online_streamed_reply(self) -> None:
        net = FakeNetwork(gateway=lambda request: gateway_stream(["Plants ", "use ", "light."]))
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            response = client.post("/ai/chat/stream", json={"messages": MESSAGES, "provider": "online"})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.headers["content-type"], "application/x-ndjson")
        events = stream_events(response)
        self.assertEqual(events[0]["type"], "start")
        self.assertEqual(events[0]["provider"], "online")
        deltas = "".join(e["text"] for e in events if e["type"] == "delta")
        self.assertEqual(deltas, "Plants use light.")
        self.assertEqual(events[-1]["type"], "done")
        self.assertEqual(events[-1]["response"], "Plants use light.")
        self.assertTrue(json.loads(net.gateway_requests[0].content)["stream"])
        self.assertEqual(net.ollama_requests, [])

    def test_online_reply_cut_at_the_limit_is_marked_truncated(self) -> None:
        net = FakeNetwork(gateway=lambda request: gateway_reply("Plants make food. They also", finish="length"))
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            body = client.post("/ai/chat", json={"messages": MESSAGES, "provider": "online"}).json()
        self.assertTrue(body.get("truncated"))

    def test_duplicate_request_runs_once(self) -> None:
        net = FakeNetwork(gateway=lambda request: gateway_reply())
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            headers = {"X-Request-ID": "req-online-dup1"}
            first = client.post("/ai/chat", json={"messages": MESSAGES, "provider": "online"}, headers=headers)
            second = client.post("/ai/chat", json={"messages": MESSAGES, "provider": "online"}, headers=headers)
        self.assertEqual(first.status_code, 200)
        self.assertEqual(second.status_code, 409)
        self.assertEqual(len(net.gateway_requests), 1)

    # --- Online failures, no fallback ---------------------------------------

    def _failure(self, gateway, expected: str, status: int = 503) -> None:
        net = FakeNetwork(gateway=gateway)
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            plain = client.post("/ai/chat", json={"messages": MESSAGES, "provider": "online"})
            streamed = client.post("/ai/chat/stream", json={"messages": MESSAGES, "provider": "online"})
        for response in (plain, streamed):
            self.assertEqual(response.status_code, status, response.text)
            self.assertEqual(response.json()["detail"], expected)
            self.assertNotIn(KEY, response.text)
            self.assertNotIn("20128", response.text)
        self.assertEqual(net.ollama_requests, [], "no silent switch to Ollama")

    def test_gateway_unavailable(self) -> None:
        def refuse(request):
            raise httpx.ConnectError("connection refused", request=request)

        self._failure(refuse, online.MESSAGE_UNAVAILABLE)

    def test_invalid_credentials(self) -> None:
        self._failure(
            lambda request: httpx.Response(401, json={"error": {"message": f"bad key {KEY}"}}),
            online.MESSAGE_SETUP,
        )

    def test_provider_timeout(self) -> None:
        def slow(request):
            raise httpx.ReadTimeout("timed out", request=request)

        self._failure(slow, online.MESSAGE_TIMEOUT)

    def test_rate_limited_by_provider(self) -> None:
        self._failure(lambda request: httpx.Response(429, json={"error": "quota"}), online.MESSAGE_BUSY)

    def test_invalid_gateway_response(self) -> None:
        net = FakeNetwork(gateway=lambda request: httpx.Response(200, content=b"<html>oops</html>"))
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            response = client.post("/ai/chat", json={"messages": MESSAGES, "provider": "online"})
        self.assertEqual(response.status_code, 502)
        self.assertEqual(response.json()["detail"], online.MESSAGE_INVALID)

    def test_failed_request_can_be_sent_again(self) -> None:
        calls = []

        def flaky(request):
            calls.append(1)
            if len(calls) == 1:
                raise httpx.ConnectError("refused", request=request)
            return gateway_reply()

        net = FakeNetwork(gateway=flaky)
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            headers = {"X-Request-ID": "req-online-retry"}
            first = client.post("/ai/chat", json={"messages": MESSAGES, "provider": "online"}, headers=headers)
            second = client.post("/ai/chat", json={"messages": MESSAGES, "provider": "online"}, headers=headers)
        self.assertEqual(first.status_code, 503)
        self.assertEqual(second.status_code, 200)

    def test_error_inside_the_stream(self) -> None:
        def broken(request):
            body = 'data: {"choices":[{"delta":{"content":"Pla"}}]}\n\ndata: {"error":{"message":"upstream"}}\n'
            return httpx.Response(200, content=body.encode())

        net = FakeNetwork(gateway=broken)
        with net.patch(), make_client(make_settings(self.tmp)) as client:
            response = client.post("/ai/chat/stream", json={"messages": MESSAGES, "provider": "online"})
        events = stream_events(response)
        self.assertEqual(events[-1], {"type": "error", "detail": online.MESSAGE_FAILED})
        self.assertEqual(net.ollama_requests, [])

    # --- Fallback when permitted --------------------------------------------

    def test_fallback_to_ollama_when_permitted(self) -> None:
        def refuse(request):
            raise httpx.ConnectError("connection refused", request=request)

        net = FakeNetwork(gateway=refuse)
        settings = make_settings(self.tmp, online_fallback="ollama")
        with net.patch(), make_client(settings) as client:
            response = client.post("/ai/chat", json={"messages": MESSAGES, "provider": "online"})
        self.assertEqual(response.status_code, 200, response.text)
        body = response.json()
        self.assertEqual(body["response"], "Local answer.")
        self.assertEqual(body["provider"], "local")
        self.assertTrue(body["fallback"])
        self.assertEqual(body["model"], "qwen2.5:3b")
        self.assertEqual(len(net.ollama_requests), 1)

    def test_streamed_fallback_to_ollama_when_permitted(self) -> None:
        net = FakeNetwork(
            gateway=lambda request: httpx.Response(401),
            ollama=lambda request: ollama_stream("Local streamed."),
        )
        settings = make_settings(self.tmp, online_fallback="ollama")
        with net.patch(), make_client(settings) as client:
            response = client.post("/ai/chat/stream", json={"messages": MESSAGES, "provider": "online"})
        events = stream_events(response)
        self.assertEqual(events[0]["provider"], "local")
        self.assertTrue(events[0]["fallback"])
        self.assertEqual(events[-1]["type"], "done")
        self.assertEqual(events[-1]["response"], "Local streamed.")
        self.assertTrue(events[-1]["fallback"])

    # --- Secrets and authentication -----------------------------------------

    def test_key_never_appears_in_logs(self) -> None:
        records: list[logging.LogRecord] = []

        class Collect(logging.Handler):
            def emit(self, record: logging.LogRecord) -> None:
                records.append(record)

        handler = Collect(level=logging.DEBUG)
        root = logging.getLogger()
        old_level = root.level
        root.addHandler(handler)
        root.setLevel(logging.DEBUG)
        try:
            for gateway in (
                lambda request: gateway_reply(),
                lambda request: httpx.Response(401, json={"error": KEY}),
            ):
                net = FakeNetwork(gateway=gateway)
                with net.patch(), make_client(make_settings(self.tmp)) as client:
                    client.post("/ai/chat", json={"messages": MESSAGES, "provider": "online"})
                    client.post("/ai/chat/stream", json={"messages": MESSAGES, "provider": "online"})
        finally:
            root.removeHandler(handler)
            root.setLevel(old_level)
        self.assertTrue(records, "expected some log output to check")
        for record in records:
            self.assertNotIn(KEY, record.getMessage())
        self.assertNotIn(KEY, repr(make_settings(self.tmp)))

    def test_unauthenticated_requests_reach_neither_provider(self) -> None:
        net = FakeNetwork(gateway=lambda request: gateway_reply())
        settings = make_settings(self.tmp, firebase_project_id="learnlite-f1dd5", firebase_admin_credentials=None)
        unverified = {
            "iss": "https://securetoken.google.com/learnlite-f1dd5",
            "sub": "learner-uid",
            "email_verified": False,
        }
        with net.patch(), make_client(settings, signed_in=False) as client:
            for path in ("/ai/chat", "/ai/chat/stream"):
                for provider in ("local", "online"):
                    body = {"messages": MESSAGES, "provider": provider}
                    missing = client.post(path, json=body)
                    garbage = client.post(path, json=body, headers={"Authorization": "Bearer not-a-token"})
                    with mock.patch("google.oauth2.id_token.verify_firebase_token", return_value=unverified):
                        not_verified = client.post(path, json=body, headers={"Authorization": "Bearer token"})
                    self.assertEqual(missing.status_code, 401, (path, provider))
                    self.assertEqual(garbage.status_code, 401, (path, provider))
                    self.assertEqual(not_verified.status_code, 403, (path, provider))
        self.assertEqual(net.gateway_requests, [])
        self.assertEqual(net.ollama_requests, [])

    # --- Startup configuration ----------------------------------------------

    def test_gateway_must_be_on_this_computer(self) -> None:
        for url in ("http://192.168.1.20:20128/v1", "https://omniroute.example.com/v1", "http://user:pw@127.0.0.1:20128/v1"):
            settings = make_settings(self.tmp, omniroute_base_url=url)
            with self.assertRaises(RuntimeError, msg=url):
                with make_client(settings):
                    pass

    def test_loopback_urls_are_accepted(self) -> None:
        for url in ("http://127.0.0.1:20128/v1", "http://localhost:20128/v1", "http://[::1]:20128/v1"):
            self.assertTrue(online.is_loopback_url(url), url)

    def test_model_is_required_when_on(self) -> None:
        with self.assertRaises(RuntimeError):
            with make_client(make_settings(self.tmp, omniroute_model="")):
                pass

    def test_unknown_fallback_policy_is_refused(self) -> None:
        with self.assertRaises(RuntimeError):
            with make_client(make_settings(self.tmp, online_ai_enabled=False, online_fallback="always")):
                pass

    def test_bad_gateway_settings_are_ignored_while_off(self) -> None:
        settings = make_settings(
            self.tmp, online_ai_enabled=False, omniroute_base_url="http://10.0.0.5:20128/v1", omniroute_model=""
        )
        net = FakeNetwork()
        with net.patch(), make_client(settings) as client:
            self.assertEqual(client.post("/ai/chat", json={"messages": MESSAGES}).status_code, 200)


if __name__ == "__main__":
    unittest.main()
