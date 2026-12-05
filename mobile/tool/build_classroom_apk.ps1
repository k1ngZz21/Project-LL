# Builds the Android release APK for a classroom computer on the local network.
#
# The AI Tutor, content sync and progress reports need the classroom
# computer's address at build time (LEARNLITE_API_BASE_URL). This script finds
# the computer's current Wi-Fi IPv4 address (or takes -ServerIp), refuses
# anything that is not a private address, checks that the LearnLite server
# answers on it, then builds with:
#   --dart-define=LEARNLITE_API_BASE_URL=http://<ip>:<port>
#   --dart-define=LEARNLITE_ALLOW_LAN_HTTP=true
# No address is written into the source code. Rebuild when the computer's
# address changes (for example a new DHCP lease), or reserve its address in
# the router.
#
# Plain HTTP sends the learner's sign-in token unencrypted on the Wi-Fi. Use
# it only on a trusted classroom or home network.
#
# Hybrid build (-RemoteUrl): the app asks the Tutor computer through the
# Internet first (the Cloudflare Tunnel, https only) and falls back to the
# classroom Wi-Fi address when that does not answer:
#   --dart-define=LEARNLITE_API_BASE_URL=<RemoteUrl>
#   --dart-define=LEARNLITE_LAN_API_BASE_URL=http://<ip>:<port>
# Content sync and the account role use the Internet address.
#
# Usage, from anywhere:
#   powershell -NoProfile -ExecutionPolicy Bypass -File mobile\tool\build_classroom_apk.ps1
#   ... -ServerIp 192.168.1.20 -Port 8000 -AllAbis -SkipHealthCheck
#   ... -RemoteUrl https://tutor.example.org     (hybrid: Internet, then Wi-Fi)
param(
    [string]$ServerIp,
    [string]$RemoteUrl,
    [int]$Port = 8000,
    [switch]$AllAbis,
    [switch]$SkipHealthCheck
)

$ErrorActionPreference = "Stop"
$mobile = Split-Path -Parent $PSScriptRoot

function Test-PrivateIPv4([string]$ip) {
    $parts = $ip.Split('.')
    if ($parts.Count -ne 4) { return $false }
    $o = @()
    foreach ($p in $parts) {
        $n = 0
        if (-not [int]::TryParse($p, [ref]$n) -or $n -lt 0 -or $n -gt 255 -or "$n" -ne $p) { return $false }
        $o += $n
    }
    return ($o[0] -eq 10) -or ($o[0] -eq 172 -and $o[1] -ge 16 -and $o[1] -le 31) -or ($o[0] -eq 192 -and $o[1] -eq 168)
}

if (-not $ServerIp) {
    # The address of the adapter that has the default route (the active network),
    # ignoring virtual adapters such as VirtualBox host-only (192.168.56.x has no gateway).
    $candidates = Get-NetIPConfiguration |
        Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } |
        ForEach-Object { $_.IPv4Address.IPAddress } |
        Where-Object { Test-PrivateIPv4 $_ }
    $candidates = @($candidates)
    if ($candidates.Count -eq 0) {
        throw "No active private IPv4 address found. Connect to the classroom Wi-Fi, or pass -ServerIp."
    }
    if ($candidates.Count -gt 1) {
        throw "Several active addresses found ($($candidates -join ', ')). Pass the right one with -ServerIp."
    }
    $ServerIp = $candidates[0]
}
if (-not (Test-PrivateIPv4 $ServerIp)) {
    throw "$ServerIp is not a private IPv4 address (10.x, 172.16-31.x, 192.168.x). Release builds allow plain HTTP only to those."
}

$base = "http://${ServerIp}:$Port"
Write-Host "Classroom server: $base"

if (-not $SkipHealthCheck) {
    try {
        $health = Invoke-RestMethod "$base/health" -TimeoutSec 5
    } catch {
        throw "The LearnLite server does not answer at $base/health. Start it (backend\start_admin_server.ps1 or the uvicorn command in README.md) with --host 0.0.0.0, allow TCP $Port in Windows Firewall, then try again. Use -SkipHealthCheck to build anyway."
    }
    Write-Host "Server health: $($health.status), database $($health.database), model $($health.ollama_model)"
}

if ($RemoteUrl) {
    $RemoteUrl = $RemoteUrl.TrimEnd('/')
    if ($RemoteUrl -notmatch '^https://[A-Za-z0-9.-]+$') {
        throw "-RemoteUrl must be an https:// address with no path, for example https://tutor.example.org."
    }
    if (-not $SkipHealthCheck) {
        try {
            $remoteHealth = Invoke-RestMethod "$RemoteUrl/health" -TimeoutSec 10
        } catch {
            throw "The LearnLite server does not answer at $RemoteUrl/health (Cloudflare Tunnel). Use -SkipHealthCheck to build anyway."
        }
        Write-Host "Tunnel health: $($remoteHealth.status)"
    }
    $flutterArgs = @(
        'build', 'apk', '--release', '--split-per-abi',
        "--dart-define=LEARNLITE_API_BASE_URL=$RemoteUrl",
        "--dart-define=LEARNLITE_LAN_API_BASE_URL=$base",
        '--dart-define=LEARNLITE_ALLOW_LAN_HTTP=true'
    )
} else {
    $flutterArgs = @(
        'build', 'apk', '--release', '--split-per-abi',
        "--dart-define=LEARNLITE_API_BASE_URL=$base",
        '--dart-define=LEARNLITE_ALLOW_LAN_HTTP=true'
    )
}
if (-not $AllAbis) { $flutterArgs += '--target-platform=android-arm64' }

Push-Location $mobile
try {
    & flutter @flutterArgs
    if ($LASTEXITCODE -ne 0) { throw "flutter build failed (exit $LASTEXITCODE)." }
} finally {
    Pop-Location
}

$apk = Join-Path $mobile 'build\app\outputs\flutter-apk\app-arm64-v8a-release.apk'
Write-Host ""
if ($RemoteUrl) { Write-Host "Built for $RemoteUrl, falling back to $base" } else { Write-Host "Built for $base" }
Write-Host "Phone APK (most phones): $apk"
Write-Host "Install over USB:  adb install -r `"$apk`""
