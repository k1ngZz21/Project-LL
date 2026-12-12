"""CORS for the admin console and role detection in a browser.

A web page served from another address (Firebase Hosting) calls this server
cross-origin. The browser first sends a preflight (OPTIONS) and blocks the
real request unless the answer allows the page's origin and the headers the
app sends (Authorization, X-Admin-Session). Without CORS_ORIGINS the server
answers the preflight 405 without CORS headers: the cause of the hosted admin
falling back to the learner view. CORS must never weaken authentication: an
allowed origin still needs a valid, verified token and an admin role.

Run from the `backend` folder:  python -m pytest tests/test_admin_cors.py
"""

import logging
import time
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from learnlite_api import admin_security, main

SUPER_UID = "super-uid"
SITE = "https://learnlite-f1dd5.web.app"
SITE_ALT = "https://learnlite-f1dd5.firebaseapp.com"

ACCOUNTS = {
    "super": {"uid": SUPER_UID, "email_verified": True, "email": "super@learnlite.test"},
    "learner": {"uid": "learner-uid", "email_verified": True},
    "unverified": {"uid": "unverified-uid", "email_verified": False},
}


def _claims(token: str) -> dict:
    if token not in ACCOUNTS:
        raise ValueError("bad token")
    # A fresh sign-in, as after typing the password (admin sessions need one).
    return {"auth_time": int(time.time()), **ACCOUNTS[token]}


def _preflight(method: str, headers: str, origin: str = SITE) -> dict:
    return {
        "Origin": origin,
        "Access-Control-Request-Method": method,
        "Access-Control-Request-Headers": headers,
    }


class AdminCorsTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        patcher = mock.patch.object(
            main, "verify_firebase_token", side_effect=lambda _s, token: _claims(token)
        )
        patcher.start()
        self.addCleanup(patcher.stop)

    def _start(self, **overrides) -> TestClient:
        values = dict(
            database_path=Path(self._tmp.name) / "learnlite.sqlite3",
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            firebase_admin_uids=frozenset({SUPER_UID}),
            ollama_base_url="http://ollama.test",
            admin_routes=True,
        )
        values.update(overrides)
        client = TestClient(main._make_app(main.Settings(**values)))
        client.__enter__()
        self.addCleanup(client.__exit__, None, None, None)
        return client

    # ---- Preflight ----

    def test_without_cors_origins_the_preflight_is_refused(self) -> None:
        """What production answered: 405 and no CORS headers, so the browser
        blocks the role check and the admin session."""
        client = self._start(cors_origins=())
        for path, method, headers in (
            ("/auth/role", "GET", "authorization"),
            ("/admin/sessions", "POST", "authorization,x-admin-session"),
        ):
            response = client.options(path, headers=_preflight(method, headers))
            self.assertEqual(response.status_code, 405, path)
            self.assertNotIn("access-control-allow-origin", response.headers, path)

    def test_listed_origins_pass_the_preflight_for_every_admin_call(self) -> None:
        client = self._start(cors_origins=(SITE, SITE_ALT))
        cases = (
            ("/auth/role", "GET", "authorization"),
            ("/admin/sessions", "POST", "authorization,x-admin-session"),
            ("/admin/session", "GET", "authorization,x-admin-session"),
            ("/admin/summary", "GET", "authorization,x-admin-session"),
            ("/admin/modules/1", "PUT", "authorization,content-type,x-admin-session"),
            ("/admin/dictionary/1", "PATCH", "authorization,content-type,x-admin-session"),
            ("/admin/sessions/current", "DELETE", "authorization,x-admin-session"),
        )
        for origin in (SITE, SITE_ALT):
            for path, method, headers in cases:
                response = client.options(path, headers=_preflight(method, headers, origin))
                self.assertEqual(response.status_code, 200, (origin, path, response.text))
                self.assertEqual(response.headers["access-control-allow-origin"], origin)
                self.assertIn(method, response.headers["access-control-allow-methods"])
                allowed = response.headers["access-control-allow-headers"].lower()
                for header in headers.split(","):
                    self.assertIn(header, allowed, (path, header))
                # Bearer tokens only: cookies are never allowed cross-origin.
                self.assertNotIn("access-control-allow-credentials", response.headers)

    def test_an_unlisted_origin_is_refused(self) -> None:
        client = self._start(cors_origins=(SITE,))
        for origin in ("https://evil.example", "http://learnlite-f1dd5.web.app", SITE + ".evil.example"):
            response = client.options(
                "/admin/sessions", headers=_preflight("POST", "authorization,x-admin-session", origin)
            )
            self.assertEqual(response.status_code, 400, origin)
            self.assertNotIn("access-control-allow-origin", response.headers, origin)

    def test_an_unlisted_header_is_refused(self) -> None:
        client = self._start(cors_origins=(SITE,))
        response = client.options("/auth/role", headers=_preflight("GET", "authorization,x-other"))
        self.assertEqual(response.status_code, 400)

    # ---- CORS never replaces authentication or RBAC ----

    def test_an_allowed_origin_still_needs_a_valid_verified_admin_token(self) -> None:
        client = self._start(cors_origins=(SITE,))
        origin = {"Origin": SITE}

        missing = client.get("/admin/summary", headers=origin)
        self.assertEqual(missing.status_code, 401)
        # The browser may read the refusal, so the app can explain it.
        self.assertEqual(missing.headers["access-control-allow-origin"], SITE)

        bad = client.get("/auth/role", headers={**origin, "Authorization": "Bearer forged"})
        self.assertEqual(bad.status_code, 401)

        unverified = client.post("/admin/sessions", headers={**origin, "Authorization": "Bearer unverified"})
        self.assertEqual(unverified.status_code, 403)

        learner = client.post("/admin/sessions", headers={**origin, "Authorization": "Bearer learner"})
        self.assertEqual(learner.status_code, 403)
        self.assertEqual(learner.json()["detail"], "Administrator access is required.")

        role = client.get("/auth/role", headers={**origin, "Authorization": "Bearer learner"})
        self.assertEqual(role.status_code, 200)
        self.assertFalse(role.json()["is_admin"])

        # A Super Admin without a session secret is still refused.
        no_session = client.get("/admin/summary", headers={**origin, "Authorization": "Bearer super"})
        self.assertEqual(no_session.status_code, 401)

    def test_an_admin_works_cross_origin_end_to_end(self) -> None:
        client = self._start(cors_origins=(SITE,))
        auth = {"Origin": SITE, "Authorization": "Bearer super"}
        started = client.post("/admin/sessions", headers=auth)
        self.assertEqual(started.status_code, 201, started.text)
        self.assertEqual(started.headers["access-control-allow-origin"], SITE)
        headers = {**auth, admin_security.SESSION_HEADER: started.json()["session"]}
        summary = client.get("/admin/summary", headers=headers)
        self.assertEqual(summary.status_code, 200, summary.text)
        self.assertEqual(summary.headers["access-control-allow-origin"], SITE)

    # ---- Startup warning ----

    def test_admin_routes_without_cors_origins_log_a_warning(self) -> None:
        with self.assertLogs(main.logger, level=logging.WARNING) as logs:
            self._start(cors_origins=())
        self.assertTrue(any("CORS_ORIGINS is empty" in line for line in logs.output), logs.output)

    def test_no_warning_when_origins_are_listed_or_admin_routes_are_off(self) -> None:
        for overrides in ({"cors_origins": (SITE,)}, {"cors_origins": (), "admin_routes": False}):
            with mock.patch.object(main.logger, "warning") as warning:
                self._start(**overrides)
            messages = [str(call.args[0]) for call in warning.call_args_list]
            self.assertFalse(
                any("CORS_ORIGINS is empty" in m for m in messages), (overrides, messages)
            )


if __name__ == "__main__":
    unittest.main()
