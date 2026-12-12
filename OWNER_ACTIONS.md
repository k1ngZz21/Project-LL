# Owner actions

These steps change live accounts or need your credentials, inbox or phone, so
they were prepared but not performed. Each lists exactly what to do and how
to check it worked. Status is tracked in [PHASE_PROGRESS.md](PHASE_PROGRESS.md).

## 1. Back up the release key (do this first)

The upload keystore was created on 2026-11-20 by
`mobile/tool/create_release_keystore.ps1`:

```
%USERPROFILE%\.learnlite-signing\learnlite-upload.jks
%USERPROFILE%\.learnlite-signing\key.properties   (contains the password)
```

- Copy **both files** to a safe offline place (encrypted USB drive, or a
  password manager's file attachment). If they are lost, a published app can
  never be updated under the same signature.
- Never commit them, email them or put them in OneDrive.
- Certificate fingerprints (public, safe to share):
  - SHA-1: `16:98:E5:0A:3D:83:52:5E:11:10:A0:D4:EF:D3:26:18:2B:15:71:70`
  - SHA-256: `9B:32:46:5D:FC:5F:06:F4:F5:D0:18:3F:B1:BF:55:90:95:92:BC:12:F5:0F:A1:C0:75:0E:3B:F0:0E:2C:C4:DC`

Release builds now use this key automatically. **An APK signed with it cannot
be installed over a debug-signed LearnLite** (Android refuses a signature
change). Uninstalling the old app first deletes its local progress, so move
a device to the release build only when that is acceptable.

## 2. Permanent application ID (done 2026-11-28)

The permanent Android application ID is **`com.innobytes.learnlite`**
(owner-approved; it can never change after publishing). It replaced the
Flutter template default `com.example.learnlite`, which Google Play rejects.

| Item | Value |
|---|---|
| `applicationId` (`mobile/android/app/build.gradle.kts`) | `com.innobytes.learnlite` |
| Firebase project | `learnlite-f1dd5` (number 593696228310) |
| Firebase Android app (new) | `1:593696228310:android:d2de97fc53f294eff8da77`, package `com.innobytes.learnlite` |
| Fingerprints registered on the new app | Release SHA-1 `16:98:E5:…:71:70`, release SHA-256 `9B:32:46:…:C4:DC`, debug SHA-1 `3E:BD:A3:…:96:1B` |
| Firebase Android app (old, kept) | `1:593696228310:android:1538c1fb05efbd67f8da77`, package `com.example.learnlite`, no fingerprints. Not deleted; it is no longer used by new builds. |

`mobile/android/app/google-services.json` was downloaded from Firebase and
holds both Android apps. The Google Services plugin picks the entry that
matches `applicationId`. Verified in the release APK and AAB: package
`com.innobytes.learnlite`, Firebase App ID `…d2de97fc53f294eff8da77`, signed
with the release key above.

**The Kotlin `namespace` stays `com.example.learnlite` on purpose.** The
namespace only names the generated `R`/`BuildConfig` classes and resolves
`.MainActivity` in the manifest; Google Play and Firebase use the
`applicationId`. Keeping it avoids moving `MainActivity.kt` (still in
`android/app/src/main/kotlin/com/example/learnlite/`). Change the namespace
and that folder only together, if ever.

Still to do:
1. Install the new build on a phone and check registration, the
   verification email, sign-in and sign-out (Firebase production sign-in
   with the new ID has not been tested yet).
2. After the first AAB upload, copy the **app signing key** SHA-1 and
   SHA-256 from Play Console → Test and release → App integrity, and add
   them to the new Firebase app:
   ```powershell
   firebase apps:android:sha:create 1:593696228310:android:d2de97fc53f294eff8da77 <PLAY_SHA1> --project learnlite-f1dd5
   firebase apps:android:sha:create 1:593696228310:android:d2de97fc53f294eff8da77 <PLAY_SHA256> --project learnlite-f1dd5
   ```
   Then download `google-services.json` again
   (`firebase apps:sdkconfig android 1:593696228310:android:d2de97fc53f294eff8da77 --project learnlite-f1dd5 --out mobile\android\app\google-services.json`).
   Without this, sign-in fails in copies installed from Google Play.

Local progress is stored per application ID, so phones that had
`com.example.learnlite` keep it as a separate app and start fresh under the
new ID (accounts are kept in Firebase). Uninstall the old app only when its
local progress is no longer needed.

## 3. Restrict the Firebase API key

The Android key in `google-services.json` is public by design, but it should
only work for LearnLite. In Google Cloud Console → APIs & Services →
Credentials → the "Android key (auto created by Firebase)":

1. **Application restrictions:** Android apps → add package name
   `com.innobytes.learnlite` with SHA-1 `16:98:E5:…:71:70` (release), your
   debug SHA-1 `3E:BD:A3:…:96:1B`
   (`keytool -list -v -keystore %USERPROFILE%\.android\debug.keystore -alias androiddebugkey -storepass android`)
   so test builds keep working, and, after the first upload, the Google Play
   app signing SHA-1 (§2).
2. **API restrictions:** restrict to *Identity Toolkit API* and *Token Service
   API* (all LearnLite uses).
3. Check: sign in on a debug build and on a release build. If sign-in fails
   with "API key not valid", a fingerprint or package name is missing.

Also in Firebase Console → Authentication → Settings: keep only the
Email/Password provider enabled, and turn on email enumeration protection.

## 4. Real-account checks (Phase 2)

Automated checks against the Firebase Auth emulator cover register,
duplicate email, invalid email, weak password, wrong password, logout,
account isolation, quiz with an account, a deleted account and no network
(`mobile/integration_test/auth_flow_test.dart`). What remains needs your
inbox and the live project:

1. On a phone or emulator, register account B with an email you can open;
   click the verification link; sign in.
2. Take one lesson quiz as B; confirm the result shows e.g. "3 / 5 · 60%".
3. Sign out, sign in as account A; confirm A's XP and lessons are unchanged
   and B's quiz is not shown.
4. Firebase Console → Authentication → Users: both accounts are listed.

## 5. Physical phone pass (Phase 8)

**Updated 2026-11-21:** follow [docs/PHASE8_DEVICE_CHECKLIST.md](docs/PHASE8_DEVICE_CHECKLIST.md).

**Tutor network blocker (2026-11-21):** the PC is on "GALVEZ PESOWIFI"
(`10.0.10.5`), which Windows classifies as a **Public** network. Coin-operated
public hotspots usually block traffic between devices, and plain HTTP there
would expose learners' sign-in tokens. You chose to wait for a private network.
For the Tutor test, put the PC and the phone on a Wi-Fi router or phone
hotspot that you control, set that network to **Private** in Windows
(Settings > Network & internet > Wi-Fi > the network > Private), and then
follow checklist steps 0a-0d. Offline features can be tested now with the
APKs built without a Tutor address.
The APKs in `release/` predate the 2026-11-21 work, so build a new one with
the checklist's step 0d. You must do the Tutor setup yourself (it was not
done for you): find the PC's current Wi-Fi IP, add the firewall rule for TCP
8000, start the bridge, and build with that IP.

