"""Checks the web build against the Content-Security-Policy in firebase.json.

Serves mobile/build/web on 127.0.0.1 with the same headers Firebase Hosting
sends (the API placeholder filled in), opens each page in headless Chrome,
and reports:
  * whether Flutter drew its first frame (the app started),
  * every CSP violation (directive, blocked URL, source),
  * uncaught errors on the page,
  * connect-src probes: every allowed origin must be reachable and a
    disallowed one (https://example.com) must be blocked.
Exit code 0 only when the app started on every page with no violation and
every probe gave the expected result.

Nothing leaves this computer except the probe requests (plain GETs to the
origins' root) and what the page itself loads (Firebase SDK, fonts). No
sign-in is attempted.

Run with the server's virtual environment (it has `websockets`):
  backend\\.venv\\Scripts\\python mobile\\tool\\csp_check.py --api-origin http://127.0.0.1:8000

Testing signed-in workflows by hand (docs/SECURITY_MAINTENANCE.md, "Browser
workflow tests"): --serve only serves the build with the same headers until
Ctrl+C, so any browser on this computer can open it. --emulator adds a local
Firebase emulator (http://127.0.0.1:<port>) to connect-src of the served
headers only; firebase.json is never changed.
  ... csp_check.py --api-origin http://127.0.0.1:8000 --serve \\
        --emulator http://127.0.0.1:9099 --emulator http://127.0.0.1:8080
"""

from __future__ import annotations

import argparse
import asyncio
import functools
import http.server
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from pathlib import Path

import websockets

ROOT = Path(__file__).resolve().parents[2]
PLACEHOLDER = "__LEARNLITE_API_ORIGIN__"
CHROME_CANDIDATES = (
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
)

# Runs in the page before any of its own scripts (injected by the browser,
# so the page's CSP does not apply to it). Collects what the check reports.
PROBE_SETUP = """
window.__csp = [];
window.__errors = [];
window.__firstFrame = false;
document.addEventListener('securitypolicyviolation', function (e) {
  window.__csp.push({directive: e.effectiveDirective, blocked: e.blockedURI,
                     source: e.sourceFile, line: e.lineNumber, sample: e.sample});
});
window.addEventListener('error', function (e) {
  window.__errors.push(String(e.message || e.error));
});
window.addEventListener('unhandledrejection', function (e) {
  window.__errors.push('unhandled rejection: ' + String(e.reason));
});
window.addEventListener('flutter-first-frame', function () { window.__firstFrame = true; });
"""


def firebase_headers(api_origin: str, emulators: tuple[str, ...] = ()) -> list[tuple[str, str]]:
    """firebase.json's headers with the API placeholder filled in. Local
    emulator origins (tests only) are added to connect-src."""
    config = json.loads((ROOT / "firebase.json").read_text(encoding="utf-8"))
    headers: list[tuple[str, str]] = []
    for block in config["hosting"]["headers"]:
        if block["source"] == "**":
            for item in block["headers"]:
                value = item["value"].replace(PLACEHOLDER, " ".join((api_origin, *emulators)))
                headers.append((item["key"], value))
    return headers


def csp_connect_origins(headers: list[tuple[str, str]]) -> list[str]:
    csp = dict(headers)["Content-Security-Policy"]
    for directive in csp.split(";"):
        parts = directive.split()
        if parts and parts[0] == "connect-src":
            return [p for p in parts[1:] if p.startswith(("https://", "http://"))]
    return []


class Handler(http.server.SimpleHTTPRequestHandler):
    extra_headers: list[tuple[str, str]] = []

    def end_headers(self) -> None:
        for key, value in self.extra_headers:
            self.send_header(key, value)
        super().end_headers()

    def send_head(self):
        # Firebase rewrites every path without a file to /index.html.
        path = Path(self.translate_path(self.path))
        if not path.exists():
            self.path = "/index.html"
        return super().send_head()

    def log_message(self, *args) -> None:  # quiet
        pass


