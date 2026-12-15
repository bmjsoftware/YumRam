#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.0 (QA, 2026-12-14): the "Start without asking" setup said "Windows refused to set it up" for any failure, also for
# YUMRAM's own (an admin-only copy that did not match), and the start-up repair logged "repaired" also when it failed.
# Runs as a normal user: the administrator steps are stood in for; nothing is installed and no task is touched.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path $env:TEMP ('yum-elevwords-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
$script:RealRuntime=${function:New-YumRamRuntime}; function New-YumRamRuntime { $r=& $script:RealRuntime; $r.ConfigDirectory=$tmp; return $r }
Initialize-YumConfig; $script:Yum.Config.Logging=$false

# ---------- Test-YumAccessDenied: only Windows saying no
$denied=@(
    (New-Object UnauthorizedAccessException 'Access to the path is denied.'),
    (New-Object Security.SecurityException 'Requested registry access is not allowed.'),
    (New-Object ComponentModel.Win32Exception 5),
    (New-Object ComponentModel.Win32Exception 1223),
    (New-Object Runtime.InteropServices.COMException 'Access is denied.',-2147024891),
    (New-Object Exception 'Register-ScheduledTask failed.',(New-Object UnauthorizedAccessException 'Access is denied.'))
)
foreach($e in $denied){ Assert-That (Test-YumAccessDenied -Exception $e) ('A denial counts: {0} ({1}).' -f $e.GetType().Name,$e.Message) }
$own=@(
    (New-Object Exception 'The admin-only copy did not get the same program files (ui\themes.ps1 differs).'),
    (New-Object Exception 'the new task did not check out (the YUMRAM task runs another program)'),
    (New-Object IO.IOException 'The process cannot access the file because it is being used by another process.'),
    (New-Object ComponentModel.Win32Exception 2),
    $null
)
foreach($e in $own){ Assert-That (-not (Test-YumAccessDenied -Exception $e)) ('Not a denial: {0}.' -f $(if($e){$e.Message}else{'nothing'})) }

# ---------- Install-YumElevatedTask: the message the Settings page shows
$script:Orig=@{}; foreach($n in 'Test-YumIsElevated','Install-YumProtectedCopy','Get-YumElevationMode','Test-YumRunningProtected','Get-YumNoPromptProblem','Install-YumElevatedTask','Write-YumLog'){ $script:Orig[$n]=(Get-Item "Function:\$n").ScriptBlock }
try{
    function Test-YumIsElevated { return $true }
    $script:Throw=$null
    function Install-YumProtectedCopy { throw $script:Throw }
    $script:Throw=New-Object Exception 'The admin-only copy did not get the same program files (ui\themes.ps1 differs).'
    $r=Install-YumElevatedTask
    Assert-That (-not $r.Success) 'A copy that did not match fails the setup.'
    Assert-That ($r.Message -ceq 'Could not set it up: The admin-only copy did not get the same program files (ui\themes.ps1 differs).') ('YUMRAM''s own failure is not blamed on Windows ({0}).' -f $r.Message)
    $script:Throw=New-Object UnauthorizedAccessException 'Access to the path is denied.'
    $r=Install-YumElevatedTask
    Assert-That ($r.Message -ceq 'Windows refused to set it up: Access to the path is denied.') ('A real denial still says Windows refused ({0}).' -f $r.Message)
    $script:Throw=New-Object ComponentModel.Win32Exception 1223
    Assert-That ((Install-YumElevatedTask).Message -like 'Windows refused to set it up: *') 'A cancelled prompt counts as Windows refusing.'
    function Test-YumIsElevated { return $false }
    Assert-That ((Install-YumElevatedTask).Message -like 'This needs administrator once to set up.*') 'Without administrator the message is unchanged.'

    # ---------- Invoke-YumElevationUpkeep: the log line
    function Test-YumIsElevated { return $true }
    function Get-YumElevationMode { return 'NoPrompt' }
    function Test-YumRunningProtected { return $false }
    function Get-YumNoPromptProblem { return 'the admin-only copy is version 5.28.9, your YUMRAM is 5.29.0' }
    $script:Logged=New-Object System.Collections.Generic.List[string]
    function Write-YumLog { param($Message) $script:Logged.Add([string]$Message) }
    $script:Result=[pscustomobject]@{Success=$false;Message='Could not set it up: The admin-only copy did not get the same program files (core\a.ps1 is missing).'}
    function Install-YumElevatedTask { param([switch]$AtLogon) return $script:Result }
    Invoke-YumElevationUpkeep
    Assert-That ($script:Logged.Count -eq 1 -and $script:Logged[0] -clike 'No-prompt start could not be repaired (the admin-only copy is version 5.28.9, your YUMRAM is 5.29.0): Could not set it up: *') ('A failed repair is logged as failed ({0}).' -f ($script:Logged -join ' | '))
    $script:Logged.Clear(); $script:Result=[pscustomobject]@{Success=$true;Message='Set up: YUMRAM starts as administrator without asking.'}
    Invoke-YumElevationUpkeep
    Assert-That ($script:Logged.Count -eq 1 -and $script:Logged[0] -clike 'No-prompt start repaired (the admin-only copy is version 5.28.9*): Set up: *') ('A repair that worked is logged as repaired ({0}).' -f ($script:Logged -join ' | '))
}finally{
    foreach($n in @($script:Orig.Keys)){ Set-Item "Function:\$n" $script:Orig[$n] }
}
"ElevationWordingTest passed: Windows is named only when it refused, and a failed repair is logged as failed."
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
