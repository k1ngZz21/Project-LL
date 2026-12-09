# LearnLite — System Map

A plain-language guide to what this project is, how it is built, and what
state each part is in. Written on 2026-12-01 from branch
`fix/tester-priority-1` (commit `28759ec`).

> **Note for branch `feat/hybrid-tutor` (2026-12-05):** this branch has no
> `/learner/backup` route and no `progress_backup_sync.dart`. Progress is
> backed up to Cloud Firestore instead (`learner_backups/{uid}`, D2 revised in
> MASTER_ROADMAP.md), and the privacy wording in the app and README was
> corrected. The rows marked "Updated 2026-12-05" below reflect this branch.

**How this was made.** I read the source code, configuration and project
documents, and I ran the automated tests. I did not change any project file
except creating this one. I did not run the app on a phone, emulator or
browser, and I did not contact Firebase, Vercel or Cloudflare. Where a
statement comes from the team's own documents rather than from code or a test
I ran, it says so.

**Status labels used below**

| Label | Meaning |
|---|---|
| **Working** | The code exists and automated tests for it passed in my run on 2026-12-01. This is code-level proof only, not proof on a real phone. |
| **Broken** | Code exists but does not do what it should, with evidence. |
| **Incomplete** | Part of the feature is missing (for example no content or data for it). |
| **Not tested** | Code exists but I found no automated test I could run for it, or it needs a device, account or server I did not have. |

---

## 1. What LearnLite is (purpose)

LearnLite is a learning app for the **Subanen language and culture**. A
learner signs in (or uses guest mode), works through lessons made from the
project's vocabulary workbooks, takes quizzes, practises with flashcards,
looks words up in a dictionary, and earns XP, streaks, badges and
certificates. Almost everything works **without internet**, because the
lessons and the learner's progress are stored on the phone.

An optional **AI Tutor** answers study questions. It does not use a cloud AI
service: it talks to a small AI model (`qwen2.5:3b` through Ollama) running on
a **classroom computer** on the same Wi-Fi.

Teachers and administrators use a separate **admin website** to edit lessons
and the dictionary, upload audio and pictures, review words, see learner
reports and manage admin accounts.

Important content fact: all 169 Subanen vocabulary entries bundled in the app
are marked **"Pending review"** (checked in
`mobile/assets/vocabulary/learnlite_subanen_vocabulary.json`, column "Status").
No recorded pronunciation audio is bundled.

---

## 2. Tech stack

| Layer | Technology | Where |
|---|---|---|
| App (phone and web) | Flutter 3.47.1, Dart SDK ^3.13.1 | `mobile/` |
| Learner data on the phone | SQLite (`sqflite`), file `learnlite.db`, schema version 3 | `mobile/lib/core/learning_database.dart` |
| Learner data in a browser | SQLite compiled to WebAssembly (`sqflite_common_ffi_web`, `sqlite3.wasm`, `sqflite_sw.js`) | `mobile/lib/entry/web_entry.dart`, `mobile/web/` |
| Sign-in | Firebase Authentication, email + password, project `learnlite-f1dd5` | `mobile/lib/core/auth/firebase_auth_core.dart`, `firebase.json` |
| Cloud database | Firestore `learner_backups/{uid}`: each account's profile and progress backup, owner-only; everything else denied | `firestore.rules`, `mobile/lib/core/learner_cloud_store.dart`, `mobile/lib/core/learner_backup.dart` |
| Classroom server | Python FastAPI app run with uvicorn, its own SQLite file | `backend/learnlite_api/` |
| AI model | Ollama with `qwen2.5:3b`, on the classroom computer | `backend/learnlite_api/main.py` (settings `OLLAMA_*`) |
| Web hosting options | Firebase Hosting, Vercel, Cloudflare Workers | `firebase.json`, `backend/vercel.json`, `wrangler.jsonc`, `cloudflare/worker.js` |
| Android build | Gradle (Kotlin DSL), app ID `com.innobytes.learnlite` | `mobile/android/app/build.gradle.kts` |

---

## 3. Folder structure

