"""Finds, starts and checks the classroom computer's Ollama service.

The phone never talks to Ollama. It asks this bridge, and the bridge makes
sure Ollama is running on this computer before a Tutor question goes to it:

* An Ollama that already answers (the tray app, or one a teacher started) is
  reused. A second one is never started.
* A stopped Ollama is started as ``ollama serve``, bound to 127.0.0.1 only,
  and only when OLLAMA_BASE_URL points at this computer.
* Only one start runs at a time; every caller waits for the same one.
* A failed start is not retried for a while (``failure_cooldown``), so a
  broken install is never restarted in a loop.
* The model is never downloaded automatically (it is about 2 GB).

Nothing here logs learner questions.
"""

from __future__ import annotations

import asyncio
import logging
import os
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Awaitable, Callable
from urllib.parse import urlsplit

import httpx

logger = logging.getLogger("learnlite.ollama")

READY = "ready"
STARTING = "starting"
LOADING_MODEL = "loading_model"
MODEL_MISSING = "model_missing"
UNAVAILABLE = "unavailable"

LOOPBACK_HOSTS = frozenset({"127.0.0.1", "localhost", "::1"})

NOT_RUNNING_MESSAGE = (
    "The AI Tutor service is not running on the classroom computer. "
    "Ask your teacher to start Ollama."
)
NOT_INSTALLED_MESSAGE = (
    "Ollama is not installed on the classroom computer. "
    "Ask your teacher to install it from ollama.com."
)
START_FAILED_MESSAGE = (
    "The AI Tutor service could not be started on the classroom computer. "
    "Try again in a minute."
)
START_TIMEOUT_MESSAGE = (
    "The AI Tutor service took too long to start. Try again in a minute."
)
LOAD_FAILED_MESSAGE = "The Tutor model could not be loaded. Try again in a minute."


def model_missing_message(model: str) -> str:
    # Same wording as the chat routes' 404 answer.
    return (
        "The Tutor model is not installed on the classroom computer. "
        f"Run: ollama pull {model}"
    )


@dataclass(frozen=True)
class OllamaStatus:
    state: str
    message: str

    def as_dict(self, model: str) -> dict[str, Any]:
        return {"state": self.state, "model": model, "message": self.message}


Launcher = Callable[[list[str], dict[str, str]], Any]


def _default_launcher(command: list[str], env: dict[str, str]) -> subprocess.Popen:
    flags = 0
    if sys.platform == "win32":
        # No console window pops up on the classroom computer.
        flags = subprocess.CREATE_NO_WINDOW
    return subprocess.Popen(  # noqa: S603 - fixed argument list, no shell
        command,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        env=env,
        close_fds=True,
        creationflags=flags,
    )


def _model_matches(name: Any, model: str) -> bool:
    if not isinstance(name, str):
        return False
    if name == model:
        return True
    if ":" not in model:
        return name == f"{model}:latest"
    return False


