# Starts the LearnLite backend with the admin routes on, for the LearnLite
# admin interface (web build of mobile/). Run from anywhere:
#   powershell -ExecutionPolicy Bypass -File "backend\start_admin_server.ps1"
# Add -Web when the admin runs in a browser (flutter run -d chrome), so the
# browser may call the server from another origin.
param(
    [int]$Port = 8000,
    [string]$BindHost = "0.0.0.0",
    [switch]$Web
)

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

if (-not (Test-Path ".venv\Scripts\python.exe")) {
    Write-Host "Creating .venv and installing requirements..."
    py -3 -m venv .venv
    .venv\Scripts\python -m pip install -r requirements.txt
}

$env:FIREBASE_ENABLED = "true"
$env:FIREBASE_PROJECT_ID = "learnlite-f1dd5"
# Firebase UIDs allowed into the admin interface (comma-separated).
$env:FIREBASE_ADMIN_UIDS = "gVYkOnadicc6CpH2uRI7wW2xvHe2"
$env:LEARNLITE_LEGACY_ROUTES = "true"
# Optional, enables revoked-token checks: path to a Firebase service-account JSON.
# $env:FIREBASE_ADMIN_CREDENTIALS = "C:\secure\learnlite-admin.json"
if ($Web) {
    # The admin sends a Bearer token, never cookies, and CORS credentials are off.
    $env:CORS_ORIGINS = "*"
}

.venv\Scripts\python -m uvicorn learnlite_api.main:app --host $BindHost --port $Port
