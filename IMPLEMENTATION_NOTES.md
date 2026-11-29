# LearnLite Implementation Notes

These are practical notes for building, testing and running LearnLite. They are updated as phases progress.

## Verification workflow

OneDrive locks files under `mobile/build/`, so `flutter test` and `flutter clean`
fail inside the workspace with "Flutter failed to delete a directory at
build\unit_test_assets". Run the checks with the script, which copies the
sources to `%TEMP%\learnlite_verify` and never writes into the project:

```powershell
# from the repository root
powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\verify.ps1          # pub get, analyze, test
powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\verify.ps1 -Build   # also builds a debug APK
```

The script exits non-zero if any step fails and prints a summary at the end.
A debug APK built with `-Build` is written to
`%TEMP%\learnlite_verify\build\app\outputs\flutter-apk\app-debug.apk`.

`flutter analyze` also works directly in `mobile/`.

A permanent fix is to move the project out of a OneDrive-synced folder. That is the owner's choice.

## Environment (2026-11-19)

| Item | Value |
|---|---|
| Flutter | 3.47.1 (stable) |
| Ollama | Installed. `qwen2.5:3b` is the configured Tutor model and must not be changed. |
| Python | 3.14.7 (used only to run the existing backend bridge, D1) |
| Firebase project | `learnlite-f1dd5`; Android package `com.innobytes.learnlite` (was `com.example.learnlite`; namespace unchanged) |

## Architecture constraints

- SQLite is the only learning data store. Firebase is used for authentication only (D2).
- The backend is used only for `POST /ai/chat` (D1). Don't add features to it. (The 2026-11-29 `level` and `lesson` fields are optional parts of the existing Tutor request; lessons, grading and progress stay in the app.)
- Never invent Subanen translations, pronunciation or difficulty levels (D4, D5).
- The Tutor is local-network AI: phone → PC bridge → Ollama (D6). Every other feature must work offline.

## Known limitations

- The admin edits a single device's database. Edits are not distributed to other learners.
- The web build is the admin interface only (no sqflite on the web, so no learner dashboard there).
- All workbook vocabulary is unverified ("Pending review").

## Change log

| Date | Phase | Change |
|---|---|---|
| 2026-11-19 | 0 | Baseline commit `7bd8f35`. Added `mobile/tool/verify.ps1` and the four roadmap documents. |
| 2026-11-19 | 1 | Lazy vocabulary list; quiz headline uses correct/total; dictionary searches all entries with Pending review badges (D5); rewards use local calendar days (`lib/core/local_day.dart`, injectable `LearningDatabase.clock`); fixed `setState` returning a Future in 7 places. 67 tests. |

| 2026-11-19 | 3 | Startup step timing; vocabulary import skipped unless the bundled-data fingerprint changes, and existing rows updated instead of skipped; retry after a failed database open; `addHistory` requires an owner; `integrityProblems()`; v1-to-v3 and double-reopen tests; `saveVocabulary` keeps an entry's identity on edit (F9). 76 tests. Emulator: data kept on `install -r`; steady startup setup 2.9–4.2 s (debug). |