class OllamaSupervisor:
    def __init__(
        self,
        base_url: str,
        model: str,
        *,
        autostart: bool = True,
        executable: str | None = None,
        start_timeout: float = 30.0,
        keep_alive: str = "30m",
        probe_timeout: float = 2.0,
        load_timeout: float = 240.0,
        failure_cooldown: float = 60.0,
        launcher: Launcher | None = None,
        find_executable: Callable[[], str | None] | None = None,
        clock: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], Awaitable[Any]] = asyncio.sleep,
    ) -> None:
        self.base_url = base_url.rstrip("/")
        self.model = model
        self.autostart = autostart
        self.executable = executable
        self.start_timeout = start_timeout
        self.keep_alive = keep_alive
        self.probe_timeout = probe_timeout
        self.load_timeout = load_timeout
        self.failure_cooldown = failure_cooldown
        self._launch = launcher or _default_launcher
        self._find = find_executable or self._find_executable
        self._clock = clock
        self._sleep = sleep

        self._process: Any = None
        self._start_task: asyncio.Task[bool] | None = None
        self._load_task: asyncio.Task[None] | None = None
        self._start_failure: tuple[float, str] | None = None
        self._load_failure: tuple[float, str] | None = None
        self._loaded_ok = False
        # Counts processes this bridge launched, for tests and the log.
        self.launch_count = 0

    # ----------------------------------------------------------------- config

    @property
    def is_local(self) -> bool:
        host = (urlsplit(self.base_url).hostname or "").lower()
        return host in LOOPBACK_HOSTS

    @property
    def can_autostart(self) -> bool:
        return self.autostart and self.is_local

    def _find_executable(self) -> str | None:
        if self.executable:
            path = Path(self.executable)
            return str(path) if path.is_file() else None
        found = shutil.which("ollama")
        if found:
            return found
        candidates: list[Path] = []
        local = os.environ.get("LOCALAPPDATA")
        if local:
            candidates.append(Path(local) / "Programs" / "Ollama" / "ollama.exe")
        candidates.append(Path("/usr/local/bin/ollama"))
        candidates.append(Path("/Applications/Ollama.app/Contents/Resources/ollama"))
        for candidate in candidates:
            if candidate.is_file():
                return str(candidate)
        return None

    def _bind_address(self) -> str:
        parts = urlsplit(self.base_url)
        port = parts.port or 11434
        # Always the loopback address, whatever the URL's spelling, so the
        # started Ollama is never reachable from the classroom network.
        return f"127.0.0.1:{port}"

    # ----------------------------------------------------------------- probes

    def _client(self, timeout: float) -> httpx.AsyncClient:
        return httpx.AsyncClient(timeout=timeout)

    async def is_running(self) -> bool:
        try:
            async with self._client(self.probe_timeout) as client:
                response = await client.get(f"{self.base_url}/api/version")
        except httpx.HTTPError:
            return False
        return response.status_code == 200

    async def _model_lists(self) -> tuple[bool | None, bool | None]:
        """(installed, loaded); None when Ollama did not say."""
        installed: bool | None = None
        loaded: bool | None = None
        try:
            async with self._client(self.probe_timeout) as client:
                tags = await client.get(f"{self.base_url}/api/tags")
                if tags.status_code == 200:
                    models = tags.json().get("models") or []
                    installed = any(
                        _model_matches(item.get("name"), self.model)
                        or _model_matches(item.get("model"), self.model)
                        for item in models
                        if isinstance(item, dict)
                    )
                running = await client.get(f"{self.base_url}/api/ps")
                if running.status_code == 200:
                    models = running.json().get("models") or []
                    loaded = any(
                        _model_matches(item.get("name"), self.model)
                        or _model_matches(item.get("model"), self.model)
                        for item in models
                        if isinstance(item, dict)
                    )
        except (httpx.HTTPError, ValueError, AttributeError):
            pass
        return installed, loaded

    # ----------------------------------------------------------------- start

    def _recent(self, failure: tuple[float, str] | None) -> str | None:
        if failure is None:
            return None
        at, message = failure
        return message if self._clock() - at < self.failure_cooldown else None

    def _process_alive(self) -> bool:
        return self._process is not None and self._process.poll() is None

    def _begin_start(self) -> asyncio.Task[bool]:
        # No await between the check and the create: one start at a time.
        if self._start_task is None or self._start_task.done():
            self._start_task = asyncio.create_task(self._start())
        return self._start_task

    async def _start(self) -> bool:
        if await self.is_running():
            self._start_failure = None
            return True
        if not self._process_alive():
            executable = self._find()
            if executable is None:
                logger.warning("Ollama executable not found; set OLLAMA_EXE.")
                self._start_failure = (self._clock(), NOT_INSTALLED_MESSAGE)
                return False
            env = dict(os.environ)
            env["OLLAMA_HOST"] = self._bind_address()
            try:
                self._process = self._launch([executable, "serve"], env)
            except OSError as error:
                logger.warning("Ollama could not be started (%s).", type(error).__name__)
                self._start_failure = (self._clock(), START_FAILED_MESSAGE)
                return False
            self.launch_count += 1
            logger.info("Started Ollama on %s.", env["OLLAMA_HOST"])

        deadline = self._clock() + self.start_timeout
        delay = 0.25
        while self._clock() < deadline:
            await self._sleep(delay)
            delay = min(delay * 2, 2.0)
            if await self.is_running():
                self._start_failure = None
                return True
            if not self._process_alive():
                # It exited: a broken install, or the port is taken by
                # something that is not Ollama.
                logger.warning("Ollama stopped while starting.")
                self._process = None
                self._start_failure = (self._clock(), START_FAILED_MESSAGE)
                return False
        logger.warning("Ollama did not answer within %.0fs.", self.start_timeout)
        # The process is kept: it may still finish starting, and the next
        # attempt waits for it instead of launching another one.
        self._start_failure = (self._clock(), START_TIMEOUT_MESSAGE)
        return False

    def failure_message(self) -> str:
        """Why Ollama is not answering, for a chat route's 503."""
        return self._recent(self._start_failure) or START_FAILED_MESSAGE

    async def ensure_running(self) -> bool:
        """True when Ollama answers, starting it first when allowed.

        Used by the chat routes after a refused connection.
        """
        if self._start_task is not None and not self._start_task.done():
            return await asyncio.shield(self._start_task)
        if await self.is_running():
            return True
        if not self.can_autostart or self._recent(self._start_failure):
            return False
        return await asyncio.shield(self._begin_start())

    # ----------------------------------------------------------------- load

    def _begin_load(self) -> None:
        if self._load_task is None or self._load_task.done():
            self._load_task = asyncio.create_task(self._load())

    async def _load(self) -> None:
        payload = {"model": self.model, "prompt": "", "keep_alive": self.keep_alive, "stream": False}
        try:
            async with self._client(self.load_timeout) as client:
                response = await client.post(f"{self.base_url}/api/generate", json=payload)
        except httpx.HTTPError as error:
            logger.warning("Loading the Tutor model failed (%s).", type(error).__name__)
            self._load_failure = (self._clock(), LOAD_FAILED_MESSAGE)
            return
        if response.status_code == 404:
            self._load_failure = (self._clock(), model_missing_message(self.model))
        elif response.is_error:
            self._load_failure = (self._clock(), LOAD_FAILED_MESSAGE)
        else:
            self._load_failure = None
            self._loaded_ok = True

    # ----------------------------------------------------------------- status

    async def status(self, *, prepare: bool = False) -> OllamaStatus:
        """The Tutor's readiness. With [prepare], also starts Ollama and
        loads the model in the background; callers ask again for progress.
        Never blocks on a start or a model load."""
        if self._start_task is not None and not self._start_task.done():
            return OllamaStatus(STARTING, "Starting the local AI service...")
        if not await self.is_running():
            failure = self._recent(self._start_failure)
            if failure:
                return OllamaStatus(UNAVAILABLE, failure)
            if not self.can_autostart:
                return OllamaStatus(UNAVAILABLE, NOT_RUNNING_MESSAGE)
            if not prepare:
                # It will be started when the learner opens the Tutor.
                return OllamaStatus(UNAVAILABLE, NOT_RUNNING_MESSAGE)
            self._begin_start()
            return OllamaStatus(STARTING, "Starting the local AI service...")

        self._start_failure = None
        if self._load_task is not None and not self._load_task.done():
            return OllamaStatus(LOADING_MODEL, "Loading the Tutor model...")
        installed, loaded = await self._model_lists()
        if installed is False:
            return OllamaStatus(MODEL_MISSING, model_missing_message(self.model))
        if loaded:
            self._load_failure = None
            return OllamaStatus(READY, "The AI Tutor is ready.")
        failure = self._recent(self._load_failure)
        if failure:
            state = MODEL_MISSING if "ollama pull" in failure else UNAVAILABLE
            return OllamaStatus(state, failure)
        if not prepare:
            # Installed but not in memory: the first question loads it.
            return OllamaStatus(READY, "The AI Tutor is ready.")
        if loaded is None and self._loaded_ok:
            # An older Ollama without /api/ps: the load already succeeded.
            return OllamaStatus(READY, "The AI Tutor is ready.")
        self._load_failure = None
        self._begin_load()
        return OllamaStatus(LOADING_MODEL, "Loading the Tutor model...")

    # ----------------------------------------------------------------- stop

    async def shutdown(self) -> None:
        for task in (self._start_task, self._load_task):
            if task is not None and not task.done():
                task.cancel()
        # Only an Ollama this bridge started is stopped; one the teacher or
        # the tray app started keeps running.
        if self._process_alive():
            self._process.terminate()
            try:
                await asyncio.to_thread(self._process.wait, 10)
            except subprocess.TimeoutExpired:
                self._process.kill()
        self._process = None