| Path | What is in it |
|---|---|
| `mobile/` | The Flutter app (both the learner app and the admin website). |
| `mobile/lib/main.dart` | Starting point. Picks the interface by platform. |
| `mobile/lib/entry/` | Chooses learner or admin interface (web: `/admin` → admin, anything else → learner). |
| `mobile/lib/app/` | Theme, colours, bottom navigation (`app_navigation.dart`), startup screen logic. |
| `mobile/lib/core/` | The phone database, workbook-to-lesson generator, content sync, progress backup, PDF makers, helpers. |
| `mobile/lib/features/` | Learner screens, one folder per area: `auth`, `modules`, `content`, `dashboard`, `profile`, `rewards`, `settings`, `tutor`. |
| `mobile/lib/admin/` | The admin website: API client, session storage, "glassy" theme, pages. |
| `mobile/lib/widgets/` | Shared buttons, cards, loaders, the drawn avatar, etc. |
| `mobile/assets/vocabulary/` | The bundled workbook data (3 JSON files exported from the Excel workbooks). |
| `mobile/test/`, `mobile/integration_test/` | App tests (unit/widget) and on-device account tests. |
| `mobile/tool/` | Scripts: verify, build classroom APK, create signing key, deploy to Firebase, Cloudflare build, workbook audit. |
| `mobile/android/`, `mobile/ios/`, `mobile/web/` | Platform projects. iOS is not set up for Firebase (see §12). |
| `backend/learnlite_api/` | The classroom server: `main.py` (routes, Tutor, sync), `admin_security.py` (roles, sessions, audit log), `progress_backup.py` (backup merge rules). |
| `backend/tests/` | 15 server test files. |
| `backend/public/` | A **prebuilt** copy of the Flutter web app, committed so Vercel and Cloudflare can serve it without building. |
| `backend/*.py`, `backend/start_admin_server.ps1` | Admin provisioning tools and the server start script. |
| `cloudflare/worker.js`, `wrangler.jsonc` | Cloudflare Worker that forwards the web app's API calls to the FastAPI server. |
| `docs/` | Deployment guide, test reports, device checklist, audio recording inventory, screenshots. |
| Root `.md` files | `README.md`, `MASTER_ROADMAP.md`, `PHASE_PROGRESS.md`, `SYSTEM_AUDIT.md`, `IMPLEMENTATION_NOTES.md`, `OWNER_ACTIONS.md`. |
| Root `.xlsx` files | The source vocabulary workbooks. |
| `release/` | Built APKs (not tracked by git; `*.apk` is in `.gitignore`). |
| `.agents/`, `.claude/` | AI-assistant skill files (Firebase guides). Not part of the app. |
| `.github/` | Only `modernize/java-upgrade/hooks` scripts. **No CI workflow** — tests run only when someone runs them by hand. |

---

## 4. Screens and features

### 4.1 Learner app (Android, and web at `/`)

Bottom navigation has 5 tabs (`mobile/lib/app/app_navigation.dart`): **Home,
Lessons, Quiz, Progress, Profile**. An **AI Tutor** button sits in the top bar
on every tab.

