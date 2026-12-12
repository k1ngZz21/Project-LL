"""Backs up, verifies and restores the classroom server database
(IT311 PIT stage 7; requirements 16 and 17).

The server database holds content, administrator roles, the audit log,
learner progress reports, account status, security reports and
announcements. Learner progress also lives in Firestore; this database does
not.

Run from the `backend` folder with the server's Python:

    python backup_db.py backup                 # copy, verify, keep the last 14
    python backup_db.py backup --keep 30 --dest D:\\learnlite-backups
    python backup_db.py list
    python backup_db.py verify  <backup file>
    python backup_db.py restore-test <backup file>   # restores into a temporary
                                                     # folder and checks it; the
                                                     # live database is untouched
    python backup_db.py restore <backup file> --yes  # stop the server first

The database is ``LEARNLITE_DB_PATH`` (default ``backend/data/learnlite.sqlite3``).
Backups go to ``LEARNLITE_BACKUP_DIR`` (default
``%LOCALAPPDATA%/learnlite_backend_data/backups``), outside the project folder.

How a backup is made and checked
    * SQLite's online backup API copies a consistent snapshot while the
      server keeps running.
    * The copy is written under a temporary name, checked (``PRAGMA
      integrity_check``, the required tables, the audit-log hash chain), and
      only then renamed. A failed check leaves no backup that looks good.
    * A ``.sha256`` file next to each backup lets ``verify`` detect a copy
      that was changed or damaged later.

How a restore works
    * The backup is verified first; a damaged backup is never restored.
    * The current database is copied to ``pre-restore-<time>.sqlite3`` in the
      backup folder, so a restore can itself be undone.
    * The restore needs the database free: it is refused while the server
      holds it.

Backups contain learner e-mail addresses and the audit log. Keep the backup
folder on this computer or on a drive only the server owner can read.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import sqlite3
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))

from learnlite_api import admin_security  # noqa: E402

PREFIX = "learnlite-"
SUFFIX = ".sqlite3"
DEFAULT_KEEP = 14
# Tables a usable server database must have.
REQUIRED_TABLES = (
    "admin_accounts",
    "admin_audit_logs",
    "learner_accounts",
    "security_reports",
    "notifications",
)


class BackupError(Exception):
    """A backup, check or restore that did not succeed. The message is meant
    for the person running the command."""


def database_path() -> Path:
    return Path(os.getenv("LEARNLITE_DB_PATH", str(ROOT / "data" / "learnlite.sqlite3")))


def backup_dir() -> Path:
    configured = os.getenv("LEARNLITE_BACKUP_DIR")
    if configured:
        return Path(configured)
    base = os.getenv("LOCALAPPDATA") or str(Path.home())
    return Path(base) / "learnlite_backend_data" / "backups"


def _audit_key() -> bytes | None:
    key = os.getenv("LEARNLITE_AUDIT_HMAC_KEY")
    return key.encode("utf-8") if key else None


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def _stamp() -> str:
    return datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")


def check_database(path: Path) -> dict:
    """Integrity, required tables and the audit-log hash chain. Raises
    BackupError with a plain reason; returns row counts on success."""
    if not path.is_file():
        raise BackupError(f"{path} does not exist.")
    try:
        connection = sqlite3.connect(f"file:{path.as_posix()}?mode=ro", uri=True)
    except sqlite3.Error as error:
        raise BackupError(f"{path.name} cannot be opened: {error}.") from error
    try:
        connection.row_factory = sqlite3.Row
        try:
            result = connection.execute("PRAGMA integrity_check").fetchone()[0]
        except sqlite3.DatabaseError as error:
            raise BackupError(f"{path.name} is not a usable database: {error}.") from error
        if result != "ok":
            raise BackupError(f"{path.name} failed the integrity check: {result}.")
        tables = {
            row[0]
            for row in connection.execute("SELECT name FROM sqlite_master WHERE type = 'table'")
        }
        missing = [t for t in REQUIRED_TABLES if t not in tables]
        if missing:
            raise BackupError(f"{path.name} is missing tables: {', '.join(missing)}.")
        chain = admin_security.verify_audit_chain(connection, _audit_key())
        if not chain.get("ok", False):
            raise BackupError(f"{path.name}: the audit log hash chain does not verify ({chain}).")
        counts = {
            table: connection.execute(f'SELECT COUNT(*) FROM "{table}"').fetchone()[0]
            for table in REQUIRED_TABLES
        }
        return {"tables": len(tables), "counts": counts, "audit": chain}
    finally:
        connection.close()


def _copy(source: Path, target: Path) -> None:
    """A consistent snapshot with the online backup API (the server may keep
    running while it is taken)."""
    src = sqlite3.connect(f"file:{source.as_posix()}?mode=ro", uri=True, timeout=30)
    try:
        dst = sqlite3.connect(target)
        try:
            src.backup(dst)
        finally:
            dst.close()
    finally:
        src.close()


def make_backup(source: Path, dest: Path, keep: int = DEFAULT_KEEP) -> Path:
    if not source.is_file():
        raise BackupError(f"The database {source} does not exist.")
    dest.mkdir(parents=True, exist_ok=True)
    final = dest / f"{PREFIX}{_stamp()}{SUFFIX}"
    partial = final.with_suffix(".partial")
    try:
        _copy(source, partial)
        check_database(partial)
        partial.replace(final)
    except BaseException:
        partial.unlink(missing_ok=True)
        raise
    final.with_name(final.name + ".sha256").write_text(
        f"{_sha256(final)}  {final.name}\n", encoding="ascii"
    )
    prune(dest, keep)
    return final


def backups(dest: Path) -> list[Path]:
    return sorted(dest.glob(f"{PREFIX}*{SUFFIX}"))


def prune(dest: Path, keep: int) -> list[Path]:
    """Keeps the newest ``keep`` backups. Pre-restore copies are never
    removed here."""
    if keep < 1:
        raise BackupError("Keep at least one backup.")
    removed = backups(dest)[:-keep]
    for path in removed:
        path.unlink()
        path.with_name(path.name + ".sha256").unlink(missing_ok=True)
    return removed


def verify_backup(path: Path) -> dict:
    sidecar = path.with_name(path.name + ".sha256")
    if not sidecar.is_file():
        raise BackupError(f"{sidecar.name} is missing, so the backup cannot be verified.")
    expected = sidecar.read_text(encoding="ascii").split()[0]
    if _sha256(path) != expected:
        raise BackupError(f"{path.name} was changed or damaged after it was made.")
    return check_database(path)


def _ensure_free(target: Path) -> None:
    """Refuses while another program (the server) holds the database."""
    if not target.exists():
        return
    connection = sqlite3.connect(target, timeout=0.5)
    try:
        connection.execute("BEGIN EXCLUSIVE")
        connection.rollback()
    except sqlite3.OperationalError as error:
        raise BackupError(
            "The database is in use. Stop the LearnLite server, then restore again."
        ) from error
    finally:
        connection.close()


def restore(path: Path, target: Path, dest: Path) -> Path | None:
    """Restores ``path`` over ``target``. Returns the copy of the previous
    database (None when there was none)."""
    verify_backup(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    _ensure_free(target)
    previous = None
    if target.exists():
        dest.mkdir(parents=True, exist_ok=True)
        previous = dest / f"pre-restore-{_stamp()}{SUFFIX}"
        _copy(target, previous)
    staged = target.with_name(target.name + ".restoring")
    try:
        shutil.copyfile(path, staged)
        check_database(staged)
        for extra in ("-wal", "-shm", "-journal"):
            Path(str(target) + extra).unlink(missing_ok=True)
        staged.replace(target)
    except BaseException:
        staged.unlink(missing_ok=True)
        raise
    check_database(target)
    return previous


def restore_test(path: Path) -> dict:
    """Restores into a temporary folder and checks the result. Proves the
    backup can be restored without touching the live database."""
    with tempfile.TemporaryDirectory() as tmp:
        target = Path(tmp) / "restored.sqlite3"
        restore(path, target, Path(tmp) / "pre")
        return check_database(target)


def _print_counts(result: dict) -> None:
    for table, count in result["counts"].items():
        print(f"  {table}: {count}")
    print(f"  audit log entries checked: {result['audit'].get('checked', '?')}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Back up and restore the LearnLite server database.")
    sub = parser.add_subparsers(dest="command", required=True)
    b = sub.add_parser("backup", help="Copy, verify and keep the newest backups.")
    b.add_argument("--dest", type=Path, default=None)
    b.add_argument("--keep", type=int, default=DEFAULT_KEEP)
    ls = sub.add_parser("list", help="List backups.")
    ls.add_argument("--dest", type=Path, default=None)
    v = sub.add_parser("verify", help="Check a backup.")
    v.add_argument("file", type=Path)
    t = sub.add_parser("restore-test", help="Restore into a temporary folder and check it.")
    t.add_argument("file", type=Path)
    r = sub.add_parser("restore", help="Replace the server database with a backup.")
    r.add_argument("file", type=Path)
    r.add_argument("--yes", action="store_true", help="Confirm replacing the live database.")
    r.add_argument("--dest", type=Path, default=None)
    args = parser.parse_args(argv)

    try:
        if args.command == "backup":
            made = make_backup(database_path(), args.dest or backup_dir(), args.keep)
            print(f"Backup made and verified: {made}")
        elif args.command == "list":
            found = backups(args.dest or backup_dir())
            if not found:
                print("No backups yet.")
            for path in found:
                print(f"{path}  ({path.stat().st_size // 1024} KiB)")
        elif args.command == "verify":
            result = verify_backup(args.file)
            print(f"{args.file.name} is intact.")
            _print_counts(result)
        elif args.command == "restore-test":
            result = restore_test(args.file)
            print(f"{args.file.name} restores correctly (checked in a temporary folder).")
            _print_counts(result)
        elif args.command == "restore":
            if not args.yes:
                print("Restoring replaces the live server database. Stop the server, then "
                      "run again with --yes.")
                return 2
            previous = restore(args.file, database_path(), args.dest or backup_dir())
            print(f"Restored {args.file.name} to {database_path()}.")
            if previous:
                print(f"The database it replaced was kept as {previous}.")
    except BackupError as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