| 2026-11-20 | 8 | Design system and redesign of all learner screens, Back fixes, Settings sign-out fix, launcher icon and "LearnLite" label (commits `29be31f`, `152602d`). 78 tests. |
| 2026-11-20 | 4 | Workbook modules (`lib/core/workbook_modules.dart`): 5 modules / 19 lessons with word cards and generated quizzes; identification mode and module filter in practice. 85 tests. |
| 2026-11-20 | 5 | Bridge: `/ai/chat` accepts any verified Firebase user; revocation check only with a service-account file; optional vocabulary `context`. App: `relevantVocabulary()` sends matching workbook entries and lists them under the reply. Backend tests in `backend/tests`. |
| 2026-11-20 | 7 | `userMessage()` replaces raw error text; UI dumps untracked; `.gitignore` covers dumps, `backend/.venv`, `backend/data`. |
| 2026-11-20 | 9 | Release signing from `android/key.properties`; README rewritten. |
| 2026-11-20 | 4–9 | Committed as `5bab2fc`. |
| 2026-11-20 | 2, 4, 7, 9 | `f21e62c`: Auth-emulator hook and device account test (7/7), offline sign-in fix (F15), word-list PDF, release signing outside the repo, OWNER_ACTIONS.md. `bfd7b8c`: guest progress (F16), greeting (F17), quiz scroll (F18), text (F19). 100 unit/widget tests. |
| 2026-11-20 | 5, 7 | `d6e87fe`: LAN-HTTP opt-in for release builds (F13); admin-created entries listed and deactivated entries hidden (F11). 92 tests. Release APK smoke-tested on the emulator; database unchanged across release ↔ debug installs. |
| 2026-11-21 | 8 | Activity-based Home greeting (`lib/core/dashboard_message.dart`, `LearnerActivityGateway`); the previous visit is captured once per session before `last_login` is refreshed; guests get a last-active time. Character editor: preview mode, pinned live preview, draft with Cancel/Back/Save Character. Dictionary simplified (one "Works offline" chip, Offline content card removed, clear states). **Uncommitted.** |
| 2026-11-21 | 7, 8 | First-time-user fixes (Back on Create Account, login wording, "Try the lessons without an account", no "Step 1 of 1", username hint, preference defaults to Both, readable Terms dialog); bridge rate limits and Ollama capacity (429/503); `RepaintBoundary` on `SubanenAvatar` (editor ANR analysis); dark launch screen; audio recording inventory (251 entries). Flutter 157/157, backend 32/32, probes 49/49. **Uncommitted.** |
| 2026-11-21 | 5, 7 | Bridge: `email_verified` claim must be `true`; bridge-only mode (`LEARNLITE_LEGACY_ROUTES`); 1 MB body limit (413); uniform `{"detail": str}` errors. App: Tutor network errors mapped to friendly `TutorFailure` kinds. Flutter 154/154, backend 24/24, probes 47/47, analyze clean, release APK built. **Uncommitted.** |
| 2026-11-28 | Release audit | Firestore `(default)` database allowed unauthenticated reads: deny-all `firestore.rules` deployed and checked (403). Shared sign-in: `GET /auth/role` (bridge route, read-only) and `RoleRouter` send admins to the admin dashboard on the phone, learners to the learner dashboard. `LEARNLITE_ADMIN_ROUTES` serves `/admin/*` without the legacy password routes; `start_admin_server.ps1` uses it, exact CORS origins, no UID in the script. `backend/provision_admin.py` grants roles only to existing verified accounts. Phone builds apply the HTTPS/LAN rule to the admin API too. docs/DEPLOYMENT.md. |
| 2026-11-28 | Startup screen | Startup work moved behind the first frame: `StartupApp` (`lib/app/startup_app.dart`) shows `StartupScreen` (`lib/widgets/startup_screen.dart`, spinner + progress bar + percent + status) while `FirebaseAuthGateway.initialize(progress:)` / `createAdminStore(progress:)` run. `StartupProgress` (`lib/core/startup/`) counts real stages only (student: database, vocabulary, saved data, lessons, Firebase, sign-in, profile, role; admin: Firebase, saved session); percent = settled stages / total, 100 only when all settle; stages not needed are skipped (signed out, unverified). Failed stage: reason + Try again (database open retries). 'Taking longer than usual' after 12 s in one stage. |
| 2026-11-29 | Tutor | Tutor Classroom removed (screen, lessons, tests, `SkeletonGrid`, backend `CLASSROOM_RULES`; old `mode`/`topic` fields ignored). Bridge: the conversation keeps its reply language on short follow-ups; small-talk rule; worked example only on the first turn or a language switch; cut-off replies trimmed to the last full sentence; the guard accepts the learner's earlier quotes; new `POST /ai/chat/stream` (NDJSON). App: the Tutor streams replies into a live bubble (falls back to `/ai/chat` on older bridges); follow-up questions reuse earlier questions for the workbook lookup. Backend 122/122, Flutter 328/328, analyze clean. |
| 2026-11-29 | Tutor | AI Tutor home with Learning Room, Ask Your Tutor and Practice Mode; offline learning engine (levels, mastery, recommendations, practice questions, deterministic grading); bridge `level`, `lesson`, `truncated`, explicit language switch, greeting and guard fixes; Stop and Continue in the chat. No database schema change. Backend 138/138 (`pytest backend/tests`), Flutter 363/363, analyze clean; live `qwen2.5:3b` stream checked. |

## Device integration tests

- `mobile/integration_test/auth_flow_test.dart` drives the real Firebase Auth plugin and SQLite on a device against the **Firebase Auth emulator**:
  ```powershell
  firebase emulators:start --only auth --project demo-learnlite          # repo root; config in firebase.json
  # in %TEMP%\learnlite_verify (after verify.ps1 copied the sources):
  flutter test integration_test/auth_flow_test.dart -d emulator-5554 --dart-define=LEARNLITE_AUTH_EMULATOR=10.0.2.2:9099
  ```