| Screen / feature | What it does | Status | Evidence |
|---|---|---|---|
| Startup screen | Shows one message while the database opens, vocabulary is checked, lessons are prepared and Firebase starts. "Try again" if a step fails. | Working | `mobile/lib/app/startup_app.dart`; `test/startup_test.dart` |
| Login | Email + password sign-in, password reset, "Continue with downloaded lessons" (guest). | Working (code-level) | `features/auth/login_screen.dart`; `test/widget_test.dart`. Live Firebase sign-in with the new app ID is **not tested** (OWNER_ACTIONS.md §2 "Still to do"). |
| Registration | Name, username, email, password, learning preference, agree to Terms. | Working (code-level) | `features/auth/registration_screen.dart`. Device run against the Firebase **emulator** passed 7/7 per `PHASE_PROGRESS.md` Phase 2; I did not rerun `integration_test/auth_flow_test.dart` (needs an emulator). |
| Terms and Conditions text | Shows a short "how we handle data" note instead of real terms. | **Incomplete** | No approved legal text (OWNER_ACTIONS.md §8). The note was corrected on 2026-12-05 for the Firestore backup (§9 risk R4). |
| Email verification gate | Unverified accounts see only the verification screen. | Working (code-level) | `features/auth/auth_gate.dart`, `email_verification_screen.dart` |
| Guest (offline) mode | Learn without an account; progress kept separately on the device. | Working | `test/offline_learning_test.dart` |
| Avatar creation / editor | Drawn avatar (no photos): gender, skin, hair, outfit, woven band, beads, background. Required before first use. | Working | `features/auth/avatar_creation_screen.dart`, `widgets/subanen_avatar.dart`; `test/avatar_design_test.dart`, `test/avatar_editor_test.dart`. Phone responsiveness recheck still open (PHASE_PROGRESS.md "Outstanding"). |
| Home (dashboard) | Greeting, XP, level, streak, daily card, "Continue learning". | Working | `features/dashboard/dashboard_screen.dart`; `test/continue_learning_test.dart`, `test/daily_engagement_card_test.dart`, `test/dashboard_message_test.dart` |
| Lessons (modules list) | 5 workbook modules (19 lessons), plus shortcuts to Dictionary and Offline downloads. | Working | `features/modules/modules_screen.dart`, `core/workbook_modules.dart`; `test/workbook_modules_test.dart` |
| Lesson screen | Word cards from the workbook, previous/next, resume, quiz with review and score. | Working | `features/modules/lesson_screen.dart`; `test/learning_database_test.dart` |
| Lesson audio | Plays audio attached to a lesson (from the server sync, stored on the phone). | **Incomplete** | Code: `lesson_screen.dart:110-135`. No recordings exist (`mobile/assets/` has no audio files; `docs/AUDIO_RECORDING_INVENTORY.csv` lists 251 entries needing recordings). Playback itself not tested by me. |
| Quiz tab / Practice | Flashcards and a two-direction vocabulary quiz, with filters. | Working | `features/content/vocabulary_practice_screen.dart`; `test/vocabulary_practice_screen_test.dart` |
| Dictionary | Offline search of all entries, verified first, each badged "Verified" / "Pending review"; recent searches; optional audio. | Working (search); audio **Incomplete** | `features/content/dictionary_screen.dart`; `test/dictionary_screen_test.dart` |
| Offline vocabulary reference | Full workbook word list. | Working | `features/content/local_vocabulary_screen.dart`; `test/local_vocabulary_screen_test.dart`, `test/local_vocabulary_test.dart` |
| Offline downloads | Save modules for offline use and make the "Subanen word list (PDF)" on the phone. | Working | `features/content/offline_content_screen.dart`, `core/vocabulary_pdf.dart`; `test/vocabulary_pdf_test.dart`, `test/offline_content_store_test.dart` |
| Classroom server sync | Downloads new/edited lessons, dictionary entries and media from the classroom server (auto every 30 min when signed in, or "Sync now"). All-or-nothing per sync. | Working (code-level) | `core/server_content_sync.dart`; `test/server_content_sync_test.dart`, `backend/tests/test_content_sync.py`. Not tried against a real server by me. |
| Progress reports to server | After each sync, sends a summary (lessons done, best scores, most-missed words) to the server. | Working (code-level) | `core/server_content_sync.dart`; `backend/tests/test_learner_reports.py`. Learners cannot delete their report yet (PHASE_PROGRESS.md Phase 12 "Open"). |
| Progress backup / restore | Copies a verified learner's progress and avatar to the classroom server and restores it after reinstall or on another phone. | Working (code-level) | `core/progress_backup_sync.dart`, `core/progress_backup_store.dart`, `backend/learnlite_api/progress_backup.py`; `test/progress_backup_test.dart`, `backend/tests/test_learner_backup.py`. Newest feature (commits `ab65751`, `b49b5c0`); no device check recorded. |
| Progress tab | XP, level ring, streak, quiz history, per-module progress. | Working | `features/dashboard/progress_screen.dart`; `test/learner_activity_test.dart` |
| Badges & Certificates | Daily quest, weekly chest, badges, PDF certificates (download / share). | Working | `features/rewards/rewards_screen.dart`; `test/certificate_export_test.dart` |
| Profile | Avatar, nickname, link to Settings, sign out. | Working (code-level) | `features/profile/avatar_screen.dart` |
| Settings | Change password, offline storage info, manage offline content, "Open admin dashboard" for admins, sign out. | Working (change password, sign out); rest not tested | `features/settings/settings_screen.dart`; `test/widget_test.dart` "settings changes password after validating all fields", "signing out from Settings closes the Settings page" passed. |
| AI Tutor home | Learning Room, Ask Your Tutor, Practice Mode, learner level, what to study next. | Working (code-level), with one **flaky** test | `features/tutor/tutor_home_screen.dart`; `test/tutor_learning_screens_test.dart`. `test/tutor_learning_service_test.dart` "lessons come with their workbook words and start fresh" failed in the full run but passed alone (§11). |
| Ask Your Tutor (chat) | Sends question + matching workbook words to the classroom server; streams the reply; can stop. | Working (code-level); **live AI not tested** | `features/tutor/tutor_screen.dart`, `tutor_gateway.dart`; `test/tutor_screen_test.dart`, `test/tutor_gateway*_test.dart`, `backend/tests/test_ai_chat.py`. The live-reply test was **skipped** in my run: "Ollama is not running on localhost:11434". On a physical phone over Wi-Fi: BLOCKED (PHASE_PROGRESS.md "Outstanding"). |
| Learning Room | Step-by-step teaching of one workbook lesson, saves position. | Working (code-level) | `features/tutor/learning_room_screen.dart`, `tutor_state.dart`; `test/tutor_learning_screens_test.dart` |
| Practice Mode | Quizzes from a lesson's words, checked by the app (not the AI), works offline. | Working | `features/tutor/practice_mode_screen.dart`, `learning_engine.dart`; `test/learning_engine_test.dart` |
| Role routing after sign-in | Asks the server `GET /auth/role`; admins go to the admin dashboard, everyone else to the learner app; server unreachable → learner app. | Working (code-level) | `features/auth/role_router.dart`; `test/admin/shared_login_test.dart`, `backend/tests/test_shared_login.py`. "Not yet run on a phone with a real admin account" (PHASE_PROGRESS.md Release audit). |

### 4.2 Admin website (web at `/admin`, or from the phone for admin accounts)

