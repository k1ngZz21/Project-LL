"""Optional online Tutor provider: an OmniRoute gateway on this computer.

OmniRoute (https://github.com/diegosouzapw/OmniRoute) offers one
OpenAI-compatible endpoint (`POST {base}/chat/completions`) in front of many
online AI providers. LearnLite uses it only when the classroom computer turns
it on (LEARNLITE_ONLINE_AI=true) and a learner explicitly asks for the online
Tutor. Local Ollama stays the default and the only provider that works
without the Internet.

Rules kept here:
- FastAPI stays the only public AI API. The gateway must listen on this
  computer only (a loopback URL); any other address is refused at startup.
- The gateway key never leaves the server: it is sent only to the gateway,
  never logged and never put in a reply.
- Failures become short learner-facing messages that name no internal URL,
  port, key or provider account.
"""

from __future__ import annotations

import ipaddress
import json
from dataclasses import dataclass
from typing import Any
from urllib.parse import urlsplit

PROVIDER_LOCAL = "local"
PROVIDER_ONLINE = "online"
PROVIDERS = (PROVIDER_LOCAL, PROVIDER_ONLINE)

FALLBACK_NONE = "none"
FALLBACK_OLLAMA = "ollama"
FALLBACK_POLICIES = (FALLBACK_NONE, FALLBACK_OLLAMA)

MESSAGE_DISABLED = "Online AI is turned off on the classroom computer. Use the local Tutor."
MESSAGE_UNAVAILABLE = "Online AI is unavailable right now. Check the Internet connection or use the local Tutor."
MESSAGE_TIMEOUT = "Online AI took too long to answer. Try again or use the local Tutor."
MESSAGE_SETUP = "Online AI is not set up correctly on the classroom computer. Ask your teacher, or use the local Tutor."
MESSAGE_BUSY = "Online AI is busy or has reached its limit. Try again later or use the local Tutor."
MESSAGE_FAILED = "Online AI could not complete the tutor request. Try again or use the local Tutor."
MESSAGE_INVALID = "Online AI returned an invalid response. Try again or use the local Tutor."
MESSAGE_EMPTY = "Online AI returned an empty tutor response."
MESSAGE_STOPPED = "Online AI stopped responding. Try again."


class OnlineProviderError(Exception):
    """The online provider could not answer; [detail] is safe to show."""

    def __init__(self, detail: str, status_code: int = 503) -> None:
        super().__init__(detail)
        self.detail = detail
        self.status_code = status_code


def is_loopback_url(url: str) -> bool:
    """True for an http(s) URL whose host is this computer."""
    try:
        parts = urlsplit(url)
    except ValueError:
        return False
    if parts.scheme not in {"http", "https"} or not parts.hostname:
        return False
    if parts.username or parts.password:
        return False
    host = parts.hostname
    if host == "localhost":
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


def check_settings(*, enabled: bool, base_url: str, model: str, fallback: str) -> None:
    """Refuses a configuration that would expose the gateway or cannot work.

    Raises RuntimeError at startup; checked even while online AI is off, so a
    bad value is found before someone turns it on.
    """
    if fallback not in FALLBACK_POLICIES:
        raise RuntimeError(
            "LEARNLITE_ONLINE_FALLBACK must be one of: " + ", ".join(FALLBACK_POLICIES) + "."
        )
    if not enabled:
        return
    if not is_loopback_url(base_url):
        raise RuntimeError(
            "LEARNLITE_OMNIROUTE_URL must point at this computer (for example "
            "http://127.0.0.1:20128/v1). The online AI gateway must never be "
            "reachable from the network."
        )
    if not model.strip():
        raise RuntimeError("Set LEARNLITE_OMNIROUTE_MODEL when LEARNLITE_ONLINE_AI is on.")


