# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
$script:YumLogWrites = 0   # 5.15: line counter for log rotation (must exist: the app runs in strict mode)
function Get-YumInstallRoot {
    # 5.28.4 (GitHub #16): the user's own YUMRAM folder (YUMRAM.exe, shortcuts, updates). The same as the program
    # folder, except when the no-prompt start runs the admin-only copy of the program files.
    $r=''; try{ $r=[string]$script:Yum['InstallRoot'] }catch{}
    if(-not $r){ try{ $r=[string]$script:Yum.Root }catch{} }
    return $r
}
function Get-YumLogPath {
    try {
        if ($null -eq $script:Yum) { return $null }
        $fileName = [string]$script:Yum.Config.LogFileName
        if ([string]::IsNullOrWhiteSpace($fileName)) { $fileName = 'YUMRAM.log' }
        if ([IO.Path]::IsPathRooted($fileName)) { return $fileName }
        return (Join-Path $script:Yum.ConfigDirectory $fileName)
    } catch { return $null }
}

function Write-YumLog {
    param([Parameter(Mandatory)][string]$Message)
    try {
        if ($null -eq $script:Yum -or $null -eq $script:Yum.Config) { return }
        if (-not [bool]$script:Yum.Config.Logging) { return }
        $path = Get-YumLogPath
        if ([string]::IsNullOrWhiteSpace($path)) { return }
        $folder = Split-Path -Parent $path
        if ($folder -and -not (Test-Path -LiteralPath $folder)) {
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
        }
        $line = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $Message
        [System.Threading.Monitor]::Enter($script:Yum.LogLock)
        try {
            # 5.15 review: the log had no size limit. Every 200 lines (per thread) check it; above 5 MB keep one
            # older copy (YUMRAM.old.log) and start a fresh file - at most ~10 MB on disk.
            $script:YumLogWrites = [int]$script:YumLogWrites + 1
            if (($script:YumLogWrites % 200) -eq 1) {
                try { $fi = New-Object IO.FileInfo $path; if ($fi.Exists -and $fi.Length -gt 5MB) { $old = [IO.Path]::ChangeExtension($path, '.old.log'); if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force }; Move-Item -LiteralPath $path -Destination $old -Force } } catch { }
            }
            Add-Content -LiteralPath $path -Value $line -Encoding UTF8
        } finally { [System.Threading.Monitor]::Exit($script:Yum.LogLock) }
    } catch { }
}

function Write-YumLogException {
    param([string]$Context,[System.Exception]$Exception)
    $message = if ($Exception) { $Exception.Message } else { 'Unknown error' }
    Write-YumLog ("{0}: {1}" -f $Context,$message)
}