Pages (`mobile/lib/admin/screens/admin_shell.dart`, line 17): **Dashboard,
Modules, Dictionary, Learners, Security, Settings**, plus a command palette
(Ctrl+K).

| Page / feature | What it does | Status | Evidence |
|---|---|---|---|
| Admin login + session | Firebase sign-in, then the server starts an admin session (`POST /admin/sessions`). | Working (code-level) | `admin/screens/login_screen.dart`, `admin/data/session_vault.dart`; `test/admin/admin_console_test.dart`, `backend/tests/test_admin_access.py`. "Not signed in through a browser in this audit" (PHASE_PROGRESS.md Release audit). |
| Dashboard | Counts and learner activity. | Working (code-level) | `admin/screens/dashboard_page.dart`; `test/admin/admin_console_test.dart` |
| Modules | Create, edit, publish/unpublish, delete modules and lessons; lesson preview; attach audio/picture. | Working (code-level) | `modules_page.dart`, `lesson_preview.dart`, `media_field.dart`; admin tests |
| Dictionary + review queue | Add/edit/hide entries; "Review N pending" queue to mark words verified. | Working (code-level) | `dictionary_page.dart`, `review_queue.dart`; admin tests |
| File upload | Audio (.mp3 .wav .m4a .ogg), images (.png .jpg .jpeg .webp), PDF; max 25 MB. | Working (code-level) | `backend/learnlite_api/main.py:36-50`; `media_field.dart`; `backend/tests/test_content_sync.py` |
| Learners | Class summary, module completion, most-missed words, learner detail. | Working (code-level) | `learners_page.dart`; `backend/tests/test_learner_reports.py` |
| Security Center | Admin accounts, roles and permissions, sessions (revoke), audit log with integrity check, security settings. | Working (code-level) | `security_page.dart`, `backend/learnlite_api/admin_security.py`; `backend/tests/test_admin_access.py` |
| Admin provisioning (command line) | `provision_admin.py status/grant`; refuses unverified, disabled or missing accounts. | Working (code-level) | `backend/provision_admin.py`; `backend/tests/test_provision_admin.py`. The two real Admin accounts are not yet created (PHASE_PROGRESS.md: BLOCKED, owner). |
| `set_admin_claim.py` | Older tool that sets a Firebase custom claim. | Not tested | `backend/set_admin_claim.py` (84 lines). No test found. Unclear if still used — see Questions. |

**Admin roles** (`backend/learnlite_api/admin_security.py:87-117`):
SUPER_ADMIN (everything), ADMIN (everything except changing roles and
security settings), CONTENT_MANAGER (edit and publish content, upload),
MODERATOR (verify/hide dictionary entries), ANALYST (read-only, includes
learner reports). Super Admins come from the `FIREBASE_ADMIN_UIDS` setting.
Nobody becomes an admin by registering.

### 4.3 Classroom server routes

By default the server only serves "bridge" routes
(`backend/learnlite_api/main.py`, `BRIDGE_PATHS` near line 3435):
`/`, `/health`, `/auth/role`, `/ai/status`, `/ai/prepare`, `/ai/chat`,
`/ai/chat/stream`, `/content/sync`, `/content/progress` (only with
`LEARNLITE_PROGRESS_REPORTS=true`), `/content/resources/{id}`. (Updated
2026-12-05 for `feat/hybrid-tutor`; there is no `/learner/backup` here.)
With `LEARNLITE_ADMIN_ROUTES=true` it also serves `/admin/*`.
About 30 older "legacy" routes (including a server-side password login) stay
in the code but are removed unless `LEARNLITE_LEGACY_ROUTES=true`.

---

## 5. User flow (simple version)

1. **Open the app.** Startup screen: open the phone database → load bundled
   vocabulary (only if it changed) → build workbook lessons → start Firebase.
   If Firebase fails, the app still opens for offline learning.
2. **Choose:** sign in, create an account, or "Continue with downloaded
   lessons" (guest).
3. **New account:** register → Firebase sends a verification email → the
   learner must click the link → then continues.
4. **First sign-in on this phone:** the app tries to restore a backup from the
   classroom server. If none (or the server is unreachable), the learner
   creates an avatar.
5. **Role check:** the app asks the server whether this account is an admin.
   Admin → admin dashboard. Learner, or server unreachable → learner app.
6. **Learning:** Home → Lessons → open a lesson → word cards → quiz → XP and
   streak update. Quiz tab, Dictionary, Progress and Badges work offline.
7. **When on the classroom Wi-Fi:** the app syncs new content, sends a
   progress report and backs up progress in the background. The AI Tutor
   works only here.
8. **Sign out:** progress stays on the phone under that account. Each account
   and the guest profile have separate progress.

---

## 6. Where data and audio are stored