def requested_provider(body: dict[str, Any]) -> str:
    """The provider the learner chose; "local" when none was sent.

    Raises ValueError for anything other than "local" or "online".
    """
    value = body.get("provider", PROVIDER_LOCAL)
    if value is None:
        return PROVIDER_LOCAL
    if not isinstance(value, str) or value.strip().lower() not in PROVIDERS:
        raise ValueError("provider must be \"local\" or \"online\".")
    return value.strip().lower()


def request_headers(api_key: str | None, request_id: str | None) -> dict[str, str]:
    headers = {"Accept": "application/json"}
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"
    if request_id:
        # Lets the gateway's log line up with LearnLite's for one question.
        headers["X-Request-ID"] = request_id
    return headers


def to_openai_payload(ollama_payload: dict[str, Any], model: str, *, stream: bool) -> dict[str, Any]:
    """The same Tutor request (messages, reply limit, temperature) in the
    OpenAI chat format. Ollama-only fields (keep_alive, num_ctx) are dropped."""
    options = ollama_payload.get("options") or {}
    payload: dict[str, Any] = {
        "model": model,
        "messages": [
            {"role": m["role"], "content": m["content"]} for m in ollama_payload.get("messages", [])
        ],
        "stream": stream,
    }
    if isinstance(options.get("num_predict"), int):
        payload["max_tokens"] = options["num_predict"]
    if isinstance(options.get("temperature"), (int, float)):
        payload["temperature"] = options["temperature"]
    return payload


def error_for_status(status_code: int) -> OnlineProviderError:
    """A learner-facing error for a failed gateway response."""
    if status_code in {401, 403}:
        return OnlineProviderError(MESSAGE_SETUP)
    if status_code == 429:
        return OnlineProviderError(MESSAGE_BUSY)
    if status_code in {404, 400, 422}:
        # Unknown model or a request the provider refuses: a setup problem.
        return OnlineProviderError(MESSAGE_SETUP)
    return OnlineProviderError(MESSAGE_FAILED)


def _done_reason(finish_reason: Any) -> str | None:
    # OpenAI's "length" means the same as Ollama's done_reason "length".
    if finish_reason == "length":
        return "length"
    return "stop" if isinstance(finish_reason, str) and finish_reason else None


def parse_reply(body: Any) -> tuple[str, str | None]:
    """(content, done_reason) from a non-streamed chat completion."""
    if not isinstance(body, dict) or body.get("error"):
        raise OnlineProviderError(MESSAGE_FAILED if isinstance(body, dict) else MESSAGE_INVALID)
    choices = body.get("choices")
    choice = choices[0] if isinstance(choices, list) and choices else None
    if not isinstance(choice, dict):
        raise OnlineProviderError(MESSAGE_INVALID, status_code=502)
    message = choice.get("message")
    content = message.get("content") if isinstance(message, dict) else None
    return (content if isinstance(content, str) else ""), _done_reason(choice.get("finish_reason"))


@dataclass(frozen=True)
class StreamChunk:
    piece: str = ""
    done: bool = False
    done_reason: str | None = None
    error: bool = False


def parse_stream_line(line: str) -> StreamChunk | None:
    """One line of an OpenAI server-sent event stream, or None to skip it."""
    text = line.strip()
    if not text.startswith("data:"):
        return None  # blank keep-alive lines, ": comments", "event:" lines
    data = text[len("data:"):].strip()
    if data == "[DONE]":
        return StreamChunk(done=True)
    try:
        event = json.loads(data)
    except ValueError:
        return None
    if not isinstance(event, dict):
        return None
    if event.get("error"):
        return StreamChunk(error=True)
    choices = event.get("choices")
    choice = choices[0] if isinstance(choices, list) and choices else None
    if not isinstance(choice, dict):
        return None  # e.g. a final usage-only chunk
    delta = choice.get("delta")
    piece = delta.get("content") if isinstance(delta, dict) else None
    reason = _done_reason(choice.get("finish_reason"))
    return StreamChunk(
        piece=piece if isinstance(piece, str) else "",
        done=reason is not None,
        done_reason=reason,
    )
