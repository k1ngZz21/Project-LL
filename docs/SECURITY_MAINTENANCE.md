# LearnLite security maintenance

IT311 PIT stage 8. Covers requirement 14 (maintained against known
weaknesses), 13 (safeguards against common threats), 15 (clear messages
without confidential details) and the evaluation of an HTTPS path for the
classroom server (requirement 9). Written 2026-12-10 on branch
`feat/pit-security`.

## 1. Update process

Run this once a month, and at once when a security advisory names a package
LearnLite uses.

| Step | Command (from the repository root) | What to do with the result |
|---|---|---|
| 1. Server packages: known vulnerabilities | `pip install pip-audit` in a separate virtual environment, then `backend\.venv\Scripts\python -m pip freeze > frozen.txt` and `pip-audit -r frozen.txt --no-deps --disable-pip` | Any finding: update that package in `backend/requirements.txt` range, reinstall, run the backend tests |
| 2. App packages: available updates | `cd mobile` then `flutter pub outdated` | Apply security fixes at once; other minor updates with `flutter pub upgrade`, then the app tests |
| 3. Flutter and Dart | `flutter upgrade` (stable channel) | Rebuild and run all tests |
| 4. Tests | `cd backend` then `python -m pytest`; `cd mobile` then `flutter analyze` and `flutter test` | Do not release with a failing test |
| 5. Windows and Python on the classroom computer | Windows Update; Python from python.org | Restart the server afterwards (`start_admin_server.ps1`) |
| 6. Record | Add a line to the log below | Date, who, what was updated, test result |

Who: the server owner, or a developer the owner names.

### Log

| Date | Who | Result |
|---|---|---|
| 2026-12-10 | Claude Code session (for the owner) | `pip-audit` over the 65 installed server packages: **no known vulnerabilities** (fastapi 0.165.0, starlette 1.10.0, pydantic 2.14.4, uvicorn 0.54.0, firebase_admin 7.8.0, httpx 0.28.1, python-multipart 0.0.34). `flutter pub outdated`: minor updates available for `firebase_auth` 7.0.1 → 7.1.0, `firebase_core` 5.1.0 → 5.2.0, `uuid` 4.6.0 → 4.7.0, `sqflite_common_ffi_web` 1.2.2 → 1.3.2, and transitive packages; none flagged as a security fix. **Not applied** in this session: to be upgraded and retested by the owner (step 2). |
| 2026-12-12 | Claude Code session (for the owner) | `pip-audit -r requirements.txt` and `pip-audit` over the installed server environment: **no known vulnerabilities**. `pip-audit` is installed in `backend/.venv` as a developer tool only (not in `requirements.txt`). `flutter pub upgrade`: 36 packages moved to the newest versions the current `pubspec.yaml` ranges allow; 7 newer major versions not taken. App and server tests run afterwards (see the session report). |

Dart has no built-in vulnerability database check like `pip-audit`.
GitHub Dependabot alerts on the repository (Settings > Code security)
cover `pubspec.lock` and `requirements.txt` and are free; turning them on
is the owner's choice.

## 2. Safeguards in place (requirement 13)

- Rate limits per device address and per account; refused requests are now
  recorded and reviewed (stage 6).
- Request size limits; strict request models that refuse unknown fields;
  parameterized SQL only.
- CORS with exact origins; security headers on every response
  (`SecurityHeadersMiddleware`); no stack traces in responses.
- Firebase ID tokens verified (signature, audience, issuer, expiry,
  revocation with the service-account file).
