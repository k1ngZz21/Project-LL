"""Routes served in the modes the classroom server really runs in.

Routes outside BRIDGE_PATHS (and, in admin mode, outside /admin/) are not
served unless LEARNLITE_LEGACY_ROUTES is on. A learner route missing from
BRIDGE_PATHS works in tests that enable legacy routes but answers 404 on the
real server, as /auth/sign-in-events did.

Run from the `backend` folder:  python -m pytest tests/test_bridge_paths.py
"""

import tempfile
import unittest
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from learnlite_api import main


class BridgePathsTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        patcher = mock.patch.object(
            main, "verify_firebase_token", side_effect=ValueError("bad token")
        )
        patcher.start()
        self.addCleanup(patcher.stop)

    def _client(self, *, admin_routes: bool) -> TestClient:
        settings = main.Settings(
            database_path=Path(self._tmp.name) / "learnlite.sqlite3",
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            firebase_admin_uids=frozenset(),
            ollama_base_url="http://ollama.test",
            legacy_routes=False,
            admin_routes=admin_routes,
        )
        client = TestClient(main._make_app(settings))
        client.__enter__()
        self.addCleanup(client.__exit__, None, None, None)
        return client

    def test_sign_in_events_is_served_in_admin_and_bridge_modes(self) -> None:
        for admin_routes in (True, False):
            client = self._client(admin_routes=admin_routes)
            # Served and protected: 401 without a token, never 404.
            response = client.post("/auth/sign-in-events", json={"kind": "sign_in"})
            self.assertEqual(response.status_code, 401, (admin_routes, response.text))

    def test_legacy_password_routes_stay_off(self) -> None:
        client = self._client(admin_routes=True)
        for path in ("/auth/login", "/auth/register"):
            self.assertEqual(client.post(path, json={}).status_code, 404, path)

    def test_every_bridge_path_is_a_real_route(self) -> None:
        client = self._client(admin_routes=True)
        served = {getattr(route, "path", None) for route in client.app.routes}
        # /content/progress is off by default (LEARNLITE_PROGRESS_REPORTS).
        self.assertEqual(main.BRIDGE_PATHS - served, {"/content/progress"})


if __name__ == "__main__":
    unittest.main()