Earlier instructions, kept for reference: install `release/LearnLite-1.0.0-arm64-v8a.apk` on the TECNO Spark Go 2 (use
the universal APK if Android says the app is not compatible). Android will
refuse it over the old debug build because the signature differs; uninstalling
that build first deletes the phone's local progress. Then: register or sign
in, open a lesson, take a quiz, use flashcards, open Offline downloads →
"Subanen word list (PDF)" → download → Open, switch to airplane mode and
repeat, restart the phone and confirm progress is still there. For the
Tutor, run the bridge on the PC (README) and allow TCP 8000 in Windows
Firewall.

## 6. Source materials still needed

No licensed Subanen pronunciation audio or published dictionary exists in
the project, and none could be found that may be redistributed. LearnLite
will not invent either. To add them:

- **Audio:** recordings by a fluent speaker who agrees to their use (written
  permission), one file per workbook entry, named by its workbook row. The
  full list of the **251 entries** that need a recording, with a suggested
  file name for each, is in
  [docs/AUDIO_RECORDING_INVENTORY.csv](docs/AUDIO_RECORDING_INVENTORY.csv).
  None exist yet. Admins
  can attach audio per entry in the Dictionary admin screen today.
- **Review:** a fluent speaker marks entries verified in the admin screen;
  the word-list PDF and dictionary then show "Verified".

## 7. Optional: revoked-token checking on the Tutor bridge

Today the bridge verifies every Firebase ID token's signature, project,
issuer, expiry and verified email, but it **cannot tell whether a token was
revoked** (for example after "sign out everywhere" or a disabled account) until
the token expires, which takes up to 1 hour. Checked 2026-11-21:
`FIREBASE_ADMIN_CREDENTIALS` is not set and no service-account file exists.

To enable it:

1. Firebase Console → Project settings → Service accounts → *Generate new
   private key*. Save the JSON **outside OneDrive and git**, for example
   `C:\secure\learnlite-admin.json`, readable only by your user.
2. Before starting the bridge:
   `$env:FIREBASE_ADMIN_CREDENTIALS = "C:\secure\learnlite-admin.json"`.
