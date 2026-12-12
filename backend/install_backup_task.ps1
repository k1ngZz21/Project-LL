# Registers a daily Windows scheduled task that backs up the LearnLite server
# database (IT311 PIT stage 7, requirement 16). Nothing is installed until
# the server owner runs this script.
#
# What it does:
#   Registers "LearnLite Database Backup", which runs
#   backend\backup_db.py backup --keep <Keep> every day at <At> as THIS
#   Windows user. Each backup is checked (integrity, required tables, audit
#   log hash chain) before it is kept; the newest <Keep> are kept.
#   Output goes to %LOCALAPPDATA%\learnlite_backend_data\backup.log.
#
# Backups go to LEARNLITE_BACKUP_DIR, or
# %LOCALAPPDATA%\learnlite_backend_data\backups. They contain learner e-mail
# addresses and the audit log: keep them on this computer or on a drive only
# the server owner can read.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File backend\install_backup_task.ps1
#   ... -At 18:30 -Keep 30
#   ... -Uninstall
#
# Check that restores work (monthly is a good habit):
#   python backend\backup_db.py list
#   python backend\backup_db.py restore-test <newest backup>
param(
    [string]$At = "17:00",
    [int]$Keep = 14,
    [switch]$Uninstall
)

$ErrorActionPreference = "Stop"
$taskName = "LearnLite Database Backup"
$logDir = Join-Path $env:LOCALAPPDATA "learnlite_backend_data"
$logFile = Join-Path $logDir "backup.log"
$script = Join-Path $PSScriptRoot "backup_db.py"

if ($Uninstall) {
    if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
        Write-Host "Removed scheduled task '$taskName'. Existing backups were kept."
    } else {
        Write-Host "No scheduled task '$taskName' to remove."
    }
    exit 0
}

if ($Keep -lt 1) { throw "Keep at least one backup." }

# The same Python the server uses (start_admin_server.ps1).
$python = Join-Path $env:LOCALAPPDATA "learnlite_backend_venv\Scripts\python.exe"
if (-not (Test-Path $python)) {
    throw "Python for the server was not found at $python. Start the server once with start_admin_server.ps1 first."
}

New-Item -ItemType Directory -Force -Path $logDir | Out-Null
# Backups hold every learner's data: readable only by this Windows user,
# SYSTEM and Administrators (data_permissions.ps1). The default backup folder
# is inside $logDir.
. (Join-Path $PSScriptRoot "data_permissions.ps1")
Protect-LearnLiteFolder $logDir
if ($env:LEARNLITE_BACKUP_DIR) { Protect-LearnLiteFolder $env:LEARNLITE_BACKUP_DIR }

$command = "& '$python' '$script' backup --keep $Keep *>> '$logFile'"
$action = New-ScheduledTaskAction -Execute "powershell.exe" `
    -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command `"$command`"" `
    -WorkingDirectory $PSScriptRoot
$trigger = New-ScheduledTaskTrigger -Daily -At $At
# StartWhenAvailable: a backup missed while the computer was off runs at the
# next start.
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 30)

Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings `
    -Description "Daily verified backup of the LearnLite server database (backup_db.py)." -Force | Out-Null

Write-Host "Registered '$taskName': every day at $At, keeping the newest $Keep backups."
Write-Host "Log: $logFile"