| Data | Where | Evidence |
|---|---|---|
| Accounts (email, password, display name) | Firebase Authentication (Google cloud), project `learnlite-f1dd5` | `firebase.json`, `.firebaserc` |
| Learner profile, XP, lessons done, quiz results, word progress, search history, history log | Phone: SQLite `learnlite.db` in the app's databases folder (16 tables) | `mobile/lib/core/learning_database.dart:45-290` |
| Lessons, quizzes, vocabulary | Phone SQLite. Bundled workbook JSON is imported on first launch; server content arrives by sync | `core/workbook_modules.dart`, `core/server_content_sync.dart` |
| **Audio, pictures and PDFs on the phone** | Stored **inside the SQLite database** as BLOBs in table `local_resources` (ids `server-<id>`). Lesson URLs are rewritten to `local://resource/server-<id>` so they play offline | `learning_database.dart:257-268`, `:1115-1180` |
| Saved offline packs and the word-list PDF | Phone SQLite table `content_packs` (PDF bytes base64 in `media_json`) | `features/auth/auth_gateway.dart:897-948` |
| Older cached data | `SharedPreferences` (migrated into SQLite at startup) | `core/offline_content_store.dart` |
| Learner data in a browser (web learner app) | Browser storage via SQLite-in-WebAssembly; clearing site data deletes it | `entry/web_entry.dart`; `docs/DEPLOYMENT.md` "Vercel" |
| Admin session secret (web) | Browser `localStorage` via `SharedPreferences` | `mobile/lib/admin/data/session_vault.dart:84-101` |
| Server data (published content, admin accounts, sessions, audit log, learner reports, learner backups) | Server SQLite file, default `backend/data/learnlite.sqlite3`; path from `LEARNLITE_DB_PATH` | `backend/learnlite_api/main.py:57` |
| **Uploaded audio/images/PDFs on the server** | Files on disk, default `backend/data/resources/`; path from `LEARNLITE_RESOURCE_DIR` | `main.py:62`, upload route near `main.py:3357` |
| On Vercel | `/tmp` — temporary and per instance; data can be lost | `docs/DEPLOYMENT.md` "Limits on Vercel" |
| Firestore | Learner backups only (`learner_backups/{uid}`); all other access denied | `firestore.rules` |
| Bundled audio | **None.** `mobile/assets/` contains only images, an animation and 3 vocabulary JSON files | file listing of `mobile/assets/` |

---

## 7. Offline behaviour

- **Works fully offline (after install):** lessons, word cards, quizzes,
  flashcards, practice, dictionary search, vocabulary list, word-list PDF,
  progress, badges, certificates, avatar, Learning Room steps and Practice
  Mode. Source: `docs/DEPLOYMENT.md` §3 and code paths reading only SQLite.
  The team recorded an airplane-mode run on an emulator (PHASE_PROGRESS.md
  Phase 2, check 7).
- **Guest mode** needs no internet at any time.
- **Needs internet once:** registration, the verification email, and the
  first sign-in (Firebase). A signed-in session survives restarts offline.
- **Needs the classroom server (same Wi-Fi):** AI Tutor chat, content sync,
  progress reports, progress backup, and admin role detection. If the server
  is not reachable these fail quietly and the learner app keeps working.
  Timeouts: sync 30 s, backup 12 s, role check 6 s, Tutor 100 s
  (`core/server_content_sync.dart:65`, `core/progress_backup_sync.dart:62`,
  `core/auth/account_role.dart:87`, `features/tutor/tutor_gateway.dart:128`).
- **Server address is fixed when the APK is built** (`LEARNLITE_API_BASE_URL`).
  If the classroom computer's IP changes, the APK must be rebuilt.
- **Admin website** needs Firebase and the server; it does not work offline.

---

## 8. Libraries

**App** (`mobile/pubspec.yaml`): `firebase_core`, `firebase_auth` (sign-in),
`sqflite`, `sqflite_common_ffi_web` (database on phone / in browser), `http`
(server calls), `audioplayers` (audio), `pdf`, `printing` (PDFs, print/share),
`shared_preferences` (small settings), `uuid`, `path`, `web`, `lottie`
(loading animation), `cupertino_icons`. Dev: `flutter_test`,
`integration_test`, `flutter_lints`, `sqflite_common_ffi`.

**Server** (`backend/requirements.txt`): `fastapi`, `uvicorn[standard]`,
`firebase-admin`, `httpx`, `python-multipart`. Token checks without a
service account use `google.auth` (comes with `firebase-admin`).
`backend/pyproject.toml` requires Python `>=3.14,<3.15`.

**Outside services:** Firebase Authentication (Google), Ollama (local),
Google's public signing keys (to verify tokens), and optionally Firebase
Hosting, Vercel, Cloudflare. The Vercel web build loads CanvasKit from
Google's CDN (`docs/DEPLOYMENT.md` "Vercel").

---

## 9. Permissions