Handler.extensions_map = {**Handler.extensions_map, ".wasm": "application/wasm", ".js": "text/javascript"}


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Cdp:
    def __init__(self, ws) -> None:
        self.ws = ws
        self.next_id = 0

    async def call(self, method: str, **params):
        self.next_id += 1
        my_id = self.next_id
        await self.ws.send(json.dumps({"id": my_id, "method": method, "params": params}))
        while True:
            message = json.loads(await self.ws.recv())
            if message.get("id") == my_id:
                if "error" in message:
                    raise RuntimeError(f"{method}: {message['error']}")
                return message.get("result", {})

    async def evaluate(self, expression: str, await_promise: bool = False):
        result = await self.call(
            "Runtime.evaluate", expression=expression, returnByValue=True, awaitPromise=await_promise
        )
        return result.get("result", {}).get("value")


# Inline <style>/<script> elements (shadow roots included) with the CSP hash
# each needs.
INLINE_HASHES = """Promise.all((() => {
  const found = [];
  const walk = (root) => {
    root.querySelectorAll('style, script:not([src])').forEach((el) => found.push(el));
    root.querySelectorAll('*').forEach((el) => { if (el.shadowRoot) walk(el.shadowRoot); });
  };
  walk(document);
  return found;
})().map(async (el) => {
  const bytes = new TextEncoder().encode(el.textContent);
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return {tag: el.tagName.toLowerCase(), length: el.textContent.length,
          hash: "'sha256-" + btoa(String.fromCharCode(...new Uint8Array(digest))) + "'"};
}))"""

# The Flutter engine writes its two stylesheets differently per browser
# engine, detected from navigator.vendor and the user agent. Each variant is
# emulated in Chrome to read the exact text that browser would get.
BROWSER_VARIANTS = {
    "Chrome/Opera/Samsung (Blink)": (
        "Google Inc.",
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) "
        "Chrome/140.0.0.0 Safari/537.36",
    ),
    "Edge (Blink + Edg/)": (
        "Google Inc.",
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) "
        "Chrome/140.0.0.0 Safari/537.36 Edg/140.0.0.0",
    ),
    "Safari and every iOS browser (WebKit)": (
        "Apple Computer, Inc.",
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 "
        "(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
    ),
    "Firefox (Gecko)": (
        "",
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0",
    ),
}


async def variant_style_hashes(cdp: Cdp, url: str, timeout: float) -> dict[str, list[str]]:
    hashes: dict[str, list[str]] = {}
    for name, (vendor, agent) in BROWSER_VARIANTS.items():
        await cdp.call("Emulation.setUserAgentOverride", userAgent=agent)
        script = await cdp.call(
            "Page.addScriptToEvaluateOnNewDocument",
            source="Object.defineProperty(Navigator.prototype, 'vendor', {get: () => %s});"
            % json.dumps(vendor),
        )
        await cdp.call("Page.navigate", url=url)
        found: list[dict] = []
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            await asyncio.sleep(1)
            found = [i for i in (await cdp.evaluate(INLINE_HASHES, await_promise=True) or [])
                     if i["tag"] == "style"]
            if len(found) >= 2:
                break
        await cdp.call("Page.removeScriptToEvaluateOnNewDocument", identifier=script["identifier"])
        hashes[name] = sorted({i["hash"] for i in found})
    await cdp.call("Emulation.setUserAgentOverride", userAgent="")
    return hashes


def csp_style_hashes(headers: list[tuple[str, str]]) -> set[str]:
    csp = dict(headers)["Content-Security-Policy"]
    for directive in csp.split(";"):
        parts = directive.split()
        if parts and parts[0] == "style-src":
            return {p for p in parts[1:] if p.startswith("'sha256-")}
    return set()


