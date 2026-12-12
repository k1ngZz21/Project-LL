# Admin migration log (2026-11-28)

> **Update 2026-12-12:** the web admin interface and its own sign-in were
> removed. Every address, `/admin` included, now opens the one shared
> LearnLite sign-in; `features/auth/role_router.dart` opens the admin
> dashboard (`admin/screens/admin_shell.dart`) only after the server's role
> check and admin session. `admin/admin_app.dart`,
> `admin/screens/login_screen.dart` and `admin/data/session_vault.dart` no
> longer exist; the tables below describe the state on 2026-11-28.

The separate admin app `C:\admin LL\admin` (Flutter package `admin`, not under
git) was merged into the main LearnLite app `mobile/` (package `learnlite`).
The result is one Flutter app with two interfaces on one Firebase
Authentication:

| Build | Interface | Entry |
|---|---|---|
| Android | Student | `lib/entry/native_entry.dart` → `app/learnlite_app.dart` |
| Web | Admin | `lib/entry/web_entry.dart` → `admin/admin_app.dart` |

`lib/main.dart` chooses the entry with a conditional import, so the web
bundle does not contain the student code (SQLite, PDF, audio). The Android
APK does not run any admin code.

## Module map

| `admin LL/admin` | Destination in `mobile/` | Change |
|---|---|---|
| `lib/main.dart` (`AdminApp`, restore screen) | `lib/admin/admin_app.dart` | `main()` removed; `createAdminStore()` starts the shared Firebase. |
| `lib/data/admin_store.dart` | `lib/admin/data/admin_store.dart` | Uses the shared `FirebaseIdentity` instead of the Firebase REST client. Signs out of Firebase on sign-out and on refusal. |
| `lib/data/session_vault.dart` | `lib/admin/data/session_vault.dart` | Record version 2 has no Firebase refresh token (the plugin persists the sign-in). `flutter_secure_storage` replaced by `shared_preferences` (`PrefsSessionVault`). |
| `lib/learnlite/config.dart` | `lib/admin/learnlite/config.dart` | `FIREBASE_API_KEY` removed; Firebase options live in `lib/firebase_options.dart`. |
| `lib/learnlite/firebase_auth_rest.dart` | removed | Replaced by `lib/core/auth/firebase_auth_core.dart` (the one Firebase integration). |
| `lib/learnlite/learnlite_api.dart`, `models.dart` | `lib/admin/learnlite/` | Unchanged. |
| `lib/glassy/glassy.dart` | `lib/admin/glassy/glassy.dart` | Unchanged (admin glass theme). |
| `lib/screens/*` (shell, dashboard, modules, dictionary, security, settings, login) | `lib/admin/screens/` | Login screen reads `store.configurationError`; otherwise unchanged. |
| `test/widget_test.dart` (49 tests) | `test/admin/admin_console_test.dart` (55 tests) | Fake Firebase REST replaced by a fake `FirebaseIdentity`; 6 regression tests added. |
| `integration_test/windows_e2e_test.dart` | not migrated | Marked "TEMPORARY" in its header; Windows-only and tied to DPAPI secure storage and the REST client, neither of which exists now. Windows is not a deployment target. |
| `web/index.html` (loading screen) | `mobile/web/index.html` | Title "LearnLite Admin"; manifest updated. |
| `pubspec.yaml` deps `http`, `flutter_secure_storage` | `http` already in `mobile`; `flutter_secure_storage` not added | See session_vault above. |

## Shared authentication

- `lib/core/auth/firebase_auth_core.dart`:
  - `LearnLiteFirebase.initializeAuth()`: the one Firebase start-up (used by the student gateway and the admin store), including the Auth emulator option.
  - `FirebaseAuthErrors`: one set of user messages for Firebase error codes.
  - `FirebaseIdentity` / `PluginFirebaseIdentity`: the account operations the admin uses, over the same `firebase_auth` plugin as the student app.
- `lib/firebase_options.dart`: web defaults for the "LearnLite Admin" Web app (`1:593696228310:web:05b9de42c02417eef8da77`), registered in project `learnlite-f1dd5` on 2026-11-28 with the owner's approval. These are public client identifiers. Android is unchanged (`google-services.json`).
- Roles: decided only by the server (`FIREBASE_ADMIN_UIDS` bootstrap + admin registry in `admin_security.py`). The app never trusts a client-side role. Student sign-up creates a learner only.

## Removed (with reasons)

| Item | Reason | Checks |
|---|---|---|
| `mobile/lib/features/admin/` (4 screens) | Older local-only admin: edited the phone's SQLite and trusted a custom claim. Never routed (no import of `AdminAuthGate`). Superseded by the server-backed admin. | grep for imports: none outside the folder. |
| `AdminGateway`, `AdminResource`, `AdminModule`, `AdminDictionaryEntry`, `AdminDashboardSummary` (`content_gateway.dart`) and their `FirebaseAuthGateway` methods (`verifyAdministrator`, `fetchAdmin*`, `createAdminModule`, …) | Used only by the folder above and one test fake. | `LearningDatabase` methods they called are kept: they are used by seeding, sync and `learning_database_test.dart`. |
| `_FakeAdminGateway` in `test/widget_test.dart` | Fake for the removed interface. Its two tests now use a plain signed-in account and still check that the student app never shows admin screens. | |
| `file_picker` dependency | Used only by the removed local admin (uploads). | `grep package:file_picker` in `lib/`: 0. |
| `mobile/web/public/file.html` | Firebase Hosting placeholder ("Firebase Hosting is successfully configured") inside the Flutter web folder, so it shipped in every web build. Not referenced. | Root `public/` (the real hosting folder) kept. |
| Firebase REST client and `FIREBASE_API_KEY` define of the admin | Second authentication implementation. | |

