# LearnLite privacy notice — DRAFT

> **Status: draft for human review. Not approved and not shown in the app.**
> It describes what the code on branch `release/privacy-offline` does.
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

**What stays on your phone.** Everything you do while learning stays on your
phone: your name and nickname in the app, your avatar, XP, streaks, finished
lessons, quiz results, saved and learned words, and dictionary searches. We
do not copy it to the internet, and Android does not back it up to the cloud.
If you uninstall the app or change phones, this progress is not brought back.

**If you make an account.** Accounts use Google Firebase Authentication.
Google stores your email address, your password (protected, we cannot see
it), the name you enter, and when you signed in. Google is our service
provider for sign-in. `[Add: where Google stores it, and link to Google's
privacy terms.]`

**If you use without an account.** "Try the lessons without an account"
keeps your progress only on this phone. Nothing about you is sent anywhere.

**AI Tutor (optional).** If your class uses the AI Tutor, your question and
the workbook words that match it are sent to your classroom's computer, with
your sign-in so the computer knows you are a LearnLite learner. The Tutor
runs on that computer, not on the internet. `[Owner: state who runs the
classroom computer and how long it keeps questions, if at all.]`

**Lesson updates (optional).** Your phone can download new lessons from the
classroom computer. Only your sign-in is sent; your progress is not.

**Deleting your account.** In the app: Profile > Settings > Security >
Delete account. You need your password and an internet connection. This
deletes your account from Google Firebase and removes your progress from
this phone. Progress of other accounts and of guest use on the same phone is
kept.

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
| Learning progress, profile, avatar, history, searches | Phone (SQLite `learnlite.db`) | Nobody | `mobile/lib/core/learning_database.dart` |
| Same, in Android backups | Not backed up | — | `AndroidManifest.xml` (`allowBackup="false"`), `res/xml/data_extraction_rules.xml` |
| Email, password, display name, sign-in times | Google Firebase Authentication (project `learnlite-f1dd5`) | Google | `mobile/lib/core/auth/firebase_auth_core.dart` |
| Tutor question + matching workbook entries + ID token (UID, email) | Classroom server, in memory for the reply | Classroom server, then local Ollama | `mobile/lib/features/tutor/tutor_gateway.dart`, `backend/learnlite_api/main.py` `/ai/chat` |
| Content sync request (ID token only) | — | Classroom server | `mobile/lib/core/server_content_sync.dart` |
| Progress reports (D8) | **Off.** Server route not served unless `LEARNLITE_PROGRESS_REPORTS=true`; app sends nothing unless built with `--dart-define=LEARNLITE_PROGRESS_REPORTS=true` | — | same files |
| Progress backup | **Not in this release** (stays on branch `fix/tester-priority-1`) | — | — |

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
6. **Service provider (Sec. 14).** Review Google Firebase as a processor and
   the cross-border transfer of account data.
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
