# LearnLite security database design

IT311 PIT security work, step 1. This document describes the data that
supports learner deactivation, sign-in records, security reports and in-app
notifications, and the administrator permissions that control them.

## Where data lives

| Store | Holds | Authority |
|---|---|---|
| Classroom server SQLite (`LEARNLITE_DB_PATH`) | Content, admin roles and permissions, admin sessions, admin audit log, learner progress summaries, and the new tables below | FastAPI server (`backend/learnlite_api`) |
| Phone SQLite (`learnlite.db`) | Lessons, dictionary, quizzes, the learner's own progress; offline copies of server content | The app, for its own learner only |
| Cloud Firestore `learner_backups/{uid}` | One learner's progress backup | `firestore.rules`: verified owner only |
| Firebase Authentication | Email, password hash, email verification, disabled flag | Google; changed by the server through the Admin SDK |

Roles are stored only on the server. Firestore holds no role data.

## New server tables

Created by `backend/learnlite_api/learner_security.py` with
`CREATE ... IF NOT EXISTS`. Creating them again never drops or rewrites
data. Every row is written by the server. A learner's uid comes from the
verified Firebase ID token, never from the request body.

### `learner_accounts`

One row per Firebase uid the server has seen. A learner without a row is
treated as active.

| Column | Rule |
|---|---|
| `uid` | Primary key, the Firebase uid, 1–128 characters |
| `email` | From the verified token, for administrators to find the learner |
| `status` | `active` or `deactivated` |
| `status_reason` | At most 500 characters |
| `status_changed_by` | References `admin_accounts(uid)`. Required unless active |
| `status_changed_at` | Required unless active |
| `first_seen_at`, `last_sign_in_at` | ISO 8601 UTC |
| `version` | For optimistic concurrency in the admin screens |

### `learner_sign_in_events`

| Column | Rule |
|---|---|
| `uid` | References `learner_accounts(uid)` |
| `kind` | `sign_in` or `sign_out` |
| `auth_time` | The token's `auth_time` claim (signed by Google), seconds |
| `recorded_at`, `ip`, `user_agent` | Server-side values. User agent at most 200 characters |

- `UNIQUE(uid, auth_time, kind)`: a resent event is recorded once.
- Triggers refuse every UPDATE, and refuse DELETE for rows newer than 180
  days.
- **Failed sign-ins are not recorded.** The phone signs in directly with
  Firebase, so the server never sees a failed attempt. Accepting failure
  reports from clients that are not signed in would let anyone forge or
  flood the log. Firebase's own throttling (`too-many-requests`) limits
  password guessing.

### `learner_security_events`

Requests the server refused: `deactivated_account`, `rate_limited`,
`forbidden`.

- `UNIQUE(kind, uid, ip, minute)` with `INSERT OR IGNORE`: at most one row
  per kind, account, IP address and minute, so a flood cannot fill the disk.
- Same triggers as sign-in events: no UPDATE, no DELETE for rows newer than
  180 days.

### `security_reports`

Suspected incidents reported by learners.

| Column | Rule |
|---|---|
| `reporter_uid` | References `learner_accounts(uid)` |
| `client_report_id` | 8–64 characters, made by the app. `UNIQUE(reporter_uid, client_report_id)` so a report queued offline and sent twice is stored once |
| `category` | `account_access`, `suspicious_message`, `lost_device`, `data_privacy`, `other` |
| `description` | 10–2000 characters after trimming spaces |
| `status` | `open`, `reviewing`, `closed`. Anything but `open` needs `handled_by` |
| `handled_by` | References `admin_accounts(uid)` |
| `resolution_note` | At most 2000 characters |

A trigger refuses DELETE: reports are closed, not deleted.

### `notifications`

| Column | Rule |
|---|---|
| `title` | 1–80 characters after trimming spaces |
| `body` | 1–500 characters after trimming spaces |
| `target_uid` | NULL for every learner, or references `learner_accounts(uid)` |
| `created_by` | References `admin_accounts(uid)` |
| `expires_at` | Optional, later than `created_at` |
| `withdrawn_at`, `withdrawn_by` | Both set or both empty. Withdrawn notifications are kept for the record |
| `client_request_id` | 8–64 characters, made by the admin console. `UNIQUE(created_by, client_request_id)` so a double-click or a resent request sends one announcement |

### `notification_deliveries`

Recipient and delivery tracking. No row means not delivered yet.

| Column | Rule |
|---|---|
| `notification_id` | References `notifications(id)` |
| `uid` | References `learner_accounts(uid)` |
| `delivered_at` | When the learner's app fetched it |
| `read_at` | When the learner opened it. Not earlier than `delivered_at` |

- `PRIMARY KEY(notification_id, uid)`: delivered once per learner.
- Triggers refuse DELETE, and allow only one change: setting `read_at`
  once.

## Relationships

```
Firebase uid ─┬─ learner_accounts.uid ─┬─< learner_sign_in_events.uid
              │                        ├─< security_reports.reporter_uid
              │                        ├─< notifications.target_uid (NULL = everyone)
              │                        └─< notification_deliveries.uid >─ notifications.id
              ├─ learner_reports.uid          (progress summaries, existing)
              └─ Firestore learner_backups/{uid}

admin_accounts.uid ─┬─< learner_accounts.status_changed_by
                    ├─< security_reports.handled_by
                    ├─< notifications.created_by / withdrawn_by
                    └─< admin_audit_logs.actor_uid (existing)
```

`learner_security_events.uid` is not a foreign key: a refused request may
come from an account the server has never seen, or from no account.

## Permissions

New permissions in `backend/learnlite_api/admin_security.py`:

