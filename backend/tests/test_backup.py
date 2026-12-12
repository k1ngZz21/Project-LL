"""Server database backup and verified restore (IT311 PIT stage 7;
requirements 16 and 17).

Checked here: a backup is a verified copy with a checksum; old backups are
pruned but pre-restore copies are kept; a damaged or changed backup is
refused and never restored; a restore brings back the data and keeps the
database it replaced; the restore test leaves the live database untouched;
a restore is refused while the server holds the database.

Run from the `backend` folder:  python -m pytest tests/test_backup.py
"""

import sqlite3
import tempfile
import unittest
from contextlib import closing
from pathlib import Path

import backup_db
from learnlite_api import admin_security, learner_security, main


def _make_server_db(path: Path) -> None:
    main.initialize_db(path)
    admin_security.initialize(path)
    learner_security.initialize(path)
    with closing(sqlite3.connect(path)) as db:
        db.row_factory = sqlite3.Row
        admin_security.append_audit(
            db, None, actor_uid="admin-uid", actor_roles=["SUPER_ADMIN"],
            action="test.event", target_type="test", target_id="1", outcome="success",
        )
        db.execute(
            "INSERT INTO learner_accounts(uid, email, first_seen_at) "
            "VALUES ('ana-uid', 'ana@learnlite.test', '2026-12-01T00:00:00+00:00')"
        )
        db.commit()


def _learners(path: Path) -> list[tuple]:
    with closing(sqlite3.connect(path)) as db:
        return db.execute("SELECT uid FROM learner_accounts ORDER BY uid").fetchall()


class BackupTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        self.db = self.root / "data" / "learnlite.sqlite3"
        self.db.parent.mkdir()
        self.dest = self.root / "backups"
        _make_server_db(self.db)

    def test_backup_is_verified_with_a_checksum(self) -> None:
        made = backup_db.make_backup(self.db, self.dest)
        self.assertTrue(made.is_file())
        self.assertTrue(made.with_name(made.name + ".sha256").is_file())
        result = backup_db.verify_backup(made)
        self.assertEqual(result["counts"]["learner_accounts"], 1)
        self.assertTrue(result["audit"]["ok"])
        self.assertEqual(list(self.dest.glob("*.partial")), [])

    def test_old_backups_are_pruned(self) -> None:
        for _ in range(4):
            backup_db.make_backup(self.db, self.dest, keep=2)
        self.assertEqual(len(backup_db.backups(self.dest)), 2)
        self.assertEqual(len(list(self.dest.glob("*.sha256"))), 2)

    def test_changed_backup_is_refused(self) -> None:
        made = backup_db.make_backup(self.db, self.dest)
        with made.open("r+b") as handle:
            handle.seek(200)
            handle.write(b"\x00garbage\x00")
        with self.assertRaises(backup_db.BackupError):
            backup_db.verify_backup(made)
        with self.assertRaises(backup_db.BackupError):
            backup_db.restore(made, self.db, self.dest)
        self.assertEqual(_learners(self.db), [("ana-uid",)])  # live data untouched

    def test_backup_with_a_broken_audit_chain_is_refused(self) -> None:
        with closing(sqlite3.connect(self.db)) as db:
            db.execute("DROP TRIGGER IF EXISTS admin_audit_no_update")
            db.execute("UPDATE admin_audit_logs SET action = 'edited'")
            db.commit()
        with self.assertRaises(backup_db.BackupError):
            backup_db.make_backup(self.db, self.dest)
        self.assertEqual(backup_db.backups(self.dest), [])

    def test_restore_brings_back_data_and_keeps_the_replaced_database(self) -> None:
        made = backup_db.make_backup(self.db, self.dest)
        with closing(sqlite3.connect(self.db)) as db:
            db.execute(
                "INSERT INTO learner_accounts(uid, first_seen_at) "
                "VALUES ('ben-uid', '2026-12-02T00:00:00+00:00')"
            )
            db.commit()
        previous = backup_db.restore(made, self.db, self.dest)
        self.assertEqual(_learners(self.db), [("ana-uid",)])
        self.assertIsNotNone(previous)
        self.assertEqual(_learners(previous), [("ana-uid",), ("ben-uid",)])
        # Pre-restore copies are not counted as backups, so pruning keeps them.
        backup_db.prune(self.dest, 1)
        self.assertTrue(previous.is_file())

    def test_restore_test_leaves_the_live_database_alone(self) -> None:
        made = backup_db.make_backup(self.db, self.dest)
        before = self.db.read_bytes()
        result = backup_db.restore_test(made)
        self.assertEqual(result["counts"]["learner_accounts"], 1)
        self.assertEqual(self.db.read_bytes(), before)

    def test_restore_is_refused_while_the_database_is_in_use(self) -> None:
        made = backup_db.make_backup(self.db, self.dest)
        holder = sqlite3.connect(self.db)
        self.addCleanup(holder.close)
        holder.execute("BEGIN EXCLUSIVE")
        with self.assertRaises(backup_db.BackupError):
            backup_db.restore(made, self.db, self.dest)
        holder.rollback()

    def test_restore_command_needs_confirmation(self) -> None:
        made = backup_db.make_backup(self.db, self.dest)
        self.assertEqual(backup_db.main(["restore", str(made)]), 2)


if __name__ == "__main__":
    unittest.main()
