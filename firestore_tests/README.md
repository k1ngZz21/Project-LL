# Firestore rules tests

Automated tests for [`firestore.rules`](../firestore.rules), run against the
local Firestore emulator. They never touch the production project
(`demo-` project IDs stay inside the emulator).

They check that only the signed-in owner of `learner_backups/{uid}`, with a
verified email, can read, write and delete that backup and its
`parts/{n}` (`n` = `0`–`39`), in the exact shape the app writes
(`mobile/lib/core/learner_cloud_store.dart`); that other learners, signed-out
requests and unverified accounts are refused; that invalid part IDs, fields,
types and sizes (also for non-ASCII text) are refused; that a part is accepted
only in a batch whose head has the same revision and counts the part, and a
counted part cannot be deleted; that the largest batches stay within the
emulator's access-call limits; that collection-group queries cannot read
parts; and that every other collection is refused.

## Requirements (development only)

- Firebase CLI (`firebase --version`) and Java, for the emulator. The CLI
  downloads the emulator into its own cache on the first run.
- Python 3 with `httpx` (already in `backend/requirements.txt`). No other
  packages.

## Run

From the repository root:

```powershell
firebase emulators:exec --only firestore --project demo-learnlite "python -B -m unittest discover -s firestore_tests -v"
```

Expected: `Ran 22 tests ... OK`. The emulator port is set in `firebase.json`
(`127.0.0.1:8080`).

Run these tests after every change to `firestore.rules`, before deploying:

```powershell
firebase deploy --only firestore:rules --project learnlite-f1dd5
```
