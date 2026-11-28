"""provision_admin.py: roles only for existing, verified Firebase accounts.

Run from the `backend` folder:  python -m unittest discover -s tests -v
"""

import contextlib
import io
import sqlite3
import tempfile
import unittest
from contextlib import closing
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from fastapi.testclient import TestClient

import provision_admin
from learnlite_api import main

USERS = {
    "one@learnlite.test": SimpleNamespace(uid="one-uid", email="one@learnlite.test", email_verified=True, disabled=False),
    "two@learnlite.test": SimpleNamespace(uid="two-uid", email="two@learnlite.test", email_verified=True, disabled=False),
    "new@learnlite.test": SimpleNamespace(uid="new-uid", email="new@learnlite.test", email_verified=False, disabled=False),
    "off@learnlite.test": SimpleNamespace(uid="off-uid", email="off@learnlite.test", email_verified=True, disabled=True),
    "super@learnlite.test": SimpleNamespace(uid="super-uid", email="super@learnlite.test", email_verified=True, disabled=False),
}


class ProvisionAdminTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.db = Path(self._tmp.name) / "learnlite.sqlite3"
        self.settings = main.Settings(
            database_path=self.db,
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=None,
            firebase_admin_uids=frozenset({"super-uid"}),
            admin_routes=True,
            ollama_base_url="http://ollama.test",
        )

    def _run(self, *argv: str) -> tuple[int, str]:
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = provision_admin.run(list(argv), settings=self.settings, lookup=USERS.get)
        return code, out.getvalue() + err.getvalue()

    def test_grants_admin_to_two_verified_accounts_independently(self) -> None:
        self.assertEqual(self._run("grant", "one@learnlite.test", "--role", "ADMIN")[0], 0)
        self.assertEqual(self._run("grant", "two@learnlite.test")[0], 0)
        for email in ("one@learnlite.test", "two@learnlite.test"):
            code, text = self._run("status", email)
            self.assertEqual(code, 0)
            self.assertIn("roles: ['ADMIN']", text)
            self.assertIn("super_admin_permissions: []", text)
        # The running server sees the same roles.
        claims = {u.uid: {"uid": u.uid, "email_verified": True} for u in USERS.values()}
        with mock.patch.object(main, "verify_firebase_token", side_effect=lambda _s, t: claims[t]):
            with TestClient(main._make_app(self.settings)) as client:
                for uid in ("one-uid", "two-uid"):
                    role = client.get("/auth/role", headers={"Authorization": f"Bearer {uid}"}).json()
                    self.assertEqual(role["roles"], ["ADMIN"])
                    self.assertNotIn("roles.manage", role["permissions"])
        with closing(sqlite3.connect(self.db)) as db:
            actions = [r[0] for r in db.execute("SELECT action FROM admin_audit_logs ORDER BY seq")]
        self.assertEqual(actions.count("admin.create"), 2)

    def test_refuses_unverified_disabled_missing_and_super_admin(self) -> None:
        code, text = self._run("grant", "new@learnlite.test")
        self.assertEqual(code, 3)
        self.assertIn("not verified", text)
        self.assertEqual(self._run("grant", "off@learnlite.test")[0], 3)
        self.assertEqual(self._run("grant", "nobody@learnlite.test")[0], 3)
        self.assertEqual(self._run("grant", "super@learnlite.test")[0], 3)
        self.assertEqual(self._run("grant", "one@learnlite.test", "--role", "SUPER_ADMIN")[0], 3)
        code, text = self._run("status", "new@learnlite.test")
        self.assertIn("email_verified: False", text)
        self.assertIn("roles: []", text)

    def test_revoke_suspends_and_ends_sessions(self) -> None:
        self._run("grant", "one@learnlite.test")
        code, text = self._run("revoke", "one@learnlite.test")
        self.assertEqual(code, 0)
        self.assertIn("suspended", text)
        self.assertIn("registry: suspended", self._run("status", "one@learnlite.test")[1])
        # Granting again reactivates with the new role.
        self.assertEqual(self._run("grant", "one@learnlite.test", "--role", "ANALYST")[0], 0)
        self.assertIn("roles: ['ANALYST']", self._run("status", "one@learnlite.test")[1])

    def test_without_credentials_points_to_the_console(self) -> None:
        with mock.patch.dict("os.environ", {"FIREBASE_ADMIN_CREDENTIALS": ""}):
            out, err = io.StringIO(), io.StringIO()
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                code = provision_admin.run(["status", "one@learnlite.test"], settings=self.settings)
        self.assertEqual(code, 2)
        self.assertIn("FIREBASE_ADMIN_CREDENTIALS", err.getvalue())


if __name__ == "__main__":
    unittest.main()
