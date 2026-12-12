# Restricts the LearnLite server's data folders to this Windows user, SYSTEM
# and Administrators. Dot-sourced by start_admin_server.ps1 and
# install_backup_task.ps1:
#
#   . (Join-Path $PSScriptRoot "data_permissions.ps1")
#   Protect-LearnLiteFolder "C:\path\to\folder"
#
# Why: the database (learner accounts, e-mail addresses, progress, the admin
# audit log), uploaded files, backups, keys and the server log otherwise
# inherit the permissions of the folder they are in. backend\data inherits
# from the project folder, where every local account may read
# (BUILTIN\Users) and even change (Authenticated Users) files;
# %LOCALAPPDATA% can also grant read access to other local groups.
#
# Only permissions change; no file is moved or deleted. Inherited entries
# are removed from the folder and replaced by three explicit ones that its
# files and subfolders inherit. Entries a file already has of its own (for
# example on audit_hmac.key or firebase-admin.json) are kept.
#
# To undo for one folder: icacls "<folder>" /reset /T

function Protect-LearnLiteFolder {
    param([Parameter(Mandatory = $true)][string]$Path)
    # A full Windows path: icacls reads "/tmp/x" as an option.
    $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if (-not (Test-Path $Path)) {
        New-Item -ItemType Directory -Force -Path $Path | Out-Null
    }
    if (-not (Test-Path $Path -PathType Container)) {
        throw "$Path is not a folder."
    }
    # SIDs, not names: they work in every Windows language and cannot be
    # confused with a local account of the same name.
    $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $grants = @("*${me}:(OI)(CI)F", "*S-1-5-18:(OI)(CI)F", "*S-1-5-32-544:(OI)(CI)F")
    $output = & icacls $Path /inheritance:r /grant:r @grants /Q 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Could not restrict access to ${Path}: $output"
    }
    # Explicit entries copied from a parent in the past (not inherited) would
    # survive the line above; remove the broad groups from everything below.
    foreach ($broad in @("*S-1-1-0", "*S-1-5-11", "*S-1-5-32-545")) {
        # Everyone, Authenticated Users, Users
        $null = & icacls $Path /remove:g $broad /T /C /Q 2>&1
    }
}

function Test-LearnLiteFolderPrivate {
    # True when only this user, SYSTEM and Administrators have access entries
    # on the folder.
    param([Parameter(Mandatory = $true)][string]$Path)
    $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if (-not (Test-Path $Path -PathType Container)) { return $false }
    $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $allowed = @($me, "S-1-5-18", "S-1-5-32-544")
    $acl = Get-Acl -Path $Path
    foreach ($rule in $acl.Access) {
        $sid = $rule.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value
        if ($allowed -notcontains $sid) { return $false }
    }
    return $true
}
