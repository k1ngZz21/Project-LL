# LearnLite deployment

LearnLite has three parts. Only Firebase Authentication is in the cloud.

| Part | Runs on | Needs the Internet? |
|---|---|---|
| Student app (Android APK) | Learners' phones | Only for sign-in and registration. Lessons, vocabulary, dictionary, quizzes, progress and downloaded PDFs work offline (SQLite on the phone). |
| Classroom server (`backend/`, FastAPI + Ollama `qwen2.5:3b`) | The classroom computer | **Yes, for sign-in checks.** The Tutor model runs locally, but every Tutor, content-sync and admin request checks the Firebase ID token with Google (see "Internet needed for sign-in checks" below). |
| Admin interface (Flutter web build of `mobile/`) | A browser, normally on the classroom computer | Firebase sign-in only. |
| Firebase Authentication and Cloud Firestore (`learnlite-f1dd5`) | Google | Yes. Firestore holds only each verified account's learner backup (`learner_backups/{uid}`, owner-only); its rules deny everything else (`firestore.rules`, D2 revised 2026-12-05). |

## 1. Local classroom deployment (supported)

### Internet needed for sign-in checks (corrected 2026-12-05)

The AI Tutor, content sync and the admin are not fully offline, even on the
classroom Wi-Fi:

- **Classroom computer:** every request is checked against the learner's
  Firebase ID token, and that check needs Google. Without a service-account
  file the server fetches Google's public signing keys for each check (it
  keeps no copy). With one (`FIREBASE_ADMIN_CREDENTIALS`, which `-Tunnel`
  requires) the keys are cached, but the revoked-token lookup still calls
  Google every time. If the computer has no Internet, these requests fail
  with HTTP 503 "The LearnLite server cannot check your sign-in right now
  because it cannot reach Google…" (before 2026-12-05 this was a misleading
  401 "The Firebase ID token is invalid.").
- **Phone:** a Firebase ID token lasts about an hour. The app reuses it and
  renews it shortly before it expires; renewing needs the Internet. A phone
  that stays offline loses the Tutor within about an hour of its last
  renewal and shows "Check your internet connection". Lessons, vocabulary,
  the dictionary, quizzes and progress keep working offline.

So both the classroom computer and the phones need the Internet at least
from time to time for the Tutor. This follows from Firebase sign-in (D6: the
Tutor is local-network AI, not offline AI).

### Steps

1. On the classroom computer, once: install Ollama and run
   `ollama pull qwen2.5:3b`. Then start the server:
   `powershell -ExecutionPolicy Bypass -File backend\start_admin_server.ps1 -Web`.
   Ollama does not need to be started by hand: when a learner opens the AI
   Tutor, the server reuses a running Ollama or starts `ollama serve` bound to
   `127.0.0.1:11434` (never open that port), and loads the model. The app shows
   "Checking AI availability", "Starting local AI service", "Loading Qwen
   model", "AI Tutor ready" or "AI service unavailable" with Retry. Turn this
   off with `LEARNLITE_OLLAMA_AUTOSTART=false`; set `OLLAMA_EXE` if
   `ollama.exe` is not on `PATH` or in `%LOCALAPPDATA%\Programs\Ollama`. The
   AI Tutor needs this computer on the same Wi-Fi; it does not run on the
   phone.
2. Windows: set the classroom Wi-Fi to **Private** and allow only the server
   port from the local subnet (README → "Windows Firewall").
3. Build the phone APK with the computer's current address:
   `powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\build_classroom_apk.ps1`
   (detects the private IPv4 address, checks `/health`, builds with
   `LEARNLITE_API_BASE_URL=http://<ip>:8000` and `LEARNLITE_ALLOW_LAN_HTTP=true`).
   Rebuild when the address changes, or reserve it in the router.
4. Admin: build the web app and serve it on the same computer (README →
   "Running the admin interface"), open `http://localhost:5000`.

Plain HTTP on the classroom Wi-Fi exposes sign-in tokens to anyone on that
network. Use it only on a network you control.

## 2. Internet-accessible deployment (not configured)

The classroom computer's private address (10.x, 172.16–31.x, 192.168.x) is
not reachable from the Internet. LearnLite does **not** offer the AI Tutor,
content sync or the admin API over the Internet today. Doing so would need an
HTTPS endpoint for the classroom server (for example a reverse proxy with a
certificate, or a secure tunnel), an APK built with that `https://` address,
and `CORS_ORIGINS` set to the admin's hosted origin. None of that is set up.

### Web app on Firebase Hosting (deployed 2026-11-29)