- **Never run it on `Flutter_Emulator`** (it holds the owner's account and progress). Use `LL_Phone_API36` / `LL_Tablet_API36`.
- The emulator stores accounts under `demo-learnlite`; the test reads verification links from there (`LEARNLITE_AUTH_EMULATOR_PROJECT` overrides).
- `LEARNLITE_AUTH_EMULATOR` only works in debug/profile builds.

## Release signing

- `mobile/tool/create_release_keystore.ps1` creates `%USERPROFILE%\.learnlite-signing\learnlite-upload.jks` and `key.properties` (random password, current-user ACL). It refuses to overwrite an existing key.
- Gradle looks for `key.properties` in `LEARNLITE_KEY_PROPERTIES`, then that folder, then `android/key.properties`; without one it signs with the debug key and warns on release tasks.
- A release-signed APK cannot replace a debug-signed install (signature mismatch). Don't install release builds on `Flutter_Emulator` unless losing its local data is acceptable.

## Avatars

- `lib/core/avatar_design.dart` holds the choices and the `sbn1:` string stored in `learners.avatar_id` (outfit colour also in `outfit_color` as hex). `tryParse` returns null for anything else, so old or empty values show the generic icon. **Add a new prefix (e.g. `sbn2:`) if the meaning of existing fields ever changes.**
- `lib/widgets/subanen_avatar.dart` draws it with `CustomPainter` in a 0–1 unit space; `LearnerAvatar(avatarId: …)` uses it everywhere.
- Builder controls: `lib/features/profile/avatar_builder.dart`, used by `AvatarCreationScreen` (onboarding and "Customize avatar" on Profile). Guests have no Profile tab, so avatars are for accounts.
- To preview many designs without a device, render `SubanenAvatar` widgets in a test and save `RenderRepaintBoundary.toImage()` (see `docs/screenshots/16-avatar-gallery.png`).

## Word-list PDF

- `lib/core/vocabulary_pdf.dart` builds the PDF from the SQLite vocabulary catalog; it is stored as content pack `vocabulary-pdf` (bytes in `content_packs.media_json`) and opened with `printing`. Regenerate it after vocabulary changes by removing and downloading it again.

## Workbook modules

- `buildWorkbookModules()` turns rows of `LearnLite-Subanen-Vocabulary.xlsx` with a numbered module ("1 · Basic Greetings") and a topic into one module per number and one lesson per topic. It never adds Subanen text.
- `seedWorkbookModulesIfChanged()` stores `g<generator version>:<vocabulary fingerprint>` in `app_metadata.workbook_modules_fingerprint_v1`. When it changes, each module is rewritten **in place** (same ID, found through `bundled_module:workbook-module-N`), so progress keyed by module ID and lesson index survives. **Bump `workbookModulesGeneratorVersion`** when lesson or quiz generation changes.
- Lesson word cards are found at display time with `isWorkbookLessonEntry()` (module name + topic), so no schema change was needed. Renaming a topic in the workbook moves its progress to the lesson at the same index.

## Tutor bridge

- Run it as described in the README. In this workspace a venv lives at `%LOCALAPPDATA%\learnlite_backend_venv` and runtime data at `%LOCALAPPDATA%\learnlite_backend_data` (outside OneDrive).
- `POST /ai/chat` body: `messages` (1–10, user/assistant) and optional `context` (≤ 12 objects with `english`, `subanen`, `status`, each ≤ 200 characters).
- **Reply language.** Optional `/ai/chat` field `language` (`English`, `Cebuano` or `Filipino`) overrides detection. Otherwise `conversation_language()` uses the newest learner message that has marker words, so a follow-up such as "ok", "why?" or a quoted Subanen word keeps the conversation's language instead of switching to English. The reply also carries `language`.
- **Tutor Classroom removed (2026-11-29).** The Classroom screen (`classroom_screen.dart`, `classroom_lessons.dart`) was not in the roadmap and has been deleted. Older app builds that still send `mode: "classroom"` and `topic` are answered as a normal chat; both fields are ignored. *Superseded the same day by the Learning Room below, which brings the useful Classroom parts back inside the Tutor.*
- **AI Tutor: Learning Room, Ask Your Tutor, Practice Mode (2026-11-29).** The app bar's Tutor button opens `TutorHomeScreen` (`lib/features/tutor/tutor_home_screen.dart`) with three experiences, the learner's level, progress and a recommended next step.
  - **Data.** `TutorLearningService` (`tutor_learning_service.dart`) reads everything through the existing gateways: modules and lessons (`AuthGateway.fetchModule`), lesson words (`workbookLessonEntries`), check results (`fetchLessonQuizAttempts`) and practice results (`fetchVocabularyQuizAttempts`). **No schema change, no new table.** Practice rounds are saved with `saveVocabularyQuizAttempt`, category `Tutor practice (recognition|recall): <lesson>`; a right typed answer is stored as the workbook form so `isCorrect` reads it back.
  - **Engine.** `learning_engine.dart` is plain Dart: `recommendLevel` (at least 8 answers to leave beginner; intermediate at ≥ 65 % of the last 30; advanced needs ≥ 85 %, ≥ 5 recall answers at ≥ 80 % and 2 mastered topics; finishing lessons never raises the level), per-word mastery (known = last two right; weak = last wrong or two of the last three wrong), topic status, `recommendNext` (resume an unfinished lesson; recall practice when recognition ≥ 70 % but recall < 60 %; review weak words; retry a check under 70 %; next lesson), question generation (multiple choice both ways, true/false, identification, fill in the blank, short answer; mix, count and hint limit per level) and `checkPracticeAnswer` (deterministic: index for choices; typed answers ignore case, spaces, punctuation and accents, accept alternate forms, one wrong letter in words of 5+ letters is "almost").
  - **Learning Room.** `learning_room_screen.dart`: lessons by module with status and resume; a lesson runs Introduction → Explanation → Examples → Guided practice → Summary → Comprehension check (the lesson quiz, graded by `submitLessonQuiz`), then a completion summary with explained mistakes and a recommendation. All section content comes from the workbook, so it works without the AI. With the Tutor, `LessonTutorController` (`tutor_conversation.dart`) sends each step with the lesson's words, the level and a chosen reply language; the Tutor is paused during the check so it cannot give answers away.
  - **Ask Your Tutor** (`TutorScreen`): suggested prompts, level, Stop (`TutorCancellation`), "Continue the answer" for cut-off replies (in the reply's language), a "still working" note after 12 s, greetings sent without workbook words, and a short follow-up reuses the previous question's words.
- **Bridge additions (2026-11-29, `/ai/chat` and `/ai/chat/stream`, all optional and backward compatible).**
  - `level`: `beginner` | `intermediate` | `advanced` adds `LEVEL_RULES[level]`.
  - `lesson`: `{title (1–80 chars, quotes removed), step}` with `step` in `LESSON_STEPS` (default `question`) adds the Learning Room rule. Invalid values give 422.
  - Replies cut off at `num_predict` carry `"truncated": true` (also in the stream's `done` event). `trim_cut_off_reply` now drops the unfinished tail only when it is at most `MAX_DROPPED_TAIL` (200) characters; a longer tail is kept and marked "…".
  - `requested_language_switch()`: "explain it in Cebuano", "sa bisaya lang", "English please" switch the reply language on purpose; "how do I say … in Cebuano?" does not.
  - Small talk: "How are you?" / "Kumusta?" count; a greeting that matches a workbook entry ("good morning") is answered as small talk and its context is dropped, unless the message says "Subanen" or a lesson is open.
  - Guard: a quote made only of everyday English words, the English workbook meanings or the lesson title is plain language and no longer removes its sentence. Cebuano or Filipino phrases are not "plain", so a Cebuano phrase presented as Subanen is still caught.
  - `backend/tests/conftest.py` lets `pytest backend/tests` run from the repository root.
- **Tutor stabilization (2026-11-29, later).**
  - **Saved Tutor state.** `TutorStateStore` (`lib/features/tutor/tutor_state.dart`, implemented by `FirebaseAuthGateway`) keeps the chosen level and each unfinished lesson's section and opened sections as JSON in `app_metadata` (`tutor_state_v1:<uid>`). No table and no migration. A broken value is ignored. The Tutor home shows "Continue where you left off", and finishing a lesson's check removes its position.
  - **System prompt fix.** The rule line used to begin `Subanen: never invent …`. With no workbook words, the live `qwen2.5:3b` copied the label and answered 0 of 6 ordinary questions sensibly ("Subanen: kalkas", or just "Subanen"). It now reads `About the Subanen language: …`, and the "word after Subanen in the list" sentence is sent only with a list (6 of 6 sensible). This was already in the prompt before the Learning Room work.
  - **Language mixing.** `language_mixing()` looks outside quotes for Tagalog-only words in a Cebuano reply, Cebuano-only words in a Filipino reply, or Philippine words in an English reply; two or more mean mixing. Such replies carry `language_note`, an honest message in the reply language. The app shows it under the reply, and shows `cebuanoReliabilityNote` once per conversation with the first Cebuano reply, because the live Cebuano was often garbled even when no mixing was detected.
  - **Cancellation.** Under uvicorn (ASGI 2.4) Starlette notices a closed connection only when a later write fails, so a question abandoned while Ollama was still reading the prompt kept running. Both Tutor routes now watch `request.receive()` for `http.disconnect` (`_wait_for_disconnect`, `_unless_disconnected`) and cancel the Ollama request, which closes its connection; Ollama then stops generating. The plain route answers 499. Checked on real sockets (`tests/test_tutor_cancellation.py`, two of its three cases fail on the old code) and live: after Stop, the next question's first piece arrived in 1.8 s against 47.2 s when the first reply was left running.
  - **Workbook audit.** `mobile/tool/workbook_audit.py` (read-only) writes `docs/WORKBOOK_VERIFICATION_REPORT.md`.
- **How the Tutor follows a conversation (2026-11-29).**
  - **Small talk.** A short greeting, thanks or acknowledgement with no question (`is_small_talk()`) and no workbook match adds a rule: reply warmly in one or two sentences, no Subanen words, no Dictionary advice.
  - **Worked example.** The Cebuano or Filipino example is sent only on the first turn, or when the learner switches language. Later turns already show replies in that language.
  - **Cut-off replies.** When Ollama stops at `num_predict` (`done_reason: "length"`), `trim_cut_off_reply()` cuts the reply back to its last full sentence or list line. If fewer than 20 characters would be left, it keeps the reply and adds "…".
  - **Guard and history.** `guard_subanen_words` accepts quotes from any learner message in the kept history, not only the latest one, so the Tutor can repeat a word the learner asked about earlier.
  - **Follow-up workbook lookup.** If the new question matches no workbook entry, the app looks again with the learner's last two questions added (`TutorScreen._sendPrompt`).
- **Streaming (2026-11-29).** `POST /ai/chat/stream` takes the same body, auth and limits as `/ai/chat` and returns `application/x-ndjson`, one event per line:
  - `{"type":"start","model","language"}`
  - `{"type":"delta","text"}`, repeated as the model writes
  - `{"type":"done","response","model","language"}`
  - `{"type":"error","detail"}`

  The `done` text is the final cleaned, trimmed and guarded reply, and it replaces the streamed text, because the guard needs the whole reply. `<think>` blocks never stream (`visible_partial_reply()`). Errors before streaming starts (422, 429, 503 for no model, Ollama down or Tutor busy) are normal HTTP errors. The Tutor slot is freed when the stream ends, or by a background task if the body is never read. In the app, `sendMessages(onPartial:)` streams. It falls back to `/ai/chat` when the bridge returns 404 or 405 for the route, and reads a plain JSON 2xx like a normal reply. On the web, the browser client buffers, so the reply appears all at once.
- **Tutor reliability (2026-11-28).** `LEARNLITE_OLLAMA_KEEP_ALIVE` = `30m` (model stays loaded between questions; Ollama's 5-minute default unloaded it during breaks), `LEARNLITE_OLLAMA_NUM_CTX` = 4096 (sent every request), `LEARNLITE_TUTOR_HISTORY_CHARS` = 6000 (oldest history dropped first; the latest learner message is always sent). `OLLAMA_TIMEOUT_SECONDS` (90) is now one overall deadline covering queue wait and generation, below the app's 100 s timeout. A missing model gives 503 with the `ollama pull` command; a non-object Ollama reply gives 502 instead of 500; `<think>` blocks are removed.
- **Subanen word guard (2026-11-28).** The live model invented Subanen words ("kamatokan", "Kalkas") for questions with no workbook match. Now the answer pattern is shown only when workbook words are sent; otherwise the prompt forbids any Subanen word. `guard_subanen_words` then removes any reply sentence that mentions Subanen and quotes text that is not a sent workbook field or the learner's own words (unless it also quotes a real workbook form), replacing an emptied reply with a fixed "no verified word" sentence in the reply language.
- **API contract (2026-11-21).** By default the bridge serves only these routes (D1). The legacy routes come back only with `LEARNLITE_LEGACY_ROUTES=true`, which the app never needs.

  | Route | Auth | Success | Errors |
  |---|---|---|---|
  | `GET /auth/role` | Bearer token, verified email | 200 `{uid, is_admin, status, roles, permissions}` (no session, no audit record) | 401 · 403 unverified |
  | `GET /health` | none | 200 `{status, database, firebase_enabled, ollama_model}` | — |
  | `POST /ai/chat` | `Authorization: Bearer <Firebase ID token>`; `email_verified` must be `true` (a missing claim is refused) | 200 `{response, model, language}` | 401 missing/invalid/expired token · 403 unverified email · 413 body > 1 MB · 422 invalid body · 429 rate limit (with `Retry-After`) · 502 invalid/empty Ollama reply · 503 Ollama down/timeout, Tutor busy, or Firebase disabled · 405 wrong method |
  | `POST /ai/chat/stream` | as `/ai/chat` | 200 `application/x-ndjson` events: `start`, `delta`…, then `done` `{response, model, language}` or `error` `{detail}` | as `/ai/chat` before the stream starts; later failures (timeout, Ollama error, empty reply) arrive as an `error` event |

  Every error body is `{"detail": "<one sentence>"}`. Validation errors never echo the submitted input.
- **Body limit:** `MAX_REQUEST_BODY_BYTES` = 1 MB on every route (`BodySizeLimitMiddleware`). A declared Content-Length is checked before reading; chunked bodies are counted while streaming. The limit applies before authentication. The legacy `/admin/resources` upload keeps its 25 MB limit when legacy routes are on.
- **App-side errors:** `OllamaTutorGateway` maps transport failures to `TutorFailure(kind: …)` by type name and OS wording (no `dart:io` import, because of the web target). Learner messages never include the token, exception text, OS codes or the address; only the error type is logged, and only in debug builds.
- **Revocation:** checked only when `FIREBASE_ADMIN_CREDENTIALS` points to a service-account file (not configured; OWNER_ACTIONS.md §7).
- **Rate limits** (in memory, one process): `LEARNLITE_TUTOR_PER_MINUTE` = 12 questions per learner per minute; `LEARNLITE_TUTOR_IP_PER_MINUTE` = 60 `/ai/chat` requests per client IP per minute, checked before the token; `LEARNLITE_TUTOR_MAX_CONCURRENT` = 2 Ollama replies at once; `LEARNLITE_TUTOR_MAX_WAITING` = 8 queued. Exceeding a limit gives 429 with `Retry-After`; a full queue gives 503 ("busy"). `0` disables a limit. `/health` is not limited.
- Debug builds allow `http://`; release builds require `https://` (`OllamaTutorGateway.configurationMessage`) unless built with `--dart-define=LEARNLITE_ALLOW_LAN_HTTP=true`, which also allows `http://` to a private IPv4 literal (`isPrivateNetworkAddress`). Host names are never allowed over HTTP in release.
- Emulator → PC: `http://10.0.2.2:8000`. The bridge logs these requests as coming from `127.0.0.1`.
- On this 7.6 GB PC, close Gradle daemons (`gradlew --stop`) and other heavy apps before running the emulator and Ollama together (F14).
- Root works on this emulator image (`adb root`), so ANR traces can be read from `/data/anr/`. In Git Bash set `MSYS_NO_PATHCONV=1` first, or device paths get rewritten.

## Vocabulary import

- `LocalVocabularyRepository.fingerprint()` hashes the three bundled JSON files plus `importerVersion`. **Bump `importerVersion`** whenever the column-to-field mapping changes, so every device re-imports.
- `seedVocabularyIfChanged` compares the fingerprint with `app_metadata.vocabulary_seed_fingerprint_v1` and imports only when they differ.
- An import overwrites workbook text fields of rows matched by `source_key`, but never `is_verified`, `is_active`, `pronunciation`, `audio_url`, or a verified entry's review status. The workbooks stay the source of truth.

## Coding notes

- Don't write `setState(() => _future = ...)`. The assignment's value (a Future) is returned to `setState`, which asserts in debug builds. Use a block body.
- Rewards and streak logic must use the helpers in `lib/core/local_day.dart` and `LearningDatabase.clock`, never `DateTime.now().toUtc()` day strings.
- Quiz `score` in local results is a **percentage**. Use `correctAnswers`/`totalQuestions` for counts.

## Device testing

- Emulator: `Flutter_Emulator` (start with `%LOCALAPPDATA%\Android\Sdk\emulator\emulator.exe -avd Flutter_Emulator`). adb is at `%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe` and is not on PATH.
- The emulator holds a signed-in real Firebase account. Avoid actions that change its progress unless the owner approves.

