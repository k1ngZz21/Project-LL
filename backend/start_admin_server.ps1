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
#   ... -RequireRevocationCheck           refuse to start unless revoked Firebase
#                                         sign-ins can be detected (needs a
#                                         service-account key). -Tunnel is the
#                                         old name and still works.
#   ... -ServiceAccount "C:\secure\x.json" Firebase service-account key (otherwise
#                                         FIREBASE_ADMIN_CREDENTIALS or
#                                         %LOCALAPPDATA%\learnlite_backend_data\firebase-admin.json)
#
# No reverse proxy is in front of this server, so X-Forwarded-For is never
# trusted: rate limits and the audit log use the real connecting address.
# Set LEARNLITE_TRUSTED_PROXIES only if a proxy on this computer is added.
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
    [Alias("Tunnel")][switch]$RequireRevocationCheck,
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
$env:LEARNLITE_REQUIRE_REVOCATION_CHECK = if ($RequireRevocationCheck) { "true" } else { "false" }
# Data folders readable only by this Windows user, SYSTEM and Administrators
# (data_permissions.ps1): the database and uploads (LEARNLITE_DB_PATH and
# LEARNLITE_RESOURCE_DIR, default backend\data, which otherwise inherits
# "every local account may read and change" from the project folder), and
# %LOCALAPPDATA%\learnlite_backend_data (keys, server log, backups). Checked
# on every start; only permissions change.
. (Join-Path $PSScriptRoot "data_permissions.ps1")
$dbPath = if ($env:LEARNLITE_DB_PATH) { $env:LEARNLITE_DB_PATH } else { Join-Path $PSScriptRoot "data\learnlite.sqlite3" }
$resourceDir = if ($env:LEARNLITE_RESOURCE_DIR) { $env:LEARNLITE_RESOURCE_DIR } else { Join-Path $PSScriptRoot "data\resources" }
$privateFolders = @(
    (Split-Path -Parent $dbPath),
    $resourceDir,
    (Join-Path $env:LOCALAPPDATA "learnlite_backend_data")
)
if ($env:LEARNLITE_BACKUP_DIR) { $privateFolders += $env:LEARNLITE_BACKUP_DIR }
foreach ($folder in ($privateFolders | Select-Object -Unique)) {
    if (-not (Test-LearnLiteFolderPrivate $folder)) {
        Protect-LearnLiteFolder $folder
        Write-Host "Restricted access to $folder (this user, SYSTEM, Administrators)."
    }
}
Write-Host "Data folders: private to this Windows user"

# Admin audit log signing key (HMAC-SHA256), kept outside the database so
# someone who can edit the database file cannot rewrite the log and its hash
# chain unnoticed. Created once, readable only by this Windows user. BACK IT
# UP with the database: without it, records signed with it cannot be
# verified any more. An existing LEARNLITE_AUDIT_HMAC_KEY is kept.
if (-not $env:LEARNLITE_AUDIT_HMAC_KEY) {
    $keyDir = Join-Path $env:LOCALAPPDATA "learnlite_backend_data"
    $keyFile = Join-Path $keyDir "audit_hmac.key"
    if (-not (Test-Path $keyFile -PathType Leaf)) {
        New-Item -ItemType Directory -Force -Path $keyDir | Out-Null
        $bytes = New-Object byte[] 32
        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
        $hex = -join ($bytes | ForEach-Object { $_.ToString("x2") })
        [System.IO.File]::WriteAllText($keyFile, $hex)
        # Only this Windows user (plus SYSTEM and Administrators) may read it.
        $null = & icacls $keyFile /inheritance:r /grant:r "$($env:USERNAME):F" "SYSTEM:F" "*S-1-5-32-544:F"
        if ($LASTEXITCODE -ne 0) { throw "Could not restrict access to $keyFile." }
        Write-Host "Created the audit log signing key: $keyFile (back it up with the database)."
    }
    $auditKey = ([System.IO.File]::ReadAllText($keyFile)).Trim()
    if ($auditKey -notmatch '^[0-9a-f]{64}$') {
        throw "The audit log signing key in $keyFile is damaged. Restore it from your backup."
    }
    $env:LEARNLITE_AUDIT_HMAC_KEY = $auditKey
}
Write-Host "Admin audit log signing: on"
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
