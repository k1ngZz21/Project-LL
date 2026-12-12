"""Tests for firestore.rules against the local Firestore emulator.

Run from the repository root (needs the Firebase CLI and Java; nothing here
touches the production project):

    firebase emulators:exec --only firestore --project demo-learnlite ^
        "python -m unittest discover -s firestore_tests -v"

The emulator loads firestore.rules (firebase.json). Requests use the
emulator's REST API with unsigned test tokens, which only the emulator
accepts. "demo-" project IDs never reach a real Firebase project. The only
Python package used is httpx (already in backend/requirements.txt).

What the rules must do (D2 revised, MASTER_ROADMAP.md): only the signed-in
owner of learner_backups/{uid}, with a verified email, may read, write or
delete that backup and its parts/{n} (n = 0..39), in the shape the app
writes (mobile/lib/core/learner_cloud_store.dart). A part is written in one
batch with its head document: after the batch the head must exist, carry the
part's revision and count the part (n < parts). A part the head still counts
cannot be deleted. Everything else is denied.
"""

from __future__ import annotations

import base64
import json
import os
import time
import unittest

import httpx

HOST = os.environ.get("FIRESTORE_EMULATOR_HOST", "127.0.0.1:8080")
PROJECT = os.environ.get("GCLOUD_PROJECT", "demo-learnlite")
ROOT = f"projects/{PROJECT}/databases/(default)/documents"
BASE = f"http://{HOST}/v1/{ROOT}"
OWNER = "owner-uid"
OTHER = "other-uid"
REVISION = "6f1c2b9e-4d3a-4f6e-9b1a-2c3d4e5f6a7b"


def _b64(value: dict) -> str:
    raw = json.dumps(value, separators=(",", ":")).encode()
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")


def token(uid: str, *, verified: bool = True) -> str:
    """An unsigned Firebase ID token; the emulator accepts it."""
    now = int(time.time())
    payload = {
        "iss": f"https://securetoken.google.com/{PROJECT}",
        "aud": PROJECT,
        "auth_time": now,
        "iat": now,
        "exp": now + 3600,
        "sub": uid,
        "user_id": uid,
        "email": f"{uid}@example.test",
        "email_verified": verified,
        "firebase": {"sign_in_provider": "password", "identities": {}},
    }
    return f"{_b64({'alg': 'none', 'typ': 'JWT'})}.{_b64(payload)}."


def head_fields(*, parts: int = 2, revision: str = REVISION, fmt=1, extra=None) -> dict:
    fields = {
        "format": {"integerValue": str(fmt)} if isinstance(fmt, int) else {"stringValue": fmt},
        "revision": {"stringValue": revision},
        "parts": {"integerValue": str(parts)} if isinstance(parts, int) else {"stringValue": parts},
    }
    fields.update(extra or {})
    return fields


def part_fields(data="x" * 10, *, revision: str = REVISION, extra=None) -> dict:
    fields = {
        "revision": {"stringValue": revision},
        "data": {"stringValue": data} if isinstance(data, str) else {"integerValue": str(data)},
    }
    fields.update(extra or {})
    return fields


def head_write(uid: str, fields: dict, *, server_time: bool = True) -> dict:
    write = {"update": {"name": f"{ROOT}/learner_backups/{uid}", "fields": fields}}
    if server_time:
        write["updateTransforms"] = [
            {"fieldPath": "updated_at", "setToServerValue": "REQUEST_TIME"}
        ]
    return write


def part_write(uid: str, part: str, fields: dict) -> dict:
    return {"update": {"name": f"{ROOT}/learner_backups/{uid}/parts/{part}", "fields": fields}}


def delete_write(path: str) -> dict:
    return {"delete": f"{ROOT}/{path}"}


class FirestoreRulesTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.http = httpx.Client(timeout=30)
        try:
            cls.http.get(f"http://{HOST}/")
        except httpx.HTTPError as error:  # pragma: no cover - setup problem
            raise unittest.SkipTest(
                f"Firestore emulator not reachable at {HOST}; run with "
                "'firebase emulators:exec --only firestore'."
            ) from error

    @classmethod
    def tearDownClass(cls) -> None:
        cls.http.close()

    def setUp(self) -> None:
        # Start every test from an empty emulator database.
        response = self.http.delete(
            f"http://{HOST}/emulator/v1/projects/{PROJECT}/databases/(default)/documents"
        )
        self.assertEqual(response.status_code, 200, response.text)

    # -- helpers ----------------------------------------------------------

    def _auth(self, who: str | None) -> dict:
        # "owner" is the emulator's admin bypass, used only to seed data.
        return {"Authorization": f"Bearer {who}"} if who else {}

    def commit(self, writes: list[dict], who: str | None) -> httpx.Response:
        return self.http.post(f"{BASE}:commit", json={"writes": writes}, headers=self._auth(who))

    def get(self, path: str, who: str | None) -> httpx.Response:
        return self.http.get(f"{BASE}/{path}", headers=self._auth(who))

    def seed_backup(self, uid: str, parts: int = 2) -> None:
        writes = [head_write(uid, head_fields(parts=parts))]
        writes += [part_write(uid, str(n), part_fields()) for n in range(parts)]
        response = self.commit(writes, "owner")
        self.assertEqual(response.status_code, 200, response.text)

    def assertAllowed(self, response: httpx.Response) -> None:
        self.assertIn(response.status_code, (200, 404), response.text)

    def assertDenied(self, response: httpx.Response) -> None:
        self.assertEqual(response.status_code, 403, response.text)
        self.assertIn("PERMISSION_DENIED", response.text)

    def full_backup(
        self, uid: str, parts: int = 2, *, revision: str = REVISION, data: str = "x" * 10
    ) -> list[dict]:
        """The app's write batch: every part, then the head document."""
        writes = [
            part_write(uid, str(n), part_fields(data, revision=revision)) for n in range(parts)
        ]
        return writes + [head_write(uid, head_fields(parts=parts, revision=revision))]

    def with_head(self, writes: list[dict], parts: int = 40) -> list[dict]:
        """[writes] plus a valid head counting [parts] parts, in one batch."""
        return writes + [head_write(OWNER, head_fields(parts=parts))]

    def run_query(self, parent: str, collection: str, all_descendants: bool, who: str | None):
        url = f"{BASE}/{parent}:runQuery" if parent else f"{BASE}:runQuery"
        query = {"structuredQuery": {"from": [
            {"collectionId": collection, "allDescendants": all_descendants}
        ]}}
        return self.http.post(url, json=query, headers=self._auth(who))

    # -- owner, verified ------------------------------------------------

    def test_owner_writes_reads_and_deletes_own_backup(self) -> None:
        me = token(OWNER)
        self.assertEqual(self.commit(self.full_backup(OWNER), me).status_code, 200)

        head = self.get(f"learner_backups/{OWNER}", me)
        self.assertEqual(head.status_code, 200, head.text)
        self.assertEqual(head.json()["fields"]["parts"]["integerValue"], "2")
        listing = self.get(f"learner_backups/{OWNER}/parts", me)
        self.assertEqual(listing.status_code, 200, listing.text)
        self.assertEqual(len(listing.json()["documents"]), 2)

        # A smaller backup replaces the old one and deletes the leftover part.
        update = [part_write(OWNER, "0", part_fields("y" * 5))]
        update += [delete_write(f"learner_backups/{OWNER}/parts/1")]
        update += [head_write(OWNER, head_fields(parts=1))]
        self.assertEqual(self.commit(update, me).status_code, 200)

        # Account deletion: every part, then the head.
        deletion = [
            delete_write(f"learner_backups/{OWNER}/parts/0"),
            delete_write(f"learner_backups/{OWNER}"),
        ]
        self.assertEqual(self.commit(deletion, me).status_code, 200)
        self.assertEqual(self.get(f"learner_backups/{OWNER}", me).status_code, 404)

    def test_owner_may_read_a_backup_that_does_not_exist_yet(self) -> None:
        me = token(OWNER)
        self.assertEqual(self.get(f"learner_backups/{OWNER}", me).status_code, 404)
        self.assertEqual(self.get(f"learner_backups/{OWNER}/parts", me).status_code, 200)

    def test_largest_allowed_backup_is_accepted(self) -> None:
        writes = [part_write(OWNER, str(n), part_fields("z")) for n in range(40)]
        writes += [head_write(OWNER, head_fields(parts=40))]
        writes[0] = part_write(OWNER, "0", part_fields("a" * 250000))
        self.assertEqual(self.commit(writes, token(OWNER)).status_code, 200)

    # -- other learners, signed out, unverified -------------------------

    def test_another_learner_cannot_touch_the_backup(self) -> None:
        self.seed_backup(OWNER)
        other = token(OTHER)
        self.assertDenied(self.get(f"learner_backups/{OWNER}", other))
        self.assertDenied(self.get(f"learner_backups/{OWNER}/parts", other))
        self.assertDenied(self.get(f"learner_backups/{OWNER}/parts/0", other))
        self.assertDenied(self.commit(self.full_backup(OWNER), other))
        self.assertDenied(self.commit([part_write(OWNER, "0", part_fields())], other))
        self.assertDenied(self.commit([delete_write(f"learner_backups/{OWNER}")], other))
        self.assertDenied(
            self.commit([delete_write(f"learner_backups/{OWNER}/parts/0")], other)
        )

    def test_backups_cannot_be_listed(self) -> None:
        self.seed_backup(OWNER)
        self.assertDenied(self.get("learner_backups", token(OWNER)))
        self.assertDenied(self.get("learner_backups", token(OTHER)))

    def test_signed_out_requests_are_denied(self) -> None:
        self.seed_backup(OWNER)
        self.assertDenied(self.get(f"learner_backups/{OWNER}", None))
        self.assertDenied(self.get(f"learner_backups/{OWNER}/parts", None))
        self.assertDenied(self.commit(self.full_backup(OWNER), None))
        self.assertDenied(self.commit([delete_write(f"learner_backups/{OWNER}")], None))

    def test_unverified_owner_is_denied_everything(self) -> None:
        self.seed_backup(OWNER)
        me = token(OWNER, verified=False)
        self.assertDenied(self.get(f"learner_backups/{OWNER}", me))
        self.assertDenied(self.get(f"learner_backups/{OWNER}/parts", me))
        self.assertDenied(self.commit(self.full_backup(OWNER), me))
        self.assertDenied(self.commit([delete_write(f"learner_backups/{OWNER}")], me))

    # -- invalid shapes ---------------------------------------------------

    def test_invalid_part_ids_are_denied(self) -> None:
        me = token(OWNER)
        # Each with a head counting 40 parts, so the ID is the only problem.
        for part in ("40", "99", "01", "-1", "abc", "1a", "100"):
            with self.subTest(part=part):
                writes = self.with_head([part_write(OWNER, part, part_fields())])
                self.assertDenied(self.commit(writes, me))
        for part in ("0", "9", "10", "39"):
            with self.subTest(part=part):
                writes = self.with_head([part_write(OWNER, part, part_fields())])
                self.assertAllowed(self.commit(writes, me))

    def test_invalid_head_documents_are_denied(self) -> None:
        me = token(OWNER)
        bad = {
            "parts is 0": head_fields(parts=0),
            "parts is 41": head_fields(parts=41),
            "parts is text": head_fields(parts="2"),
            "format is text": head_fields(fmt="1"),
            "revision too long": head_fields(revision="r" * 65),
            "extra field": head_fields(extra={"email": {"stringValue": "x@example.test"}}),
        }
        for name, fields in bad.items():
            with self.subTest(name):
                self.assertDenied(self.commit([head_write(OWNER, fields)], me))
        with self.subTest("client-chosen updated_at"):
            fields = head_fields(extra={"updated_at": {"timestampValue": "2020-01-01T00:00:00Z"}})
            self.assertDenied(self.commit([head_write(OWNER, fields, server_time=False)], me))
        with self.subTest("missing updated_at"):
            self.assertDenied(self.commit([head_write(OWNER, head_fields(), server_time=False)], me))

    def test_invalid_parts_are_denied(self) -> None:
        me = token(OWNER)
        bad = {
            "data too long": part_fields("a" * 250001),
            "data is a number": part_fields(5),
            "revision too long": part_fields(revision="r" * 65),
            "extra field": part_fields(extra={"uid": {"stringValue": OTHER}}),
        }
        for name, fields in bad.items():
            with self.subTest(name):
                writes = self.with_head([part_write(OWNER, "0", fields)])
                self.assertDenied(self.commit(writes, me))

    def test_one_bad_write_rejects_the_whole_batch(self) -> None:
        me = token(OWNER)
        writes = self.full_backup(OWNER) + [part_write(OWNER, "40", part_fields())]
        self.assertDenied(self.commit(writes, me))
        self.assertEqual(self.get(f"learner_backups/{OWNER}", me).status_code, 404)

    # -- head and parts stay consistent -----------------------------------

    def test_matching_revisions_in_one_batch_are_allowed(self) -> None:
        me = token(OWNER)
        self.assertEqual(self.commit(self.full_backup(OWNER, 3), me).status_code, 200)
        # The next backup replaces every part and the head together.
        replacement = self.full_backup(OWNER, 3, revision="next-revision")
        self.assertEqual(self.commit(replacement, me).status_code, 200)

    def test_mismatched_revisions_are_denied(self) -> None:
        me = token(OWNER)
        with self.subTest("in one batch"):
            writes = [part_write(OWNER, "0", part_fields(revision="part-revision"))]
            writes += [head_write(OWNER, head_fields(parts=1, revision="head-revision"))]
            self.assertDenied(self.commit(writes, me))
        with self.subTest("a part alone, against the stored head"):
            self.seed_backup(OWNER, parts=2)
            stale = [part_write(OWNER, "1", part_fields(revision="old-revision"))]
            self.assertDenied(self.commit(stale, me))
        with self.subTest("a part alone with the stored head's revision is allowed"):
            same = [part_write(OWNER, "1", part_fields("y"))]
            self.assertEqual(self.commit(same, me).status_code, 200)

    def test_part_without_head_is_denied(self) -> None:
        me = token(OWNER)
        self.assertDenied(self.commit([part_write(OWNER, "0", part_fields())], me))
        self.assertEqual(self.get(f"learner_backups/{OWNER}/parts/0", me).status_code, 404)

    def test_part_index_must_be_below_the_declared_count(self) -> None:
        me = token(OWNER)
        for index in (2, 3, 39):
            with self.subTest(index=index):
                writes = self.full_backup(OWNER, 2) + [part_write(OWNER, str(index), part_fields())]
                self.assertDenied(self.commit(writes, me))
        for index in (0, 1):
            with self.subTest(index=index):
                writes = [part_write(OWNER, str(index), part_fields())]
                writes += [head_write(OWNER, head_fields(parts=2))]
                self.assertEqual(self.commit(writes, me).status_code, 200)

    def test_forty_first_part_is_denied(self) -> None:
        me = token(OWNER)
        with self.subTest("41 parts, head counting 40"):
            writes = self.full_backup(OWNER, 40) + [part_write(OWNER, "40", part_fields())]
            self.assertDenied(self.commit(writes, me))
        with self.subTest("41 parts, head counting 41"):
            self.assertDenied(self.commit(self.full_backup(OWNER, 41), me))
        self.assertEqual(self.get(f"learner_backups/{OWNER}", me).status_code, 404)

    def test_largest_batches_stay_within_access_call_limits(self) -> None:
        """Every part rule reads only the head (getAfter), so even the
        largest batches read one document. The emulator enforces the access
        call limits (10 per write, 20 per batch): a batch reading 21 other
        documents is refused there, so these batches would fail if each
        part's head read counted separately."""
        me = token(OWNER)
        with self.subTest("40 parts and the head, over an existing backup"):
            self.assertEqual(self.commit(self.full_backup(OWNER, 40), me).status_code, 200)
            again = self.full_backup(OWNER, 40, revision="second-revision")
            self.assertEqual(self.commit(again, me).status_code, 200)
        with self.subTest("shrink from 40 parts to 1: 1 write, 39 deletes, head"):
            writes = [part_write(OWNER, "0", part_fields(revision="third-revision"))]
            writes += [delete_write(f"learner_backups/{OWNER}/parts/{n}") for n in range(1, 40)]
            writes += [head_write(OWNER, head_fields(parts=1, revision="third-revision"))]
            self.assertEqual(self.commit(writes, me).status_code, 200)
        with self.subTest("account deletion of a 40-part backup"):
            self.assertEqual(self.commit(self.full_backup(OWNER, 40), me).status_code, 200)
            deletion = [delete_write(f"learner_backups/{OWNER}/parts/{n}") for n in range(40)]
            deletion += [delete_write(f"learner_backups/{OWNER}")]
            self.assertEqual(self.commit(deletion, me).status_code, 200)

    def test_a_counted_part_cannot_be_deleted(self) -> None:
        me = token(OWNER)
        self.seed_backup(OWNER, parts=2)
        self.assertDenied(self.commit([delete_write(f"learner_backups/{OWNER}/parts/1")], me))
        self.assertDenied(self.commit([delete_write(f"learner_backups/{OWNER}/parts/0")], me))
        # A part beyond the head's new count, in the same batch: allowed.
        shrink = [part_write(OWNER, "0", part_fields(revision="smaller"))]
        shrink += [delete_write(f"learner_backups/{OWNER}/parts/1")]
        shrink += [head_write(OWNER, head_fields(parts=1, revision="smaller"))]
        self.assertEqual(self.commit(shrink, me).status_code, 200)

    def test_parts_left_without_a_head_can_be_cleaned_up(self) -> None:
        # Parts with no head (written before these rules) can be deleted.
        me = token(OWNER)
        self.assertEqual(
            self.commit([part_write(OWNER, str(n), part_fields()) for n in range(3)], "owner")
            .status_code,
            200,
        )
        self.assertEqual(
            self.commit([delete_write(f"learner_backups/{OWNER}/parts/2")], me).status_code, 200
        )
        cleanup = [delete_write(f"learner_backups/{OWNER}/parts/{n}") for n in range(2)]
        cleanup += [delete_write(f"learner_backups/{OWNER}")]
        self.assertEqual(self.commit(cleanup, me).status_code, 200)

    def test_non_ascii_part_size_is_limited(self) -> None:
        """size() counts UTF-16 code units on the emulator, as the app's
        chunking does: a character outside the BMP (an emoji) counts as 2."""
        me = token(OWNER)
        euro, emoji = "\u20ac", "\U0001F600"
        allowed = {
            "250000 euro signs (750000 UTF-8 bytes)": euro * 250000,
            "125000 emoji (250000 code units)": emoji * 125000,
        }
        denied = {
            "250001 euro signs": euro * 250001,
            "125001 emoji (250002 code units)": emoji * 125001,
        }
        for name, data in allowed.items():
            with self.subTest(name):
                writes = self.with_head([part_write(OWNER, "0", part_fields(data))], parts=1)
                self.assertEqual(self.commit(writes, me).status_code, 200)
        for name, data in denied.items():
            with self.subTest(name):
                writes = self.with_head([part_write(OWNER, "0", part_fields(data))], parts=1)
                self.assertDenied(self.commit(writes, me))

    def test_collection_group_queries_cannot_read_parts(self) -> None:
        self.seed_backup(OWNER)
        self.seed_backup(OTHER)
        for who in (OWNER, OTHER):
            with self.subTest(who=who):
                self.assertDenied(self.run_query("", "parts", True, token(who)))
                self.assertDenied(self.run_query("", "learner_backups", True, token(who)))
        # The owner's own parts, queried under their own backup: allowed.
        own = self.run_query(f"learner_backups/{OWNER}", "parts", False, token(OWNER))
        self.assertEqual(own.status_code, 200, own.text)
        self.assertEqual(len([row for row in own.json() if "document" in row]), 2)
        other = self.run_query(f"learner_backups/{OWNER}", "parts", False, token(OTHER))
        self.assertDenied(other)

    # -- unrelated paths --------------------------------------------------

    def test_unrelated_collections_are_denied(self) -> None:
        me = token(OWNER)
        doc = {"fields": {"x": {"stringValue": "y"}}}
        for path in (
            f"users/{OWNER}",
            f"learner_backups_extra/{OWNER}",
            f"learner_backups/{OWNER}/other/0",
            "probe/x",
            "admin_accounts/a",
        ):
            with self.subTest(path=path):
                self.assertDenied(self.get(path, me))
                self.assertDenied(
                    self.commit([{"update": {"name": f"{ROOT}/{path}", **doc}}], me)
                )


if __name__ == "__main__":
    unittest.main()
