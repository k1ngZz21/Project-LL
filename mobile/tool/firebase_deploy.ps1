# Builds the LearnLite web app (student at /, admin at /admin) and deploys it
# to Firebase Hosting (https://learnlite-f1dd5.web.app).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\firebase_deploy.ps1
#   ... -ApiBaseUrl https://<server>   (default: the Vercel deployment)
#   ... -BuildOnly                     (build, do not deploy)
#
# The hosted page calls the FastAPI server cross-origin, so the server's
# CORS_ORIGINS must list https://learnlite-f1dd5.web.app and
# https://learnlite-f1dd5.firebaseapp.com. Deploying needs `firebase login`
# (or FIREBASE_TOKEN / GOOGLE_APPLICATION_CREDENTIALS in CI).
param(
    [string]$ApiBaseUrl = "https://project-ll-kappa.vercel.app",
    [string]$Project = "learnlite-f1dd5",
    [switch]$BuildOnly
)
$ErrorActionPreference = "Stop"

if ($ApiBaseUrl -notmatch '^https://[^/]+$') {
    throw "ApiBaseUrl must be https://<host> with no path, got '$ApiBaseUrl'."
}

$mobile = Split-Path -Parent $PSScriptRoot
$root = Split-Path -Parent $mobile

Push-Location $mobile
try {
    if (-not (Test-Path "web\sqlite3.wasm") -or -not (Test-Path "web\sqflite_sw.js")) {
        dart run sqflite_common_ffi_web:setup
        if ($LASTEXITCODE -ne 0) { throw "sqflite_common_ffi_web:setup failed." }
    }
    flutter build web --release --no-web-resources-cdn "--dart-define=LEARNLITE_API_BASE_URL=$ApiBaseUrl"
    if ($LASTEXITCODE -ne 0) { throw "flutter build web failed." }
} finally {
    Pop-Location
}
Write-Host "Built mobile\build\web for $ApiBaseUrl"

if ($BuildOnly) { return }

Push-Location $root
try {
    firebase deploy --only hosting --project $Project
    if ($LASTEXITCODE -ne 0) { throw "firebase deploy failed." }
} finally {
    Pop-Location
}
