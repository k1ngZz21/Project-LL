"""Lets `pytest backend/tests` run from the repository root as well as from
the `backend` folder, by putting `backend` (the folder that holds the
`learnlite_api` package) on the import path."""

import sys
from pathlib import Path

BACKEND = str(Path(__file__).resolve().parents[1])
if BACKEND not in sys.path:
    sys.path.insert(0, BACKEND)
