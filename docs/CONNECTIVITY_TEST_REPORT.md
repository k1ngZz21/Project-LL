# Connectivity awareness: build and test report

Status: **not committed, not deployed.** Waiting for the phone test below.

## Build

| Item | Value |
|---|---|
| Branch | `feat/hybrid-tutor` (uncommitted changes) |
| APK | `mobile/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` (26.2 MB) |
| SHA-256 | `B2BC21A34923D6E4FBFA5CF04D2318A804724249B57A88265FD01A4FB6DE99B7` |
| Version | 1.0.6, versionCode 2009 |
| Build command | `mobile\tool\build_classroom_apk.ps1 -ServerIp 192.168.1.12 -SkipHealthCheck` |
| Classroom server | `http://192.168.1.12:8000` (classroom Wi-Fi only; no tunnel address) |
| Permissions | `INTERNET`, `ACCESS_NETWORK_STATE` (new, from `connectivity_plus`) |

The LearnLite server was not running at build time, so the health check was
skipped. Start it with `--host 0.0.0.0` on port 8000 before testing. If this
computer's address changes from 192.168.1.12, rebuild.

## Automated checks

| Check | Result |
|---|---|
| `flutter analyze` | No issues |
| `flutter test` (whole app) | 597 passed, 0 failed |
| `test/connectivity_monitor_test.dart` | 18 passed: states, separate checks, no requests without a link, bounded retries, feature list, chip, messages |

## Phone test

Install: `adb install -r "mobile\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk"`
(or copy the APK to the phone). Sign in, open the home screen, then run each
case in order. Messages appear about 3 seconds after a change, at most one
every 30 seconds, so wait 30 seconds between cases.

| # | Setup | Expected | Result |
|---|---|---|---|
| 1 | Home Wi-Fi with Internet, server running | Chip shows **Online**. No message at start. Chip sheet: AI Tutor, new lessons, sign-in, backup all Available. | |
| 2 | Turn airplane mode on | Within a few seconds: chip **Offline**, message "You're currently offline". | |
| 3 | Still offline: open a lesson, take a quiz, search the dictionary, open a downloaded PDF | All work. XP and progress saved. | |
| 4 | Still offline: tap the chip | Lessons, quizzes, dictionary, PDFs, saved progress Available. AI Tutor, new lessons, sign-in, backup Unavailable. | |
| 5 | Turn airplane mode off | Chip back to **Online**, message "You're back online!". Progress from case 3 still there. | |
| 6 | Stop the LearnLite server, keep Wi-Fi with Internet | Within ~10 s (or tap Check again): chip **Limited**, message "Classroom computer unreachable". AI Tutor and new lessons Unavailable; lessons still work. | |
| 7 | Start the server again, tap **Check again** | Chip **Online**, message "Classroom computer reachable". | |
| 8 | Unplug the router's Internet (Wi-Fi stays up), server running | Chip **Offline** (Wi-Fi alone is not Internet). Sheet: AI Tutor **Available** (classroom Wi-Fi), sign-in and backup Unavailable. Note whether the Tutor answers: the server may need the Internet to check the sign-in token. | |
| 9 | Toggle Wi-Fi off and on 3-4 times quickly | At most one or two messages, no stack of messages, no frozen screen. | |
| 10 | Go offline, press Home, wait, come back online, reopen the app | State updates on return without a restart. | |
| 11 | Mobile data only (Wi-Fi off) | Chip **Limited** (server only on classroom Wi-Fi). Lessons work. | |
| 12 | Close and reopen the app with airplane mode on | App opens to the dashboard, chip **Offline**, one offline message. | |

Fail criteria: any learning feature blocked offline, any progress lost, a
spinner that never ends, a feature shown Available that then fails to
connect, or repeated messages on an unstable connection.

## Open decision before release

The app now sends contentless GET requests to `www.gstatic.com`,
`cp.cloudflare.com`, `identitytoolkit.googleapis.com` and
`firestore.googleapis.com` to check reachability. No account, token or learner
data is sent. `docs/PRIVACY_NOTICE_DRAFT.md` does not mention them yet.
