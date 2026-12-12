# LearnLite

LearnLite is an Android app for learning the Subanen language and culture.
Lessons, vocabulary, quizzes and progress work **fully offline** on the phone.
An optional AI Tutor answers study questions using a small local AI model
(`qwen2.5:3b` through Ollama) that runs on a classroom computer on the same
network.

> **About the vocabulary.** Every Subanen entry comes from the project's
> workbooks and is shown with its review status. All entries are currently
> **pending review by a fluent speaker**. LearnLite never generates Subanen
> words, translations or pronunciations, and the Tutor is instructed not to.

## Features

| Area | What it does |
|---|---|
| Lessons | 5 workbook modules (Basic Greetings, Family & Community, Numbers & Counting, Everyday Phrases, Culture & Traditions) with 19 lessons, plus an Offline Study Guide. Each lesson shows its workbook entries as word cards and has a quiz built from those entries. |
| Practice | Flashcards, a vocabulary quiz in both directions (English → Subanen and Subanen → English), filters by workbook module, category and source. |
| Dictionary | Searches all bundled workbook entries offline, verified entries first, each labelled "Verified" or "Pending review". |
| Word list PDF | Offline downloads → "Subanen word list (PDF)": made on the phone from the workbooks, every entry with its review status; opens, prints, saves and shares without internet. |
| Progress | XP, levels, daily streaks, daily quest, weekly chest, badges, quiz history and per-module progress, stored on the device and backed up to the learner's own account (Firestore). |
| Accounts | Firebase email/password sign-in with email verification. An account is required (guest mode was removed on 2026-12-01). |
| Avatar | Build a drawn avatar (female or male; skin tone, hair, outfit colour, woven band, beads, earrings, head cloth, background) in LearnLite's red, gold and black woven style. No photo upload; drawn on the phone, works offline. An inspired design, not official Subanen attire. |
| AI Tutor | Optional. Sends the learner's question, plus any matching workbook entries labelled as unverified, to the classroom computer. |

| Home | Lesson | Word list PDF (offline) | Progress |
|---|---|---|---|
| ![Home](docs/screenshots/03-home.png) | ![Lesson](docs/screenshots/04-lesson-word-cards.png) | ![PDF](docs/screenshots/08-word-list-pdf-offline.png) | ![Progress](docs/screenshots/11-progress.png) |

More in [docs/screenshots](docs/screenshots/).

## Architecture

One Flutter app (`mobile/`) with two interfaces on one Firebase
Authentication. `lib/main.dart` picks the interface by platform: the Android
build is the **student** interface, the web build is the **admin** interface.

```
Phone: Android build (student interface)
 ├─ SQLite (learnlite.db) ── all lessons, vocabulary, progress, quiz results
 ├─ Firebase Authentication ── sign-in
 ├─ Cloud Firestore ── learner_backups/{uid}: each verified account's own progress backup (D2 revised)
 ├─ AI Tutor (optional) ──HTTP──> classroom PC: backend/learnlite_api ──> Ollama qwen2.5:3b
 └─ Content sync (optional) ──HTTP GET /content/sync──> classroom PC: published modules + dictionary

Browser: web build (admin interface)
 ├─ Firebase Authentication ── same project, same accounts, same plugin
 └─ Admin routes ──HTTP /admin/*──> classroom PC: backend/learnlite_api
      (the server decides who is an administrator: FIREBASE_ADMIN_UIDS + its admin registry)
```

| Layer | Technology | Notes |
|---|---|---|
| App | Flutter 3.47 (`mobile/`) | All UI and logic. Android = student interface, web = admin interface. |
| Data | SQLite via `sqflite` | The only learning data store. Bundled workbooks are imported on first launch. |
| Identity | Firebase Authentication, project `learnlite-f1dd5` | Used only for accounts. One integration for both interfaces (`mobile/lib/core/auth/firebase_auth_core.dart`). Android app and the "LearnLite Admin" Web app are both registered in the project. |
| Tutor bridge | `backend/learnlite_api` (FastAPI) | `POST /ai/chat` (Tutor) and `GET /content/sync` (new lessons and dictionary entries). |
| AI model | Ollama, `qwen2.5:3b` | Runs on the classroom PC. |

