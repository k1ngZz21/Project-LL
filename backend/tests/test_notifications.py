"""In-app notifications (IT311 PIT stage 5).

Announcements are written by administrators with ``notifications.send`` and
read by learners in the app; there are no push messages. Checked here:
who may send, to whom; a resent request is stored once; each learner sees
only announcements for everyone or for their own account; deliveries and
reads are recorded per learner and cannot be marked by someone else;
withdrawn and expired announcements disappear; every send and withdrawal is
audited; a deactivated learner gets nothing.

Run from the `backend` folder:  python -m pytest tests/test_notifications.py
"""

import json
import sqlite3
import unittest
from contextlib import closing

from test_learner_accounts import LearnerAccountsTest, _bearer


def _announcement(request_id: str = "req-0001", **fields) -> dict:
    return {
        "client_request_id": request_id,
        "title": "Class moved",
        "body": "Tomorrow's Subanen class starts at 9:00 in room 4.",
        **fields,
    }


class NotificationsTest(LearnerAccountsTest):
    # Reuses LearnerAccountsTest.setUp and helpers. Its own tests are
    # switched off below so they do not run twice.

    def send(self, token: str = "admin", **fields):
        return self.client.post(
            "/admin/notifications", json=_announcement(**fields), headers=self.admin_headers(token)
        )

    def inbox(self, token: str):
        return self.client.get("/notifications", headers=_bearer(token))

    def audit_rows(self, action: str) -> list[sqlite3.Row]:
        with closing(sqlite3.connect(self.db_path)) as db:
            db.row_factory = sqlite3.Row
            return db.execute(
                "SELECT * FROM admin_audit_logs WHERE action = ? ORDER BY seq", (action,)
            ).fetchall()

    def setUp(self) -> None:
        super().setUp()
        self.assertEqual(self.sign_in("ana").status_code, 200)
        self.assertEqual(self.sign_in("ben").status_code, 200)

    # -- sending ---------------------------------------------------------------

    def test_broadcast_reaches_every_learner_and_records_delivery_and_read(self) -> None:
        sent = self.send()
        self.assertEqual(sent.status_code, 201, sent.text)
        self.assertFalse(sent.json()["duplicate"])
        nid = sent.json()["id"]
        for token in ("ana", "ben"):
            inbox = self.inbox(token)
            self.assertEqual(inbox.status_code, 200, inbox.text)
            self.assertEqual([n["id"] for n in inbox.json()], [nid])
            self.assertIsNone(inbox.json()[0]["read_at"])
            # Learners never see who sent it or other admin fields.
            self.assertNotIn("created_by", inbox.json()[0])
        read = self.client.post(f"/notifications/{nid}/read", headers=_bearer("ana"))
        self.assertEqual(read.json(), {"read": True, "changed": True})
        again = self.client.post(f"/notifications/{nid}/read", headers=_bearer("ana"))
        self.assertEqual(again.json(), {"read": True, "changed": False})
        self.assertIsNotNone(self.inbox("ana").json()[0]["read_at"])
        self.assertIsNone(self.inbox("ben").json()[0]["read_at"])
        listed = self.client.get("/admin/notifications", headers=self.admin_headers()).json()
        self.assertEqual((listed[0]["delivered"], listed[0]["read"]), (2, 1))

    def test_targeted_announcement_is_seen_only_by_its_learner(self) -> None:
        sent = self.send(target_uid="ana-uid", request_id="req-ana-1")
        self.assertEqual(sent.status_code, 201, sent.text)
        nid = sent.json()["id"]
        self.assertEqual([n["id"] for n in self.inbox("ana").json()], [nid])
        self.assertEqual(self.inbox("ben").json(), [])
        # Ben cannot mark Ana's announcement, or one he never received.
        for path in (f"/notifications/{nid}/read", "/notifications/9999/read"):
            response = self.client.post(path, headers=_bearer("ben"))
            self.assertEqual(response.status_code, 404, path)
        with closing(sqlite3.connect(self.db_path)) as db:
            self.assertEqual(
                db.execute("SELECT COUNT(*) FROM notification_deliveries WHERE uid = 'ben-uid'").fetchone()[0], 0
            )

    def test_resent_request_is_stored_once(self) -> None:
        first = self.send()
        second = self.send()
        self.assertEqual(second.status_code, 200, second.text)
        self.assertTrue(second.json()["duplicate"])
        self.assertEqual(first.json()["id"], second.json()["id"])
        changed = self.send(title="Different")
        self.assertEqual(changed.status_code, 409)
        with closing(sqlite3.connect(self.db_path)) as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM notifications").fetchone()[0], 1)
        self.assertEqual(len(self.audit_rows("notification.send")), 2)  # sent, refused

    def test_send_is_audited_with_sender_and_audience(self) -> None:
        nid = self.send(target_uid="ana-uid").json()["id"]
        row = [r for r in self.audit_rows("notification.send") if r["outcome"] == "success"][0]
        self.assertEqual(row["actor_uid"], "admin-uid")
        self.assertEqual(row["target_id"], str(nid))
        detail = json.loads(row["detail"])
        self.assertEqual(detail["audience"], "ana-uid")
        self.assertEqual(detail["title"], "Class moved")

    def test_invalid_announcements_are_refused(self) -> None:
        cases = {
            "empty title": {"title": "   "},
            "long title": {"title": "x" * 81},
            "empty body": {"body": "  "},
            "long body": {"body": "x" * 501},
            "bad request id": {"request_id": "short"},
            "bad target": {"target_uid": "not a uid!"},
            "too long": {"expires_in_days": 91},
            "unknown field": {"created_by": "someone-else"},
        }
        for name, fields in cases.items():
            with self.subTest(name):
                self.assertEqual(self.send(**fields).status_code, 422)
        with closing(sqlite3.connect(self.db_path)) as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM notifications").fetchone()[0], 0)

    def test_targets_must_be_active_learners_this_server_knows(self) -> None:
        self.assertEqual(self.send(target_uid="nobody-uid").status_code, 404)
        self.assertEqual(self.send(target_uid="admin-uid", request_id="req-0002").status_code, 409)
        self.assertEqual(self.deactivate("ben-uid").status_code, 200)
        self.assertEqual(self.send(target_uid="ben-uid", request_id="req-0003").status_code, 409)

    # -- permissions -------------------------------------------------------------

    def test_content_manager_may_broadcast_but_not_target_one_learner(self) -> None:
        self.add_admin("editor", "CONTENT_MANAGER")
        self.assertEqual(self.send("editor").status_code, 201)
        refused = self.send("editor", target_uid="ana-uid", request_id="req-0002")
        self.assertEqual(refused.status_code, 403)
        self.assertEqual(refused.json()["detail"], "Your role can send announcements to all learners only.")

    def test_roles_without_notifications_send_are_refused(self) -> None:
        self.add_admin("moderator", "MODERATOR")
        self.add_admin("analyst", "ANALYST")
        for token in ("moderator", "analyst"):
            with self.subTest(token):
                self.assertEqual(self.send(token).status_code, 403)
                self.assertEqual(
                    self.client.get("/admin/notifications", headers=self.admin_headers(token)).status_code, 403
                )
        # A learner token cannot use the admin routes at all.
        self.assertIn(
            self.client.post("/admin/notifications", json=_announcement(), headers=_bearer("ana")).status_code,
            (401, 403),
        )

    # -- withdrawal, expiry, deactivation ---------------------------------------

    def test_withdrawn_announcement_disappears_and_is_audited(self) -> None:
        nid = self.send().json()["id"]
        self.assertEqual(len(self.inbox("ana").json()), 1)
        withdrawn = self.client.post(f"/admin/notifications/{nid}/withdraw", headers=self.admin_headers())
        self.assertEqual(withdrawn.status_code, 200, withdrawn.text)
        self.assertTrue(withdrawn.json()["changed"])
        self.assertEqual(self.inbox("ana").json(), [])
        again = self.client.post(f"/admin/notifications/{nid}/withdraw", headers=self.admin_headers())
        self.assertFalse(again.json()["changed"])
        self.assertEqual(len(self.audit_rows("notification.withdraw")), 1)
        missing = self.client.post("/admin/notifications/9999/withdraw", headers=self.admin_headers())
        self.assertEqual(missing.status_code, 404)

    def test_expired_announcement_is_not_shown(self) -> None:
        nid = self.send().json()["id"]
        with closing(sqlite3.connect(self.db_path)) as db, db:
            db.execute(
                "UPDATE notifications SET created_at = '2020-01-01T00:00:00+00:00', "
                "expires_at = '2020-01-02T00:00:00+00:00' WHERE id = ?",
                (nid,),
            )
        self.assertEqual(self.inbox("ana").json(), [])

    def test_deactivated_learner_gets_nothing(self) -> None:
        self.send()
        self.assertEqual(self.deactivate("ana-uid").status_code, 200)
        self.assertEqual(self.inbox("ana").status_code, 403)
        self.assertEqual(self.client.post("/notifications/1/read", headers=_bearer("ana")).status_code, 403)

    def test_first_fetch_creates_the_account_record(self) -> None:
        # A learner who never sent a sign-in event can still read announcements.
        self.send()
        response = self.client.get("/notifications", headers=_bearer("ana-again"))
        self.assertEqual(response.status_code, 200)
        with closing(sqlite3.connect(self.db_path)) as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM learner_accounts").fetchone()[0], 2)


for _name in dir(LearnerAccountsTest):
    if _name.startswith("test_") and _name not in vars(NotificationsTest):
        setattr(NotificationsTest, _name, None)

# Keep pytest from collecting LearnerAccountsTest a second time through the import.
del LearnerAccountsTest

if __name__ == "__main__":
    unittest.main()
