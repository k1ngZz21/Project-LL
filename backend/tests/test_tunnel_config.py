"""The Cloudflare Tunnel template (cloudflare/tunnel/config.example.yml)
lets through only the learner routes and never Ollama or /admin/*.

The rules are read from the template's `path:` lines and matched the way
cloudflared does (first matching rule wins; the last rule is the 404
catch-all). Go's regexp syntax and Python's agree for these patterns.
"""

import re
import unittest
from pathlib import Path

TEMPLATE = Path(__file__).resolve().parents[2] / "cloudflare" / "tunnel" / "config.example.yml"


def _rules() -> list[tuple[str | None, str]]:
    rules: list[tuple[str | None, str]] = []
    path: str | None = None
    for raw in TEMPLATE.read_text(encoding="utf-8").splitlines():
        line = raw.split("#", 1)[0].rstrip()
        stripped = line.strip().lstrip("- ").strip()
        if stripped.startswith("path:"):
            path = stripped.split(":", 1)[1].strip()
        elif stripped.startswith("service:"):
            rules.append((path, stripped.split(":", 1)[1].strip()))
            path = None
    return rules


def _service_for(url_path: str) -> str:
    for pattern, service in _rules():
        if pattern is None or re.search(pattern, url_path):
            return service
    raise AssertionError("no catch-all rule")


class TunnelTemplateTest(unittest.TestCase):
    def test_learner_routes_reach_the_server(self) -> None:
        for path in (
            "/health",
            "/ai/status",
            "/ai/prepare",
            "/ai/chat",
            "/ai/chat/stream",
            "/content/sync",
            "/content/progress",
            "/content/resources/3f2a9c1e-lesson-1.mp3",
            "/auth/role",
        ):
            self.assertEqual(_service_for(path), "http://127.0.0.1:8000", path)

    def test_everything_else_is_refused(self) -> None:
        for path in (
            "/admin",
            "/admin/summary",
            "/admin/session",
            "/admin/audit",
            "/admin/resources",
            "/auth/login",
            "/auth/register",
            "/auth/profile",
            "/docs",
            "/openapi.json",
            "/",
            "/ai/chat/stream/x",
            "/health/../admin/summary",
            "/content/resources/../../admin",
            "/api/chat",
            "/api/tags",
        ):
            self.assertEqual(_service_for(path), "http_status:404", path)

    def test_only_the_bridge_is_a_service(self) -> None:
        services = {service for _, service in _rules()}
        self.assertEqual(services, {"http://127.0.0.1:8000", "http_status:404"})
        self.assertNotIn("11434", TEMPLATE.read_text(encoding="utf-8").split("ingress:", 1)[1])

    def test_catch_all_is_last(self) -> None:
        rules = _rules()
        self.assertEqual(rules[-1], (None, "http_status:404"))
        self.assertTrue(all(pattern is not None for pattern, _ in rules[:-1]))


if __name__ == "__main__":
    unittest.main()