## Repository layout

| Path | Contents |
|---|---|
| `mobile/lib/app/` | Theme, colours, navigation shell |
| `mobile/lib/core/` | SQLite database, workbook module generator, helpers |
| `mobile/lib/features/` | Student screens by feature (auth, modules, content, dashboard, profile, rewards, settings, tutor) |
| `mobile/lib/admin/` | Admin interface (web): store, API client, glass theme, dashboard, modules, dictionary, security center, settings |
| `mobile/lib/core/auth/` | The shared Firebase Authentication integration |
| `mobile/lib/entry/` | Platform entry points (student on native, admin on web) |
| `mobile/lib/widgets/` | Shared design-system widgets |
| `mobile/assets/vocabulary/` | The bundled workbook data (JSON exports of the Excel workbooks) |
| `mobile/test/` | Unit and widget tests |
| `mobile/integration_test/` | Device tests (account flows against the Firebase Auth emulator) |
| `docs/` | Emulator test report and screenshots |
| `OWNER_ACTIONS.md` | Steps that need the owner's accounts, inbox or phone |
| `mobile/tool/verify.ps1` | Analyze, test and build in a temp copy (see below) |
| `backend/` | The Tutor bridge and its tests |
| `MASTER_ROADMAP.md`, `PHASE_PROGRESS.md`, `SYSTEM_AUDIT.md`, `IMPLEMENTATION_NOTES.md` | Project plan, status, audit findings and developer notes |

## Build and test the app

Requirements: Flutter 3.47 (stable), Android SDK, a device or emulator.

```powershell
cd mobile
flutter pub get
flutter run                       # debug build on a connected device
```

If the project sits in a OneDrive folder, OneDrive locks `mobile/build/`. Use
the verification script, which works in `%TEMP%\learnlite_verify`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\verify.ps1          # pub get, analyze, tests
powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\verify.ps1 -Build   # also builds a debug APK
```

### Release APK

```powershell
cd mobile
flutter build apk --release
```

Release builds are signed with the LearnLite upload key, kept outside the
project in `%USERPROFILE%\.learnlite-signing\` (keystore plus
`key.properties`). On a new machine, restore that folder from your backup, or
create a key once with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\create_release_keystore.ps1
```

The script generates a random password, never prints it, and refuses to
overwrite an existing key. Gradle also accepts a `key.properties` path in
`LEARNLITE_KEY_PROPERTIES` or at `mobile/android/key.properties` (git-ignored).
Without any of them, release builds fall back to the debug key (testing only)
and the build prints a warning. Back the key up: losing it means a published
app can no longer be updated. See [OWNER_ACTIONS.md](OWNER_ACTIONS.md).

### Device tests