Nothing was deleted from `C:\admin LL`. It is outside git; deleting it is
irreversible and is left to the owner (see "Remaining").

## Bugs found and fixed

| Bug | Fix | Test |
|---|---|---|
| The app could not be built for the web: `local_vocabulary.dart` uses a 64-bit FNV constant that JavaScript cannot represent, so `flutter build web` failed. | Web entry no longer pulls in student code (conditional entry import). The student hash is unchanged, so phones do not re-import vocabulary. | `flutter build web --release` succeeds. |
| Student `initialize()` returned `UnavailableAuthGateway` on web, so no LearnLite interface could sign in on the web. | Web runs the admin interface on the shared Firebase start-up. | Browser smoke test: Firebase answers on the web, wrong password shows "Email or password is incorrect." |
| No Firebase Web app existed in `learnlite-f1dd5`, so the plugin could not start on the web. | Registered "LearnLite Admin" Web app; options built in. | Same smoke test. |
| Admin sign-out left the browser's Firebase account signed in. With the plugin this would persist across visits on a shared computer. | Sign-out, server refusal and failed restore also sign out of Firebase. | `signing out also ends the Firebase sign-in in this browser`, `an account the server refuses is signed out of Firebase`. |
| Offline token refresh signed the admin out. | Only a non-offline token failure signs out; offline keeps the session and shows the error. | `Firebase unreachable while signed in keeps the session`. |
| Restore did not check that the stored session belongs to the account Firebase holds. | UID must match, then a forced token refresh, then `GET /admin/session`. | `a stored session of another Firebase account is not resumed`, `… with no Firebase sign-in left …`. |

## Remaining

- **`C:\admin LL`** (source, `backup-2026-11-24`, `build/`, `.dart_tool/`) still exists. Delete it once you accept this migration; everything it contained is either in `mobile/` or listed above as not migrated.
- **On-device check of the Android release build is blocked**: on 2026-11-28 the `LL_Tablet_API36` emulator installed and started the APK (process alive, Flutter engine up), but Android's own `system`, `systemui` and `wellbeing` processes kept hitting "isn't responding" dialogs, so no screen could be checked. This is the low-end emulator problem recorded earlier. Install `app-arm64-v8a-release.apk` on a phone to check.
- **Full admin sign-in with a real administrator account was not run** (no admin password was available). Covered by 56 widget tests against a fake server and backend `test_admin_access.py`; first real sign-in is an owner step.
- `backend/set_admin_claim.py` sets a custom claim that nothing reads any more (the removed local admin read it). Kept (owner decision, 2026-11-28); the claim is harmless.
- `.agents/skills` and `.claude/skills` are identical copies (AI-assistant skills). Kept: different tools read each location.
- Older APKs in `release/` (2026-11-20, pre-merge) were kept (owner decision). The verified post-merge APKs are in `mobile/build/app/outputs/flutter-apk/`.

## Post-merge cleanup (2026-11-28)

Checkpoint commit `5b81bfd` was made first (owner-approved).

| Item | Action | Space |
|---|---|---|
| `mobile/build/` | Deleted with `flutter clean` (owner-approved). Regenerated by the verification builds (release outputs only). | 3,251.6 MB → 1,100.8 MB |
| `mobile/.dart_tool/` | Deleted (owner-approved; `flutter clean` could not remove it while the IDE held it). Regenerated by `flutter pub get`. | 532.3 MB → 186.0 MB |
| `mobile/web/favicon.png` | Downscaled from 1254×1254 to 64×64 (same image). The original is in git history (`5b81bfd`). Only `web/index.html` references it. | 1.8 MB → 10 KB |

Kept by owner decision: `release/` APKs (97 MB), `C:\admin LL` including its
`build/` (1.49 GB) and `.dart_tool/` (813 MB), `backend/set_admin_claim.py`.

Not changed (report only):
- `.git` is 329 MB because old commits contain build output
  (`mobile/build_new/…`, including a 372 MB `libflutter.so`) and two 167 MB
  debug APKs in `mobile/phase4-output/`. Shrinking it means rewriting history
  and force-pushing, which needs a separate decision.
- `backend/.venv` (86 MB) is required to run the backend.
- `mobile/design_ref_badges.png` (92 KB) is unreferenced but tracked; kept as a design reference.
- The global Gradle and pub caches (`%USERPROFILE%\.gradle`, `%LOCALAPPDATA%\Pub\Cache`) are shared by every Flutter project and were not touched.

Workspace `C:\project LL`: 4,341.6 MB → 1,843.2 MB. Verified after cleanup:
analyze clean; 229 student and 56 admin tests passed; backend 74 tests OK
(Ollama live reply OK); web release built; release APKs arm64 20.9 MB,
armv7 18.6 MB, x86_64 22.3 MB, universal 57.6 MB (unchanged).
