"""Storage paths at startup (Vercel read-only bundle).

On Vercel the code bundle (/var/task) is read-only and VERCEL=1 is set. The
server must read LEARNLITE_DB_PATH and LEARNLITE_RESOURCE_DIR, refuse to
start with a clear message when storage would land inside the bundle, and
never try to write there.

Run from the `backend` folder:  python -m unittest discover -s tests -v
"""

import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from learnlite_api import main

ENV_KEYS = ("VERCEL", "LEARNLITE_DB_PATH", "LEARNLITE_RESOURCE_DIR")


def clean_env(**values: str) -> mock._patch:
    env = {k: v for k, v in os.environ.items() if k not in ENV_KEYS}
    env.update(values)
    return mock.patch.dict(os.environ, env, clear=True)


class StoragePathTests(unittest.TestCase):
    def test_environment_variables_set_both_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            db = Path(tmp) / "learnlite" / "learnlite.sqlite3"
            res = Path(tmp) / "learnlite" / "resources"
            with clean_env(LEARNLITE_DB_PATH=str(db), LEARNLITE_RESOURCE_DIR=str(res)):
                settings = main.Settings()
            self.assertEqual(settings.database_path, db)
            self.assertEqual(settings.resource_dir, res)

    def test_local_defaults_unchanged_without_variables(self):
        with clean_env():
            settings = main.Settings()
        self.assertEqual(settings.database_path, main.ROOT / "data" / "learnlite.sqlite3")
        self.assertEqual(settings.resource_dir, main.ROOT / "data" / "resources")

    def test_vercel_with_writable_paths_starts_and_creates_storage(self):
        with tempfile.TemporaryDirectory() as tmp:
            db = Path(tmp) / "learnlite" / "learnlite.sqlite3"
            res = Path(tmp) / "learnlite" / "resources"
            with clean_env(VERCEL="1", LEARNLITE_DB_PATH=str(db), LEARNLITE_RESOURCE_DIR=str(res)):
                app = main._make_app(main.Settings())
                with TestClient(app) as client:
                    response = client.get("/health")
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.json()["database"], "ok")
            self.assertTrue(db.is_file())
            self.assertTrue(res.is_dir())

    def test_vercel_without_variables_fails_clearly_and_writes_nothing(self):
        with tempfile.TemporaryDirectory() as bundle:
            bundle_root = Path(bundle)
            with clean_env(VERCEL="1"), mock.patch.object(main, "ROOT", bundle_root):
                settings = main.Settings()
                app = main._make_app(settings)
                with mock.patch.object(main, "connect_db") as connect:
                    with self.assertRaises(RuntimeError) as caught:
                        with TestClient(app):
                            pass
                connect.assert_not_called()
            message = str(caught.exception)
            self.assertIn("LEARNLITE_DB_PATH", message)
            self.assertIn("LEARNLITE_RESOURCE_DIR", message)
            self.assertIn("read-only", message)
            self.assertEqual(list(bundle_root.iterdir()), [], "nothing may be written into the bundle")

    def test_vercel_names_only_the_missing_variable(self):
        with tempfile.TemporaryDirectory() as bundle, tempfile.TemporaryDirectory() as tmp:
            db = Path(tmp) / "learnlite.sqlite3"
            with clean_env(VERCEL="1", LEARNLITE_DB_PATH=str(db)), mock.patch.object(
                main, "ROOT", Path(bundle)
            ):
                app = main._make_app(main.Settings())
                with self.assertRaises(RuntimeError) as caught:
                    with TestClient(app):
                        pass
            self.assertIn("LEARNLITE_RESOURCE_DIR", str(caught.exception))
            self.assertNotIn("LEARNLITE_DB_PATH", str(caught.exception))

    def test_unwritable_path_gives_a_clear_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            blocker = Path(tmp) / "not-a-folder"
            blocker.write_text("file, not a directory")
            settings = main.Settings(
                database_path=blocker / "learnlite.sqlite3",
                resource_dir=Path(tmp) / "resources",
            )
            with clean_env():
                app = main._make_app(settings)
                with self.assertRaises(RuntimeError) as caught:
                    with TestClient(app):
                        pass
            self.assertIn("cannot create its database or resource folder", str(caught.exception))
            self.assertIsInstance(caught.exception.__cause__, OSError)


if __name__ == "__main__":
    unittest.main()