3. Never commit, email or share this file; it grants admin access to the
   Firebase project. If it leaks, delete the key in the Console.

## 8. Approve the Terms and Conditions text

Registration asks learners to agree to the Terms and Conditions, but no
approved text exists in the project. The "Read" link now opens a short
statement of what the app actually does with data (Firebase Authentication
for login, learning data on the device plus the account's own Firestore
backup (D2 revised; wording updated 2026-12-05), Tutor questions only to the
classroom computer, vocabulary pending review) and says the full terms are
not published yet. Provide the approved text (or a link to it), and it will
replace that statement. It was not written for you, because legal wording
must come from you or your institution.

## 9. Decide on the launcher icon

The launch screen now uses the app's dark background. The launcher icon is
still the orange "L" speech bubble, while the app itself uses the red, gold,
and black diamond mark. Decide which mark represents LearnLite; replacing the
icon is a small change once you decide.

## 10. Admin interface (web build) — after the 2026-11-28 merge

The separate `admin LL` app is now the web build of `mobile/` (see
[docs/ADMIN_MIGRATION.md](docs/ADMIN_MIGRATION.md)). A Firebase **Web app**
"LearnLite Admin" (`1:593696228310:web:05b9de42c02417eef8da77`) was
registered in `learnlite-f1dd5` for it. Its browser key
(`AIzaSyCKk9-…ZWBZk`) is separate from the Android key, so restricting the
Android key (§3) no longer affects the admin.

1. **Restrict the browser key:** Google Cloud Console → Credentials → "Browser
   key (auto created by Firebase)": Application restrictions → Websites → add
   the origins you serve the admin from (for example `http://localhost:5000/*`);
   API restrictions → *Identity Toolkit API* and *Token Service API*.
2. **First real admin sign-in:** run `backend\start_admin_server.ps1 -Web` (§11),
   then the admin (README → "Admin interface (web)") and sign in with the
   account in `FIREBASE_ADMIN_UIDS`. Check Dashboard, Modules, Dictionary,
   Security and Sign out.
3. **Delete `C:\admin LL`** once step 2 works. It is not under git, so the
   deletion cannot be undone; everything it held is in `mobile/` or listed in
   the migration log.
4. **Phone check of the student build:** the emulator could not show the
   release build on 2026-11-28 (system ANRs). Install
   `mobile\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk` on a phone
   and sign in.

## 11. Restart the classroom server with the new settings (2026-11-28)

The server running on this PC on 2026-11-28 (`backend\.venv`, port 8000) was
started before the release audit with the legacy routes on, which also serve
a server-side password sign-in (`/auth/login`) and account creation
(`/auth/register`). It was left running. Stop it (Ctrl+C in its window) and
start it again with `backend\start_admin_server.ps1` (add `-Web` for the admin
in a browser). The Super Admin UID now comes from
`%LOCALAPPDATA%\learnlite_backend_data\admin_uids.txt` (created with your
existing UID) instead of the script.

## 12. Two Admin accounts

Needed from you: the two email addresses (ADMIN_EMAIL_1, ADMIN_EMAIL_2). No
accounts were created and no passwords were chosen. For each address:

1. The account owner opens the LearnLite app → Create account, with their
   own password. Firebase sends the verification email; they open the link.
   (Already registered? Sign in; the app offers to resend the email.)
2. Confirm and grant, either:
   - Admin console (as Super Admin): Security → Administrators → Add, paste
     the UID (Firebase Console → Authentication → Users), role **Admin**; or
   - with a service-account file (§7):
     `python backend\provision_admin.py status <email>` must show
     `email_verified: True`, then
     `python backend\provision_admin.py grant <email> --role ADMIN`.
3. The owner signs in on the phone (or the web admin): the app opens the
   admin dashboard with the role "Admin". Check that Security → Roles and
   Security settings cannot be changed (Super Admin only).

## 13. Production web app cannot reach the API (CORS) — added 2026-12-05

`https://learnlite-f1dd5.web.app` calls `https://project-ll-kappa.vercel.app`
from another origin, but the Vercel server sends no CORS headers (checked
2026-12-05 with a preflight from that origin: no
`Access-Control-Allow-Origin`). So the hosted web app's admin, Tutor and
content sync fail in the browser. The same-origin web app on Vercel itself
(`/` and `/admin`) is not affected. Choose one:

- In the Vercel project `project-ll` → Settings → Environment Variables
  (Production), set
  `CORS_ORIGINS=https://learnlite-f1dd5.web.app,https://learnlite-f1dd5.firebaseapp.com`
  and redeploy; or
- stop using Firebase Hosting for the web app and use the Vercel address only.

