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

The script needs `-ApiBaseUrl https://<classroom server>` (no default: an
HTTPS endpoint for the server is not set up yet, see above), builds with it as
`LEARNLITE_API_BASE_URL`, writes `.firebase.deploy.json` (firebase.json with
that address in the Content-Security-Policy), checks the build against it in
headless Chrome (`mobile/tool/csp_check.py`; the deploy stops on a
failure), and runs
`firebase deploy --only hosting --project learnlite-f1dd5 --config .firebase.deploy.json`. It needs
`firebase login`; in CI use a service-account key in
`GOOGLE_APPLICATION_CREDENTIALS` (`firebase login:ci` tokens are deprecated).

Do not run `firebase deploy` by hand for hosting. firebase.json's hosting
predeploy hook (`mobile/tool/predeploy_guard.mjs`, needs Node, which the
Firebase CLI already uses) stops it while the API address placeholders are
not filled in, and stops any deploy whose `mobile/build/web` was built for a
different API address (for example a local test build). Only
`https://<host>` or `https://<host>:<port>` is accepted as `-ApiBaseUrl`.

The hosted page calls the server cross-origin. The server must list both
hosting origins in `CORS_ORIGINS`
(`https://learnlite-f1dd5.web.app,https://learnlite-f1dd5.firebaseapp.com`),
or the admin, Tutor and content sync fail in the browser. Browsers block
`http://192.168.x.x` from an HTTPS page.

### Vercel (removed 2026-12-12)

LearnLite no longer uses Vercel. `backend/vercel.json`, the prebuilt
`backend/public/` web copy, the `[tool.vercel]` entry and the Vercel-only
storage check were removed. Delete the `project-ll` project in the Vercel
dashboard so `project-ll-kappa.vercel.app` stops serving an old build.

### FastAPI

Yes, `backend/learnlite_api` is a FastAPI application (`main.py`,
`admin_security.py`, run with uvicorn). It is the existing classroom server
(roadmap decision D1), not a new framework.

## 2a. Cloudflare Workers

The web app (learner and administrator sign-in at `/`, the same app at
`/admin`) is also deployed by Cloudflare Workers Builds, which is connected to
this repository in the Cloudflare dashboard (project `project-ll`). A push to
`main` deploys to production (`npx wrangler deploy`); a push to another
branch creates a Preview only (`npx wrangler preview`, which needs the
`previews` block in `wrangler.jsonc`, even when it is empty).

How it works:

- `wrangler.jsonc` describes an assets-only Worker: it serves
  `mobile/build/web` and sends unknown paths such as `/admin` to
  `index.html`. There is no Worker script and no API proxy.
- Its `build.command` runs `mobile/tool/cloudflare_build.sh` before every
  `wrangler deploy` or `wrangler versions upload`. The script clones Flutter
  3.47.1 (the build image has none), runs
  `flutter build web --release --no-web-resources-cdn`, then
  `mobile/tool/cloudflare_headers.mjs`.
- `cloudflare_headers.mjs` writes `mobile/build/web/_headers` from the
  `hosting.headers` list in `firebase.json`, so Cloudflare sends the same
  Content-Security-Policy and security headers as Firebase Hosting. Change
  the headers in `firebase.json` only.

Build variables (dashboard: Workers > `project-ll` > Settings > Build >
Variables and secrets):

| Variable | Effect |
|---|---|
| `LEARNLITE_API_BASE_URL` | Optional. `https://<host>` or `https://<host>:<port>` of the classroom server. It is compiled into the app and added to the CSP `connect-src`. Unset: the app works offline, and the Tutor, content sync and administrator dashboard say the server is not configured. When set, the server's `CORS_ORIGINS` must list the Cloudflare site's https address. |
| `FLUTTER_VERSION` | Optional. Defaults to 3.47.1. |

Check a build locally before pushing (Git Bash, Flutter on PATH):

```
bash mobile/tool/cloudflare_build.sh
npx wrangler@4 deploy --dry-run
npx wrangler@4 dev --port 8788
```

Firebase sign-in from the Cloudflare address may also need that address in
Firebase Authentication's authorized domains and in any HTTP-referrer limit
on the web API key.

The Cloudflare Tunnel template stays removed (see SECURITY_MAINTENANCE.md).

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
