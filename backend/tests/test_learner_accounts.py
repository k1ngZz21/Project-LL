"""Learner sign-in records, deactivation and reactivation (IT311 PIT step 2).

Every check is made on the server: a deactivated learner is refused on every
route that takes a Firebase sign-in, through existing tokens too; only roles
with ``learners.manage`` may change a learner's status, never their own or an
administrator's; every change is audited with the administrator and the
reason; learner data is kept; and the server fails closed when it cannot
read the account status.

Run from the `backend` folder:  python -m pytest tests/test_learner_accounts.py
"""

import sqlite3
import tempfile
import time
import unittest
from contextlib import closing
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient
from firebase_admin import auth as firebase_admin_auth

from learnlite_api import admin_security, learner_security, main

ADMIN_UID = "admin-uid"
SIGNED_IN = int(time.time()) - 60

ACCOUNTS = {
    "admin": {"uid": ADMIN_UID, "email_verified": True, "email": "admin@learnlite.test",
              "auth_time": SIGNED_IN},
    "manager": {"uid": "manager-uid", "email_verified": True, "auth_time": SIGNED_IN},
    "editor": {"uid": "editor-uid", "email_verified": True, "auth_time": SIGNED_IN},
    "moderator": {"uid": "moderator-uid", "email_verified": True, "auth_time": SIGNED_IN},
    "analyst": {"uid": "analyst-uid", "email_verified": True, "auth_time": SIGNED_IN},
    "ana": {"uid": "ana-uid", "email_verified": True, "email": "ana@learnlite.test",
            "auth_time": SIGNED_IN},
    "ana-again": {"uid": "ana-uid", "email_verified": True, "email": "ana@learnlite.test",
                  "auth_time": SIGNED_IN + 30},
    "ben": {"uid": "ben-uid", "email_verified": True, "email": "ben@learnlite.test",
            "auth_time": SIGNED_IN},
    "no-auth-time": {"uid": "cal-uid", "email_verified": True},
    "future": {"uid": "cal-uid", "email_verified": True, "auth_time": int(time.time()) + 3600},
    "unverified": {"uid": "zed-uid", "email_verified": False, "auth_time": SIGNED_IN},
}

REASON = "Shared the account password with classmates."


def _claims(token: str) -> dict:
    if token == "disabled":
        raise firebase_admin_auth.UserDisabledError("disabled")
    if token == "revoked":
        raise firebase_admin_auth.RevokedIdTokenError("revoked")
    if token not in ACCOUNTS:
        raise ValueError("bad token")
    return ACCOUNTS[token]