Remember the Vercel limits in docs/DEPLOYMENT.md: storage in `/tmp` is
temporary (admin sessions, audit log and reports can be lost) and the Tutor
cannot run there.

## 14. Rest of the physical-phone pass — added 2026-12-05

Done on 2026-12-05 on the vivo V2344 (PHASE_PROGRESS.md, last section):
offline learning, quiz, avatar, Tutor over USB, large text, and an update
that kept all data. Still needs you, with your accounts:

1. Register a new account with an email you can open; verify it; check it
   appears in Firebase Console → Authentication (also closes §4).
2. Wrong password shows a clear message; sign out (the app asks first) and
   sign back in.
3. Unverified email stays on the verification screen after a restart.
4. Admin vs learner on the phone once §12 is done.
5. Tutor error paths: stop the server on the PC while the Tutor is open,
   then start it again and tap Try again.

The phone's Wi-Fi did not reconnect by itself after airplane mode was
turned off during the test; reconnect it in Settings → Wi-Fi if it is
still off. `adb reverse tcp:8000 tcp:8000` (for the Tutor over USB) ends
when the cable is unplugged. The phone locked itself at the end of the test, so two things are left
on it: the AI Tutor's unsent message box still holds about 2,900
characters of test text ("abcdefghij…"), which you should delete by hand,
and the "Subanen word list (PDF)" download (85 KB), which you can keep or
remove under Settings → Manage offline content.

## 15. Review and commit the 2026-12-05 changes

The fixes and document updates from 2026-12-05 are **not committed**
(`git status` on `feat/hybrid-tutor`). Commits `35265d4` and `090e2b7` are
local only. Review, then commit and push when you are ready.

## 16. Deploy the Firestore backup rules — added 2026-12-05

The live project still has the deny-all rules from 2026-11-28, so every
backup read and write is refused (`PERMISSION_DENIED` on the phone,
2026-12-05 17:17) and **account deletion fails for every account** (it
deletes the backup first). The reviewed rules are in `firestore.rules`
(owner-only, verified email, part IDs `0`–`39`, field types checked,
everything else denied) and pass `firestore_tests/` (12 tests).

1. Review `firestore.rules`, then run the tests (see firestore_tests/README.md):
   `firebase emulators:exec --only firestore --project demo-learnlite "python -B -m unittest discover -s firestore_tests -v"`
2. Deploy: `firebase deploy --only firestore:rules --project learnlite-f1dd5`
3. Firebase Console → Firestore → Rules: the new text and today's publish
   time. In the Rules Playground, `get /learner_backups/U` as U with a
   verified email is allowed; as another UID, signed out, or unverified it
   is denied; `create /learner_backups/U/parts/40` is denied.
4. Phone: sign in, finish a flashcard or quiz, wait about 5 seconds, then
   `adb logcat -d | findstr /i "PERMISSION_DENIED"` shows nothing new, and
   Console → Firestore → Data shows `learner_backups/<your uid>` with a
   `parts` subcollection.

## 17. Remove learner data stored on servers by earlier releases

The app sends no learner progress to the classroom server (the
only online copy is the learner's own Firestore backup, §16): progress reports
(`POST /content/progress`) are off on the phone and on the server, and the
progress backup (`/learner/backup`, branch `fix/tester-priority-1` only) is
not included. Data that servers received **before** this release is still
stored there until you remove it:

| Table | Written by | Holds |
|---|---|---|
| `learner_reports` | Progress reports (D8), any server since 2026-11-28 | UID, email, display name, username, progress summary, most-missed words |
| `learner_backups` | Progress backup, only servers run from `fix/tester-priority-1` (for example a Vercel deployment of that branch) | UID, full name, nickname, avatar, lessons, quizzes, word progress |

For each server you ran (the classroom PC, and any Vercel or other
deployment), with that server stopped:

1. Back up the database file first (the path is `LEARNLITE_DB_PATH`; on the
   classroom PC the default is `backend\data\learnlite.sqlite3`).
2. Delete the rows (needs `sqlite3`, or Python's `sqlite3` module):
   ```powershell
   py -3 -c "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); [c.execute(f'DELETE FROM {t}') for t in ('learner_reports','learner_backups') if c.execute('SELECT 1 FROM sqlite_master WHERE name=?',(t,)).fetchone()]; c.commit(); print('done')" backend\data\learnlite.sqlite3
   ```
3. Redeploy hosted servers from the release branch, so `/learner/backup`
   is gone and `/content/progress` answers 404. Do not set
   `LEARNLITE_PROGRESS_REPORTS=true`.
4. Delete the backup copy from step 1 once you no longer need it.

This cannot be undone. The admin Learners page will be empty afterwards.
