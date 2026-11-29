# LearnLite deployment

LearnLite has three parts. Only Firebase Authentication is in the cloud.

| Part | Runs on | Needs the Internet? |
|---|---|---|
| Student app (Android APK) | Learners' phones | Only for sign-in and registration. Lessons, vocabulary, dictionary, quizzes, progress and downloaded PDFs work offline (SQLite on the phone). |
| Classroom server (`backend/`, FastAPI + Ollama `qwen2.5:3b`) | The classroom computer | No. It verifies Firebase ID tokens with Google's public keys (cached), so the first start needs the Internet once. |
| Admin interface (Flutter web build of `mobile/`) | A browser, normally on the classroom computer | Firebase sign-in only. |
| Firebase Authentication (`learnlite-f1dd5`) | Google | Yes. Firestore is not used; its rules deny everything (`firestore.rules`). |

## 1. Local classroom deployment (supported)

1. On the classroom computer: start Ollama (it listens on `127.0.0.1:11434`;
   never open that port), then
   `powershell -ExecutionPolicy Bypass -File backend\start_admin_server.ps1 -Web`.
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

### Admin web on Firebase Hosting (prepared, not deployed)

`firebase.json` serves `mobile/build/web` with a rewrite of every path to
`index.html` (refresh and direct links work; the admin has no URL routes)
and security headers. To deploy:

```powershell
cd mobile
flutter build web --release --no-web-resources-cdn
cd ..
firebase deploy --only hosting --project learnlite-f1dd5
```

A hosted admin at `https://learnlite-f1dd5.web.app` can only reach a server
that the browser can reach over HTTPS, or `http://127.0.0.1:8000` on the same
computer (start the server with
`-Web -WebOrigins "https://learnlite-f1dd5.web.app"`). Browsers block
`http://192.168.x.x` from an HTTPS page. Also add the hosting domain to the
browser key's website restrictions (OWNER_ACTIONS.md §10). Not tested.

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
| Firestore rules | `firebase deploy --only firestore:rules --project learnlite-f1dd5` |
