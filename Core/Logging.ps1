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
        Set-YumStartLogMark 'log wait'   # 5.29.3 (D-190): logging only - where this thread is with the log itself
        [System.Threading.Monitor]::Enter($script:Yum.LogLock)
        try {
            Set-YumStartLogMark 'log write'
            # 5.15 review: the log had no size limit. Every 200 lines (per thread) check it; above 5 MB keep one
            # older copy (YUMRAM.old.log) and start a fresh file - at most ~10 MB on disk.
            $script:YumLogWrites = [int]$script:YumLogWrites + 1
            if (($script:YumLogWrites % 200) -eq 1) {
                try { $fi = New-Object IO.FileInfo $path; if ($fi.Exists -and $fi.Length -gt 5MB) { $old = [IO.Path]::ChangeExtension($path, '.old.log'); if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force }; Move-Item -LiteralPath $path -Destination $old -Force } } catch { }
            }
            Add-Content -LiteralPath $path -Value $line -Encoding UTF8
        } finally { [System.Threading.Monitor]::Exit($script:Yum.LogLock); Set-YumStartLogMark 'log done' }
    } catch { }
}

function Set-YumStartLogMark {
    # 5.29.3 (D-190): LOGGING ONLY. The second half of a thread's step file (Write-YumStartStep): is this thread waiting
    # for the log, writing it, or done. Says nothing until that thread has named its first step, and nothing after the
    # two minutes. Never waits for anything.
    param([string]$Text)
    try {
        $who = $null; try { $who = $script:YumStartStepWho } catch { }
        if (-not $who) { return }
        $fs = $script:YumStartStepFiles[$who]
        if ($fs -isnot [IO.Stream]) { return }
        $bytes = [Text.Encoding]::ASCII.GetBytes(('{0} {1}' -f (Get-Date -Format 'HH:mm:ss.fff'), $Text).PadRight(32).Substring(0, 32))
        $fs.Position = 96; $fs.Write($bytes, 0, $bytes.Length); $fs.Flush()
    } catch { }
}

function Write-YumStartStep {
    # 5.29.3 (open problems 3 and 31, D-190): LOGGING ONLY. For the first two minutes after YUMRAM started, the window
    # and the background worker say which step they are at: (1) in a small file each of its own, one line that is
    # written over every time and WITHOUT the log's lock, so a start that goes silent still says where it stood; the
    # file stays open for those two minutes (others can read it), so nothing is opened and closed per step; (2) as a
    # log line (not with -Quiet). A step's line means the step before it is over. The step names are fixed words from
    # the code: no command line, no file, folder or account name ever goes in. The file's second half says where that
    # thread is with the log itself (Set-YumStartLogMark), because every thread's log line goes through one lock.
    param([Parameter(Mandatory)][ValidateSet('window','worker')][string]$Who,[Parameter(Mandatory)][string]$Step,[ValidateSet('before','after')][string]$When='before',[switch]$Quiet,[double]$Age=-1)
    try {
        if ($null -eq $script:Yum -or $null -eq $script:Yum.Config) { return }
        if (-not [bool]$script:Yum.Config.Logging) { return }
        $open = $null; try { $open = $script:YumStartStepFiles } catch { }
        if ($null -eq $open) { $open = @{}; $script:YumStartStepFiles = $open }
        if ($Age -lt 0) { $Age = ([datetime]::Now - [Diagnostics.Process]::GetCurrentProcess().StartTime).TotalSeconds }
        if ($Age -gt 120 -or [bool]$script:Yum['StartStepsOver']) {
            $script:Yum['StartStepsOver'] = $true
            foreach ($k in @($open.Keys)) { try { if ($open[$k] -is [IO.Stream]) { $open[$k].Dispose() } } catch { }; $open.Remove($k) }
            return
        }
        $clean = ($Step -replace '[^A-Za-z0-9 ]', '')
        $script:YumStartStepWho = $Who   # this thread's own file, also for Set-YumStartLogMark
        try {
            if (-not $open.ContainsKey($Who)) {
                $open[$Who] = $false   # tried once; stays $false when there is no log folder, a link is in the way, or the file can't be opened
                $log = Get-YumLogPath
                if (-not [string]::IsNullOrWhiteSpace($log)) {
                    $file = Join-Path (Split-Path -Parent $log) ('start-step-{0}.txt' -f $Who)
                    $link = $false; try { $link = (([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint) -ne 0) } catch { }   # a link to another file is not ours
                    if (-not $link) { $open[$Who] = New-Object IO.FileStream($file, [IO.FileMode]::Create, [IO.FileAccess]::Write, ([IO.FileShare]'ReadWrite, Delete')) }
                }
            }
            $fs = $open[$Who]
            if ($fs -is [IO.Stream]) {
                $bytes = [Text.Encoding]::ASCII.GetBytes(('{0} {1} {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $When, $clean).PadRight(96).Substring(0, 96))
                $fs.Position = 0; $fs.Write($bytes, 0, $bytes.Length); $fs.Flush()
            }
        } catch { }
        if (-not $Quiet) { Write-YumLog ('Start step ({0}): {1} {2}.' -f $Who, $When, $clean) }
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