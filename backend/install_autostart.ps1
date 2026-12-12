# Makes the LearnLite classroom server start by itself, so learners' phones
# find the AI Tutor without anyone running start_admin_server.ps1 by hand.
#
# What it does:
#   1. Registers a Windows scheduled task "LearnLite Classroom Server" that
#      runs start_admin_server.ps1 hidden when you sign in to Windows, and
#      restarts it (every minute, indefinitely) if it stops. Output goes to
#      %LOCALAPPDATA%\learnlite_backend_data\server.log.
#   2. With administrator rights only: allows inbound TCP on the server port
#      from the local network (LocalSubnet) on Private networks. Ollama's port
#      11434 is never opened.
#   3. With -SetNetworkPrivate (administrator): marks the current Wi-Fi as a
#      Private network, which the firewall rule needs. Only do this on a
#      trusted home or classroom network.
#
# The Ollama the server starts listens on 127.0.0.1 only.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File backend\install_autostart.ps1
#   (as administrator)  ... -SetNetworkPrivate
#   ... -Uninstall      removes the task and the firewall rule
#   (as administrator)  ... -AtStartup
#                       starts the server when Windows starts, before anyone
#                       signs in, as THIS Windows user (S4U: no password is
#                       stored), so this user's Ollama models
#                       (%USERPROFILE%\.ollama) and server data
#                       (%LOCALAPPDATA%\learnlite_backend_data) are used.
#   ... -RequireRevocationCheck
#                       passes -RequireRevocationCheck to start_admin_server.ps1
#                       (refuses to start without a Firebase service-account
#                       key). -Tunnel is the old name and still works.
#   ... -Web            passes -Web to start_admin_server.ps1, so the admin run
#                       on this computer (flutter run -d chrome --web-port 5000,
#                       http://localhost:5000) may call the server (CORS)
param(
    [int]$Port = 8000,
    [switch]$SetNetworkPrivate,
    [switch]$Uninstall,
    [switch]$AtStartup,
    [Alias("Tunnel")][switch]$RequireRevocationCheck,
    [switch]$Web
)

$ErrorActionPreference = "Stop"
$taskName = "LearnLite Classroom Server"
$ruleName = "LearnLite Classroom Server (TCP $Port)"
$startScript = Join-Path $PSScriptRoot "start_admin_server.ps1"
$logDir = Join-Path $env:LOCALAPPDATA "learnlite_backend_data"
$logFile = Join-Path $logDir "server.log"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)

if ($Uninstall) {
    if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
        Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
        Write-Host "Removed scheduled task '$taskName'."
    }
    if (Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue) {
        if ($isAdmin) {
            Remove-NetFirewallRule -DisplayName $ruleName
            Write-Host "Removed firewall rule '$ruleName'."
        } else {
            Write-Warning "Run as administrator to remove firewall rule '$ruleName'."
        }
    }
    return
}

if (-not (Test-Path $startScript)) { throw "Missing $startScript." }
New-Item -ItemType Directory -Force -Path $logDir | Out-Null

# 1. Scheduled task for the signed-in user (no administrator rights needed).
$serverArgs = "-Port $Port"
if ($RequireRevocationCheck) { $serverArgs += " -RequireRevocationCheck" }
if ($Web) { $serverArgs += " -Web" }
$command = "& '$($startScript.Replace("'", "''"))' $serverArgs *>&1 | " +
    "Out-File -Append -Encoding utf8 -FilePath '$($logFile.Replace("'", "''"))'"
$action = New-ScheduledTaskAction -Execute "powershell.exe" `
    -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command `"$command`"" `
    -WorkingDirectory $PSScriptRoot
$account = "$env:USERDOMAIN\$env:USERNAME"
if ($AtStartup) {
    if (-not $isAdmin) {
        throw "-AtStartup needs an administrator PowerShell (a task that runs before sign-in)."
    }
    $trigger = New-ScheduledTaskTrigger -AtStartup
    # S4U: runs as this user whether or not anyone is signed in, without
    # storing the password. Local files and the Internet work; Windows file
    # shares do not (none are used).
    $principal = New-ScheduledTaskPrincipal -UserId $account -LogonType S4U -RunLevel Limited
} else {
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $account
    $principal = New-ScheduledTaskPrincipal -UserId $account -LogonType Interactive -RunLevel Limited
}
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -RestartCount 9999 -RestartInterval (New-TimeSpan -Minutes 1) `
    -MultipleInstances IgnoreNew -StartWhenAvailable
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger `
    -Principal $principal -Settings $settings -Description "Starts the LearnLite AI Tutor server (FastAPI on port $Port; Ollama stays on 127.0.0.1)." `
    -Force | Out-Null
$when = if ($AtStartup) { "at Windows startup as $account" } else { "at sign-in" }
Write-Host "Scheduled task '$taskName' registered (starts $when, restarts if it stops)."
Write-Host "Log: $logFile"

# 2 and 3. Network access for phones (administrator only).
if ($isAdmin) {
    if ($SetNetworkPrivate) {
        Get-NetConnectionProfile | Where-Object { $_.IPv4Connectivity -ne 'Disconnected' } |
            ForEach-Object {
                Set-NetConnectionProfile -InterfaceIndex $_.InterfaceIndex -NetworkCategory Private
                Write-Host "Network '$($_.Name)' set to Private."
            }
    }
    if (-not (Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName $ruleName -Direction Inbound -Action Allow `
            -Protocol TCP -LocalPort $Port -RemoteAddress LocalSubnet -Profile Private | Out-Null
        Write-Host "Firewall: TCP $Port allowed from the local network on Private networks."
    }
} else {
    Write-Warning ("Not administrator: firewall unchanged. Phones cannot reach the server until you run, " +
        "in an administrator PowerShell:`n  powershell -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -SetNetworkPrivate")
}

$profiles = (Get-NetConnectionProfile | Select-Object -ExpandProperty NetworkCategory) -join ", "
Write-Host "Current network category: $profiles (the firewall rule applies to Private only)."