| Platform | Permission | Evidence |
|---|---|---|
| Android (release) | `INTERNET` only. No camera, microphone, location, storage or notification permissions. | `mobile/android/app/src/main/AndroidManifest.xml` |
| Android (debug) | `INTERNET` and `usesCleartextTraffic="true"` (debug only) | `mobile/android/app/src/debug/AndroidManifest.xml` |
| iOS | No usage-description keys in `Info.plist`. | `mobile/ios/Runner/Info.plist` |
| Web | Security headers: `nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`. No Content-Security-Policy. | `mobile/web/_headers`, `firebase.json`, `backend/vercel.json` |
| Server | Firebase ID token required on every non-public route; email must be verified; admin routes also need a server session and a named permission. | `backend/learnlite_api/main.py:548-570`, `admin_security.py` |

---

## 10. Security risks

No secret values are printed here. Firebase web/Android configuration values
are in `mobile/lib/firebase_options.dart` and
`mobile/android/app/google-services.json` (public by design for Firebase,
but see R6).

| # | Risk | Why it matters | Evidence |
|---|---|---|---|
| R1 | **Sign-in tokens over plain HTTP on classroom Wi-Fi** when the APK is built with `LEARNLITE_ALLOW_LAN_HTTP=true` (the classroom build script does this). | Anyone on the same Wi-Fi can capture a learner's token (valid up to 1 hour). | `mobile/tool/build_classroom_apk.ps1:76-77`; README "Set up the AI Tutor" |
| R2 | **Revoked tokens are accepted** until they expire, unless a service-account file is set. | A disabled account or signed-out device can still call the server for up to 1 hour. | `main.py:516-545`; OWNER_ACTIONS.md §7 says it is not active |
| R3 | **Admin session secret in browser localStorage.** | Any script injection on the admin site could read it. It still needs a valid Firebase token for the same account. No Content-Security-Policy header is set (see §9). | `admin/data/session_vault.dart:84-101`; `admin/learnlite/learnlite_api.dart:62-63` |
| R4 | **Privacy text was wrong.** **Updated 2026-12-05 (`feat/hybrid-tutor`): fixed.** The Terms note, the Offline Content note and README now say progress is backed up to the account's own Firestore backup (D2 revised); progress reports are off. The privacy notice itself is still a draft awaiting the owner/DPO. | — | `features/auth/registration_screen.dart`; `features/content/offline_content_screen.dart`; README "Data and privacy"; `core/learner_cloud_store.dart` |
| R5 | Learners cannot delete their server report or backup. | Privacy requests cannot be honoured from the app. | PHASE_PROGRESS.md Phase 12 "Open" |
| R6 | Firebase API key restriction not confirmed. | An unrestricted key can be used by other apps against the project's Auth quota. | OWNER_ACTIONS.md §3 (owner action; I could not check the Google Cloud console) |
| R7 | **Vercel deployment stores data in `/tmp`.** | Admin accounts, sessions, audit log, reports and backups can disappear; rate limits are per instance. | `docs/DEPLOYMENT.md` "Limits on Vercel"; `main.py:1855-1893` |
| R8 | Per-device rate limit uses `request.client.host`; there is no proxy-header handling in the server code. | Behind Vercel/Cloudflare, many learners may share one address bucket (60/min), or limits may not work as intended. **Not verified** — I did not run behind a proxy. | `main.py` `address_limit`; no `proxy_headers`/`X-Forwarded` handling found in `backend/` |
| R9 | Legacy routes (server-side password login and ~30 others) are still in the code. | Safe while `LEARNLITE_LEGACY_ROUTES` is false; dangerous if someone turns it on. | `main.py:2008-2470`, `:3423-3465` |
| R10 | Release build silently falls back to the **debug signing key** if `key.properties` is missing (prints a warning). | A debug-signed APK can be shipped by mistake and cannot be updated later by the real key. | `mobile/android/app/build.gradle.kts:55-77` |
| R11 | Old UI dump files with a partial username remain in **git history**. | History is public if the repo is public. | SYSTEM_AUDIT.md S2 |
| R12 | Server binds to `0.0.0.0:8000` by default. | Reachable from every network the PC joins (for example public Wi-Fi) unless the firewall rule is limited to the local subnet. | `backend/start_admin_server.ps1:20,70`; README "Windows Firewall" |
| R13 | Uploaded files are checked by file extension and size only, not by content. (Files are saved under a random UUID name, so the original name cannot pick the folder.) | A wrongly named file is stored and served with the type its extension claims. Only admins with `resources.upload` can upload. | `main.py:40-50`, `_store_resource` at `main.py:3373-3398` |

Good controls already in place (from code): Firestore owner-only backups, deny-all elsewhere; strict CORS
without credentials; 1 MB request limit (25 MB for uploads); per-learner Tutor
rate limit (12/min) and queue (2 running, 8 waiting); generic 500 errors with
no stack traces; verified email required; admin audit log with hash chain;
Ollama kept on `127.0.0.1`.