`https://learnlite-f1dd5.web.app` serves the web build: student at `/`,
admin at `/admin`. `firebase.json` serves `mobile/build/web`, rewrites every
path to `index.html`, and sends security headers and `Cache-Control:
no-cache` on every file (Flutter file names are not hashed, so browsers
revalidate and pick up a new deploy at once). To build and deploy:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\firebase_deploy.ps1
```

The script builds with `LEARNLITE_API_BASE_URL=https://project-ll-kappa.vercel.app`
(override with `-ApiBaseUrl`) and runs
`firebase deploy --only hosting --project learnlite-f1dd5`. It needs
`firebase login`; in CI use a service-account key in
`GOOGLE_APPLICATION_CREDENTIALS` (`firebase login:ci` tokens are deprecated).

The hosted page calls the server cross-origin. The server must list both
hosting origins in `CORS_ORIGINS`
(`https://learnlite-f1dd5.web.app,https://learnlite-f1dd5.firebaseapp.com`),
or the admin, Tutor and content sync fail in the browser. Browsers block
`http://192.168.x.x` from an HTTPS page.

### Vercel

Vercel project `project-ll` (Root Directory `backend`) runs the FastAPI
server (`backend/pyproject.toml`, `[tool.vercel] entrypoint`) and serves the
Flutter web build from `backend/public/` at the same address, so neither
interface needs CORS:

- `/` is the **student** interface. Its SQLite database runs in the browser
  (`sqflite_common_ffi_web`: `sqlite3.wasm` and `sqflite_sw.js`, created in
  `mobile/web/` by `dart run sqflite_common_ffi_web:setup`). Each browser
  keeps its own local progress; clearing site data deletes it.
- `/admin` is the **admin** interface (`backend/vercel.json` rewrites it to
  `index.html`; `lib/entry/web_entry.dart` picks the interface by path).

Vercel cannot run Flutter, so the build is committed prebuilt. Rebuild it
after app changes:

```powershell
cd mobile
flutter build web --release --dart-define=LEARNLITE_API_BASE_URL=same-origin
robocopy build\web ..\backend\public /MIR /XD canvaskit /XF .last_build_id
```

`same-origin` makes the admin call the address it was loaded from; CanvasKit
loads from Google's CDN, so the local `canvaskit/` folder is left out.
`backend/vercel.json` adds the static-file security headers.

Limits on Vercel (not suitable for real classroom data yet):

- Storage is `/tmp` (`LEARNLITE_DB_PATH`, `LEARNLITE_RESOURCE_DIR`):
  temporary and separate per instance. Admin sessions, content, learner
  reports and the audit log can be lost; admins can be signed out.
- Ollama runs on the classroom computer, which Vercel cannot reach, so the
  AI Tutor does not work there.
- Rate limits and the Tutor queue are kept in memory per instance.

### Cloudflare

Cloudflare Workers project `project-ll` (connected to this repository,
deploy command `npx wrangler deploy`, no build command) serves the same
prebuilt `backend/public/` bundle as static assets. `wrangler.jsonc` at the
repository root configures it:

- Page loads of `/admin` and other unknown paths return `index.html`
  (`not_found_handling: "single-page-application"`).
- The app's API calls match no file, so they reach `cloudflare/worker.js`,
  which forwards them to `LEARNLITE_API_ORIGIN` (the https address of the
  FastAPI server, for example the Vercel deployment). The browser stays on
  one origin, so no CORS is needed. Unset, the API answers 503 and the
  student app works offline from the browser database.
- `backend/public/_headers` (copied from `mobile/web/_headers` by the
  rebuild) adds the security and no-cache headers.

Cloudflare cannot run the FastAPI server itself; it still runs elsewhere,
with the Vercel limits above.

### FastAPI

Yes, `backend/learnlite_api` is a FastAPI application (`main.py`,
`admin_security.py`, run with uvicorn). It is the existing classroom server
(roadmap decision D1), not a new framework.

## 2a. AI Tutor through Cloudflare Tunnel (prepared, not live yet)

The classroom computer stays the only server: FastAPI plus Ollama
`qwen2.5:3b`, both unchanged. A named Cloudflare Tunnel (`cloudflared`, a
Windows service that only connects outwards) gives it an HTTPS address,
`https://tutor.<DOMAIN>`. No router port is opened and Ollama
(`127.0.0.1:11434`) is never reachable.

