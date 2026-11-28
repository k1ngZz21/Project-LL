# Phase 8: Physical-device checklist

Use this on a real phone, for example the TECNO Spark Go 2 (Android 15). For each item, record **PASS**, **FAIL** (with what you saw), or **N/A**, plus the date. Only results recorded here count as physical-device verification. Unit tests and emulator runs are tracked separately in [PHASE_PROGRESS.md](../PHASE_PROGRESS.md).

Device: ______________________ Android: ______ APK file and build date: ______________________

## 0. Before you start

- [ ] **Use the new APK.** The APKs in `release/` predate the 2026-11-21 work. For offline testing, use the 2026-11-21 build without a Tutor address: `mobile/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`. For the Tutor, rebuild with steps 0a–0d **on a private network**.
- [ ] Back up the release key first (OWNER_ACTIONS.md §1).
- [ ] Remember that a release-signed APK cannot be installed over a debug-signed LearnLite. Uninstalling first **deletes that phone's local progress**.

### Tutor setup (do it yourself; it was not done for you)

0a. **Find the PC's Wi-Fi IPv4 address.** Do not assume it. It changes with DHCP.
   ```powershell
   Get-NetIPAddress -AddressFamily IPv4 | Where-Object InterfaceAlias -match 'Wi-Fi' | Select-Object IPAddress
   ```
   Use the Wi-Fi adapter's address, not a VirtualBox (`192.168.56.x`), WSL, or VPN address. The phone must be on the same Wi-Fi network.
   **The network must be one you control** (your router or a phone hotspot), set to **Private** in Windows. Do not use public or coin-operated Wi-Fi. On 2026-11-21 the PC was on "GALVEZ PESOWIFI" (`10.0.10.5`, **Public**), which is not suitable.

0b. **Allow the bridge through Windows Firewall.** Run PowerShell as Administrator, Private profile only:
   ```powershell
   New-NetFirewallRule -DisplayName "LearnLite Tutor bridge (TCP 8000)" -Direction Inbound -Protocol TCP -LocalPort 8000 -Action Allow -Profile Private
   ```
   The Wi-Fi network must be set to **Private** in Windows settings. To remove the rule later:
   `Remove-NetFirewallRule -DisplayName "LearnLite Tutor bridge (TCP 8000)"`.

0c. **Start Ollama and the bridge.** From `backend/`, using the venv described in the README:
   ```powershell
   ollama list            # qwen2.5:3b must be listed
   $env:FIREBASE_ENABLED = "true"
   $env:FIREBASE_PROJECT_ID = "learnlite-f1dd5"
   .venv\Scripts\python -m uvicorn learnlite_api.main:app --host 0.0.0.0 --port 8000
   ```
   Check from the phone's browser: `http://<PC-IP>:8000/health` shows `"status":"ok"`.

0d. **Build the APK with that address.** Replace `<PC-IP>` with the address from 0a:
   ```powershell
   cd mobile
   flutter build apk --release --split-per-abi --dart-define=LEARNLITE_API_BASE_URL=http://<PC-IP>:8000 --dart-define=LEARNLITE_ALLOW_LAN_HTTP=true
   ```
   Install `build\app\outputs\flutter-apk\app-arm64-v8a-release.apk`. Use `app-armeabi-v7a-release.apk` on an older 32-bit phone.
   Plain HTTP sends the sign-in token unencrypted, so use it only on a trusted classroom network.

## 1. Installation and first launch

- [ ] Installs without a warning other than Android's "unknown source" prompt.
- [ ] The launcher shows "LearnLite" with its icon.
- [ ] First launch reaches the login screen. Time from tap to login screen: ______ s.
- [ ] The login screen heading is "Log in to your account" (not "Welcome back"), and the offline option reads "Try the lessons without an account".

## 2. Registration, email verification, login, logout

- [ ] Create Account: the form validates empty fields, a weak password, and mismatched passwords.
- [ ] Android Back on Create Account returns to the login screen (it does not close the app).
- [ ] There is no "Step 1 of 1"; the learning preference **Both** is preselected; "Read" opens the Terms dialog.
- [ ] The launch screen is dark (not white) before the login screen.
- [ ] Registering with your own email shows the email-verification screen.
- [ ] The verification email arrives. After clicking the link, "I've verified" continues to avatar setup.
- [ ] Sign out, then sign in again: you land on Home with the same name and avatar.
- [ ] A wrong password shows a clear message, not raw error text.

## 3. Home greeting

