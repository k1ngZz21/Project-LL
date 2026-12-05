# Starts the LearnLite classroom server: the AI Tutor bridge (/ai/chat),
# content sync, progress reports, role detection (/auth/role) and the admin
# console routes (/admin/*). The legacy learner routes (server-side password
# sign-in and registration) stay off: everyone signs in with Firebase in the
# app.
#
#   powershell -ExecutionPolicy Bypass -File "backend\start_admin_server.ps1"
#   ... -Web                              allow the admin web app from http://localhost:5000
#   ... -Web -WebOrigins "https://learnlite-f1dd5.web.app"
#   ... -AdminUids "<uid>[,<uid>]"        Super Admins (otherwise FIREBASE_ADMIN_UIDS
#                                         or %LOCALAPPDATA%\learnlite_backend_data\admin_uids.txt)
#   ... -BindHost 127.0.0.1               this computer only (no phones)
#   ... -Tunnel                           also reachable through the Cloudflare
#                                         Tunnel: refuses to start unless revoked
#                                         Firebase sign-ins can be detected
#   ... -ServiceAccount "C:\secure\x.json" Firebase service-account key (otherwise
#                                         FIREBASE_ADMIN_CREDENTIALS or
#                                         %LOCALAPPDATA%\learnlite_backend_data\firebase-admin.json)
#
# The server trusts X-Forwarded-For only from 127.0.0.1/::1 (cloudflared on
# this computer), so phones on the Wi-Fi cannot pick their own address.
#
# Every UID in the Super Admin list gets every permission. Add the other
# administrators (ADMIN, ANALYST, ...) in the admin console under Security,
# or with backend\provision_admin.py. Ollama stays on 127.0.0.1:11434 and must
# never be opened in the firewall; only this server's port is.
param(
    [int]$Port = 8000,
    [string]$BindHost = "0.0.0.0",
    [switch]$Web,
    [string[]]$WebOrigins = @("http://localhost:5000", "http://127.0.0.1:5000"),
    [string]$AdminUids,
    [switch]$Tunnel,
    [string]$ServiceAccount
)

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

$python = Join-Path $env:LOCALAPPDATA "learnlite_backend_venv\Scripts\python.exe"
if (-not (Test-Path $python)) {
    $python = Join-Path $PSScriptRoot ".venv\Scripts\python.exe"
    if (-not (Test-Path $python)) {
        Write-Host "Creating .venv and installing requirements..."
        py -3 -m venv .venv
        & $python -m pip install -r requirements.txt
    }
}

if (-not $AdminUids) { $AdminUids = $env:FIREBASE_ADMIN_UIDS }
$uidFile = Join-Path $env:LOCALAPPDATA "learnlite_backend_data\admin_uids.txt"
if (-not $AdminUids -and (Test-Path $uidFile)) {
    $AdminUids = ((Get-Content $uidFile) | Where-Object { $_.Trim() -and -not $_.StartsWith('#') }) -join ","
}
if (-not $AdminUids) {
    Write-Warning "No Super Admin UID set (-AdminUids, FIREBASE_ADMIN_UIDS or $uidFile). Nobody can open the admin console until one is set."
}

$env:FIREBASE_ENABLED = "true"
$env:FIREBASE_PROJECT_ID = "learnlite-f1dd5"
$env:FIREBASE_ADMIN_UIDS = $AdminUids
$env:LEARNLITE_ADMIN_ROUTES = "true"
$env:LEARNLITE_LEGACY_ROUTES = "false"
# Low-memory classroom computers (about 8 GB RAM): when this server starts
# Ollama itself, keep only one model in memory and answer one request at a
# time, so loading qwen2.5:3b does not push the computer into swapping.
# An Ollama already running (for example from its tray app) keeps its own
# settings. Values already set in the environment are kept.
if (-not $env:OLLAMA_MAX_LOADED_MODELS) { $env:OLLAMA_MAX_LOADED_MODELS = "1" }
if (-not $env:OLLAMA_NUM_PARALLEL) { $env:OLLAMA_NUM_PARALLEL = "1" }
# Revoked-token checks: a Firebase service-account JSON kept outside git and
# OneDrive (OWNER_ACTIONS.md §7). Only the path is passed, never the key.
if (-not $ServiceAccount) { $ServiceAccount = $env:FIREBASE_ADMIN_CREDENTIALS }
if (-not $ServiceAccount) {
    $defaultKey = Join-Path $env:LOCALAPPDATA "learnlite_backend_data\firebase-admin.json"
    if (Test-Path $defaultKey) { $ServiceAccount = $defaultKey }
}
if ($ServiceAccount) {
    if (-not (Test-Path $ServiceAccount -PathType Leaf)) {
        throw "Firebase service-account file not found: $ServiceAccount"
    }
    $env:FIREBASE_ADMIN_CREDENTIALS = $ServiceAccount
    Write-Host "Firebase revoked-token checks: on"
} else {
    Write-Warning "No Firebase service-account key: revoked sign-ins are accepted until they expire (up to 1 hour)."
}
# Reachable from the Internet: never start without revoked-token checks.
$env:LEARNLITE_REQUIRE_REVOCATION_CHECK = if ($Tunnel) { "true" } else { "false" }
# Only cloudflared on this computer may report the learner's address.
if (-not $env:LEARNLITE_TRUSTED_PROXIES) { $env:LEARNLITE_TRUSTED_PROXIES = "127.0.0.1,::1" }
if ($Web) {
    foreach ($origin in $WebOrigins) {
        if ($origin -eq "*" -or $origin -notmatch '^https?://[A-Za-z0-9.\-]+(:\d+)?$') {
            throw "Invalid web origin '$origin'. Give exact origins such as http://localhost:5000."
        }
    }
    # The admin sends a Bearer token and a session header, never cookies, and
    # CORS credentials are off. Only the listed origins may call the server.
    $env:CORS_ORIGINS = $WebOrigins -join ","
    Write-Host "Admin web origins: $($env:CORS_ORIGINS)"
} else {
    $env:CORS_ORIGINS = ""
}

# uvicorn writes its normal log ("INFO: Started server process") to stderr.
# In Windows PowerShell 5.1, with "Stop" above and the output redirected (as
# the start-up task does into server.log), the first stderr line becomes a
# fatal NativeCommandError and the server is killed at once. So: errors are
# not fatal here, stderr lines are logged as plain text, and uvicorn's own
# exit code is passed on, so the task still sees a real failure.
$ErrorActionPreference = "Continue"
& $python -m uvicorn learnlite_api.main:app --host $BindHost --port $Port 2>&1 |
    ForEach-Object { "$_" }
exit $LASTEXITCODE
