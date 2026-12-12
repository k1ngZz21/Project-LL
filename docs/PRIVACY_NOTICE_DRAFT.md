# LearnLite privacy notice — DRAFT

> **Status: draft for human review. Not approved.** Since 2026-12-10 a
> plain-facts version (no legal wording) is shown in the app and accepted by
> each learner before the learner view opens (`mobile/lib/core/privacy_notice.dart`,
> IT311 PIT stage 8). It also covers sign-in records, refused requests,
> security reports, announcements and the classroom LAN HTTP connection.
> When the owner or DPO approves final wording, change the text there and
> raise `privacyNoticeVersion` so every learner accepts it again.
> The Cloudflare Tunnel mentioned below was removed; the AI Tutor paragraph
> must be corrected before this draft is used.
> This copy describes what the code on branch `feat/hybrid-tutor` does
> (updated 2026-12-05). Two things differ from branch
> `release/privacy-offline`: there is no guest mode, and each account's
> progress is backed up to Cloud Firestore (owner decision 2026-12-05, D2
> revised; see MASTER_ROADMAP.md).
> Items in `[brackets]` must be filled in by the project owner. Legal
> wording, the lawful basis for processing and the consent approach for
> minors must be decided by the owner or the institution's Data Protection
> Officer, not by the developers. The checklist at the end lists what the
> Philippine Data Privacy Act of 2012 (Republic Act No. 10173) may require;
> it is a starting point for that review, not legal advice.

## The notice (plain language, for learners and their parents or guardians)

**Who we are.** LearnLite is a learning app for the Subanen language and
culture, made by `[organisation name]`. Contact for privacy questions:
`[name or role, email address, postal address]`.

**What is on your phone.** Your learning is saved on your phone: your name
and nickname in the app, your avatar, XP, streaks, finished lessons, quiz
results, saved and learned words, dictionary searches and your AI Tutor
conversation. Android does not back it up to the cloud.

**Your online progress backup.** Once your email is verified, LearnLite
keeps a copy of your progress in your own account's backup on Google Cloud
Firestore, so it comes back if you reinstall the app or sign in on another
phone. The backup holds your profile (email, username, name, nickname,
avatar, learning preference, XP), your lesson progress and finished
lessons, your quiz results including the answers you chose, your learned
and saved words, and a history of finished lessons and quizzes. It does not
hold your dictionary searches or your AI Tutor conversation. Only you,
signed in to your account, can read or change it. `[Owner: confirm this
backup with the DPO, and state where Google stores it and for how long.]`

**Your account.** You need an account to use LearnLite. Accounts use Google
Firebase Authentication. Google stores your email address, your password, the name
you enter, and when you signed in. Your password is handled by Firebase
Authentication; LearnLite does not store it in its database.
Google is our service provider for sign-in and for the progress backup.
`[Add: where Google stores it, and link to Google's privacy terms.]`

**AI Tutor (optional).** If your class uses the AI Tutor, your question and
the workbook words that match it are sent to your classroom's computer, with
your sign-in so the computer knows you are a LearnLite learner. The Tutor
runs on that computer, not on an outside AI service. If your class reaches
that computer through a secure internet link (Cloudflare Tunnel), your
question travels encrypted through Cloudflare to get there. `[Owner: state who runs the
classroom computer and how long it keeps questions, if at all.]` An online
AI option exists on the classroom computer but is switched off and not
approved for learners (D10); this notice must be changed before it is ever
turned on.

**Lesson updates (optional).** Your phone can download new lessons from the
classroom computer. Only your sign-in is sent; your progress is not sent to
the classroom computer.

**Deleting your account.** In the app: Profile > Settings > Security >
Delete account. You need your password and an internet connection. This
first deletes your online progress backup, then your account from Google
Firebase, and removes your progress from this phone. If the backup cannot be
deleted, the account is kept and you are asked to try again. Progress of
other accounts on the same phone is kept.

**Children.** `[Owner/DPO: state the minimum age, whether a parent or
guardian must agree before a child makes an account, and how that agreement
is collected.]`