Account flows run on an Android emulator against the local Firebase Auth
emulator; see [IMPLEMENTATION_NOTES.md](IMPLEMENTATION_NOTES.md#device-integration-tests)
and the results in [docs/EMULATOR_TEST_REPORT.md](docs/EMULATOR_TEST_REPORT.md).

## Set up the AI Tutor (optional)

The Tutor needs the classroom PC running Ollama and the bridge, and a phone
on the same network. Both also need the Internet from time to time: the PC
checks every request's Firebase sign-in with Google, and the phone renews
its sign-in token about once an hour (docs/DEPLOYMENT.md, "Internet needed
for sign-in checks"). The model itself runs on the PC.

1. **Ollama:** install it and run `ollama pull qwen2.5:3b`. Keep it running.
2. **Bridge:** from `backend/`:

   ```powershell
   py -3 -m venv .venv
   .venv\Scripts\python -m pip install -r requirements.txt
   $env:FIREBASE_ENABLED = "true"
   $env:FIREBASE_PROJECT_ID = "learnlite-f1dd5"
   # Optional, enables revoked-token checks: path to a Firebase service-account JSON.
   # $env:FIREBASE_ADMIN_CREDENTIALS = "C:\secure\learnlite-admin.json"
   .venv\Scripts\python -m uvicorn learnlite_api.main:app --host 0.0.0.0 --port 8000
   ```

   Without a service-account file, the bridge verifies each Firebase ID token
   against Google's public signing keys (signature, project, issuer, expiry,
   verified email); it only skips the revoked-token check. Allow inbound TCP 8000 in Windows Firewall on the
   classroom network only.

   The bridge serves only `GET /health`, `POST /ai/chat`,
   `GET /content/sync` and `GET /content/resources/{id}` (see "Content
   sync" below). Requests over
   1 MB get HTTP 413, and every error is `{"detail": "..."}`. Each learner may
   ask 12 questions a minute, and at most 2 replies run at once (8 can wait);
   both limits can be changed with environment variables (see
   IMPLEMENTATION_NOTES.md). Older routes
   from the original backend (including a server-side password sign-in) stay off
   unless `LEARNLITE_LEGACY_ROUTES=true` is set; the app never needs them, so
   never enable it in a deployment (`LEARNLITE_ADMIN_ROUTES=true` serves the
   admin console without them). The full contract is in
   IMPLEMENTATION_NOTES.md ("Tutor bridge").
3. **App:** build with the PC's address, for example:

   ```powershell
   flutter build apk --debug --dart-define=LEARNLITE_API_BASE_URL=http://192.168.1.20:8000
   ```

   For a phone connected by USB, `adb reverse tcp:8000 tcp:8000` and
   `LEARNLITE_API_BASE_URL=http://127.0.0.1:8000` work without a firewall rule.
   **Release builds require an `https://` address**, unless you opt in to a
   plain-HTTP classroom computer on the local network:

   ```powershell
   flutter build apk --release --dart-define=LEARNLITE_API_BASE_URL=http://192.168.1.20:8000 --dart-define=LEARNLITE_ALLOW_LAN_HTTP=true
   ```

   Or let the script find this computer's current Wi-Fi address, check that
   the server answers, and build the phone APK (arm64):

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\build_classroom_apk.ps1
   # options: -ServerIp 192.168.1.20  -Port 8000  -AllAbis  -SkipHealthCheck
   ```

   If the Tutor says "not configured on this device yet", the APK was built
   without `LEARNLITE_API_BASE_URL`: rebuild with the script. The address is
   fixed at build time, so rebuild when the computer's address changes, or
   reserve it in the router.

   **Windows Firewall:** set the classroom Wi-Fi to *Private* (Settings →
   Network → Wi-Fi → the network → Private), then allow the bridge port only
   from the local network, from an administrator PowerShell:

   ```powershell
   New-NetFirewallRule -DisplayName "LearnLite classroom server (TCP 8000, local subnet)" `
     -Direction Inbound -Action Allow -Protocol TCP -LocalPort 8000 `
     -RemoteAddress LocalSubnet -Profile Private
   ```

   Ollama itself stays on `127.0.0.1:11434`; never open port 11434.

   The opt-in accepts only private IPv4 addresses (10.x, 172.16–31.x,
   192.168.x). On that network the learner's sign-in token is sent
   unencrypted, so use it only on a trusted classroom network. **Do not use
   public or coin-operated Wi-Fi**: such hotspots usually block phone-to-PC
   traffic, and the token would cross a shared network.

### Content sync

Lessons and dictionary entries edited on the classroom server (for example
with the admin interface) reach phones through `GET /content/sync`.
The app uses the same `LEARNLITE_API_BASE_URL` and the same verified sign-in
as the Tutor.

- **Automatic:** when a signed-in learner opens the app, it syncs if the last
  sync was more than 30 minutes ago. If the device is offline, nothing
  happens and no error is shown.
- **Manual:** Downloads > "Classroom server" > **Sync now** shows the last
  sync time and any error.
- Synced content is stored in SQLite and works offline. A module the server
  no longer publishes is unpublished on the phone, not deleted, so learner
  progress is kept. A hidden dictionary entry is hidden on the phone. A
  module that is published again comes back with its progress.
- Lesson audio, lesson pictures and dictionary audio are downloaded too
  (`GET /content/resources/{id}`), so they play offline. Only files used by
  published lessons or active entries are served. A file already on the
  phone with the same size is not downloaded again, and files no longer
  used are deleted from the phone.
- Each sync is one transaction: if any server content is invalid or any file
  fails to download, nothing on the phone changes.
- **Progress reports (D8) are off in this release.** Sync only downloads;
  no learner progress is sent. Learners may be children, and there is no
  privacy notice, guardian consent or learner-side deletion for server data
  yet. Turning reports back on needs both
  `--dart-define=LEARNLITE_PROGRESS_REPORTS=true` in the app build and
  `LEARNLITE_PROGRESS_REPORTS=true` on the server; until then the server does
  not serve `POST /content/progress` (404). The admin Learners page shows only
  reports stored before this change.

## Admin interface (web)

### One sign-in for learners and administrators

Learners and administrators use the same Firebase account system
(`learnlite-f1dd5`, email and password, verified email required) and the
same login screen in the Android app. After sign-in the app asks the
classroom server `GET /auth/role`:

| Account | Goes to |
|---|---|
| Learner (no role on the server) | Learner dashboard |
| Admin, Content Manager, Moderator | Admin dashboard with that role's permissions |
| Analyst | Admin dashboard, read-only (includes `learners.view`) |
| Super Admin (`FIREBASE_ADMIN_UIDS`) | Admin dashboard with every permission |
| Unverified email | Verification screen only, no dashboard |
| Suspended administrator, or server unreachable | Learner dashboard (works offline), no admin access |

The admin dashboard opens only after the server also starts an admin session
(`POST /admin/sessions`); every admin request is checked again on the server.
On the phone, admins can switch with "Learner view" and back from Settings.
The web build is the admin interface only (the learner dashboard needs the
phone's SQLite database); a learner who signs in there is told to use the
Android app and is signed out.

### Adding administrators

Nobody becomes an administrator by registering. To add one (for example the
two Admin accounts):

1. The person creates the account in the LearnLite app (Create account) with
   their own email and password. Firebase sends the verification email; they
   open the link.
2. A Super Admin grants the role, either in the admin console (Security →
   Administrators → Add, with the account's Firebase UID and role **Admin**),
   or on the classroom computer with a service-account file:

   ```powershell
   cd backend
   $env:FIREBASE_ADMIN_CREDENTIALS = "C:\secure\learnlite-admin.json"
   python provision_admin.py status admin@example.org   # exists? emailVerified?
   python provision_admin.py grant  admin@example.org --role ADMIN
   ```

   `provision_admin.py` refuses unverified, disabled and missing accounts and
   cannot grant Super Admin. Admin never includes `roles.manage` or
   `security.configure`.

### Running the admin interface

1. Start the classroom server (Tutor bridge plus `/admin/*` routes; the legacy
   learner routes stay off). Super Admin UIDs come from `-AdminUids`,
   `FIREBASE_ADMIN_UIDS`, or `%LOCALAPPDATA%\learnlite_backend_data\admin_uids.txt`.
   `-Web` allows only the listed web origins (default `http://localhost:5000`):

   ```powershell
   powershell -ExecutionPolicy Bypass -File backend\start_admin_server.ps1 -Web
   ```

2. Run or build the admin:

   ```powershell
   cd mobile
   flutter run -d chrome --web-port 5000 --dart-define=LEARNLITE_API_BASE_URL=http://127.0.0.1:8000
   # or a release build, served locally:
   flutter build web --release --no-web-resources-cdn --dart-define=LEARNLITE_API_BASE_URL=http://127.0.0.1:8000
   py -3 -m http.server 5000 --bind 127.0.0.1 --directory build\web
   ```

   Every address (`/` and `/admin`) opens the same LearnLite sign-in. The
   server then decides where the account goes: an administrator to the admin
   dashboard, a learner to the learner dashboard. There is no separate admin
   sign-in and no role choice on the sign-in screen. The admin runs
   entirely on this computer: no Cloudflare Tunnel or hosted site is involved.
   Port 5000 matters: `-Web` allows only `http://localhost:5000` and
   `http://127.0.0.1:5000`. If the server starts by itself (scheduled task
   from `install_autostart.ps1`), install it with `-Web` so the task allows
   these origins too.

   The Firebase Web app options are built in (`firebase_options.dart`); no
   `--dart-define` is needed for Firebase. If you set `CORS_ORIGINS` yourself
   instead of `-Web`, allow `http://localhost:5000`. Deployment options
   (classroom, Firebase Hosting) are in
   [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).

Admin tests run with the rest: `flutter test` (`test/admin/`). The migration
from the former separate `admin LL` project is logged in
[docs/ADMIN_MIGRATION.md](docs/ADMIN_MIGRATION.md).

Bridge tests (no Firebase needed; the live-reply test runs when Ollama is up):

```powershell
cd backend
.venv\Scripts\python -m unittest discover -s tests -v
```

## Data and privacy

- **Learning progress is saved on the phone** in SQLite: profile, avatar,
  XP, streaks, lessons, quiz results, word progress, history, dictionary
  searches and the Tutor conversation. Signing out does not erase it; each
  account keeps separate progress.
- **Online progress backup** (D2 revised 2026-12-05): once the email is
  verified, the account's profile (email, username, name, nickname, avatar,
  learning preference, XP), lesson progress, quiz results with chosen
  answers, learned/saved words and lesson/quiz history are backed up to
  Cloud Firestore at `learner_backups/{uid}` and merged back on sign-in, so
  they survive a reinstall or a new phone. Only the signed-in owner with a
  verified email can read or write it (`firestore.rules`). Dictionary
  searches and Tutor conversations are not in the backup.
- **Android backup is off** (`allowBackup="false"` and data extraction rules),
  so Android does not copy this data to a cloud backup or to a new phone;
  only the Firestore backup above brings progress back.
- **Firebase Authentication** (Google) holds the account: email address,
  password hash, display name and sign-in times.
- **AI Tutor** (optional): the classroom server receives the learner's
  question, the matching workbook entries and the Firebase sign-in token,
  which identifies the account (user ID and email). It does not receive
  progress records.
- **Content sync** (optional): the phone sends only its sign-in token and
  downloads published lessons and dictionary entries.
- **Delete account:** Settings > Security > Delete account (password and
  internet needed) first deletes the account's Firestore backup (the
  account is kept if that fails), then the Firebase account, and erases that
  account's records from the phone. Other accounts on the phone and the
  lessons stay. Data a classroom server stored earlier (progress reports
  made before this release) must be removed by its administrator.
- Learners read and accept a plain-facts privacy and security notice before
  the learner view opens (Settings > Privacy and security notice). Its legal
  wording is a draft awaiting review:
  [docs/PRIVACY_NOTICE_DRAFT.md](docs/PRIVACY_NOTICE_DRAFT.md).
- **Security reports:** Settings > Report a security problem. Reports are
  queued offline and reviewed by administrators on the console's Incidents
  page, with learner sign-ins, refused requests and suspicious-activity
  flags.
- **Server database backup:** `python backend\backup_db.py backup` (verified
  copy), `restore-test`, `restore`; `backend\install_backup_task.ps1`
  schedules a daily backup.
- Security requirements, evidence and open owner actions:
  [docs/SECURITY_CHECKLIST.md](docs/SECURITY_CHECKLIST.md).

## Limitations

- All workbook vocabulary is pending review by a fluent Subanen speaker.
- No recorded pronunciation audio is bundled yet.
- The Tutor is local-network AI, not on-device AI, and is unavailable without
  the classroom PC. Release builds accept an HTTPS Tutor address, or a
  private-network HTTP address when built with the LAN opt-in above.
- Admin edits made inside the app change a single device's database. Edits made
  on the classroom server reach phones through content sync, and the next sync
  overwrites in-app edits to server-synced modules.
- The learner app is built for Android. The web build serves the admin
  interface at `/admin` and the learner app at other paths, with progress
  stored in that browser only. No iOS build is maintained.
- The application ID is `com.innobytes.learnlite` (changed from
  `com.example.learnlite`). Android builds need the `google-services.json` of
  the matching Firebase Android app registration (OWNER_ACTIONS.md §2).

## Status

See [PHASE_PROGRESS.md](PHASE_PROGRESS.md) for verified status per phase and
[SYSTEM_AUDIT.md](SYSTEM_AUDIT.md) for open findings.