| Permission | Read only | SUPER_ADMIN | ADMIN | CONTENT_MANAGER | MODERATOR | ANALYST |
|---|---|---|---|---|---|---|
| `learners.manage` | no | yes | yes | no | no | no |
| `incidents.view` | yes | yes | yes | no | yes | no |
| `incidents.manage` | no | yes | yes | no | yes | no |
| `notifications.send` | no | yes | yes | yes | no | no |

Learner sign-in records and refused requests are shown in the existing
Security Center (`security.view`: SUPER_ADMIN and ADMIN).

The defaults are granted once to servers seeded before these permissions
existed. A Super Admin can remove them afterwards, and a restart does not
add them back.

## Phone storage

All in SharedPreferences, one key per account, so accounts on a shared phone
never see each other's entries.

| Key | Step | Purpose |
|---|---|---|
| `server_notifications:<uid>` | 5 | Copy of the account's current announcements, with read marks made offline; sent to the server at the next fetch |
| `pending_security_reports:<uid>` | 6 | Reports written offline (with the `client_report_id` made on the phone), sent when the server is reachable; removed once accepted, or dropped if the server refuses them as invalid (400, 409, 422) |
| `privacy_notice_accepted:<uid>` | 8 | Notice version and time accepted. A new `privacyNoticeVersion` asks again |

## Routes using these tables (step 2)

| Route | Who | What |
|---|---|---|
| `POST /auth/sign-in-events` `{kind}` | Any verified, active account | Records a sign-in or sign-out with the token's `auth_time` |
| `GET /admin/learner-accounts?status=&q=` | `learners.view` | Lists learner accounts |
| `POST /admin/learner-accounts/{uid}/deactivate` `{reason, expected_version}` | `learners.manage` | Refuses the account on the server at once, then disables the Firebase account and revokes its refresh tokens |
| `POST /admin/learner-accounts/{uid}/reactivate` `{reason, expected_version}` | `learners.manage` | Enables the Firebase account first; changes nothing if that fails |

## Routes for in-app notifications (step 5)

No push messages. The learner app asks for announcements when Home opens
and keeps the answer on the phone for offline reading.

| Route | Who | What |
|---|---|---|
| `POST /admin/notifications` `{client_request_id, title, body, target_uid?, expires_in_days}` | `notifications.send`; a `target_uid` also needs `learners.view` | Stores the announcement and audits it (`notification.send`: sender, title, audience, expiry). The same `client_request_id` from the same administrator returns the stored announcement (`duplicate: true`) instead of a second one; different text with a used ID is refused (409). A target must be an active learner this server knows, never an administrator |
| `GET /admin/notifications` | `notifications.send` | The last 200 announcements with delivered and read counts |
| `POST /admin/notifications/{id}/withdraw` | `notifications.send` | Hides it from learners at their next fetch; audited (`notification.withdraw`); kept for the record |
| `GET /notifications` | Any verified, active account | The account's announcements (for everyone or for this uid; not withdrawn, not expired; at most 50). Records a delivery per learner. The uid comes only from the token |
| `POST /notifications/{id}/read` | Any verified, active account | Marks the account's own delivery read, once. 404 for an announcement not delivered to this account |

Refused sends (role, target, duplicate text) are audited with outcome
`denied` or `failure`. Both learner routes are in `BRIDGE_PATHS`, so they
work in bridge mode too.

## Routes for security reports and activity review (step 6)

| Route | Who | What |
|---|---|---|
| `POST /security-reports` `{client_report_id, category, description}` | Any verified, active account | Stores a report with the token's account as reporter. The same ID again returns the stored report (`duplicate: true`); different text with a used ID is refused (409). At most `REPORTS_PER_DAY_MAX` (5) per learner in 24 hours (429) |
| `GET /security-reports` | Any verified, active account | The account's own reports: category, status and dates only (no description back, no administrator notes) |
| `GET /admin/security-reports?status=` | `incidents.view` | All reports, open first. Reporter uid and email only with `learners.view` as well |
| `POST /admin/security-reports/{id}` `{status, resolution_note?, expected_version}` | `incidents.manage` | Moves a report between `open`, `reviewing` and `closed`; closing needs a note; a stale version is refused (409). Audited as `incident.update` (status before and after, category); refusals audited as `denied` |
| `GET /admin/security/learner-activity` | `security.view` | Counts for the last 24 hours, the last 100 sign-in events and refused requests, and suspicious-activity flags (`suspicious_flags`) |

Refused requests are written to `learner_security_events` by
`RefusalRecorder`, an ASGI middleware that looks at the response status
after the route has run: 429 is `rate_limited`, 403 for a signed-in
account is `forbidden` (a deactivated account's 403 is already recorded as
`deactivated_account`). The account is read only from the claims the server
verified. `/security-reports` is in `BRIDGE_PATHS`.

Every route that takes a Firebase sign-in checks `learner_accounts.status`
first (`LearnerSecurity.ensure_active`). This covers learner routes,
`/auth/role` and admin routes. When the status cannot be read the request
is refused with 503.

## Tests

`backend/tests/test_learner_security_schema.py`,
`backend/tests/test_learner_accounts.py`,
`backend/tests/test_notifications.py` (step 5: who may send to whom,
duplicates, isolation between learners, withdrawal, expiry, audit,
deactivated learners) and `backend/tests/test_security_reports.py` (step 6:
reporter from the token only, duplicates, isolation, roles, closing with a
note, no deletion, refused requests recorded, flags):

- incomplete, duplicate and invalid rows are refused
- event records cannot be changed or deleted early
- running the setup again keeps data
- the permission mapping, including servers seeded before it existed