def _bearer(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


class LearnerAccountsTest(unittest.TestCase):
    credentials: str | None = "service-account.json"  # Admin SDK available

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.db_path = Path(self._tmp.name) / "learnlite.sqlite3"
        self.settings = main.Settings(
            database_path=self.db_path,
            resource_dir=Path(self._tmp.name) / "resources",
            firebase_enabled=True,
            firebase_project_id="learnlite-f1dd5",
            firebase_admin_credentials=self.credentials,
            firebase_admin_uids=frozenset({ADMIN_UID}),
            legacy_routes=True,
            progress_reports=True,
            ollama_base_url="http://ollama.test",
            # Fixed sign-in times are set once at import; the whole run must
            # stay inside the recent-sign-in window for admin sessions.
            admin_reauth_seconds=3600,
        )
        patcher = mock.patch.object(
            main, "verify_firebase_token", side_effect=lambda _s, token: _claims(token)
        )
        patcher.start()
        self.addCleanup(patcher.stop)
        self.firebase = mock.Mock()
        firebase_patcher = mock.patch.object(main, "firebase_auth", return_value=self.firebase)
        firebase_patcher.start()
        self.addCleanup(firebase_patcher.stop)
        self.client = TestClient(main._make_app(self.settings))
        self.client.__enter__()
        self.addCleanup(self.client.__exit__, None, None, None)
        self._sessions: dict[str, dict] = {}

    # -- helpers --------------------------------------------------------------

    def admin_headers(self, token: str = "admin") -> dict:
        if token not in self._sessions:
            response = self.client.post("/admin/sessions", headers=_bearer(token))
            self.assertEqual(response.status_code, 201, response.text)
            self._sessions[token] = {
                **_bearer(token),
                admin_security.SESSION_HEADER: response.json()["session"],
            }
        return self._sessions[token]

    def add_admin(self, token: str, role: str) -> None:
        response = self.client.post(
            "/admin/admins",
            json={"uid": ACCOUNTS[token]["uid"], "roles": [role]},
            headers=self.admin_headers(),
        )
        self.assertEqual(response.status_code, 201, response.text)

    def sign_in(self, token: str, kind: str = "sign_in"):
        return self.client.post("/auth/sign-in-events", json={"kind": kind}, headers=_bearer(token))

    def account(self, uid: str) -> dict:
        rows = self.client.get(
            "/admin/learner-accounts", params={"q": uid}, headers=self.admin_headers()
        ).json()
        return next(r for r in rows if r["uid"] == uid)

    def deactivate(self, uid: str = "ana-uid", token: str = "admin", reason: str = REASON,
                   version: int | None = None):
        if version is None:
            version = self.account(uid)["version"]
        return self.client.post(
            f"/admin/learner-accounts/{uid}/deactivate",
            json={"reason": reason, "expected_version": version},
            headers=self.admin_headers(token),
        )

    def reactivate(self, uid: str = "ana-uid", token: str = "admin", reason: str = "Checked with the teacher."):
        return self.client.post(
            f"/admin/learner-accounts/{uid}/reactivate",
            json={"reason": reason, "expected_version": self.account(uid)["version"]},
            headers=self.admin_headers(token),
        )

    def audit(self, action: str) -> list[sqlite3.Row]:
        with closing(sqlite3.connect(self.db_path)) as db:
            db.row_factory = sqlite3.Row
            return db.execute(
                "SELECT * FROM admin_audit_logs WHERE action = ? ORDER BY seq", (action,)
            ).fetchall()

    def query(self, sql: str, *params) -> list[tuple]:
        with closing(sqlite3.connect(self.db_path)) as db:
            return db.execute(sql, params).fetchall()


class SignInEventTests(LearnerAccountsTest):
    def test_sign_in_is_recorded_once_with_the_token_time(self) -> None:
        self.assertEqual(self.sign_in("ana").json(), {"recorded": True})
        self.assertEqual(self.sign_in("ana").json(), {"recorded": False})  # resent
        self.assertEqual(self.sign_in("ana-again").json(), {"recorded": True})  # new sign-in
        self.assertEqual(self.sign_in("ana", "sign_out").json(), {"recorded": True})
        rows = self.query(
            "SELECT kind, auth_time FROM learner_sign_in_events WHERE uid = 'ana-uid' ORDER BY id"
        )
        self.assertEqual(
            rows, [("sign_in", SIGNED_IN), ("sign_in", SIGNED_IN + 30), ("sign_out", SIGNED_IN)]
        )
        account = self.account("ana-uid")
        self.assertEqual(account["email"], "ana@learnlite.test")
        self.assertEqual(account["status"], "active")
        self.assertIsNotNone(account["last_sign_in_at"])

    def test_only_a_verified_sign_in_is_recorded(self) -> None:
        self.assertEqual(self.client.post("/auth/sign-in-events", json={"kind": "sign_in"}).status_code, 401)
        self.assertEqual(self.sign_in("forged").status_code, 401)
        self.assertEqual(self.sign_in("unverified").status_code, 403)
        self.assertEqual(self.sign_in("no-auth-time").status_code, 401)
        self.assertEqual(self.sign_in("future").status_code, 401)
        self.assertEqual(self.query("SELECT COUNT(*) FROM learner_sign_in_events"), [(0,)])

    def test_client_cannot_choose_the_account_time_or_kind(self) -> None:
        for body in (
            {"kind": "sign_in", "uid": "ben-uid"},
            {"kind": "sign_in", "auth_time": 1},
            {"kind": "failed"},
        ):
            with self.subTest(body=body):
                response = self.client.post("/auth/sign-in-events", json=body, headers=_bearer("ana"))
                self.assertEqual(response.status_code, 422)


class DeactivationTests(LearnerAccountsTest):
    def setUp(self) -> None:
        super().setUp()
        self.assertEqual(self.sign_in("ana").status_code, 200)
        self.assertEqual(self.sign_in("ben").status_code, 200)

    def assert_deactivated_refusal(self, response) -> None:
        self.assertEqual(response.status_code, 403, response.text)
        self.assertEqual(
            response.headers.get(learner_security.ACCOUNT_STATUS_HEADER), "deactivated"
        )
        self.assertEqual(response.json()["detail"], learner_security.DEACTIVATED_MESSAGE)

    def test_deactivated_learner_is_refused_everywhere_with_existing_tokens(self) -> None:
        self.assertEqual(self.client.get("/content/sync", headers=_bearer("ana")).status_code, 200)
        response = self.deactivate()
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual(response.json()["status"], "deactivated")
        # The same, still unexpired token is refused on every kind of route.
        for method, path, body in (
            ("get", "/content/sync", None),
            ("get", "/auth/role", None),
            ("post", "/auth/sign-in-events", {"kind": "sign_in"}),
            ("post", "/content/progress", {}),
            ("get", "/ai/status", None),
            ("post", "/admin/sessions", None),
        ):
            with self.subTest(path=path):
                response = self.client.request(method, path, json=body, headers=_bearer("ana"))
                self.assert_deactivated_refusal(response)
        # Others are not affected.
        self.assertEqual(self.client.get("/content/sync", headers=_bearer("ben")).status_code, 200)
        # Refusals are recorded, at most once per kind, account, address and minute.
        events = self.query(
            "SELECT kind, uid FROM learner_security_events WHERE kind = 'deactivated_account'"
        )
        self.assertEqual(events, [("deactivated_account", "ana-uid")])

    def test_firebase_account_is_disabled_and_its_tokens_revoked(self) -> None:
        self.assertEqual(self.deactivate().json()["firebase"], "done")
        self.firebase.update_user.assert_called_once_with("ana-uid", disabled=True)
        self.firebase.revoke_refresh_tokens.assert_called_once_with("ana-uid")
        self.firebase.reset_mock()
        self.assertEqual(self.reactivate().json()["firebase"], "done")
        self.firebase.update_user.assert_called_once_with("ana-uid", disabled=False)
        self.firebase.revoke_refresh_tokens.assert_not_called()

    def test_disabled_or_revoked_firebase_tokens_are_refused(self) -> None:
        self.assert_deactivated_refusal(self.client.get("/content/sync", headers=_bearer("disabled")))
        response = self.client.get("/content/sync", headers=_bearer("revoked"))
        self.assertEqual(response.status_code, 401)
        self.assertEqual(response.json()["detail"], "Your sign-in has ended. Sign in again.")

    def test_reactivated_learner_gets_access_back(self) -> None:
        self.deactivate()
        response = self.reactivate()
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual(response.json()["status"], "active")
        self.assertEqual(self.client.get("/content/sync", headers=_bearer("ana")).status_code, 200)

    def test_learner_data_is_kept(self) -> None:
        report = {
            "display_name": "Ana Reyes", "username": "ana", "xp": 120, "streak_days": 3,
            "lessons_completed": 4, "quiz_attempts": 5, "quiz_average_percent": 80,
            "vocabulary_quizzes": 2, "modules": [], "missed_words": [],
        }
        self.assertEqual(
            self.client.post("/content/progress", json=report, headers=_bearer("ana")).status_code, 200
        )
        before = self.query("SELECT report_json FROM learner_reports WHERE uid = 'ana-uid'")
        self.deactivate()
        self.reactivate()
        self.assertEqual(self.query("SELECT report_json FROM learner_reports WHERE uid = 'ana-uid'"), before)
        self.assertEqual(
            self.query("SELECT COUNT(*) FROM learner_sign_in_events WHERE uid = 'ana-uid'"), [(1,)]
        )
        self.firebase.delete_user.assert_not_called()

    def test_changes_are_audited_with_the_admin_and_reason(self) -> None:
        self.deactivate()
        self.reactivate(reason="Checked with the teacher.")
        deactivated = self.audit("learner.deactivate")[-1]
        self.assertEqual(deactivated["actor_uid"], ADMIN_UID)
        self.assertEqual(deactivated["target_id"], "ana-uid")
        self.assertEqual(deactivated["outcome"], "success")
        self.assertIn(REASON, deactivated["detail"])
        self.assertIn('"status_after":"deactivated"', deactivated["detail"].replace(" ", ""))
        reactivated = self.audit("learner.reactivate")[-1]
        self.assertIn("Checked with the teacher.", reactivated["detail"])
        self.assertEqual(self.audit("learner.firebase_disable")[-1]["outcome"], "success")
        account = self.account("ana-uid")
        self.assertEqual(account["status_changed_by"], ADMIN_UID)
        self.assertEqual(account["status_reason"], "Checked with the teacher.")
        verify = self.client.get("/admin/audit/verify", headers=self.admin_headers()).json()
        self.assertTrue(verify.get("ok", verify.get("valid")), verify)

    def test_list_filters_and_search(self) -> None:
        self.deactivate()
        headers = self.admin_headers()
        deactivated = self.client.get(
            "/admin/learner-accounts", params={"status": "deactivated"}, headers=headers
        ).json()
        self.assertEqual([r["uid"] for r in deactivated], ["ana-uid"])
        found = self.client.get("/admin/learner-accounts", params={"q": "ben@"}, headers=headers).json()
        self.assertEqual([r["uid"] for r in found], ["ben-uid"])
        # LIKE wildcards in the search are matched literally.
        self.assertEqual(
            self.client.get("/admin/learner-accounts", params={"q": "%"}, headers=headers).json(), []
        )
        bad = self.client.get("/admin/learner-accounts", params={"status": "banned"}, headers=headers)
        self.assertEqual(bad.status_code, 422)


class PermissionTests(LearnerAccountsTest):
    def setUp(self) -> None:
        super().setUp()
        self.sign_in("ana")
        self.add_admin("manager", "ADMIN")
        self.add_admin("editor", "CONTENT_MANAGER")
        self.add_admin("moderator", "MODERATOR")
        self.add_admin("analyst", "ANALYST")

    def test_only_learners_manage_may_change_status(self) -> None:
        for token in ("editor", "moderator", "analyst"):
            with self.subTest(role=token):
                response = self.deactivate(token=token, version=1)
                self.assertEqual(response.status_code, 403, response.text)
        denied = self.audit("permission.denied")
        self.assertEqual({r["target_id"] for r in denied}, {"learners.manage"})
        self.assertEqual(self.deactivate(token="manager").status_code, 200)

    def test_learners_and_signed_out_requests_are_refused(self) -> None:
        body = {"reason": REASON, "expected_version": 1}
        url = "/admin/learner-accounts/ben-uid/deactivate"
        self.assertEqual(self.client.post(url, json=body).status_code, 401)
        self.assertEqual(self.client.post(url, json=body, headers=_bearer("ana")).status_code, 403)
        # A valid admin token without an admin session.
        self.assertEqual(self.client.post(url, json=body, headers=_bearer("admin")).status_code, 401)
        self.assertEqual(self.client.get("/admin/learner-accounts", headers=_bearer("ana")).status_code, 403)

    def test_analyst_may_list_but_not_change(self) -> None:
        response = self.client.get("/admin/learner-accounts", headers=self.admin_headers("analyst"))
        self.assertEqual(response.status_code, 200)

    def test_administrators_cannot_be_deactivated_as_learners(self) -> None:
        # An Admin with learners.manage must not lock out a Super Admin.
        self.sign_in("admin")
        self.sign_in("manager")
        for uid in (ADMIN_UID, "moderator-uid"):
            with self.subTest(uid=uid):
                response = self.client.post(
                    f"/admin/learner-accounts/{uid}/deactivate",
                    json={"reason": REASON, "expected_version": 1},
                    headers=self.admin_headers("manager"),
                )
                self.assertEqual(response.status_code, 409, response.text)
        self.firebase.update_user.assert_not_called()

    def test_own_status_cannot_be_changed(self) -> None:
        self.sign_in("manager")
        response = self.client.post(
            "/admin/learner-accounts/manager-uid/deactivate",
            json={"reason": REASON, "expected_version": 1},
            headers=self.admin_headers("manager"),
        )
        self.assertEqual(response.status_code, 403)

    def test_admin_cannot_grant_learner_permissions_to_a_role(self) -> None:
        # Changing role permissions needs roles.manage (Super Admin only).
        response = self.client.put(
            "/admin/roles/MODERATOR/permissions",
            json={"permissions": ["dashboard.view", "learners.manage"]},
            headers=self.admin_headers("manager"),
        )
        self.assertEqual(response.status_code, 403)

    def test_invalid_requests_change_nothing(self) -> None:
        cases = (
            ("ghost-uid", {"reason": REASON, "expected_version": 1}, 404),
            ("ana-uid", {"reason": REASON, "expected_version": 9}, 409),
            ("ana-uid", {"reason": "bad", "expected_version": 1}, 422),
            ("ana-uid", {"reason": "   ", "expected_version": 1}, 422),
            ("ana-uid", {"reason": REASON, "expected_version": 1, "status": "active"}, 422),
            ("bad uid!", {"reason": REASON, "expected_version": 1}, 422),
        )
        for uid, body, expected in cases:
            with self.subTest(uid=uid, body=body):
                response = self.client.post(
                    f"/admin/learner-accounts/{uid}/deactivate", json=body,
                    headers=self.admin_headers(),
                )
                self.assertEqual(response.status_code, expected, response.text)
        self.assertEqual(self.account("ana-uid")["status"], "active")
        self.firebase.update_user.assert_not_called()
        failures = [r["outcome"] for r in self.audit("learner.deactivate")]
        self.assertIn("failure", failures)


class FirebaseFailureTests(LearnerAccountsTest):
    def setUp(self) -> None:
        super().setUp()
        self.sign_in("ana")

    def test_deactivation_holds_on_the_server_when_firebase_fails(self) -> None:
        self.firebase.update_user.side_effect = RuntimeError("network")
        response = self.deactivate()
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["firebase"], "failed")
        self.assertEqual(self.client.get("/content/sync", headers=_bearer("ana")).status_code, 403)
        self.assertEqual(self.audit("learner.firebase_disable")[-1]["outcome"], "failure")

    def test_reactivation_changes_nothing_when_firebase_fails(self) -> None:
        self.deactivate()
        self.firebase.update_user.side_effect = RuntimeError("network")
        response = self.reactivate()
        self.assertEqual(response.status_code, 503)
        self.assertEqual(self.account("ana-uid")["status"], "deactivated")
        self.assertEqual(self.client.get("/content/sync", headers=_bearer("ana")).status_code, 403)

    def test_reactivation_disables_firebase_again_if_saving_fails(self) -> None:
        self.deactivate()
        self.firebase.reset_mock()
        version = self.account("ana-uid")["version"]

        def change_version_meanwhile(uid, disabled):
            if not disabled:
                with closing(sqlite3.connect(self.db_path)) as db:
                    db.execute("UPDATE learner_accounts SET version = version + 1 WHERE uid = ?", (uid,))
                    db.commit()

        self.firebase.update_user.side_effect = change_version_meanwhile
        response = self.client.post(
            "/admin/learner-accounts/ana-uid/reactivate",
            json={"reason": "Checked with the teacher.", "expected_version": version},
            headers=self.admin_headers(),
        )
        self.assertEqual(response.status_code, 409)
        self.assertEqual(
            self.firebase.update_user.call_args_list,
            [mock.call("ana-uid", disabled=False), mock.call("ana-uid", disabled=True)],
        )
        self.assertEqual(self.account("ana-uid")["status"], "deactivated")