- [ ] A brand-new account shows "WELCOME" and a new-user greeting such as "Welcome to LearnLite!".
- [ ] After completing a lesson and returning to Home, the greeting is "GREAT WORK" or "MILESTONE".
- [ ] After a quiz below 60%, the greeting is "KEEP PRACTICING" and names the lesson or category.
- [ ] Switching tabs and returning to Home keeps the same wording in one session.
- [ ] Closing and reopening the app may change the wording, but not the situation it describes.

## 4. Navigation and Android Back

- [ ] All five tabs (Home, Lessons, Quiz, Progress, Profile) open quickly.
- [ ] Back on a secondary tab returns to Home. Back on Home leaves the app.
- [ ] Back from a lesson, the dictionary, Settings, and the AI Tutor returns to the previous screen.

## 5. Lessons and flashcards

- [ ] Lessons lists the workbook modules. A lesson shows word cards with review status.
- [ ] Previous and Next move through a lesson; leaving and returning resumes at the same lesson.
- [ ] Flashcard/vocabulary practice works: flip, mark learned, bookmark.

## 6. Dictionary

- [ ] It opens with "Look up a word" and a small "Works offline" chip, with no Offline content card.
- [ ] Searching "gempya" (Subanen → English) lists results with a count and "Pending review" badges.
- [ ] Changing the From/To languages works. A nonsense word shows "No matching word found".
- [ ] Browse vocabulary opens the full list.

## 7. Character editor

- [ ] Profile shows one avatar with an "Edit Character" button.
- [ ] Edit Character opens the editor. The preview stays visible at the top while you scroll the options.
- [ ] Each option (gender, skin, hair, hair colour, outfit, woven band, accessories, background, Surprise me) changes the preview immediately and shows "Unsaved changes".
- [ ] **Cancel** restores the saved look.
- [ ] **System Back** in the editor restores the saved look and stays on the screen.
- [ ] **Save Character** shows "Character saved."; the Profile tab and Home show the new look.
- [ ] Reopening the editor starts from the saved look.
- [ ] The app stays responsive (no "isn't responding" dialog). Note any lag: ______. This is the device recheck of the emulator ANR; a repaint fix was applied on 2026-11-21.

## 8. Quiz scoring and progress persistence

- [ ] Take a lesson quiz. The result shows correct/total and a percentage, for example "3 / 5 · 60%".
- [ ] XP, level, streak, and lessons completed update on Home and Progress.
- [ ] Badges and Rewards reflect the new progress.

## 9. Offline learning

- [ ] Turn on airplane mode (Wi-Fi and data off).
- [ ] Lessons, word cards, quizzes, the dictionary, vocabulary practice, and the word-list PDF all work.
- [ ] A quiz taken offline saves its score.
- [ ] The Tutor shows a clear, friendly error (not raw text), with Try again.

## 10. App restart

- [ ] Force-stop the app (or restart the phone) and reopen it while still offline.
- [ ] You are still signed in, and progress, XP, avatar, and quiz results are unchanged.
- [ ] Turn the network back on. Nothing is lost (there is no cloud sync, by decision D2).

## 11. AI Tutor over Wi-Fi (needs 0a–0d)

- [ ] The phone's browser loads `http://<PC-IP>:8000/health`.
- [ ] Open the AI Tutor and ask "What is a flashcard?". A reply from `qwen2.5:3b` appears within about 100 s.
- [ ] A vocabulary question (for example "good morning") lists the shared workbook entries under the reply as Pending review.
- [ ] Reply time: ______ s.

## 12. Error and retry handling

- [ ] **Bridge stopped** (Ctrl+C on the PC): "refused the connection … bridge is running"; Try again works after a restart.
- [ ] **Ollama stopped:** "The local AI tutor is unavailable…"; Try again works after starting it.
- [ ] **Phone on a different Wi-Fi network or mobile data:** "cannot be reached" or "took too long"; no raw error text.
- [ ] **Very long message** (paste more than 4,000 characters): a clear refusal, and the app does not crash.
- [ ] **Many quick questions** (more than 12 in one minute): "You are asking questions very quickly..."; it works again after a minute.

## 13. Responsiveness and performance

- [ ] Cold start to first screen: ______ s (release build).
- [ ] Scrolling the vocabulary list and the lesson list is smooth.
- [ ] No "isn't responding" dialog during the whole pass.
- [ ] Text is readable at the phone's default font size and at the largest font size, with no overflow stripes.

## Result

Overall: PASS / FAIL. Defects found (screen, steps, what happened):

1.
2.
3.
