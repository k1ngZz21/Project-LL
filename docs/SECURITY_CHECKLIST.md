# LearnLite security checklist

IT311 PIT, system security evaluation. One line per requirement: its
status, how to show it working, and the automated evidence. Prepared
2026-12-10 on branch `feat/pit-security`. Details and history are in
[SECURITY_TRACEABILITY.md](SECURITY_TRACEABILITY.md); the data design is in
[SECURITY_DATABASE.md](SECURITY_DATABASE.md); maintenance, the error-message
audit and the HTTPS evaluation are in
[SECURITY_MAINTENANCE.md](SECURITY_MAINTENANCE.md).

Status: **Met**, **Partly met** (what is missing is named), **Owner action**
(the code is done; a setting or decision outside the code remains).

## Results of the last full run (2026-12-10)

| Suite | Command | Result |
|---|---|---|
| Server | `cd backend` then `python -m pytest` | 357 passed, 0 failed |
| App | `cd mobile` then `flutter analyze` and `flutter test` | No analyzer issues; 758 passed, 0 failed |
| Server dependencies | `pip-audit` (see SECURITY_MAINTENANCE.md §1) | No known vulnerabilities |
| Backup and restore | `python backend\backup_db.py backup`, `verify`, `restore-test` on a copy of the server database | Backup verified; restored correctly in a temporary folder |

## Checklist

| # | Requirement | Status | How to show it | Automated evidence |
|---|---|---|---|---|
| 1 | Sign-in required for protected functions | Met | Open the app signed out: only sign-in and registration. Call any server route except `/health`, `/` and `/auth/username-availability` without a token: 401 | `test_authorization_matrix.py` `RouteCoverageTests`; `test/no_guest_mode_test.dart` |
| 2 | Appropriate identity verification | Met (Owner action for revocation) | Register; the app stays on "Verify your email" until the link is opened | `test_sign_in_check.py`, `test/admin/shared_login_test.dart`. Revocation checks need the service-account file on the server |
| 3 | Access restricted by role | Met | Sign in to the admin console as an Analyst: no edit buttons; the server refuses edits with 403 | `test_authorization_matrix.py` `RoleMatrixTests` (every admin route × five roles) |
| 4 | No access to another user's account or data | Met (phone storage unencrypted) | Two learners: neither sees the other's certificates, reports or announcements | `LearnerIsolationTests`; `test_notifications.py`; `test_security_reports.py` `test_learner_sees_only_own_reports_without_admin_fields` |
| 5 | Secure credential change and reset | Met in the app (Owner action: Firebase password policy) | Settings > Change password asks for the current password first | `auth_gateway.dart` re-authentication; SECURITY_MAINTENANCE.md §5 |
| 6 | Sensitive information protected from unauthorized viewing | Met (phone storage unencrypted) | As a Moderator, open Incidents: reports without the reporter's name; no learner activity section | `test_security_reports.py` `test_moderator_reviews_without_seeing_who_reported`, `test_activity_review_needs_security_view` |
| 7 | Protection against unauthorized or accidental modification | Met | Edit a quiz in two browser tabs; the second save is refused | `test_module_quiz.py`; append-only triggers in `test_learner_security_schema.py`; `test_reports_cannot_be_deleted` |
| 8 | Only the information and functions needed | Met | Each role sees only its pages in the console sidebar | `admin_console_test.dart` role groups |
| 9 | Secure submission, storage and transmission | **Partly met** | HTTPS to Google. Classroom server reached over LAN HTTP: the ID token can be read on the same Wi-Fi | Release builds refuse HTTP except private addresses (`config.dart`; `test/admin/shared_login_test.dart`, `test/server_content_sync_test.dart`). Missing: an HTTPS path to the server (options in SECURITY_MAINTENANCE.md §4, owner decision) |
| 10 | Secure end of session / logout | Met | Sign out, then replay the old token with a tool: 401 "You signed out on this device." | `SignOutTests` |
| 11 | Important activities recorded | Met (failed sign-ins not recorded, by design) | Trigger a rate limit; it appears under Incidents > Recent refused requests | `test_rate_limited_request_is_recorded_once_per_minute`, `test_forbidden_request_is_recorded_with_the_verified_account`; audit chain in `test_admin_access.py` |
| 12 | Suspicious activity identified and reviewed | Met | Deactivate a learner, let their phone retry: a high flag "A deactivated account is still trying…" on Incidents | `test_activity_review_lists_sign_ins_refusals_and_flags`, `test_many_sign_in_addresses_are_flagged`; `admin_console_test.dart` group `incidents` |
| 13 | Safeguards against malware and common threats | **Partly met** | – | Rate limits (`test_rate_limits.py`), request limits (`test_request_limits.py`), CORS (`test_admin_cors.py`). Missing: Firebase App Check (optional, needs Play Integrity) |
| 14 | Maintained against known weaknesses | Met (Owner action: apply Flutter minor updates) | Show the update log | SECURITY_MAINTENANCE.md §1 |
| 15 | Clear messages without confidential details | Met | Stop the server and use the console: "Cannot reach the LearnLite server at …", never a stack or exception name | `admin_console_test.dart` (no `ClientException` text shown); `plainErrorText`; audit in SECURITY_MAINTENANCE.md §3 |
| 16 | Regular backups | Met in code (Owner action: install the daily task) | `python backend\backup_db.py backup` then `list` | `test_backup.py`; `backend/install_backup_task.ps1` |
| 17 | Restore after loss or failure | Met | `python backend\backup_db.py restore-test <file>` | `test_backup.py` `test_restore_brings_back_data_and_keeps_the_replaced_database`, `test_changed_backup_is_refused`, `test_restore_is_refused_while_the_database_is_in_use` |
| 18 | Way to report a suspected incident | Met | Settings > Report a security problem; offline, it is queued and sent later; the admin closes it with a note under Incidents | `test_security_reports.py`; `test/security_reports_test.dart`; `admin_console_test.dart` group `incidents` |
| 19 | Users informed of security and privacy rules | Met in the app (Owner action: approve the wording) | New learner: the notice appears before Home and is asked once per account and notice version | `test/security_reports_test.dart` group `privacy notice` |
| 20 | Access removed or adjusted on role change | Met (Firestore up to 1 hour after deactivation, accepted) | Demote an admin while their console is open: the next action is refused | `AccessChangeTests`; `DeactivatedEverywhereTests` |