class NoServiceAccountTests(LearnerAccountsTest):
    credentials = None  # Admin SDK unavailable

    def test_server_refusal_still_applies(self) -> None:
        self.sign_in("ana")
        response = self.deactivate()
        self.assertEqual(response.json()["firebase"], "unavailable")
        self.assertEqual(self.client.get("/content/sync", headers=_bearer("ana")).status_code, 403)
        self.firebase.update_user.assert_not_called()
        self.assertEqual(self.reactivate().json()["firebase"], "unavailable")
        self.assertEqual(self.client.get("/content/sync", headers=_bearer("ana")).status_code, 200)


class FailClosedTests(LearnerAccountsTest):
    def test_status_that_cannot_be_read_refuses_the_request(self) -> None:
        self.sign_in("ana")
        with closing(sqlite3.connect(self.db_path)) as db:
            db.execute("ALTER TABLE learner_accounts RENAME TO learner_accounts_moved")
            db.commit()
        for token in ("ana", "ben", "admin"):
            with self.subTest(token=token):
                response = self.client.get("/content/sync", headers=_bearer(token))
                self.assertEqual(response.status_code, 503)
                self.assertEqual(response.json()["detail"], learner_security.STATUS_UNAVAILABLE_MESSAGE)
        self.assertEqual(self.client.get("/auth/role", headers=_bearer("admin")).status_code, 503)


if __name__ == "__main__":
    unittest.main()
