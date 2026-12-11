#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.5: starting YUMRAM while it runs (hidden in the tray) brings its window back - before any administrator prompt.
#  1. No YUMRAM running: Send-YumShowToRunning says so and nothing is signalled.
#  2. A YUMRAM running in another process (it owns the single-instance mutex and the show signal): the new start
#     signals it and stops.
#  3. The show signal grants the user's own account Modify, so a normal start can reach the administrator YUMRAM.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }

# Only when no real YUMRAM is running (never touch the user's own instance).
$real=$false; try{ $m=[System.Threading.Mutex]::OpenExisting('Local\YUMRAM-V5-SingleInstance'); $m.Dispose(); $real=$true }catch{ }
if($real){ Write-Host 'ShowRunningTest skipped: YUMRAM is running on this PC.'; return }

# 1. Nothing running.
Assert-That (-not (Send-YumShowToRunning)) 'With no YUMRAM running, a start goes on.'

# 2. A "running YUMRAM" in another process: owns the mutex, makes the signal with New-YumShowSignal, waits for it.
$flag=Join-Path $env:TEMP ('yum-show-'+[guid]::NewGuid().ToString('N')+'.txt')
$child=@"
`$ErrorActionPreference='Stop'
. '$repoRoot\App\Bootstrap.ps1'; Initialize-YumConfig; `$script:Yum.Config.Logging=`$false
`$mx=New-Object System.Threading.Mutex(`$true,'Local\YUMRAM-V5-SingleInstance')
`$ev=New-YumShowSignal
'ready' | Set-Content '$flag'
if(`$ev.WaitOne(20000)){ 'shown' | Set-Content '$flag' } else { 'timeout' | Set-Content '$flag' }
`$mx.ReleaseMutex(); `$mx.Dispose(); `$ev.Dispose()
"@
$cf=Join-Path $env:TEMP ('yum-show-child-'+[guid]::NewGuid().ToString('N')+'.ps1'); [IO.File]::WriteAllText($cf,$child,(New-Object Text.UTF8Encoding($true)))
$p=Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',$cf -WindowStyle Hidden -PassThru
try{
    $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 30 -and -not ((Test-Path $flag) -and (Get-Content $flag) -eq 'ready')){ Start-Sleep -Milliseconds 200 }
    Assert-That ((Get-Content $flag) -eq 'ready') 'The stand-in YUMRAM started.'
    # 3. Permissions: the signal lets this account modify it.
    $r=[System.Security.AccessControl.EventWaitHandleRights]
    $ev=[System.Threading.EventWaitHandle]::OpenExisting('Local\YUMRAM-V5-ShowWindow',($r::Synchronize -bor $r::ReadPermissions))
    $me=[System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $rule=@($ev.GetAccessControl().GetAccessRules($true,$false,[System.Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference -eq $me -and ($_.EventWaitHandleRights -band [System.Security.AccessControl.EventWaitHandleRights]::Modify) })
    $ev.Dispose()
    Assert-That ($rule.Count -ge 1) 'The show signal lets your own account signal it (a normal start can reach the administrator YUMRAM).'
    Assert-That (Send-YumShowToRunning) 'A running YUMRAM is found.'
    $p.WaitForExit(15000) | Out-Null
    Assert-That ((Get-Content $flag) -eq 'shown') ('The running YUMRAM was asked to show its window (got {0}).' -f (Get-Content $flag))
}finally{
    try{ if(-not $p.HasExited){ $p.Kill() } }catch{}
    Remove-Item -LiteralPath $flag,$cf -Force -ErrorAction SilentlyContinue
}
Write-Host 'ShowRunningTest passed.'