## Owner actions still open

These cannot be done from the code. Each is free unless noted.

1. **HTTPS path to the classroom server** (requirement 9). Choose an option
   in SECURITY_MAINTENANCE.md §4, or record LAN HTTP as an accepted risk
   for the classroom demonstration.
2. **Install the daily backup task** on the classroom computer:
   `powershell -NoProfile -ExecutionPolicy Bypass -File backend\install_backup_task.ps1`.
   Run `backup_db.py restore-test` on the newest backup once a month.
3. **Firebase password policy**: console steps in SECURITY_MAINTENANCE.md §5.
4. **Service-account file** on the server (`FIREBASE_ADMIN_CREDENTIALS`), so
   revoked sign-ins are detected and deactivation also disables the
   Firebase account (requirements 2 and 20).
5. **Approve the privacy notice wording** and its Cebuano and Filipino
   translations; settle the legal items in PRIVACY_NOTICE_DRAFT.md.
6. **Apply the Flutter minor updates** listed in SECURITY_MAINTENANCE.md §1
   and rerun the tests.
7. Optional: Firebase App Check (requirement 13) and GitHub Dependabot
   alerts.

## Test run

Last full run before hand-in.

| Suite | Result |
|---|---|
| Server (`python -m pytest`) | 357 passed, 1 skipped, 0 failed (2026-12-10) |
| App (`flutter analyze`) | No issues found (2026-12-10) |
| App (`flutter test`) | 758 passed, 0 failed (2026-12-10) |