---

## 11. How to run, test and build

All commands are from the project's own documents and scripts; the test
commands are the ones I ran.

**App — run on a phone/emulator**
```powershell
cd mobile
flutter pub get
flutter run
```

**App — tests (recommended, works around OneDrive locks; copies to %TEMP%)**
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\verify.ps1          # pub get, analyze, tests
powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\verify.ps1 -Build   # also a debug APK
```

**App — release APK** (needs the signing key in `%USERPROFILE%\.learnlite-signing\`)
```powershell
cd mobile
flutter build apk --release --split-per-abi
```

**Classroom APK** (finds the PC's Wi-Fi IP, checks the server, builds)
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\build_classroom_apk.ps1
```

**Classroom server**
```powershell
cd backend
py -3 -m venv .venv
.venv\Scripts\python -m pip install -r requirements.txt
powershell -ExecutionPolicy Bypass -File start_admin_server.ps1 -Web   # admin + bridge routes
```
Ollama must be running with `ollama pull qwen2.5:3b` done first. Settings are
environment variables; the full list with placeholders is in
`backend/.env.example`.

**Server tests**
```powershell
cd backend
.venv\Scripts\python -m unittest discover -s tests -v
```

**Admin website (local)**
```powershell
cd mobile
flutter run -d chrome --web-port 5000 --dart-define=LEARNLITE_API_BASE_URL=http://127.0.0.1:8000
```

**Web deploys:** Firebase Hosting `mobile\tool\firebase_deploy.ps1`; Vercel and
Cloudflare serve the committed `backend/public/` (rebuild steps in
`docs/DEPLOYMENT.md`).

### Test results from my run (2026-12-01)