async def check_page(cdp: Cdp, url: str, allowed: list[str], timeout: float) -> dict:
    await cdp.call("Page.navigate", url=url)
    started = False
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        await asyncio.sleep(1)
        if await cdp.evaluate("window.__firstFrame === true"):
            started = True
            break
    # Late loads (fonts, Firebase SDK modules): wait for Firebase to start,
    # then a little longer for anything after it.
    firebase_ready = "window.firebase_core && window.firebase_core.getApps && window.firebase_core.getApps().length > 0"
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline and not await cdp.evaluate(firebase_ready):
        await asyncio.sleep(1)
    await asyncio.sleep(3)
    probes = {}
    for origin in allowed + ["https://example.com"]:
        outcome = await cdp.evaluate(
            "fetch(%s, {mode: 'no-cors', cache: 'no-store'}).then(() => 'reached', e => 'blocked: ' + e)"
            % json.dumps(origin + "/"),
            await_promise=True,
        )
        probes[origin] = outcome
    # The learner's browser database (sqflite_common_ffi_web) runs only after
    # sign-in: its SharedWorker and its WebAssembly must be allowed too.
    probes["sqflite worker"] = await cdp.evaluate(
        """new Promise((resolve) => {
             try {
               const w = new SharedWorker('sqflite_sw.js');
               w.onerror = () => resolve('blocked: worker error');
               setTimeout(() => resolve('reached'), 2000);
             } catch (e) { resolve('blocked: ' + e); }
           })""",
        await_promise=True,
    )
    probes["sqlite3.wasm compile"] = await cdp.evaluate(
        "WebAssembly.compileStreaming(fetch('sqlite3.wasm')).then(() => 'reached', e => 'blocked: ' + e)",
        await_promise=True,
    )
    await asyncio.sleep(1)
    violations = [
        v for v in (await cdp.evaluate("window.__csp") or [])
        if v.get("blocked") != "https://example.com/"  # the expected probe refusal
    ]
    # Firebase must have started: the SDK loaded by web/firebase_sdk.js and
    # the app initialized by the Dart code.
    firebase_apps = await cdp.evaluate(
        "window.firebase_core && window.firebase_core.getApps ? window.firebase_core.getApps().length : -1"
    )
    # Inline <style>/<script> elements in the page, with the CSP hash each
    # would need (an engine upgrade can add new ones).
    inline = await cdp.evaluate(INLINE_HASHES, await_promise=True) or []
    errors = await cdp.evaluate("window.__errors") or []
    return {"url": url, "started": started, "violations": violations, "errors": errors,
            "probes": probes, "firebase_apps": firebase_apps, "inline": inline}


