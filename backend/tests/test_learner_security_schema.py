"""Database design for the IT311 PIT security work (step 1).

Checks the tables in learnlite_api/learner_security.py and the permissions
added to admin_security.py: constraints refuse incomplete, duplicate or
invalid rows; event records cannot be changed or deleted early; creating the
tables again keeps existing data; and servers seeded before these
permissions existed get them once.

Run from the `backend` folder:  python -m pytest tests/test_learner_security_schema.py
"""

import sqlite3
import tempfile
import unittest
from contextlib import closing
from datetime import datetime, timedelta, timezone
from pathlib import Path

from learnlite_api import admin_security, learner_security

ADMIN = "admin-uid"
LEARNER = "learner-uid"


def _iso(delta: timedelta = timedelta(0)) -> str:
    return (datetime.now(timezone.utc) + delta).isoformat()


class SchemaTestCase(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.path = Path(self._tmp.name) / "learnlite.db"
        admin_security.initialize(self.path)
        learner_security.initialize(self.path)
        self.db = sqlite3.connect(self.path)
        self.db.execute("PRAGMA foreign_keys = ON")
        self.db.execute(
            "INSERT INTO admin_accounts(uid, source, created_at, updated_at) "
            "VALUES (?, 'managed', ?, ?)",
            (ADMIN, _iso(), _iso()),
        )
        self.db.execute(
            "INSERT INTO learner_accounts(uid, first_seen_at) VALUES (?, ?)", (LEARNER, _iso())
        )
        self.db.commit()

    def tearDown(self) -> None:
        self.db.close()
        self._tmp.cleanup()

    def refused(self, sql: str, params: tuple = ()) -> None:
        with self.assertRaises(sqlite3.DatabaseError):
            self.db.execute(sql, params)
        self.db.rollback()


class LearnerAccountTests(SchemaTestCase):
    def test_new_account_is_active(self) -> None:
        status = self.db.execute(
            "SELECT status FROM learner_accounts WHERE uid = ?", (LEARNER,)
        ).fetchone()[0]
        self.assertEqual(status, "active")

    def test_unknown_status_is_refused(self) -> None:
        self.refused("UPDATE learner_accounts SET status = 'banned' WHERE uid = ?", (LEARNER,))

    def test_deactivation_must_name_the_admin_and_time(self) -> None:
        self.refused("UPDATE learner_accounts SET status = 'deactivated' WHERE uid = ?", (LEARNER,))
        self.db.execute(
            "UPDATE learner_accounts SET status = 'deactivated', status_changed_by = ?, "
            "status_changed_at = ? WHERE uid = ?",
            (ADMIN, _iso(), LEARNER),
        )

    def test_deactivation_by_unknown_admin_is_refused(self) -> None:
        self.refused(
            "UPDATE learner_accounts SET status = 'deactivated', status_changed_by = 'nobody', "
            "status_changed_at = ? WHERE uid = ?",
            (_iso(), LEARNER),
        )

    def test_reason_length_is_limited(self) -> None:
        self.refused(
            "UPDATE learner_accounts SET status_reason = ? WHERE uid = ?",
            ("x" * (learner_security.REASON_MAX + 1), LEARNER),
        )

    def test_duplicate_account_is_refused(self) -> None:
        self.refused("INSERT INTO learner_accounts(uid, first_seen_at) VALUES (?, ?)", (LEARNER, _iso()))


class SignInEventTests(SchemaTestCase):
    def add(self, auth_time: int = 1_800_000_000, kind: str = "sign_in", when: str | None = None):
        return self.db.execute(
            "INSERT INTO learner_sign_in_events(uid, kind, auth_time, recorded_at) VALUES (?, ?, ?, ?)",
            (LEARNER, kind, auth_time, when or _iso()),
        )

    def test_same_sign_in_is_recorded_once(self) -> None:
        self.add()
        self.refused(
            "INSERT INTO learner_sign_in_events(uid, kind, auth_time, recorded_at) VALUES (?, 'sign_in', ?, ?)",
            (LEARNER, 1_800_000_000, _iso()),
        )
        self.add(kind="sign_out")  # the matching sign-out is a separate event

    def test_event_for_unknown_learner_is_refused(self) -> None:
        self.refused(
            "INSERT INTO learner_sign_in_events(uid, kind, auth_time, recorded_at) VALUES ('ghost', 'sign_in', 1, ?)",
            (_iso(),),
        )

    def test_unknown_kind_is_refused(self) -> None:
        self.refused(
            "INSERT INTO learner_sign_in_events(uid, kind, auth_time, recorded_at) VALUES (?, 'failed', 1, ?)",
            (LEARNER, _iso()),
        )

    def test_events_cannot_be_changed(self) -> None:
        self.add()
        self.db.commit()
        self.refused("UPDATE learner_sign_in_events SET auth_time = 1")

    def test_recent_events_cannot_be_deleted(self) -> None:
        self.add()
        self.db.commit()
        self.refused("DELETE FROM learner_sign_in_events")

    def test_events_past_retention_can_be_deleted(self) -> None:
        days = learner_security.EVENT_RETENTION_DAYS + 1
        self.add(when=_iso(-timedelta(days=days)))
        self.db.execute("DELETE FROM learner_sign_in_events")
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM learner_sign_in_events").fetchone()[0], 0)


class SecurityEventTests(SchemaTestCase):
    def test_one_row_per_kind_uid_ip_and_minute(self) -> None:
        sql = (
            "INSERT OR IGNORE INTO learner_security_events(kind, uid, ip, path, minute, recorded_at) "
            "VALUES ('rate_limited', '', '203.0.113.5', '/ai/chat', ?, ?)"
        )
        for _ in range(50):
            self.db.execute(sql, ("2026-12-09T10:15", _iso()))
        self.db.execute(sql, ("2026-12-09T10:16", _iso()))
        count = self.db.execute("SELECT COUNT(*) FROM learner_security_events").fetchone()[0]
        self.assertEqual(count, 2)

    def test_unknown_kind_is_refused(self) -> None:
        self.refused(
            "INSERT INTO learner_security_events(kind, minute, recorded_at) VALUES ('failed_login', 'm', ?)",
            (_iso(),),
        )

    def test_events_cannot_be_changed_or_deleted_early(self) -> None:
        self.db.execute(
            "INSERT INTO learner_security_events(kind, minute, recorded_at) VALUES ('forbidden', 'm', ?)",
            (_iso(),),
        )
        self.db.commit()
        self.refused("UPDATE learner_security_events SET ip = 'x'")
        self.refused("DELETE FROM learner_security_events")


class SecurityReportTests(SchemaTestCase):
    def report(self, client_id: str = "report-0001", description: str = "Someone changed my nickname.",
               category: str = "account_access") -> None:
        self.db.execute(
            "INSERT INTO security_reports(reporter_uid, client_report_id, category, description, "
            "created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)",
            (LEARNER, client_id, category, description, _iso(), _iso()),
        )

    def test_valid_report_starts_open(self) -> None:
        self.report()
        status = self.db.execute("SELECT status FROM security_reports").fetchone()[0]
        self.assertEqual(status, "open")

    def test_resent_offline_report_is_not_duplicated(self) -> None:
        self.report()
        with self.assertRaises(sqlite3.IntegrityError):
            self.report()

    def test_incomplete_or_invalid_reports_are_refused(self) -> None:
        for kwargs in (
            {"description": "short"},
            {"description": "          abc          "},  # long only with spaces
            {"description": "x" * (learner_security.REPORT_DESCRIPTION_MAX + 1)},
            {"category": "spam"},
            {"client_id": "abc"},
        ):
            with self.subTest(**kwargs), self.assertRaises(sqlite3.IntegrityError):
                self.report(**kwargs)

    def test_report_from_unknown_learner_is_refused(self) -> None:
        self.refused(
            "INSERT INTO security_reports(reporter_uid, client_report_id, category, description, "
            "created_at, updated_at) VALUES ('ghost', 'report-0001', 'other', 'Something odd happened.', ?, ?)",
            (_iso(), _iso()),
        )

    def test_review_must_name_the_admin(self) -> None:
        self.report()
        self.refused("UPDATE security_reports SET status = 'closed'")
        self.db.execute("UPDATE security_reports SET status = 'closed', handled_by = ?", (ADMIN,))

    def test_reports_cannot_be_deleted(self) -> None:
        self.report()
        self.db.commit()
        self.refused("DELETE FROM security_reports")


class NotificationTests(SchemaTestCase):
    _next = 0

    def add(self, title: str = "New words", body: str = "Ten new words were added.",
            created_by: str = ADMIN, target: str | None = None, expires: str | None = None,
            request_id: str | None = None) -> int:
        NotificationTests._next += 1
        return self.db.execute(
            "INSERT INTO notifications(client_request_id, title, body, target_uid, created_by, "
            "created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
            (request_id or f"request-{NotificationTests._next:04d}", title, body, target,
             created_by, _iso(), expires),
        ).lastrowid

    def test_broadcast_and_targeted_notifications(self) -> None:
        self.add()
        self.add(target=LEARNER)

    def test_invalid_notifications_are_refused(self) -> None:
        for kwargs in (
            {"title": "  "},
            {"title": "t" * (learner_security.NOTIFICATION_TITLE_MAX + 1)},
            {"body": ""},
            {"created_by": "not-an-admin"},
            {"target": "ghost"},
            {"expires": _iso(-timedelta(days=1))},
            {"request_id": "short"},
        ):
            with self.subTest(**kwargs), self.assertRaises(sqlite3.IntegrityError):
                self.add(**kwargs)

    def test_the_same_request_is_sent_once(self) -> None:
        self.add(request_id="announce-0001")
        with self.assertRaises(sqlite3.IntegrityError):
            self.add(request_id="announce-0001")

    def test_withdrawal_must_name_the_admin(self) -> None:
        self.add()
        self.refused("UPDATE notifications SET withdrawn_at = ?", (_iso(),))
        self.db.execute("UPDATE notifications SET withdrawn_at = ?, withdrawn_by = ?", (_iso(), ADMIN))


class NotificationDeliveryTests(SchemaTestCase):
    def setUp(self) -> None:
        super().setUp()
        self.notification = self.db.execute(
            "INSERT INTO notifications(client_request_id, title, body, created_by, created_at) "
            "VALUES ('request-0001', 'Hello', 'Welcome to LearnLite.', ?, ?)",
            (ADMIN, _iso()),
        ).lastrowid
        self.delivered = _iso()
        self.db.execute(
            "INSERT INTO notification_deliveries(notification_id, uid, delivered_at) VALUES (?, ?, ?)",
            (self.notification, LEARNER, self.delivered),
        )
        self.db.commit()

    def test_delivered_once_per_learner(self) -> None:
        self.refused(
            "INSERT INTO notification_deliveries(notification_id, uid, delivered_at) VALUES (?, ?, ?)",
            (self.notification, LEARNER, _iso()),
        )

    def test_unknown_notification_or_learner_is_refused(self) -> None:
        self.refused(
            "INSERT INTO notification_deliveries(notification_id, uid, delivered_at) VALUES (999, ?, ?)",
            (LEARNER, _iso()),
        )
        self.refused(
            "INSERT INTO notification_deliveries(notification_id, uid, delivered_at) VALUES (?, 'ghost', ?)",
            (self.notification, _iso()),
        )

    def test_marked_read_once_and_nothing_else_changes(self) -> None:
        self.refused("UPDATE notification_deliveries SET delivered_at = ?", (_iso(),))
        self.db.execute("UPDATE notification_deliveries SET read_at = ?", (_iso(timedelta(seconds=1)),))
        self.db.commit()
        self.refused("UPDATE notification_deliveries SET read_at = ?", (_iso(timedelta(seconds=2)),))

    def test_read_before_delivery_is_refused(self) -> None:
        self.refused(
            "UPDATE notification_deliveries SET read_at = ?", (_iso(-timedelta(days=1)),)
        )

    def test_deliveries_cannot_be_deleted(self) -> None:
        self.refused("DELETE FROM notification_deliveries")


class MigrationTests(unittest.TestCase):
    def test_step_one_notifications_table_gets_duplicate_protection(self) -> None:
        """A database created with the first version of the table (no
        client_request_id) gains the column and the unique index."""
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "learnlite.db"
            admin_security.initialize(path)
            with closing(sqlite3.connect(path)) as db:
                db.execute(
                    "CREATE TABLE notifications (id INTEGER PRIMARY KEY AUTOINCREMENT, "
                    "title TEXT NOT NULL, body TEXT NOT NULL, target_uid TEXT, "
                    "created_by TEXT NOT NULL, created_at TEXT NOT NULL, expires_at TEXT, "
                    "withdrawn_at TEXT, withdrawn_by TEXT)"
                )
                db.execute(
                    "INSERT INTO notifications(title, body, created_by, created_at) "
                    "VALUES ('Old', 'Kept.', 'a', ?)", (_iso(),)
                )
                db.commit()
            learner_security.initialize(path)
            with closing(sqlite3.connect(path)) as db:
                self.assertEqual(db.execute("SELECT COUNT(*) FROM notifications").fetchone()[0], 1)
                insert = (
                    "INSERT INTO notifications(client_request_id, title, body, created_by, created_at) "
                    "VALUES ('request-0001', 'New', 'Body.', 'a', ?)"
                )
                db.execute(insert, (_iso(),))
                with self.assertRaises(sqlite3.IntegrityError):
                    db.execute(insert, (_iso(),))

    def test_initialize_again_keeps_existing_rows(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "learnlite.db"
            admin_security.initialize(path)
            learner_security.initialize(path)
            with closing(sqlite3.connect(path)) as db:
                db.execute("INSERT INTO learner_accounts(uid, first_seen_at) VALUES ('a', ?)", (_iso(),))
                db.commit()
            admin_security.initialize(path)
            learner_security.initialize(path)
            with closing(sqlite3.connect(path)) as db:
                self.assertEqual(db.execute("SELECT COUNT(*) FROM learner_accounts").fetchone()[0], 1)


def _role_permissions(path: Path, role: str) -> set[str]:
    with closing(sqlite3.connect(path)) as db:
        return {
            row[0]
            for row in db.execute("SELECT permission FROM admin_role_permissions WHERE role = ?", (role,))
        }


class PermissionMappingTests(unittest.TestCase):
    NEW = {"learners.manage", "incidents.view", "incidents.manage", "notifications.send"}
    EXPECTED = {
        "ADMIN": NEW,
        "CONTENT_MANAGER": {"notifications.send"},
        "MODERATOR": {"incidents.view", "incidents.manage"},
        "ANALYST": set(),
    }

    def test_default_mapping(self) -> None:
        for role, expected in self.EXPECTED.items():
            with self.subTest(role=role):
                self.assertEqual(admin_security.ROLES[role][1] & self.NEW, expected)
        self.assertTrue(self.NEW <= admin_security.ROLES["SUPER_ADMIN"][1])

    def test_every_default_passes_the_role_rules(self) -> None:
        for role, (_, defaults) in admin_security.ROLES.items():
            if role == "SUPER_ADMIN":
                continue
            with self.subTest(role=role):
                self.assertIsNone(admin_security.role_permission_problem(role, set(defaults)))

    def test_only_incident_viewing_is_read_only(self) -> None:
        read_only = {p for p in self.NEW if admin_security.PERMISSIONS[p][1]}
        self.assertEqual(read_only, {"incidents.view"})
        self.assertFalse(self.NEW & admin_security.CRITICAL_PERMISSIONS)

    def test_server_seeded_before_gets_new_permissions_once(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "learnlite.db"
            admin_security.initialize(path)
            # Simulate a server seeded before these permissions existed.
            with closing(sqlite3.connect(path)) as db:
                db.execute(
                    f"DELETE FROM admin_role_permissions WHERE permission IN ({', '.join('?' * len(self.NEW))})",
                    sorted(self.NEW),
                )
                db.execute("DELETE FROM admin_settings WHERE key LIKE 'seeded_permission:%'")
                db.commit()
            admin_security.initialize(path)
            for role, expected in self.EXPECTED.items():
                with self.subTest(role=role):
                    self.assertEqual(_role_permissions(path, role) & self.NEW, expected)
            # A Super Admin removes one; a restart must not add it back.
            with closing(sqlite3.connect(path)) as db:
                db.execute(
                    "DELETE FROM admin_role_permissions WHERE role = 'MODERATOR' AND permission = 'incidents.manage'"
                )
                db.commit()
            admin_security.initialize(path)
            self.assertNotIn("incidents.manage", _role_permissions(path, "MODERATOR"))


if __name__ == "__main__":
    unittest.main()