```
Phone ─1─ https://tutor.<DOMAIN> ─ Cloudflare ─ tunnel ─ cloudflared ─┐
      └2─ http://<classroom-ip>:8000 (classroom Wi-Fi) ───────────────┤
                                       FastAPI 0.0.0.0:8000 ──────────┘
                                       └─ Ollama 127.0.0.1:11434
      3  neither answers: "The AI Tutor needs the Internet or the
         classroom Wi-Fi…"; lessons, vocabulary, quizzes work offline
```

What is in place (code):

- `cloudflare/tunnel/config.example.yml`: the tunnel lets through only
  `/health`, `/ai/{status,prepare,chat,chat/stream}`,
  `/content/{sync,progress,resources/<id>}` and `/auth/role`. Everything
  else, every `/admin/*` route included, gets 404 at Cloudflare. The admin
  console stays on the classroom computer.
- The server believes `X-Forwarded-For` only from `127.0.0.1`/`::1`
  (`LEARNLITE_TRUSTED_PROXIES`), so each learner behind the tunnel has their
  own rate limit and Wi-Fi phones cannot choose their address.
- `X-Request-ID`: each question is answered once (409 for a repeat).
- `start_admin_server.ps1 -Tunnel` refuses to start without a Firebase
  service-account key, so revoked sign-ins are refused.
- The app tries `LEARNLITE_API_BASE_URL` (tunnel) then
  `LEARNLITE_LAN_API_BASE_URL` (Wi-Fi) with a cached `/health` check
  (4 s timeout, 60 s cache, 15 s after a failure), never resends a question
  by itself, and keeps the conversation and unsent draft in SQLite
  (`tutor_messages`, database version 4).

Owner steps, in order (each needs the owner's accounts or administrator
rights):

1. Firebase console → Project settings → Service accounts → Generate new
   private key. Save it as
   `%LOCALAPPDATA%\learnlite_backend_data\firebase-admin.json` (not in git,
   not in OneDrive).
2. Administrator PowerShell, as the Windows user who ran `ollama pull`:
   `powershell -NoProfile -ExecutionPolicy Bypass -File backend\install_autostart.ps1 -AtStartup -Tunnel`
   (the server then starts with Windows, before anyone signs in, as that
   user, so the same models and data are used).
3. Power: `powercfg /change standby-timeout-ac 0`,
   `powercfg /change hibernate-timeout-ac 0`; Windows Update active hours
   cover class time.
4. A domain on Cloudflare (Cloudflare Registrar or an existing domain moved
   to Cloudflare DNS, Free plan).
5. Install `cloudflared` (`winget install --id Cloudflare.cloudflared`), then
   `cloudflared tunnel login`, `cloudflared tunnel create learnlite-classroom`,
   `cloudflared tunnel route dns learnlite-classroom tutor.<DOMAIN>`.
6. Copy `cloudflare/tunnel/config.example.yml` to
   `%USERPROFILE%\.cloudflared\config.yml`, fill in the tunnel ID, Windows
   user and domain, run `cloudflared tunnel ingress validate`, then
   `cloudflared service install` (administrator).
7. Check from a phone on mobile data: `https://tutor.<DOMAIN>/health`
   answers; `https://tutor.<DOMAIN>/admin/summary` is 404.
8. Build the phone app for both addresses:
   `powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\build_classroom_apk.ps1 -RemoteUrl https://tutor.<DOMAIN>`

Limits: the classroom computer must be on and online (it needs Google to
check sign-ins); it answers about one Tutor reply at a time. A phone without
the Internet can still use the classroom Wi-Fi address while its Firebase
sign-in token is valid (up to about an hour after it was last renewed
online), and only while the classroom computer itself is online.

Rollback: `cloudflared service uninstall` (administrator) stops all Internet
access at once; Wi-Fi phones keep working. `install_autostart.ps1
-Uninstall` removes the start-up task.

## 3. Offline learning mode

An APK built without `LEARNLITE_API_BASE_URL` (or a phone away from the
classroom) works fully offline after the first sign-in: learner dashboard,
lessons, vocabulary, dictionary, quizzes, progress and downloaded content.
The Tutor and sync then show "not configured" or "server unreachable"
messages, and administrators also land on the learner dashboard.

## Release checks

| Check | Command |
|---|---|
| Analyze and all app tests | `powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\verify.ps1` |
| Server tests | `cd backend; python -m unittest discover -s tests -v` |
| Release APKs | `flutter build apk --release --split-per-abi` (signed with the upload key in `%USERPROFILE%\.learnlite-signing`) |
| Web build | `flutter build web --release --no-web-resources-cdn` |
| Firebase Hosting | `powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\firebase_deploy.ps1` |
| Firestore rules | `firebase deploy --only firestore:rules --project learnlite-f1dd5` |