- Added 2026-12-12 (security hardening):
  - An admin session starts only for a password typed in the last 5 minutes
    (Firebase `auth_time`; `LEARNLITE_ADMIN_REAUTH_SECONDS`, 60 to 3600). An
    older sign-in kept on a device is asked for the password again, so a
    stolen ID token cannot become a 12-hour admin session. Refusals are in
    the audit log as `session.denied` / `stale_sign_in`.
  - The admin session secret is kept only in memory while the dashboard is
    open. A reload or a new app start goes through the shared sign-in and the
    server's role check again, and asks for the password again when it was
    typed more than 5 minutes earlier. Only the previous session's id (not a
    credential) is kept, in the tab's sessionStorage or the phone app's
    private preferences: the next session start sends it as `replaces`, and
    the server ends that session if it belongs to the same account (audit
    `session.replace`). Closing the tab still leaves the session until the
    server's idle limit. A record left in browser storage by a release before
    2026-12-12 is no longer read; its server session ends at its time limit.
  - `/admin/*` is rate-limited per address (`LEARNLITE_ADMIN_PER_MINUTE`,
    default 300, 0 = off).
  - Signed-in learner routes (sync, media, reports, certificates) are
    rate-limited per account (`LEARNLITE_LEARNER_PER_MINUTE`, default 600,
    0 = off), not per address: a whole class can share one address, and
    one busy address must not lock out the others. The Tutor keeps its own
    lower limits. The legacy `/auth/username-availability` route (only with
    `LEARNLITE_LEGACY_ROUTES`) is limited per address
    (`LEARNLITE_USERNAME_CHECKS_PER_MINUTE`, default 30).
  - The server refuses to start with `FIREBASE_AUTH_EMULATOR_HOST` set:
    Firebase Admin then accepts unsigned tokens, so anyone could sign in as
    anyone. Local tests may use the Auth emulator only with
    `LEARNLITE_ALLOW_AUTH_EMULATOR=true`, an emulator on this computer
    (`127.0.0.1:<port>` or `localhost:<port>`) and without
    `LEARNLITE_REQUIRE_REVOCATION_CHECK`; the log then says `TEST MODE`.
  - Data folders are private to the Windows user that runs the server
    (`backend/data_permissions.ps1`, applied by `start_admin_server.ps1` on
    every start and by `install_backup_task.ps1`): the database folder
    (default `backend\data`, which otherwise inherits "every local account
    may read and change" from the project folder), uploads,
    `%LOCALAPPDATA%\learnlite_backend_data` (keys, server log, default
    backups) and `LEARNLITE_BACKUP_DIR`. Only this user, SYSTEM and
    Administrators keep access; nothing is moved. Undo for one folder:
    `icacls "<folder>" /reset /T`.
  - Admin session expiry, idle timeout, binding to the account, logout and
    hashed storage have their own tests (`tests/test_admin_sessions.py`).
  - Uploads must start with the file signature of their extension (PDF,
    MP3, WAV, M4A, OGG, PNG, JPEG, WebP); a renamed file is refused (415).
  - The server refuses to start with `CORS_ORIGINS=*` while admin routes
    are on.
  - `X-Forwarded-For` is trusted from nobody by default
    (`LEARNLITE_TRUSTED_PROXIES` is empty); set it only if a proxy is added.
  - `start_admin_server.ps1` creates the audit-log signing key once
    (`%LOCALAPPDATA%\learnlite_backend_data\audit_hmac.key`, readable only by
    this Windows user, SYSTEM and Administrators) and refuses to start if it
    is damaged. **Back it up with the database**: without it, records signed
    with it can no longer be verified.
  - The web page has no inline script or style (`web/loader.js`,
    `web/loader.css`), ready for a strict Content-Security-Policy. Start-up
    stack traces show only on `localhost`.
- Content-Security-Policy on Firebase Hosting (2026-12-12, `firebase.json`):
  `default-src 'none'`; scripts only from this site and the Firebase SDK
  folder `https://www.gstatic.com/firebasejs/<version>/` (not the whole
  host, which serves other scripts usable to bypass a CSP; no
  `'unsafe-inline'`, no `'unsafe-eval'`;
  `'wasm-unsafe-eval'` for Flutter's and SQLite's WebAssembly); styles only
  from this site plus the SHA-256 hashes of the Flutter engine's two
  stylesheets for each browser engine; connections only to this site,
  Firebase Auth, Firestore, Google fonts and the API server;
  `frame-ancestors 'none'`, `object-src 'none'`, `form-action 'none'`.
  Also HSTS, `Permissions-Policy` (camera, microphone, location, payment,
  USB, serial, Bluetooth off) and `Cross-Origin-Opener-Policy: same-origin`.
  - The API address is the placeholder `__LEARNLITE_API_ORIGIN__`;
    `mobile\tool\firebase_deploy.ps1 -ApiBaseUrl https://...` fills it in
    a temporary copy and deploys that. Deploying `firebase.json` directly
    blocks the API (fails closed).
  - A hosting predeploy hook (`mobile/tool/predeploy_guard.mjs`) stops a
    `firebase deploy` run by hand with `firebase.json` before anything is
    uploaded (its argument is the placeholder `__LEARNLITE_API_HOST__`), and
    stops any deploy whose web build was made for another API address, such
    as a local test build. `-ApiBaseUrl` accepts only
    `https://<host>[:<port>]`, so it cannot add CSP directives.
  - The Firebase JS SDK is loaded by `web/firebase_sdk.js` (the plugins
    would otherwise inject an inline script). Its `VERSION` must match
    `firebase_core_web`, and the folder in `script-src` must match
    `VERSION`; `test/web_csp_test.dart` fails when either does not.
  - On the web, PDFs (certificates, word list) are downloaded instead of
    opened in the print dialog: the printing plugin's print route injects
    an inline script, which the policy blocks.
  - **After a Flutter or Firebase package upgrade**, run
    `backend\.venv\Scripts\python mobile\tool\csp_check.py --api-origin <origin>`
    on a fresh `flutter build web --release --no-web-resources-cdn`. It
    prints any engine stylesheet hash that changed; replace the old ones in
    `style-src`. The deploy script runs this check and refuses to deploy on
    a failure.
- Browser workflow tests (signed in): see section 6.
- Not in place: Firebase App Check (needs Play Integrity setup; optional),
  automated dependency alerts (see above).

## 3. Error-message audit (requirement 15)

Searched every screen for text built from a raw exception
(`'$e'`, `'$error'`, `toString()`).

| Where | Finding | Fix |
|---|---|---|
| Learner app (`lib/features`, `lib/core`) | None. Errors go through `userMessage()` (`core/user_message.dart`), which shows only LearnLite's own messages and logs the rest in debug builds | – |
| Admin console toasts (`glassy.dart` `showGlassError`) | Showed `'$error'`: a parser, type or network error would show its internal text | Now `plainErrorText()` (`admin/learnlite/learnlite_api.dart`): the message of `ApiException` and `AuthFailure` only, otherwise "Something went wrong. Try again." |
| Admin store and pages (`admin_store.dart`, login, dictionary, media, review queue, security pages) | 20 places set an error text with `'$e'` | All use `plainErrorText(e)` |
| Server | Catch-all handler returns one plain sentence; validation errors reduced to one sentence | – |

## 4. HTTPS for the classroom server: evaluation only

Today the phones reach the classroom server over plain HTTP on the local
Wi-Fi (`LEARNLITE_ALLOW_LAN_HTTP=true`, private addresses only). Anyone on
the same Wi-Fi can read the Firebase ID token and the data in transit.
Requirement 9 stays **Partial** until one of the options below is chosen.
**Nothing here has been set up**: each option changes infrastructure and
needs the owner's approval. The Cloudflare tunnel stays removed.

| Option | How it works | Cost | Effort | Fits LearnLite? |
|---|---|---|---|---|
| A. Tailscale Funnel | `tailscale funnel 8000` on the classroom computer publishes it at `https://<machine>.<tailnet>.ts.net` with a certificate Tailscale manages | Free personal plan | Small: install Tailscale, one command, set `LEARNLITE_API_BASE_URL` to the `https://…ts.net` address and build without `LEARNLITE_ALLOW_LAN_HTTP` | Good. HTTPS everywhere, also outside the classroom. The server becomes reachable from the internet (admin routes included), so the rate limits and the admin session checks become the outer defence. Traffic goes through Tailscale's relays. Needs the computer on and online |
| B. Tailscale (private, no Funnel) | Phones join the tailnet with the Tailscale app; the server is reachable only inside it, with WireGuard encryption | Free for small groups | Medium: every learner phone needs the Tailscale app and an invitation | Encrypted and private, but asks a lot of learners and their parents |
| C. Hosted HTTPS backend (a cloud VM or container service) | The FastAPI server and its SQLite file run on a hosted machine with a managed certificate | Usually a monthly fee | Large: move Ollama (needs a GPU or a slow CPU model), move the database, set up backups there | Removes the classroom computer, but the offline-first Tutor depends on local Ollama. Not a good fit now |
| D. HTTPS on the LAN with a local certificate | A reverse proxy (Caddy) on the classroom computer with a certificate from a private CA installed on each phone | Free | Medium-large: Android apps do not trust user-installed CAs by default; needs a `network_security_config` change and installing the CA on every phone | Possible, but fragile for a classroom |

**Recommendation:** Option A if the server must be reached outside the
classroom; otherwise keep LAN HTTP for the demonstration, document it as an
accepted risk, and tell learners to use only the school's or home's trusted
Wi-Fi (the in-app notice now says so).

### Encryption of the classroom computer's disk

Folder permissions stop other Windows accounts on the computer; they do not
help if the computer or its disk is stolen. Then only disk encryption
protects the database, backups and keys. **Owner action; nothing has been
changed from code** (it needs an administrator and a safely kept recovery
key).

- Windows 11 **Home** (this computer) has no BitLocker settings. Many
  computers have **Device encryption** instead: Settings > Privacy &
  security > Device encryption > On. It needs a Microsoft account; the
  recovery key is saved there (check at
  https://account.microsoft.com/devices/recoverykey and also write it down
  and keep it away from the computer).
- If "Device encryption" is missing, the hardware does not support it. Then
  either upgrade to Windows 11 Pro and turn on BitLocker (Control Panel >
  BitLocker Drive Encryption, save the recovery key outside the computer),
  or move the server to a computer that supports it.
- Check the result as administrator: `manage-bde -status C:` must show
  "Protection On".
- Keep backups encrypted too: a USB copy of `backups` is readable by anyone
  who finds the stick. Use an encrypted drive (BitLocker To Go on Pro) or
  keep backups only on the encrypted disk.

## 5. Firebase password policy (requirement 5)

The app requires 10+ characters with upper and lower case and a digit, but
Firebase itself does not. In the Firebase console: Authentication >
Settings > Password policy > *Require enforcement*, minimum length 10,
upper case, lower case, numeric. Free. Owner action; not done from code.

## 6. Browser workflow tests (signed in)

The CSP check only proves that the page starts. Signed-in workflows are
tested by hand in each browser, against local Firebase emulators so that
test accounts and backups never reach the real project.

1. Start the emulators from the repository root (ports from
   `firebase.json`; if 8080 is taken, use a copy of the config with other
   ports and use those ports below):
   `firebase emulators:start --only auth,firestore --project learnlite-f1dd5`
2. Start the API server in test mode, in a second window, from `backend`:
   ```powershell
   $env:FIREBASE_AUTH_EMULATOR_HOST = "127.0.0.1:9099"
   $env:LEARNLITE_ALLOW_AUTH_EMULATOR = "true"
   $env:FIREBASE_ENABLED = "true"
   $env:FIREBASE_PROJECT_ID = "learnlite-f1dd5"
   $env:FIREBASE_ADMIN_CREDENTIALS = ""
   $env:LEARNLITE_DB_PATH = "$env:TEMP\learnlite-test\learnlite.sqlite3"
   $env:LEARNLITE_RESOURCE_DIR = "$env:TEMP\learnlite-test\resources"
   $env:LEARNLITE_BACKUP_DIR = "$env:TEMP\learnlite-test\backups"
   # Admin console: without these three, /admin shows "Admin routes are off"
   # or "Cannot reach the LearnLite server" (the browser blocks the request).
   $env:LEARNLITE_ADMIN_ROUTES = "true"
   $env:CORS_ORIGINS = "http://127.0.0.1:8765"
   $env:LEARNLITE_AUDIT_HMAC_KEY = [Convert]::ToBase64String((1..32 | ForEach-Object { Get-Random -Max 256 }))
   # UID of the test admin you created in the Auth emulator (see below).
   $env:FIREBASE_ADMIN_UIDS = "<emulator UID>"
   .venv\Scripts\python -m uvicorn learnlite_api.main:app --host 127.0.0.1 --port 8000
   ```
   Use a throwaway database, never the classroom one. The log must say
   `TEST MODE`. Close this window when done: never leave these variables
   set on the classroom computer.

   `CORS_ORIGINS` must match the address the build is served from in step 4.
   The audit key above is a throwaway one for this test database only.
   Never reuse the classroom server's key.

   If the classroom server is already using port 8000, use another port
   (for example 8001) here, in `LEARNLITE_API_BASE_URL` in step 3 and in
   `--api-origin` in step 4.

   **Test admin account:** create it in the Auth emulator, never in the
   real project. Make the email verified, and put its UID in
   `FIREBASE_ADMIN_UIDS` before starting the server:
   ```powershell
   $b = "http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1"
   $u = Invoke-RestMethod -Method Post "$b/accounts:signUp?key=fake" -ContentType application/json `
     -Body '{"email":"test-admin@example.test","password":"<test password>","returnSecureToken":true}'
   Invoke-RestMethod -Method Post "$b/projects/learnlite-f1dd5/accounts:update" -ContentType application/json `
     -Headers @{ Authorization = "Bearer owner" } -Body (@{ localId = $u.localId; emailVerified = $true } | ConvertTo-Json)
   $u.localId   # the UID for FIREBASE_ADMIN_UIDS
   ```
3. Build a **profile** web app (release builds ignore the emulator
   settings) from `mobile`:
   ```powershell
   flutter build web --profile --no-web-resources-cdn `
     --dart-define=LEARNLITE_API_BASE_URL=http://127.0.0.1:8000 `
     --dart-define=LEARNLITE_AUTH_EMULATOR=127.0.0.1:9099 `
     --dart-define=LEARNLITE_FIRESTORE_EMULATOR=127.0.0.1:8080
   ```
4. Serve it with the production headers plus the emulator origins (added to
   `connect-src` of the served copy only):
   ```powershell
   ..\backend\.venv\Scripts\python tool\csp_check.py --api-origin http://127.0.0.1:8000 `
     --serve --port 8765 --emulator http://127.0.0.1:9099 --emulator http://127.0.0.1:8080
   ```
   This build starts signed out on every page load: it clears the sign-in
   the Firebase JS SDK kept, because restoring it would talk to the real
   Firebase Auth before the emulator is connected. Release builds are not
   affected.
5. Open `http://127.0.0.1:8765/` (learner) and `/admin` in each browser with
   the developer console open, and run the workflow scripts: login/logout,
   Firestore backup and restore, Tutor, certificate and word-list
   downloads, audio, admin uploads, offline use. Record every CSP violation
   and console error.

Browsers: Chrome and Edge on this computer; Firefox (install it); Safari 16+
on a Mac and iOS Safari 16+ on a real iPhone or iPad (Safari 15 and older
cannot run the app: they lack `'wasm-unsafe-eval'` and SharedWorker). For a
phone, serve on the computer's network address only on a trusted network.