| Check | Result |
|---|---|
| Server tests: `python -m unittest discover -s tests` | **157 ran, OK, 1 skipped** (the live Ollama reply test: "Ollama is not running on localhost:11434"). Took 96.9 s. One deprecation warning from Starlette about `httpx`. |
| App: `mobile\tool\verify.ps1` (pub get, analyze, test) | `flutter pub get` PASSED. `flutter analyze` PASSED. `flutter test` **FAILED (exit 1): 408 passed, 1 failed** ("+408 -1", about 53 minutes). Failing test: `test/tutor_learning_service_test.dart: lessons come with their workbook words and start fresh`. Rerun of that file alone: "All tests passed!" (4/4). So the test is **flaky** under the full run (cause not found; my capture kept only the last 60 lines, so I do not have the original error text). |
| Device tests `integration_test/auth_flow_test.dart` | Not run (no emulator or phone; `adb` is not on this PC's PATH). |
| Android build / web build | Not run (I only ran tests). |
| Ollama on `127.0.0.1:11434` | Did not answer (timed out). |
| Classroom server on `127.0.0.1:8000` | Not running (connection refused). |

---

## 12. Who or what each part depends on

| Part | Depends on |
|---|---|
| Learner app (offline learning) | Only the phone: SQLite and the bundled workbook JSON. |
| Sign-in / registration | Firebase Authentication project `learnlite-f1dd5`; `google-services.json` matching app ID `com.innobytes.learnlite`; internet. |
| Google Play sign-in | Play app-signing SHA fingerprints added to Firebase (not done yet — OWNER_ACTIONS.md §2). |
| AI Tutor | Classroom PC running the FastAPI server **and** Ollama with `qwen2.5:3b`; same Wi-Fi; APK built with the PC's address; Windows firewall rule; verified account. |
| Content sync, reports, backup, admin role check | Classroom server reachable at the build-time address; verified account. |
| Admin website | Firebase sign-in; classroom server with `LEARNLITE_ADMIN_ROUTES=true`; a Super Admin UID set; `CORS_ORIGINS` matching the site address. |
| Hosted web (Vercel) | Vercel project `project-ll`, root `backend`, `LEARNLITE_DB_PATH` and `LEARNLITE_RESOURCE_DIR` set; prebuilt `backend/public/`. |
| Hosted web (Cloudflare) | Workers project `project-ll`; `LEARNLITE_API_ORIGIN` set to an https FastAPI server (empty in `wrangler.jsonc` today, so the API returns 503). |
| Hosted web (Firebase Hosting) | `firebase login`; server must list the hosting origins in `CORS_ORIGINS`. |
| Release signing | Upload keystore + `key.properties` outside the repo (owner must back it up — OWNER_ACTIONS.md §1). |
| Vocabulary correctness | A fluent Subanen speaker to review entries (all pending). |
| Audio | Recordings from a fluent speaker with written permission (none yet). |
| Legal text | Approved Terms and Conditions from the owner or institution (none yet). |
| iOS | Not supported: no `GoogleService-Info.plist`; Firebase iOS options come only from build-time defines (`mobile/lib/firebase_options.dart`). |

---

## 13. Things that disagree with each other

| Topic | One place says | Another place says |
|---|---|---|
| Web learner app | README: "Android only"; "The web build is the admin interface only… a learner who signs in there is told to use the Android app". | `mobile/lib/entry/web_entry.dart` and `docs/DEPLOYMENT.md`: web `/` **is** the learner app with a browser database. |
| Data leaving the phone | **Updated 2026-12-05 (`feat/hybrid-tutor`): resolved.** README and the in-app Terms note now describe the Firestore backup. | Code: Firestore `learner_backups/{uid}`; progress reports (`/content/progress`) off by default. |
| Bridge routes | PHASE_PROGRESS.md (2026-11-21): only `/health` and `/ai/chat`. | Code today: 9 bridge paths (§4.3). Newer docs are correct; older entry is historical. |
| APK app ID in `release/2026-11-28/` | PHASE_PROGRESS.md Release audit: "package `com.example.learnlite`". | OWNER_ACTIONS.md §2: app ID changed to `com.innobytes.learnlite` on 2026-11-28. I did not inspect the APK files, so I cannot tell which ID they have. |
| Test counts | PHASE_PROGRESS.md: 97 / 82 backend tests at different dates. | My run: 157 backend tests. (Tests were added since; not a defect.) |

---

## 14. What I could not read or run

- **Not run:** the app on any phone, emulator or browser; Android, iOS or web
  builds; the device test `integration_test/auth_flow_test.dart`; the live AI
  Tutor (Ollama was not answering); the classroom server against real
  Firebase; Vercel, Cloudflare and Firebase Hosting deployments.
- **Not read in full:** `backend/learnlite_api/main.py` (3,467 lines) and
  `admin_security.py` (1,309 lines) — I read the settings, auth, route list,
  storage and upload parts. Large Flutter files (`learning_database.dart`,
  `auth_gateway.dart`, screens over ~500 lines) were read in parts.
  `IMPLEMENTATION_NOTES.md`, `MASTER_ROADMAP.md`, `docs/EMULATOR_TEST_REPORT.md`,
  `docs/PHASE8_DEVICE_CHECKLIST.md`, `docs/ADMIN_MIGRATION.md` and
  `docs/WORKBOOK_VERIFICATION_REPORT.md` were not read in full.
- **Not readable as text:** `.xlsx` workbooks and the `.docx` guide (I used
  the JSON exports of the workbooks instead); screenshots; the prebuilt
  `backend/public/main.dart.js`; APK files in `release/`.
- **Not checkable from here:** Firebase console settings (API key
  restrictions, email enumeration protection, registered SHA fingerprints),
  Vercel and Cloudflare dashboard settings and environment variables, whether
  the deployed sites are up, whether the signing key is backed up.
- **Not checked:** whether `backend/public/` matches the current source
  exactly (both were last changed in commit `28759ec`, which suggests it was
  rebuilt, but I did not compare the build).
- `.agents/` and `.claude/` skill files were not reviewed (not part of the app).

---

## 15. Questions only our team can answer

1. **Which deployment is "real"?** Classroom PC only, Vercel, Cloudflare,
   Firebase Hosting — or several? Which one should teachers and learners use?
2. Is the **web learner app at `/`** an intended product, or only a demo? (The
   README says Android only.)
3. Who is the **fluent Subanen speaker** who will review the 169 pending
   entries, and when?
4. Who will **record the 251 audio files**, and is written permission in
   place?
5. Who writes or approves the **Terms and Conditions and privacy notice**, and
   should it now mention server backups and progress reports?
6. Should learners be able to **delete their server backup and report**? Who
   handles such requests today?
7. Is it acceptable to use **plain HTTP on the classroom Wi-Fi**, or should we
   set up HTTPS for the classroom server?
8. Will a **Firebase service-account file** be used on the classroom PC (to
   block revoked tokens)? Who keeps it safe?
9. Has the **Firebase API key been restricted** in the Google Cloud console?
10. Is the **release signing key backed up** somewhere safe, and who holds it?
11. Who are the **two Admin accounts** and the Super Admin(s)? Have they been
    provisioned?
12. Is **Google Play publishing** planned? If so, who owns the Play Console
    account?
13. Is **iOS** in scope at all?
14. Is `backend/set_admin_claim.py` still needed, or can it be removed?
15. Which APKs in `release/` were given to testers, and which app ID do they
    have?
16. What is the **classroom PC's** hardware and network (router you control,
    fixed IP)? The Tutor on a real phone is still blocked on this.
17. Is the **Vercel `/tmp` storage** limit known and accepted, or should the
    hosted server use a persistent database?
18. Who is the intended **audience and age group** of learners (this affects
    privacy rules for minors)?
19. Has anyone seen `tutor_learning_service_test.dart` fail before? Should
    the full app test suite (~53 minutes here) run in CI?
