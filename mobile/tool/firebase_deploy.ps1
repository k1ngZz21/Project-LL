# Builds the LearnLite web app (student at /, admin at /admin) and deploys it
# to Firebase Hosting (https://learnlite-f1dd5.web.app).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\firebase_deploy.ps1
#   ... -ApiBaseUrl https://<server>   (required: the classroom server's HTTPS address)
#   ... -BuildOnly                     (build and check, do not deploy)
#   ... -SkipCspCheck                  (do not run tool\csp_check.py; not advised)
#
# Content-Security-Policy: firebase.json lists every allowed source, with
# __LEARNLITE_API_ORIGIN__ where the API server goes. This script writes a
# copy with -ApiBaseUrl filled in (.firebase.deploy.json, not in git),
# checks the build against it in headless Chrome (tool\csp_check.py: the app
# starts, Firebase initializes, no CSP violation), and deploys with that
# copy. It also fills in __LEARNLITE_API_HOST__, the argument of
# firebase.json's hosting predeploy hook (tool\predeploy_guard.mjs), so
# `firebase deploy` run by hand with firebase.json stops before uploading;
# the hook also stops a deploy whose build was made for another API address.
#
# The hosted page calls the FastAPI server cross-origin, so the server's
# CORS_ORIGINS must list https://learnlite-f1dd5.web.app and
# https://learnlite-f1dd5.firebaseapp.com. Deploying needs `firebase login`
# (or FIREBASE_TOKEN / GOOGLE_APPLICATION_CREDENTIALS in CI).
param(
    [Parameter(Mandatory = $true)][string]$ApiBaseUrl,
    [string]$Project = "learnlite-f1dd5",
    [switch]$BuildOnly,
    [switch]$SkipCspCheck
)
$ErrorActionPreference = "Stop"

# https, a host name or IPv4 address, an optional port, nothing else: the
# value goes into the Content-Security-Policy, where a space, quote or ';'
# would add directives. Same rule as tool\predeploy_guard.mjs and
# tool\csp_check.py.
if ($ApiBaseUrl -cnotmatch '^https://[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?(?::[0-9]{1,5})?$') {
    throw "ApiBaseUrl must be https://<host> or https://<host>:<port> with no path, got '$ApiBaseUrl'."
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

$placeholder = "__LEARNLITE_API_ORIGIN__"
# The predeploy hook gets the host without "https://": the Firebase CLI runs
# hooks through cross-env, which on Windows rewrites '/' in the command.
$hostPlaceholder = "__LEARNLITE_API_HOST__"
$config = Get-Content (Join-Path $root "firebase.json") -Raw
if (-not $config.Contains($placeholder)) {
    throw "firebase.json has no $placeholder in its Content-Security-Policy; the API address cannot be added."
}
if (-not $config.Contains($hostPlaceholder)) {
    throw "firebase.json has no $hostPlaceholder in its hosting predeploy hook; the deploy guard would not run."
}
$deployConfig = Join-Path $root ".firebase.deploy.json"
$apiHost = $ApiBaseUrl.Substring("https://".Length)
[System.IO.File]::WriteAllText(
    $deployConfig,
    $config.Replace($placeholder, $ApiBaseUrl).Replace($hostPlaceholder, $apiHost)
)

try {
    if (-not $SkipCspCheck) {
        $python = Join-Path $root "backend\.venv\Scripts\python.exe"
        if (-not (Test-Path $python)) { throw "backend\.venv not found; it runs tool\csp_check.py." }
        & $python (Join-Path $PSScriptRoot "csp_check.py") --api-origin $ApiBaseUrl
        if ($LASTEXITCODE -ne 0) {
            throw "The Content-Security-Policy check failed (see above). Fix firebase.json or the build before deploying."
        }
    }
    if ($BuildOnly) { return }

    Push-Location $root
    try {
        firebase deploy --only hosting --project $Project --config $deployConfig
        if ($LASTEXITCODE -ne 0) { throw "firebase deploy failed." }
    } finally {
        Pop-Location
    }
} finally {
    Remove-Item $deployConfig -ErrorAction SilentlyContinue
}
