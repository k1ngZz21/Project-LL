"""Security reports, refused-request records and the learner activity review
(IT311 PIT stage 6; requirements 6, 11, 12 and 18).

Checked here: a learner reports a suspected incident and only the token's
account is the reporter; a resent report is stored once; a learner sees only
their own reports and never the administrators' notes; administrators with
``incidents.view`` read reports, with ``incidents.manage`` change them, and
every change is audited; reports cannot be deleted; refused requests (rate
limit, role) are recorded; suspicious-activity flags are raised; the
activity review needs ``security.view``.

Run from the `backend` folder:  python -m pytest tests/test_security_reports.py
"""

import sqlite3
import unittest
from contextlib import closing

from test_learner_accounts import LearnerAccountsTest, _bearer

from learnlite_api import learner_security


def _report(report_id: str = "report-0001", **fields) -> dict:
    return {
        "client_report_id": report_id,
        "category": "account_access",
        "description": "Someone changed my avatar while I was at home.",
        **fields,
    }


class SecurityReportsTest(LearnerAccountsTest):
    def report(self, token: str = "ana", **fields):
        return self.client.post("/security-reports", json=_report(**fields), headers=_bearer(token))

    def admin_reports(self, token: str = "admin", **params):
        return self.client.get(
            "/admin/security-reports", params=params, headers=self.admin_headers(token)
        )

    def review(self, report_id: int, token: str = "admin", **body):
        return self.client.post(
            f"/admin/security-reports/{report_id}", json=body, headers=self.admin_headers(token)
        )

    def setUp(self) -> None:
        super().setUp()
        self.assertEqual(self.sign_in("ana").status_code, 200)
        self.assertEqual(self.sign_in("ben").status_code, 200)

    # -- learners -------------------------------------------------------------

    def test_report_is_stored_under_the_token_account_once(self) -> None:
        sent = self.report()
        self.assertEqual(sent.status_code, 201, sent.text)
        self.assertFalse(sent.json()["duplicate"])
        again = self.report()
        self.assertEqual(again.status_code, 200)
        self.assertTrue(again.json()["duplicate"])
        self.assertEqual(again.json()["id"], sent.json()["id"])
        changed = self.report(description="A different story about my account.")
        self.assertEqual(changed.status_code, 409)
        rows = self.query("SELECT reporter_uid, status FROM security_reports")
        self.assertEqual(rows, [("ana-uid", "open")])

    def test_reporter_cannot_be_chosen_in_the_request(self) -> None:
        response = self.report(reporter_uid="ben-uid")
        self.assertEqual(response.status_code, 422)

    def test_learner_sees_only_own_reports_without_admin_fields(self) -> None:
        self.report()
        self.report("ben", report_id="report-ben-1", category="lost_device")
        mine = self.client.get("/security-reports", headers=_bearer("ana")).json()
        self.assertEqual([r["category"] for r in mine], ["account_access"])
        for field in ("description", "resolution_note", "handled_by", "reporter_uid"):
            self.assertNotIn(field, mine[0])

    def test_invalid_reports_are_refused(self) -> None:
        cases = {
            "short description": {"description": "   too short "},
            "long description": {"description": "x" * 2001},
            "unknown category": {"category": "virus"},
            "bad report id": {"report_id": "short"},
        }
        for name, fields in cases.items():
            with self.subTest(name):
                self.assertEqual(self.report(**fields).status_code, 422)
        self.assertEqual(self.query("SELECT COUNT(*) FROM security_reports"), [(0,)])

    def test_reports_per_day_are_limited(self) -> None:
        for n in range(learner_security.REPORTS_PER_DAY_MAX):
            self.assertEqual(self.report(report_id=f"report-{n:04d}").status_code, 201)
        self.assertEqual(self.report(report_id="report-9999").status_code, 429)

    def test_deactivated_learner_cannot_report(self) -> None:
        self.assertEqual(self.deactivate("ana-uid").status_code, 200)
        self.assertEqual(self.report().status_code, 403)

    # -- administrators -------------------------------------------------------

    def test_admin_moves_a_report_to_closed_with_a_note_and_it_is_audited(self) -> None:
        rid = self.report().json()["id"]
        listed = self.admin_reports().json()
        self.assertEqual(listed[0]["reporter_email"], "ana@learnlite.test")
        version = listed[0]["version"]
        reviewing = self.review(rid, status="reviewing", expected_version=version)
        self.assertEqual(reviewing.status_code, 200, reviewing.text)
        no_note = self.review(rid, status="closed", expected_version=version + 1)
        self.assertEqual(no_note.status_code, 422)
        stale = self.review(rid, status="closed", resolution_note="Password reset.",
                            expected_version=version)
        self.assertEqual(stale.status_code, 409)
        closed = self.review(rid, status="closed", resolution_note="Password reset with the teacher.",
                             expected_version=version + 1)
        self.assertEqual(closed.status_code, 200, closed.text)
        self.assertEqual(closed.json()["handled_by"], "admin-uid")
        actions = [(r["outcome"]) for r in self.audit("incident.update")]
        self.assertEqual(actions.count("success"), 2)
        self.assertIn("denied", actions)  # the stale save
        # The learner sees the new status only.
        mine = self.client.get("/security-reports", headers=_bearer("ana")).json()
        self.assertEqual(mine[0]["status"], "closed")

    def test_moderator_reviews_without_seeing_who_reported(self) -> None:
        self.add_admin("moderator", "MODERATOR")
        rid = self.report().json()["id"]
        listed = self.admin_reports("moderator").json()
        self.assertIsNone(listed[0]["reporter_uid"])
        self.assertIsNone(listed[0]["reporter_email"])
        response = self.review(rid, "moderator", status="reviewing",
                               expected_version=listed[0]["version"])
        self.assertEqual(response.status_code, 200, response.text)

    def test_roles_without_incident_permissions_are_refused(self) -> None:
        self.add_admin("editor", "CONTENT_MANAGER")
        self.add_admin("analyst", "ANALYST")
        rid = self.report().json()["id"]
        for token in ("editor", "analyst"):
            with self.subTest(token):
                self.assertEqual(self.admin_reports(token).status_code, 403)
                self.assertEqual(
                    self.review(rid, token, status="reviewing", expected_version=1).status_code, 403
                )
        # Learners cannot use the admin routes either.
        self.assertEqual(
            self.client.get("/admin/security-reports", headers=_bearer("ben")).status_code, 403
        )

    def test_reports_cannot_be_deleted(self) -> None:
        self.report()
        with closing(sqlite3.connect(self.db_path)) as db:
            with self.assertRaises(sqlite3.DatabaseError):
                db.execute("DELETE FROM security_reports")

    # -- refused requests and activity review --------------------------------

    def test_forbidden_request_is_recorded_with_the_verified_account(self) -> None:
        self.assertEqual(self.client.post("/admin/sessions", headers=_bearer("ben")).status_code, 403)
        rows = self.query("SELECT kind, uid FROM learner_security_events")
        self.assertIn(("forbidden", "ben-uid"), rows)

    def test_rate_limited_request_is_recorded_once_per_minute(self) -> None:
        settings = self.settings
        limit = settings.tutor_ip_requests_per_minute
        statuses = [
            self.client.get("/notifications", headers=_bearer("ana")).status_code
            for _ in range(limit + 3)
        ]
        self.assertIn(429, statuses)
        rows = self.query("SELECT kind FROM learner_security_events WHERE kind = 'rate_limited'")
        self.assertEqual(len(rows), 1)

    def test_activity_review_lists_sign_ins_refusals_and_flags(self) -> None:
        self.report(category="lost_device")
        self.assertEqual(self.deactivate("ben-uid").status_code, 200)
        self.client.get("/notifications", headers=_bearer("ben"))  # refused, deactivated
        activity = self.client.get(
            "/admin/security/learner-activity", headers=self.admin_headers()
        )
        self.assertEqual(activity.status_code, 200, activity.text)
        data = activity.json()
        self.assertEqual(data["last_24h"]["sign_ins"], 2)
        self.assertEqual(data["open_reports"], 1)
        self.assertIn("deactivated_account", [r["kind"] for r in data["refused"]])
        kinds = {(f["kind"], f["subject"]) for f in data["flags"]}
        self.assertIn(("deactivated_still_trying", "ben-uid"), kinds)
        self.assertIn(("reported_account_problem", "ana-uid"), kinds)
        # High-severity flags come first.
        self.assertEqual(data["flags"][0]["severity"], "high")

    def test_many_sign_in_addresses_are_flagged(self) -> None:
        with closing(sqlite3.connect(self.db_path)) as db:
            now = learner_security._iso()
            db.executemany(
                "INSERT INTO learner_sign_in_events(uid, kind, auth_time, recorded_at, ip) "
                "VALUES ('ana-uid', 'sign_in', ?, ?, ?)",
                [(1000 + n, now, f"10.0.0.{n}") for n in range(3)],
            )
            db.commit()
            db.row_factory = sqlite3.Row
            flags = learner_security.suspicious_flags(db)
        self.assertIn(("many_sign_in_addresses", "ana-uid"),
                      {(f["kind"], f["subject"]) for f in flags})

    def test_activity_review_needs_security_view(self) -> None:
        self.add_admin("moderator", "MODERATOR")
        response = self.client.get(
            "/admin/security/learner-activity", headers=self.admin_headers("moderator")
        )
        self.assertEqual(response.status_code, 403)


for _name in dir(LearnerAccountsTest):
    if _name.startswith("test_") and _name not in vars(SecurityReportsTest):
        setattr(SecurityReportsTest, _name, None)

del LearnerAccountsTest

if __name__ == "__main__":
    unittest.main()
