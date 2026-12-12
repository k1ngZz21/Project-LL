# LearnLite Phase Progress

Status values are COMPLETED, PARTIALLY COMPLETED, IN PROGRESS, BLOCKED and NOT STARTED.
A phase is COMPLETED only after its verification has passed. The plan is in [MASTER_ROADMAP.md](MASTER_ROADMAP.md).

| Phase | Title | Status | Last updated |
|---|---|---|---|
| 0 | Baseline and decisions | COMPLETED | 2026-11-19 |
| 1 | Fix existing defects | COMPLETED (1.2 verified on device 2026-11-20) | 2026-11-20 |
| 2 | Live Firebase authentication verification | PARTIALLY COMPLETED (all flows verified against the Auth emulator; inbox checks on the live project are the owner's) | 2026-11-20 |
| 3 | SQLite hardening | COMPLETED (commit `4e7454f`) | 2026-11-20 |
| 4 | Complete the offline learning modules | PARTIALLY COMPLETED (word-list PDF done; audio needs recordings) | 2026-11-20 |
| 5 | AI Tutor integration | COMPLETED (release build verified over LAN HTTP on the emulator; 2026-11-21 bridge hardening verified by automated tests; physical-phone run still to do) | 2026-11-21 |
| 6 | Firebase cloud sync | DEFERRED (D2) | 2026-11-19 |
| 7 | Security and error handling | PARTIALLY COMPLETED (bridge hardening and rate limiting done 2026-11-21; API-key restriction and optional revoked-token check are owner actions) | 2026-11-21 |
| 8 | UI/UX polish and physical device testing | PARTIALLY COMPLETED (physical-phone pass started 2026-12-05 on a vivo V2344: offline learning, quiz, avatar, Tutor over USB and large text verified; account, email, admin and Tutor error-path items still open) | 2026-12-05 |
| 9 | Release build and documentation | PARTIALLY COMPLETED (application ID done 2026-11-28; phone sign-in check and Play signing fingerprints remain) | 2026-11-28 |

**Mapping to the seven-phase plan** (`mobile/.cursor/rules/Phase.md.txt`): its Phase 1 (auth) = Phase 2 here; 2 (SQLite) = 3; 3 (auth ↔ SQLite) = 2 and 3; 4 (offline modules) = 4; 5 (Tutor) = 5; 6 (UI/testing) = 1, 7 and 8; 7 (build/docs) = 9. "Firebase synchronization" in later briefs is read as the account ↔ local-profile link (verified in Phase 2); a cloud database stays out of scope by D2 and `learnlite.mdc` §9.

**Session 2026-11-20 (afternoon):** see [docs/EMULATOR_TEST_REPORT.md](docs/EMULATOR_TEST_REPORT.md) for the device results and [OWNER_ACTIONS.md](OWNER_ACTIONS.md) for the steps only the owner can do.

**Session 2026-11-21:** see the section at the end of this file. The work is **uncommitted** on `learnlite-roadmap`. The Phase 8 phone checklist is [docs/PHASE8_DEVICE_CHECKLIST.md](docs/PHASE8_DEVICE_CHECKLIST.md).

The earlier plan (`mobile/.cursor/rules/Phase.md.txt`) had a Phase 4, "Offline Learning Modules". It is
**PARTIALLY COMPLETED** (D7): offline lessons, quizzes and persistence were verified for the guest profile,
but live auth and the vocabulary search ANR remain open. Those items are carried into Phases 1 and 2.

---

## Phase 0: Baseline and decisions

| Task | Status | Evidence |
|---|---|---|
| 0.1 Record decisions D1–D7 | COMPLETED | MASTER_ROADMAP.md |
| 0.2 Baseline commit on `learnlite-roadmap` | COMPLETED | Commit `7bd8f35` (19 files); `main` untouched |
| 0.3 Add `mobile/tool/verify.ps1` | COMPLETED | Run on 2026-11-19: pub get, analyze and test all PASSED |
| 0.4 Create roadmap documents | COMPLETED | MASTER_ROADMAP, SYSTEM_AUDIT, PHASE_PROGRESS, IMPLEMENTATION_NOTES |
| 0.5 Verify (analyze, tests, git status) | COMPLETED | Analyze: no issues. Tests: 60/60 passed. Git: only Phase 0 files changed |

The script's `-Build` option was later verified in Phase 1.

---

## Phase 1: Fix existing defects

Status: **PARTIALLY COMPLETED.** One device check is still open (see the table below).

| Task | Status | Evidence |
|---|---|---|
| 1.1 Vocabulary search freeze (C3) | COMPLETED | Lazy `ListView.builder` and cached search text. Tests: `local_vocabulary_screen_test.dart`. **Emulator:** typed "g" then "gempya" on the 315-entry list; results filtered with no ANR in logcat. |
| 1.2 Quiz score "100 / 1" (F1) | COMPLETED | The headline shows correct/total plus a percentage. Widget test asserts "1 / 1" and "100%". **Device (2026-11-20, `LL_Phone_API36`, release build, offline guest):** a 5-question workbook quiz showed "2 / 5 correct answers · 40%". Authenticated quiz verified by the account integration test. |
| 1.3 Dictionary shows pending entries (D5) | COMPLETED | Searches all active entries, verified first, with a "Pending review"/"Verified" badge. Tests: DB ranking test, `dictionary_screen_test.dart`. **Emulator:** "gempya" returned 3 entries, each badged "Pending review". |
| 1.4 Local-day streaks, quests and chests (F3) | COMPLETED | `lib/core/local_day.dart` and an injectable clock. Tests: daily bonus across local midnight, streak/quest on local days. **Emulator:** the dashboard calendar shows Thursday 19 as today (UTC+8). |
| Added (approved): setState returning a Future | COMPLETED | Found by a new test. Fixed in 7 places (vocabulary screen, admin reports, dashboard ×2, progress ×2, rewards, settings). **Emulator:** the learned toggle worked on and off with no Flutter errors. |
| 1.5 Verify | COMPLETED | `verify.ps1 -Build`: analyze clean, **67/67 tests**, debug APK built and installed on `emulator-5554`. |

**Side effect (expected):** daily/weekly bonus keys are now local dates. On the switch-over day a learner may receive one extra +5 XP daily bonus. No data was removed.

---

## Phase 2: Live Firebase authentication verification

Status: **PARTIALLY COMPLETED.** Every flow is verified on an Android emulator against the Firebase Auth emulator (no production accounts touched). What remains needs the owner's inbox and the live project (OWNER_ACTIONS.md §4).

**Automated device test (2026-11-20):** `mobile/integration_test/auth_flow_test.dart` on `LL_Phone_API36`, 7/7 passed: register A (held at email verification, local profile created), duplicate email / invalid email / weak password / taken username refused, wrong password / unknown account / username-instead-of-email refused, verified A signs in and takes a lesson quiz (XP and attempt saved), sign-out keeps A's data, B starts empty and isolated and A is unchanged afterwards, a deleted account loses its session, sign-in with no reachable server shows the offline message (after fix F15).

| Check | Status | Evidence |
|---|---|---|
| 1. Login survives a restart | COMPLETED | Force-stop and relaunch on emulator-5554 opened Home signed in as account A. |
| 7. Offline relaunch | COMPLETED | Airplane mode plus Wi-Fi and data off (network unreachable, DNS failing). The app relaunched signed in; Lessons, module, Quiz practice, Dictionary and the vocabulary list opened with no errors; the Tutor showed its "not configured" message as expected. Network restored afterwards. |
| 2. Logout keeps local data | NOT STARTED | Needs the owner to sign back in as A |
| 3. Wrong-password message | NOT STARTED | — |
| 4. Register account B | NOT STARTED | Needs the owner's email inbox |
| 5. Quiz on a device (also closes Phase 1, task 1.2) | NOT STARTED | Needs account B |
| 6. A/B progress kept separate | PARTIALLY COMPLETED | Guest vs account A separation verified on the device database (debug build installed, D-10 approved). The A vs B check still needs account B. |
| 8. Account B in the Firebase Console | NOT STARTED | Owner checks the Console |

---

## Phase 3: SQLite hardening

Status: **COMPLETED.** Committed as `4e7454f` and pushed to `origin/learnlite-roadmap` on 2026-11-20. All Phase 3 tasks are implemented and verified on desktop tests and on emulator-5554.

| Task | Status | Evidence |
|---|---|---|
| 3.1 Startup timing | COMPLETED | Per-step timings from the debug build on emulator-5554 (runs 3–6, after the one-time import): open database 1,897–3,192 ms · vocabulary seed check 198–287 ms · legacy cache check 6–10 ms · bundled module 22–34 ms · Firebase init 618–653 ms · **total 2.9–4.2 s**. One-time import launch (run 2): seed 2,046 ms, total 5,844 ms. Time to first frame (`am start -W`): 10.8–12.0 s in debug mode. Debug builds are slower than release; profile numbers come in Phase 11. **Remaining bottleneck: opening the database (about 2–3 s).** |
| 3.2 Vocabulary import fingerprint and update | COMPLETED | Imports only when the fingerprint of the bundled files plus the importer version changes. Existing rows are updated by `source_key`; `is_verified`, `is_active`, `pronunciation`, `audio_url` and a verified entry's review status are preserved. Measured on desktop with real data: first import 830 ms, unchanged launch 20 ms (315 rows). |
| 3.3 Retry after a failed open | COMPLETED | A failed open is no longer cached. Test: first open fails, second succeeds. |
| 3.4 History always has an owner | COMPLETED | `addHistory` requires a non-empty `uid` (all callers already passed one). No table rebuild. |
| 3.5 Integrity check | COMPLETED | `integrityProblems()` runs SQLite's integrity and foreign-key checks and finds ownerless history and search rows. Tests: clean database passes; an orphan row is reported. |
| 3.6 Migration and persistence tests | COMPLETED | v1 to v3 upgrade keeps learner and XP and fills in `last_login`; progress survives two close-and-reopen cycles. |
| 3.8 Admin-edit fix (F9, approved) | COMPLETED | `saveVocabulary` updates in place and never changes `source_key`, `source_file` or `source_row`. Regression test: an edited workbook entry stays in the offline list, keeps its identity, and is not duplicated by the next import; verified, active, review status, pronunciation and audio are preserved; workbook text stays the source of truth. |
| 3.7 Verify | COMPLETED | `verify.ps1 -Build`: analyze clean, **76/76 tests** (75 plus the regression test), debug APK built. Pre-install check: same package `com.example.learnlite` 1.0.0, same signing certificate (SHA-256 `2fab0f91…264a`), target emulator-5554 only. Installed with `adb install -r` (data kept). On-device database before and after: identical learner records (guest XP 27, 2 quiz results, 2 completions, 5 history; account A XP 0); 315 vocabulary rows, **0 duplicate keys** after the first real import; fingerprint stored; 0 ownerless rows; integrity ok. Still signed in as account A after the update. |

---

## Phase 4: Complete the offline learning modules

Status: **PARTIALLY COMPLETED.** Tasks 4.1–4.3 and 4.5 are implemented and verified. Task 4.4 (audio and PDF) is blocked: no source files exist.

| Task | Status | Evidence |
|---|---|---|
| 4.1 Lessons from the workbook | COMPLETED | `lib/core/workbook_modules.dart` turns `LearnLite-Subanen-Vocabulary.xlsx` into **5 modules and 19 lessons** (one per workbook topic). Each lesson shows its rows as word cards: Subanen form, English, Cebuano/Bisaya, dialect, other forms and notes as recorded, review status, source row. The only added text is fixed factual wording; no Subanen content is invented. The starter list (82) and still-needed list (68) stay in the dictionary and practice. |
| 4.2 Quizzes from the same data | COMPLETED | Up to 5 questions per lesson, spread over the lesson's rows. The answer is the row's Subanen form; distractors are Subanen forms from the same module; each explanation cites the workbook row. Deterministic. Test: every answer and choice exists in the workbook module, no duplicate choices. |
| 4.3 Identification mode and module filter | COMPLETED | Quiz tab: "English → Subanen" / "Subanen → English" and a Module filter (category list follows the module). Widget test for identification mode. |
| 4.4 Audio and PDF | PARTIALLY COMPLETED | **PDF:** "Subanen word list (PDF)" in Offline downloads is generated on the device from the workbooks (`lib/core/vocabulary_pdf.dart`): every entry with its review status, still-needed meanings left blank, sources cited. Download, open (print preview / save as PDF), share and remove; verified offline on `LL_Phone_API36` (13 pages, 251 entries). 2 tests. **Audio:** no licensed recordings exist; word cards say "No recorded audio in the workbook". Admins can attach audio per entry, which plays offline. |
| 4.5 Data safety | COMPLETED | No schema change. Modules install once and are rewritten **in place** (same module ID) only when the workbook or generator version changes, so completions, quiz results and resume positions are kept. Test: an updated workbook keeps module IDs and a learner's completed lesson. **Emulator:** after the generator update (v1 → v2), still 6 modules (no duplicates), new descriptions shown, and the guest's "Numbers 1–10" still showed **Resume**. Seeding errors are caught so the app always opens. |
| 4.6 Verify | COMPLETED | `verify.ps1 -Build`: analyze clean, **85/85 tests** (78 + 6 module tests + 1 practice test), debug APK built, installed with `adb install -r` (data kept). **Airplane mode on emulator-5554** (airplane on, Wi-Fi and data off, ping unreachable): workbook modules listed, the "Numbers 1–10" lesson showed its word cards, its 5-question quiz opened, Back returned to the lesson, and the Quiz tab's module filter and identification mode worked. Network restored afterwards. |

**Startup cost (debug, emulator):** first install of the modules 8.8 s once; regeneration after a change 3.3 s once; normal launches 21 ms for the check.

**Not done on JanJan's account:** testing used the offline guest profile only; no quiz was submitted.

---

## Phase 5: AI Tutor integration

Status: **COMPLETED** for the emulator. Committed in `5bab2fc` and `d6e87fe`.

| Task | Status | Evidence |
|---|---|---|
| 5.1 `/ai/chat` without a backend learner row (C1, D1) | COMPLETED | Backend tests (9/9 on 2026-11-20), including token checks without a service-account file. |
| 5.2 Run instructions | COMPLETED | README "Set up the AI Tutor". |
| 5.3 `LEARNLITE_API_BASE_URL` for emulator and phone | COMPLETED | Emulator: `http://10.0.2.2:8000`. Phone: the PC's LAN address, see F13 below. |
| 5.4 Local vocabulary context (G5) | COMPLETED | `relevantVocabulary()`; tests in `vocabulary_context_test.dart`. |
| 5.5 Live reply and error paths | COMPLETED | Live `qwen2.5:3b` reply (backend test and emulator); stopped Ollama and timeout give clear 503 messages (backend tests). |
| F13 Release builds and plain-HTTP classroom PCs | COMPLETED | HTTPS stays the default. Opt-in `--dart-define=LEARNLITE_ALLOW_LAN_HTTP=true` allows `http://` only to a private IPv4 address (10/8, 172.16/12, 192.168/16). 3 new tests. **Emulator, release build:** "good morning" answered by `qwen2.5:3b` with "gempya seselem" (Pending review) and the shared workbook entries listed. |

**Observation (2026-11-20):** during the release test the emulator showed "LearnLite isn't responding" and later "System UI isn't responding". The ANR trace shows the main thread waiting inside Android's own `SurfaceControl` call, all LearnLite threads at 0% CPU, `system_server` at 143%, and the host PC at 81% CPU with 0.5–0.7 GB of 7.6 GB RAM free (emulator, Ollama model, Gradle, editor and browser at once). This is host resource exhaustion, not an app defect, but it should be rechecked on the physical phone with the Tutor PC separate (F14).

---

## Phase 7: Security and error handling

Status: **PARTIALLY COMPLETED.** Every item is done or justified except the API-key restriction, which only the owner can do in the Google Cloud Console.

| Check | Result |
|---|---|
| Restrict the Firebase API key (S3) | **OPEN (owner).** Exact steps in OWNER_ACTIONS.md §3. Read-only check 2026-11-20: one Android app registered, **no SHA fingerprints** yet. Release SHA-1 `16:98:E5:…:71:70` is ready to add. |
| Release signing secrets | PASSED. Keystore and `key.properties` live in `%USERPROFILE%\.learnlite-signing` (outside OneDrive and git, current user only); password generated randomly and never printed; `git diff --cached` checked before each commit. |
| Debug-only test hooks | PASSED. `LEARNLITE_AUTH_EMULATOR` is ignored in release builds (unit test). |
| No cleartext HTTP in release | PASSED. Release builds require HTTPS; plain HTTP only with the explicit LAN opt-in and only to private IPv4 addresses (F13). |
| Admin claim | PASSED. `verifyAdministrator()` checks the Firebase custom claim (`admin`, `role`, or `roles`) and is called by every admin read and write (11 methods). Claims can only be set with the Admin SDK. Edits stay local to the device (F5). |
| Committed UI dumps (S2) | PASSED. Untracked and git-ignored. They remain in older commits (partial username, no passwords); rewriting history was not done. |
| Secrets in git history | PASSED. `git log --all -p` scanned for private keys, service-account files, keystores, `.env`, tokens and passwords. Only the Firebase Android API key in `google-services.json` (public by design, see S3) and documentation placeholders were found. |
| Package review (S5) | JUSTIFIED. Minor updates for firebase_core/firebase_auth and a major one for file_picker (`flutter pub outdated`, 2026-11-20); no advisories were recorded in the earlier review (S5). Not upgraded before the demo to avoid regressions. |
| Raw error text (F12) | PASSED. `userMessage()` on all learner and admin screens. |

---

## Phase 9: Release build and documentation

| Task | Status | Evidence |
|---|---|---|
| 9.1 Real application ID | COMPLETED (2026-11-28); phone check open | Owner-approved `com.innobytes.learnlite`, registered in Firebase as `1:593696228310:android:d2de97fc53f294eff8da77` with the release SHA-1/SHA-256 and debug SHA-1. Namespace kept `com.example.learnlite` on purpose (OWNER_ACTIONS.md §2). Release APK and AAB checked: package `com.innobytes.learnlite`, that Firebase App ID, release certificate SHA-1 `16:98:E5:…:71:70`. Analyze clean, Flutter 332/332, backend 97/97, web build OK. Sign-in on a phone with the new ID not yet tested. |
| 9.2 Release signing | COMPLETED | `tool/create_release_keystore.ps1` created an RSA-4096 upload key (2026-11-20); Gradle finds it automatically. Release APKs verified with `apksigner`: SHA-256 `9b32465d…0e2cc4dc`. The owner must back it up (OWNER_ACTIONS.md §1). |
| 9.3 Release APK smoke test | COMPLETED (emulator) | `flutter build apk --release` (57 MB). Installed with `adb install -r` over the debug build (same certificate `2fab0f91…264a`): opened signed in as account A; Home, Lessons (modules listed), Quiz and Progress correct; Tutor answered over LAN HTTP. Reinstalling the debug build afterwards: on-device database **identical** to the snapshot taken before (integrity ok, 2 learners, XP 27/27, 315 vocabulary rows, 0 duplicate keys, same counts in every table). |
| 9.4 README and docs | COMPLETED | README rewritten; this file, SYSTEM_AUDIT and IMPLEMENTATION_NOTES updated. |
| 9.5 Screenshots | COMPLETED | 13 real screenshots from the release build on `LL_Phone_API36` and `LL_Tablet_API36` in [docs/screenshots](docs/screenshots/) (guest profile only; no personal account data). |
| 9.6 Stale build folders | COMPLETED (2026-11-20, owner request) | Deleted untracked/ignored items only: `mobile/build`, `build_new`, `build_phase1`, `build_phase4`, the two old APKs in `mobile/phase4-output` (the report was kept), `mobile/.dart_tool` (regenerated by `flutter pub get`), `mobile/android/.gradle`, empty `.idea` and `SYSTEM NOTES`, `.firebase` cache, the root `window_dump*.xml`, `.github/modernize` (VS Code Java-upgrade extension logs) and `__pycache__`. About 5 GB freed. `verify.ps1` passed afterwards; git status unchanged. |

**APKs for the owner** (in `release/`, git-ignored; rebuilt 2026-11-20 from commit `f131e9d`, includes the avatar builder; file SHA-256 prefixes: arm64 `D0D7393DEE14`, armeabi-v7a `1C40859CE6C2`, universal `80B29E2BFA95`): `LearnLite-1.0.0-arm64-v8a.apk` (20.9 MB, for most current phones incl. the TECNO Spark Go 2), `LearnLite-1.0.0-armeabi-v7a.apk` (18.6 MB, older 32-bit phones) and `LearnLite-1.0.0-universal.apk` (57.4 MB, any device). Per-CPU APKs are 64% smaller than the universal one. All release mode, **signed with the release key** (`apksigner`: `9b32465d…`), Tutor address `http://10.0.10.5:8000` (this PC's Wi-Fi address on 2026-11-20, assigned by DHCP so it may change) with the LAN opt-in. It replaces the earlier debug-key APK. Android will not install it over a debug-signed LearnLite; uninstalling first deletes that phone's local progress.

---

## Phase 8: UI/UX polish and physical device testing

Status: **PARTIALLY COMPLETED.** Done early as the demo sprint and redesign (commit `29be31f`) and the launcher icon (`152602d`).

| Item | Status | Evidence |
|---|---|---|
| Screen states and navigation review | COMPLETED | Redesign of every learner screen; Back fixes (tabs, quiz results); Settings sign-out fix. Emulator walkthroughs recorded in the session reports. |
| App label and icon | COMPLETED | "LearnLite" with the LearnLite logo, including an adaptive icon. Verified in the emulator app drawer. |
| Emulator profiles | PARTIALLY COMPLETED | Phone (Pixel 5, Android 16) and tablet (2560×1600) profiles tested with the release build: clean install, guest learning in airplane mode, PDF, restart and upgrade persistence, tablet layout. Five defects found and fixed (F15–F19). The Android 7.0 / low-end profile is blocked by failed system-image downloads. Report: [docs/EMULATOR_TEST_REPORT.md](docs/EMULATOR_TEST_REPORT.md). |
| Physical phone | PARTIALLY COMPLETED | Debug APK installed and opened on a TECNO Spark Go 2 (Android 15). The full online/offline pass on the phone is still to do (OWNER_ACTIONS.md §5). |

---

## Session 2026-11-21: UX, learner activity, and bridge hardening

All changes are **uncommitted** on `learnlite-roadmap`. They belong to the existing phases (5, 7, 8); no new phase was added. "Automated" means unit, widget, or backend tests on the PC. "Emulator" means `Flutter_Emulator` (debug build). **Nothing in this session was verified on a physical phone.**

### Work done

| Item | Phase | Status | Evidence |
|---|---|---|---|
| Home greeting chosen from the learner's own activity (new user, milestone, low recent quiz, lesson completed since the last visit, away 7+ days, streak of 3+, returning). It never praises unfinished work, varies its wording across sessions, keeps the same wording within a session, and shows a neutral "WELCOME" fallback while loading. | 8 | COMPLETED (automated + emulator) | `lib/core/dashboard_message.dart`; `dashboard_message_test.dart` (15 tests). **Emulator:** a new account showed the new-user greeting. |
| Learner activity tracking. Each learner's previous visit is read once per app session before `last_login` is refreshed (it used to be overwritten on every profile load). Guests now get a last-active time. The last greeting shown is stored in `app_metadata`. No schema change. | 8 | COMPLETED (automated) | `FirebaseAuthGateway.fetchLearnerActivity()`; `learner_activity_test.dart` (5 tests, real SQLite). |
| Character editor redesign. Opens in preview mode with an "Edit Character" button. Edit mode keeps a live preview pinned at the top, with Cancel and Save Character. Edits are a draft: Cancel or system Back restores the saved look, and Save Character saves through `updateAvatarProfile`. The Profile tab shows one avatar with "Edit Character" (the duplicate Customization card was removed). | 8 | COMPLETED (automated); emulator partial | `avatar_editor_test.dart` (6 tests); 3 updated tests in `widget_test.dart`. **Emulator:** preview, pinned live preview, gender and skin changes, and "Unsaved changes" were seen. The run ended in an ANR on a host with about 2.5 GB RAM and heavy swap; the stored avatar was unchanged. Recheck on a phone. |
| Dictionary redesign. Offline is stated once (a "Works offline" chip). The Offline content card and repeated notes were removed (packs stay in Settings and Lessons). Browse vocabulary is one card. Clear initial, loading, results (with a count), no-results, and error-with-Try-again states. The Pending-review note appears only when results include pending entries. | 8 | COMPLETED (automated) | 4 new tests in `dictionary_screen_test.dart`; 1 updated test in `widget_test.dart`. Not yet seen on a device. |
| Backend/API architecture verification. All learning data is in on-device SQLite. Firebase is used for Auth only. The only network API is the bridge (`GET /health`, `POST /ai/chat`) to Ollama `qwen2.5:3b`. No mocked feature data was found. | 5, 7 | COMPLETED | Audit and API contract recorded in IMPLEMENTATION_NOTES.md ("Tutor bridge"). |
| Bridge auth fix: a token without an `email_verified` claim is refused (it was accepted before). | 7 | COMPLETED (automated) | `test_bridge_mode.py`. |
| Bridge-only mode: by default only `GET /health` and `POST /ai/chat` are served. About 30 legacy routes (`/auth/*`, `/modules`, `/rewards`, `/admin/*`, …) are served only with `LEARNLITE_LEGACY_ROUTES=true`. No route code was deleted. | 7 | COMPLETED (automated) | `test_bridge_mode.py` (4 tests, including the OpenAPI path list). |
| 1 MB request-body limit on every route, HTTP 413. A declared Content-Length is checked before reading; chunked bodies are counted while streaming, and reading stops at the first chunk over the limit. Applies before authentication. | 7 | COMPLETED (automated) | `test_request_limits.py` (8 limit tests). |
| Standard API errors: every bridge error is `{"detail": "<text>"}`. Malformed JSON and validation errors give one safe sentence and never echo the input. | 7 | COMPLETED (automated) | `test_request_limits.py` (3 error-format tests). |
| Tutor network errors (app): TLS, DNS, refused, unreachable, connect timeout, receive timeout, unexpected HTTP (including 429), and invalid JSON become learner-friendly `TutorFailure`s with a `kind`. No token, exception text, OS code, or address is shown. Debug builds log the error type only. The 100 s timeout, request format, and Try again are unchanged. | 5, 7 | COMPLETED (automated) | `tutor_gateway_errors_test.dart` (20 tests; refused, DNS, and TLS use real sockets on the PC). |
| First-time-user fixes: system Back on Create Account returns to login (`PopScope`; the screen replaces login, so Back used to close the app); the login heading is "Log in to your account" instead of "Welcome back"; "Try the lessons without an account" replaces "Continue with downloaded lessons" (the lessons are bundled); the footer is accurate; "Step 1 of 1" is removed; the username hint says it is shown on the profile and login uses email; the learning preference defaults to **Both**; Terms and Conditions can be opened ("Read"). | 8 | COMPLETED (automated) | `widget_test.dart`: Back test via `handlePopRoute`, terms dialog test, updated login and registration tests. The Terms dialog states only facts verified in code and says the full terms are not published yet (owner content, OWNER_ACTIONS.md §8). |
| Bridge rate limiting: 12 Tutor questions per minute per learner, 60 requests per minute per device IP (checked before the token), at most 2 concurrent Ollama replies with 8 waiting. Over a limit gives 429 with `Retry-After`; a full queue gives 503 "busy". All limits are environment-configurable (0 = off). `/health` is not limited. | 7 | COMPLETED (automated) | `test_rate_limits.py` (8 tests, including concurrent requests through the ASGI app). |
| Character editor ANR, root cause. Trace `/data/anr/trace_28` (2026-11-21 02:26): the raster thread was blocked in the emulator GPU pipe (`qemu_pipe_write`, state D) and the main thread was runnable in engine code. App side: `SubanenAvatar` (many vector paths) had no `RepaintBoundary`, so every swatch, chip, or card animation repainted all three avatars each frame. Fix: the avatar now has its own layer and repaints only when the design changes (`shouldRepaint`). | 8 | FIX APPLIED (automated); device recheck open | `subanen_avatar.dart`. The host (2.5 GB emulator RAM, heavy swap, emulated GPU) remains a contributing factor. Recheck on the phone (checklist §7). |
| Launch screen: the white launch window and Android 12+ splash now use the app's dark `#111111`. | 8 | COMPLETED (build) | `android/app/src/main/res` (`values/colors.xml`, `values-v31/styles.xml`, launch drawables, `NormalTheme`). The launcher icon (orange "L" bubble) still differs from the in-app red diamond mark; changing it is an owner decision (OWNER_ACTIONS.md §9). |
| Retired the "Offline Study Guide" and made "Continue learning" resume where the learner stopped (2026-11-22). The guide's 3 lessons quizzed the app's own tools (SQLite, Firebase), not Subanen, and it always won "Continue learning" because that picked the lowest module ID. It is no longer installed; on devices that have it, it is unpublished, and its completions and quiz results are kept. "Continue learning" now opens the unfinished module the learner worked in most recently (`learning_progress.updated_at`), resuming its unfinished lesson and quiz. No schema change. | 4, 8 | COMPLETED (automated) | `continue_learning_test.dart` (7 tests). Flutter 164/164. Not yet seen on a device. |
| Shorter lessons, starter-list module, and lesson introductions (2026-11-22, generator v3). Topics with more than 8 words are split into evenly sized parts, for example "Common actions (part 1 of 4)"; the starter list (82 words, 8 topics) is a new module, "Starter Vocabulary". There are now **6 modules and 42 lessons** (was 5 and 19). Each lesson opens with "About this lesson": the topic and part, how many words it teaches, the English meanings listed, a short study tip, and the source and review status. The "You will learn" chips list the same meanings. Existing progress moves with its lesson (to part 1 when a topic was split). No words were invented; every lesson and quiz uses workbook or starter-list rows. No schema change. | 4, 8 | COMPLETED (automated) | `workbook_modules_test.dart` (10 tests: structure, 8-word limit, no word lost, even split, introduction, quiz sources, progress move). A narrow-screen overflow on the new heading was caught by the widget tests and fixed. Flutter 186/186. Not yet seen on a device. |
| Audio inventory | 4 | COMPLETED (inventory) | [docs/AUDIO_RECORDING_INVENTORY.csv](docs/AUDIO_RECORDING_INVENTORY.csv), generated with the app's own loader: **251 entries need recordings** (169 vocabulary + 82 starter list; the 64 still-needed rows have no Subanen form yet). **0 recordings exist.** Each row gives the `source_key`, a suggested file name, and the workbook row. Missing audio is handled: there is no play button without audio, lesson cards say "No recorded audio in the workbook", and a failed play shows "Audio is not available right now." |

### Verification (2026-11-21, automated)

| Check | Result |
|---|---|
| `flutter analyze` | No issues |
| `flutter test` | **157/157** (was 105 at the start of the session) |
| Backend `python -m unittest discover -s tests` | **32/32**, including a live `qwen2.5:3b` reply |
| Bridge security probes (signed test tokens: forged, expired, wrong issuer or audience, `alg=none`, unverified email; limits; rate limits; Ollama failures; log leakage) | **49/49** (ad-hoc script, not in the repo) |
| `flutter build apk --release --split-per-abi` | See "Release build (latest)" below. The build has **no Tutor address** (owner decision: wait for a private Wi-Fi network), so its Tutor shows "not configured". |

**Release build (latest, 2026-11-21):** `flutter build apk --release --split-per-abi`, with no Tutor address. Signed with the release key (`apksigner`: certificate SHA-256 `9b32465d…0e2cc4dc`). Files are in `mobile/build/app/outputs/flutter-apk/`:

| File | Size | SHA-256 prefix |
|---|---|---|
| `app-arm64-v8a-release.apk` (most phones, including the TECNO) | 21.0 MB | `7964c2df39ab` |
| `app-armeabi-v7a-release.apk` (older 32-bit phones) | 18.7 MB | `7dc7509ea24a` |
| `app-x86_64-release.apk` (emulators) | 22.4 MB | `7e64ac1c6bdc` |

The first attempt failed because the new launch colour had replaced `values/colors.xml`, which removed `ic_launcher_background`. That file was restored from git, with the one new colour added, before the successful build. These APKs have not been installed on any device.

**Tutor network (2026-11-21):** the PC's Wi-Fi is `10.0.10.5` on "GALVEZ PESOWIFI", which Windows classifies as **Public**. A public hotspot usually blocks phone-to-PC traffic, a Private-profile firewall rule would not apply there, and plain HTTP would expose sign-in tokens. The owner chose to wait for a private network (OWNER_ACTIONS.md §5).

The APKs in `release/` were built from commit `f131e9d` and **do not include this session's work**. Rebuild them before the phone pass.

### Outstanding

| Item | Phase | Status |
|---|---|---|
| Physical-device verification (the full checklist) | 8 | NOT STARTED: [docs/PHASE8_DEVICE_CHECKLIST.md](docs/PHASE8_DEVICE_CHECKLIST.md). No phone was connected to the PC on 2026-11-21. |
| AI Tutor on a physical phone over Wi-Fi | 5, 8 | BLOCKED: needs a private Wi-Fi network, the firewall rule, and an APK built with the confirmed IP (owner, §5) |
| First-time-user walkthrough issues | 8 | FIXED (automated) except two owner items: approved Terms and Conditions text (§8) and the launcher-icon decision (§9) |
| Character editor responsiveness on a real phone | 8 | OPEN: repaint fix applied; recheck on the device |
| Audio recordings | 4 | OWNER ACTION (§6); inventory ready |
| Firebase API key restriction | 7 | OWNER ACTION (§3) |
| Permanent Android application ID | 9 | DONE (2026-11-28, `com.innobytes.learnlite`); phone sign-in check and Play app-signing fingerprints open (§2) |
| Revoked-token checking on the bridge (optional; needs a service-account file) | 7 | OWNER ACTION (§7); **not active** today |
| Bridge rate limiting | 7 | DONE (automated), see above |

---

**G1:** guest progress stays separate from accounts (current behaviour, unchanged). Verified on the device database: the guest's records and account A's are stored under separate learner IDs with no crossover.

**Phase 2 evidence collected early:** after reinstalling the APK, the emulator reopened already signed in to an existing Firebase account. This shows the session persists, but it does not replace the planned Phase 2 checks.

**Not covered by Phase 0:** no app behavior was changed, so no device testing applies.

---

## Phase 10: Phone install and real-device baseline

Status: **BLOCKED (owner).** Waiting for the phone to be connected by USB with USB debugging on (2026-11-28: `adb devices` empty).

## Phase 11: Admin content tools

Status: **COMPLETED** (2026-11-28). Analyze clean; 295 tests pass (229 student, 66 admin).

| Task | Status | Evidence |
|---|---|---|
| 11.1 Audio and picture upload for lessons and dictionary entries | COMPLETED | `MediaField` (`lib/admin/screens/media_field.dart`) uploads through `POST /admin/resources` and saves the URL as `audio_url` / `image_url`. Browser file dialog via `lib/admin/platform/file_chooser*.dart` (web only, conditional import; the APK is unchanged). Type and 25 MB checks before upload. Tests: upload linked to module and lesson, remove, wrong type refused, new entry with recording, role without `resources.upload` sees no buttons. The server side (upload, linking, phone sync) was already covered by `test_content_sync.py`. |
| 11.2 Dictionary review queue | COMPLETED | "Review N pending" on the Dictionary page (`review_queue.dart`): one word at a time, source entered once per batch, Verify / Skip / Edit / Stop, summary at the end. Sends the source and the verification as two requests, because the server resets verification when text changes. Tests: source then verify, no verify without a source, skip, hidden for roles without `dictionary.verify`. |
| 11.3 Lesson preview | COMPLETED | "Preview" on every module (`lesson_preview.dart`), for every role that can see modules: text, picture, recording note, quiz with the correct answer marked. Test included. |

## Phase 12: Learner progress reporting (D8)

Status: **COMPLETED** (2026-11-28). Analyze clean; 302 app tests (233 student, 69 admin) and 82 backend tests pass.

| Task | Status | Evidence |
|---|---|---|
| 12.1 Server storage and routes | COMPLETED | `learner_reports` table (one row per learner, replaced by each report). `POST /content/progress` (bridge route: works without legacy routes; UID from the token only; strict schema, lists capped). `GET /admin/learners`, `/admin/learners/{uid}`, `/admin/reports/class` need the new `learners.view` permission (ADMIN, ANALYST, Super Admin). Servers seeded earlier receive the permission once; a Super Admin's later removal sticks. `tests/test_learner_reports.py` (8 tests). |
| 12.2 Phone sends a summary | COMPLETED | `LearningDatabase.progressReport()` and `ServerContentSync` send it after each successful sync, best effort (never fails the sync). Signed-in, verified accounts only. A notice on Downloads > Classroom server tells learners what is shared. Tests in `server_content_sync_test.dart` (4), including that individual answers are not included. A report generated by the app was validated against the server model. |
| 12.3 Admin Learners page | COMPLETED | `learners_page.dart`: class summary, module completion, most-missed words, searchable and sortable learner list, learner detail. Hidden for roles without `learners.view`. 3 admin tests. |

Open: learners cannot yet delete their report from the server (privacy request). Planned with Phase 13's settings work.


## Release audit (2026-11-28)

Status: **PARTIALLY COMPLETED.** Code, tests and builds done; owner items open.

| Item | Status | Evidence |
|---|---|---|
| Firestore `(default)` database open to unauthenticated reads | FIXED, verified | Before: `GET .../documents/probe/x` without credentials returned 404 (read allowed). Deny-all `firestore.rules` deployed; same request now 403 PERMISSION_DENIED. The app never used Firestore (D2). |
| Admin mode required legacy routes (server-side password sign-in `/auth/login`, `/auth/register`) | FIXED | `LEARNLITE_ADMIN_ROUTES`; live check on a test instance: `/auth/login` and `/auth/register` 404, `/admin/*` 401 without a token, forged token 401, CORS refuses other origins. |
| `start_admin_server.ps1`: UID in the script, `CORS_ORIGINS=*` | FIXED | UID from parameter, environment or a local file; exact origins only. |
| Shared sign-in with role routing | DONE (automated) | `GET /auth/role`; `RoleRouter`; 13 app tests (`test/admin/shared_login_test.dart`), 11 server tests (`test_shared_login.py`). Not yet run on a phone with a real admin account. |
| Admin provisioning (two Admin accounts) | BLOCKED (owner) | `provision_admin.py` + 4 tests. Needs the two email addresses, owner verification, and a service-account file or a Super Admin in the console (OWNER_ACTIONS.md §12). |
| Tests | PASSED | `verify.ps1`: analyze clean, 316 app tests pass; backend 97 tests pass (includes a live Ollama `qwen2.5:3b` reply). |
| Release APKs (arm64-v8a, armeabi-v7a, x86_64) | BUILT, not installed | Signed with the upload key (SHA-1 `16:98:E5:…:71:70`), package `com.example.learnlite`, versionCode 2001. Copied to `release/2026-11-28/`. Built without a classroom address (offline build). |
| Admin web release build | BUILT, served locally (HTTP 200) | Not signed in through a browser in this audit. Not deployed. |
| Running server on port 8000 | OWNER ACTION | Old code with legacy routes; restart with the new script (OWNER_ACTIONS.md §11). |

---

## Session 2026-12-05: seven-phase audit, owner decisions and first physical-phone pass

Branch `feat/hybrid-tutor`. The changes below are **uncommitted** (for the owner's review). Commits `35265d4` and `090e2b7` are local and not pushed.

### December work recorded here for the first time

`36bf4b4` Ollama starts automatically when the Tutor opens · `5bc3bde` still-needed words in module lessons · `aba98d3` shorter offline sign-in error · `adec66f` role checked before the avatar step · `b3523fc` **guest mode removed** · `2b65d9c` categorized Subanen Dictionary A–Z (5,331 flashcards) · `0321160` snapshot commit that also brought in the **Firestore learner backup** · `f95e567` bridge hardened for Cloudflare Tunnel · `d0315be` hybrid Tutor routing and saved Tutor conversations (SQLite v4) · `c2292b9` token refresh on 401 · `59587be` startup-task fix · `6f32be9` beta feedback fixes · `35265d4` word-only answers for Subanen word questions · `090e2b7` optional online Tutor via OmniRoute (off).

### Audit against the original seven phases (`mobile/.cursor/rules/Phase.md.txt`)

| Phase | Status after this session |
|---|---|
| 1 Firebase Authentication | Implemented; verified on the Auth emulator only. Live-project checks (Console shows the user, registration email) still open (OWNER_ACTIONS §4). |
| 2 SQLite | Complete (v1→v4 migration and persistence tests). |
| 3 Auth ↔ SQLite | Implemented; integration test not re-run since guest removal and the Firestore backup. Data survived a force-stop and an app update on the phone. |
| 4 Offline modules | Partially complete: everything except pronunciation audio (0 of 251 recordings). Verified in airplane mode on the phone. |
| 5 AI Tutor | Complete for local/LAN use; now also answered on the phone (over USB). |
| 6 UI/UX and testing | Partially complete: phone pass started (below). |
| 7 Build and docs | Partially complete: release 1.0.4 (versionCode 2007) built and installed on the phone; docs reconciled. |

### Owner decisions (2026-12-05)

- **D2 revised:** keep the Firestore learner backup (MASTER_ROADMAP.md).
- **D10:** keep the online AI backend code, switched off; not approved for learners.

### Physical-phone pass (vivo V2344, Android 14)

Signed in as the owner's test learner account. Installed build at the start: 1.0.3 (versionCode 2006), signed with the release key (SHA-256 `9b32465d…0e2cc4dc`), Tutor address `http://127.0.0.1:8000` (USB, `adb reverse tcp:8000 tcp:8000`).

| Checklist item | Result |
|---|---|
| Cold start (release) | PASS: 1.5 s online, 0.66 s offline, 1.0 s after the update |
| Session survives restart and offline relaunch | PASS |
| Five tabs; Back from a tab to Home; Back on Home leaves the app | PASS |
| Airplane mode: lesson word cards, flashcards (reveal, next), dictionary ("gempya": 5 results, Pending review; nonsense word: "No matching word found") | PASS |
| Word-list PDF made and opened offline (15 pages, 251 entries, 0 verified) | PASS |
| Tutor offline: friendly message, Retry, saved conversation kept | PASS ("refused the connection" is correct for the USB build's 127.0.0.1 address) |
| Tutor reply from `qwen2.5:3b` ("What is a flashcard?") | PASS, about 16 s |
| Lesson quiz: 3 right, 2 wrong shows "3 / 5 · 60%", 3 correct / 2 incorrect, +18 XP (quiz +3, lesson +10, daily bonus +5) | PASS |
| XP 18→36, lessons 1→2, module 1/6→2/6, streak 1→2 days (last activity was the previous day), Home "Your last lesson is complete" | PASS, kept after force-stop |
| Character editor: Cancel restores; system Back restores and stays; Save shows "Character saved." and Home updates; reopening starts from the saved look; original look restored afterwards; no ANR | PASS |
| Update 1.0.3 → 1.0.4 with `adb install -r` (same key): XP, streak, lessons, avatar kept | PASS |
| Text at 1.3× and 2.0× | FAIL at 2.0× before the fixes (clipped labels), PASS after |
| Registration, email verification, wrong password, sign-out/in, unverified email, admin vs learner, Tutor error paths with the server stopped | NOT RUN: need the owner's accounts and inbox |
| Message over 4,000 characters | INCONCLUSIVE on the device (adb typing dropped characters; 2,887 arrived). The field has `maxLength: 4000`, the gateway refuses longer text and the server answers 413 (tests) |
| Tutor with the phone offline (Wi-Fi not connected, mobile data off) after about an hour | "Check your internet connection": the Firebase ID token (about 1 hour) cannot be refreshed without the Internet, so a USB-only Tutor stops working once the token expires. Expected; worth stating in the Tutor setup notes |

### Defects found and fixed (tests added; verified on the phone with 1.0.4)

| # | Defect | Fix | Test |
|---|---|---|---|
| P1 | Offline Content said "Your progress stays on this phone and is not sent anywhere", untrue with the Firestore backup | Wording now says sync sends nothing to the teacher and that progress is backed up to the learner's own account | `phone_pass_fixes_test.dart` |
| P2 | A new short question ("What is a flashcard?") was treated as a follow-up, so the previous question's word ("mekpetail = To love") and lesson were attached to the reply | `isTutorFollowUp` now needs a reference back ("and…", "why", "it/that", "another", "example"…); the vocabulary re-search with earlier questions runs only for follow-ups | `phone_pass_fixes_test.dart` (3 tests); existing follow-up tests unchanged and passing |
| P3 | At the largest font size (2.0×) Profile stat tiles clipped "Lessons completed" and the Quiz toggles clipped their labels | At 1.5× text or more: one stat tile per row; the toggles stack vertically | `widget_test.dart`, `vocabulary_practice_screen_test.dart` |
| P4 | A release build without the release key was silently signed with the debug key (could force an uninstall that deletes learner data) | The build now stops with an error unless `LEARNLITE_ALLOW_DEBUG_SIGNED_RELEASE=true` | Release build with the key verified; the failure path was not exercised |

Checked and not changed: the daily-quest "+5 XP earned" is already inside "Lesson completion XP: +15"; flashcard Previous/Next sit below the fold on a 720×1612 screen but scroll into view.

Open (not changed, owner decision): Home rebuilds on every tab switch, so "Continue learning" shows a skeleton for about 2–4 s each time (`app_navigation.dart` `_buildDestination` creates a new `DashboardScreen`).

### Verification (2026-12-05)

| Check | Result |
|---|---|
| `verify.ps1` (analyze + tests) | Analyze clean; **569/569** Flutter tests (563 + 6 new) |
| Backend `python -m unittest discover -s tests` | **234/234**, including a live `qwen2.5:3b` reply (run before this session's app changes; no backend code changed) |
| Release build | `flutter build apk --release --split-per-abi --target-platform android-arm64` with `LEARNLITE_API_BASE_URL=http://127.0.0.1:8000` and `LEARNLITE_ALLOW_LAN_HTTP=true`: `com.innobytes.learnlite` 1.0.4, versionCode 2007, release key `9b32465d…` |
| Production probes | Vercel `/health` 200, `/admin/*` 401, `/docs` and legacy routes 404; **no CORS for `learnlite-f1dd5.web.app`**, so the Firebase-hosted web app cannot call the API (OWNER_ACTIONS §13) |