async def run(args) -> int:
    headers = firebase_headers(args.api_origin, tuple(args.emulator))
    # The API server and the emulators may not be running: not probed.
    skipped = {args.api_origin, *args.emulator}
    allowed = [o for o in csp_connect_origins(headers) if o not in skipped]
    Handler.extra_headers = headers
    port = args.port or free_port()
    server = http.server.ThreadingHTTPServer(
        ("127.0.0.1", port), functools.partial(Handler, directory=str(args.web_dir))
    )
    if args.serve:
        print("CSP:", dict(headers)["Content-Security-Policy"])
        print(f"\nServing {args.web_dir} at http://127.0.0.1:{port}/ (admin: /admin). Ctrl+C stops.")
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            server.server_close()
        return 0
    threading.Thread(target=server.serve_forever, daemon=True).start()

    chrome = args.chrome or next((c for c in CHROME_CANDIDATES if os.path.exists(c)), None)
    if not chrome:
        print("Chrome or Edge not found; pass --chrome.")
        return 2
    debug_port = free_port()
    profile = tempfile.mkdtemp(prefix="learnlite-csp-")
    process = subprocess.Popen(
        [chrome, "--headless=new", f"--remote-debugging-port={debug_port}", f"--user-data-dir={profile}",
         "--no-first-run", "--no-default-browser-check", "--disable-extensions", "about:blank"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    try:
        targets = None
        for _ in range(60):
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{debug_port}/json") as response:
                    targets = json.load(response)
                break
            except OSError:
                time.sleep(0.5)
        page = next(t for t in targets if t["type"] == "page")
        async with websockets.connect(page["webSocketDebuggerUrl"], max_size=None) as ws:
            cdp = Cdp(ws)
            await cdp.call("Page.enable")
            await cdp.call("Runtime.enable")
            await cdp.call("Page.addScriptToEvaluateOnNewDocument", source=PROBE_SETUP)
            results = [
                await check_page(cdp, f"http://127.0.0.1:{port}{path}", allowed, args.timeout)
                for path in args.paths
            ]
            variants = await variant_style_hashes(cdp, f"http://127.0.0.1:{port}/", args.timeout)
    finally:
        process.terminate()
        try:
            process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            process.kill()
        server.shutdown()
        shutil.rmtree(profile, ignore_errors=True)

    ok = True
    print("CSP:", dict(headers)["Content-Security-Policy"])
    for result in results:
        print(f"\n== {result['url']}")
        print("  app started:", result["started"])
        ok &= result["started"]
        print("  Firebase apps initialized:", result["firebase_apps"])
        ok &= (result["firebase_apps"] or 0) >= 1
        for item in result["inline"]:
            print(f"  inline <{item['tag']}> ({item['length']} chars): {item['hash']}")
        for v in result["violations"]:
            ok = False
            print(f"  VIOLATION {v['directive']}: blocked={v['blocked']!r} source={v['source']}:{v['line']} sample={v['sample']!r}")
        if not result["violations"]:
            print("  violations: none")
        for e in result["errors"]:
            print("  page error:", e[:300])
        for origin, outcome in result["probes"].items():
            expected_blocked = origin == "https://example.com"
            good = outcome.startswith("blocked") == expected_blocked
            ok &= good
            print(f"  connect {origin}: {outcome[:80]} {'OK' if good else 'UNEXPECTED'}")
    print("\n== Engine stylesheet hashes per browser (style-src)")
    listed = csp_style_hashes(headers)
    needed: set[str] = set()
    for name, found in variants.items():
        print(f"  {name}: {' '.join(found) or 'NONE FOUND'}")
        if len(found) < 1:
            ok = False
        needed.update(found)
    missing = sorted(needed - listed)
    unused = sorted(listed - needed)
    for h in missing:
        ok = False
        print("  MISSING from style-src:", h)
    for h in unused:
        print("  listed but no longer needed (remove):", h)
    if not missing:
        print("  style-src covers every variant")
    print("\nRESULT:", "PASS" if ok else "FAIL")
    return 0 if ok else 1


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--api-origin", required=True, help="Origin the build calls, e.g. https://api.example.org")
    parser.add_argument("--web-dir", type=Path, default=ROOT / "mobile" / "build" / "web")
    parser.add_argument("--chrome")
    parser.add_argument("--timeout", type=float, default=90)
    parser.add_argument("--serve", action="store_true",
                        help="Only serve the build with the headers (no check) until Ctrl+C")
    parser.add_argument("--port", type=int, default=0, help="Port for --serve (default: any free port)")
    parser.add_argument("--emulator", action="append", default=[],
                        help="Local Firebase emulator origin to allow, e.g. http://127.0.0.1:9099 (repeatable)")
    parser.add_argument("paths", nargs="*", default=["/", "/admin"])
    args = parser.parse_args()
    # No space, quote or ';': the value goes into the CSP.
    if not re.fullmatch(r"https?://[A-Za-z0-9](?:[A-Za-z0-9.\-]*[A-Za-z0-9])?(:\d{1,5})?", args.api_origin):
        parser.error("--api-origin must be scheme://host[:port] with no path")
    for origin in args.emulator:
        if not re.fullmatch(r"http://(127\.0\.0\.1|localhost):\d{1,5}", origin):
            parser.error(f"--emulator must be http://127.0.0.1:<port> or http://localhost:<port>, got {origin!r}")
    if not (args.web_dir / "index.html").is_file():
        parser.error(f"No web build in {args.web_dir}; run flutter build web first.")
    return asyncio.run(run(args))


if __name__ == "__main__":
    sys.exit(main())