**Your rights.** `[DPO: list the data subject rights under the Data Privacy
Act (to be informed, to access, to object, to erasure or blocking, to
damages, to data portability, to correct, to file a complaint with the
National Privacy Commission) and how to use them.]`

**Changes.** `[Date of this notice and how learners will be told of changes.]`

## Facts the notice relies on (for the reviewer)

| Data | Where it is | Sent to | Code |
|---|---|---|---|
| Learning progress, profile, avatar, history, searches, Tutor conversation | Phone (SQLite `learnlite.db`) | See the backup row | `mobile/lib/core/learning_database.dart` |
| Same, in Android backups | Not backed up | — | `AndroidManifest.xml` (`allowBackup="false"`), `res/xml/data_extraction_rules.xml` |
| Email, password, display name, sign-in times | Google Firebase Authentication (project `learnlite-f1dd5`) | Google | `mobile/lib/core/auth/firebase_auth_core.dart` |
| Tutor question + matching workbook entries + ID token (UID, email) | Classroom server, in memory for the reply | Classroom server, then local Ollama | `mobile/lib/features/tutor/tutor_gateway.dart`, `backend/learnlite_api/main.py` `/ai/chat` |
| Content sync request (ID token only) | — | Classroom server | `mobile/lib/core/server_content_sync.dart` |
| Progress reports (D8) | **Off.** Server route not served unless `LEARNLITE_PROGRESS_REPORTS=true`; app sends nothing unless built with `--dart-define=LEARNLITE_PROGRESS_REPORTS=true` | — | same files |
| Progress backup: profile (email, username, full name, nickname, avatar, learning preference, XP), module progress, lesson completions, quiz results with chosen answers, learned/bookmarked words, lesson/quiz/bonus history, per-account app settings. **Not** dictionary searches or Tutor conversations | Cloud Firestore `learner_backups/{uid}` (+ `parts`), verified accounts only, owner-only rules | Google | `mobile/lib/core/learner_backup.dart`, `mobile/lib/core/learner_cloud_store.dart`, `firestore.rules` |
| Online AI Tutor (D10) | **Off.** `LEARNLITE_ONLINE_AI=false`, fallback `none`; the app cannot select it | — | `backend/learnlite_api/online_provider.py` |

Reports stored on a classroom server **before** this release remain in its
`learner_reports` table until an administrator removes them.

## Data Privacy Act of 2012: items for human review

These may apply. A qualified person must confirm each one.

1. **Personal information controller.** Identify who is the controller
   (school, organisation or individual) and whether a Data Protection Officer
   must be designated and registered with the National Privacy Commission
   (NPC).
2. **Lawful basis (Sec. 12).** Decide the basis for processing account data
   (consent, or another basis) and record it.
3. **Minors.** Decide the minimum age and the parent or guardian consent
   process. The Act's consent must be freely given, specific and informed;
   minors may not be able to give it themselves.
4. **Transparency (Sec. 16, 18).** Approve and publish this notice in the
   app and on the store listing before release.
5. **Proportionality.** Confirm that only email, password and display name
   are needed for accounts. Consider not asking for a full name.
6. **Service provider (Sec. 14).** Review Google Firebase (Authentication and
   Cloud Firestore) as a processor and the cross-border transfer of account
   data and of the progress backup.
7. **Security measures (Sec. 20).** Organisational, physical and technical
   measures for the classroom server and any admin accounts.
8. **Data subject rights (Sec. 16–18).** Process for access, correction and
   erasure requests, including erasure of server-side reports stored earlier.
9. **Breach notification (NPC Circular 16-03).** A plan to notify the NPC
   and affected learners within 72 hours of a qualifying breach.
10. **Retention.** How long the classroom server keeps anything, and who
    deletes it.
11. **Registration.** Whether the processing system must be registered with
    the NPC (NPC Circular 2022-04 thresholds).
12. **Google Play.** Data safety form and the in-app account deletion
    requirement (met: Settings > Delete account), plus a web link for
    deletion requests from people who no longer have the app `[owner]`.
