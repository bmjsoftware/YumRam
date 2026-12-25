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
function Test-YumOwnExeMissing {
    # 5.29.3 (D-048, D-065): $true when YUMRAM.exe is gone from YUMRAM's own folder. The YUMRAM that is open doesn't need it
    # (it runs through Windows PowerShell), but its icons do: once closed, it can't be opened from them. $false also when
    # there is no answer: the folder can't be reached, or it is a copy of the source code, which has no YUMRAM.exe.
    param([string]$Root=(Get-YumInstallRoot))
    try{
        if(-not $Root -or [IO.File]::Exists((Join-Path $Root 'YUMRAM.exe'))){ return $false }
        return ([IO.File]::Exists((Join-Path $Root 'App\YUMRAM.ps1')) -and -not [IO.File]::Exists((Join-Path $Root 'Launcher\YumramLauncher.cs')))
    }catch{ return $false }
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

# 5.29.0: here (not in Elevation.ps1) so every part of YUMRAM that changes a setting can use it - the Startup page's
# background work loads only Logging, Native and Startup.
function Test-YumAccessDenied {
    # $true when Windows itself said no: access denied (also from the Task Scheduler, CIM or a Win32 call) or the
    # administrator prompt was cancelled. Looks through inner exceptions.
    param($Exception)
    $e=$Exception
    for($i=0; $null -ne $e -and $i -lt 8; $i++){
        if($e -is [UnauthorizedAccessException] -or $e -is [Security.SecurityException]){ return $true }
        if([int]$e.HResult -eq -2147024891){ return $true }   # 0x80070005 E_ACCESSDENIED
        if($e -is [ComponentModel.Win32Exception] -and @(5,1223) -contains [int]$e.NativeErrorCode){ return $true }   # access denied, prompt cancelled
        if($e.GetType().FullName -eq 'Microsoft.Management.Infrastructure.CimException'){ try{ if([string]$e.NativeErrorCode -eq 'AccessDenied'){ return $true } }catch{} }
        $e=$e.InnerException
    }
    return $false
}

function Get-YumChangeFailedText {
    # 5.29.0 (QA M3f, CEO): the reason shown when a setting could not be changed. "Windows refused" only when Windows
    # really said no; anything else (an entry removed meanwhile, unreadable data) says it could not be changed, and why.
    param($Exception)
    $m=''; try{ $m=[string]$Exception.Message }catch{}
    return ('{0}: {1}' -f $(if(Test-YumAccessDenied -Exception $Exception){'Windows refused the change'}else{'Could not change it'}),$m)
}