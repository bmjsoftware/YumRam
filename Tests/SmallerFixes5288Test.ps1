#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (CEO group 6, the "Smaller" list in Docs/TODO.md): small bugs found in the code audit, one check each.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$n=0; function Pass { $script:n++ }

# --- 1. The programs CPU care holds back are read under the table's lock. The worker thread adds and removes them every
# second; the window and Free RAM read them from other threads ("Collection was modified" before).
$h=[hashtable]::Synchronized(@{}); $st=[hashtable]::Synchronized(@{Restrained=$h})
$stop=[hashtable]::Synchronized(@{Stop=$false;Writes=0})
$ps=[powershell]::Create()
[void]$ps.AddScript({ param($h,$stop) $i=0; while(-not $stop.Stop){ $i++; $h[$i % 50]=@{Id=$i;Name='x';LastPercent=1.0}; [void]$h.Remove(($i+25) % 50); $stop.Writes++ } }).AddArgument($h).AddArgument($stop)
$async=$ps.BeginInvoke()
try{
    $sw=[Diagnostics.Stopwatch]::StartNew(); while($stop.Writes -lt 1000 -and $sw.Elapsed.TotalSeconds -lt 10){ Start-Sleep -Milliseconds 10 }
    $errs=0; $reads=0; $sw.Restart()
    while($sw.Elapsed.TotalSeconds -lt 2){ try{ $c=@(Get-YumCpuBalanceHeld -State $st); foreach($r in $c){ $null=$r.LastPercent }; $reads++ }catch{ $errs++ } }
    $oldErrs=0; $sw.Restart()
    while($sw.Elapsed.TotalSeconds -lt 1){ try{ $null=@($h.Values) }catch{ $oldErrs++ } }
}finally{ $stop.Stop=$true; try{ [void]$ps.EndInvoke($async) }catch{}; $ps.Dispose() }
Assert-That ($errs -eq 0 -and $reads -gt 100) ("Reading while the worker writes never fails ({0} reads, {1} failed; the old unlocked read failed {2} times in 1 s)." -f $reads,$errs,$oldErrs); Pass
Assert-That (@(Get-YumCpuBalanceHeld -State ([hashtable]::Synchronized(@{}))).Count -eq 0) 'No list yet: nothing held.'; Pass
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')); $cb=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\CpuBalance.ps1')); $cl=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Cleanup.ps1'))
Assert-That ($mw -notmatch 'Restrained\.Values' -and $cl -notmatch '@\(\$cb\.Restrained\.Values\)' -and $cb -match '\$held=@\(Get-YumCpuBalanceHeld -State \$st\)') 'The window, the CPU care summary and Free RAM use the locked copy.'; Pass

# --- 2. Turning the file guard off (or its 5-minute watchdog) never waits for a stuck batch. Here a batch is stuck in a
# 4-second .NET wait, which Ps.Stop() cannot break into: the old code held the Guard worker for the whole wait.
$rs=[runspacefactory]::CreateRunspace(); $rs.Open()
$jp=[powershell]::Create(); $jp.Runspace=$rs; [void]$jp.AddScript({ [Threading.Thread]::Sleep(4000); 'done' })
$script:Yum['FileGuard']=@{Watch=$null;Runspace=$rs;Job=@{Ps=$jp;Handle=$jp.BeginInvoke();Started=[datetime]::UtcNow}}
Start-Sleep -Milliseconds 300
$sw=[Diagnostics.Stopwatch]::StartNew(); Stop-YumFileGuard; $took=$sw.ElapsedMilliseconds
Assert-That ($took -lt 1000 -and $null -eq $script:Yum['FileGuard'].Job -and $null -eq $script:Yum['FileGuard'].Runspace) ("Stopping returns at once ({0} ms) and the next batch gets a fresh runspace." -f $took); Pass
Assert-That ((Clear-YumFileGuardAbandoned) -eq 1 -and @(Get-YumFileGuardAbandoned)[0].Runspace -eq $rs) 'The stuck batch is kept aside while it still runs.'; Pass
$sw.Restart(); while((Clear-YumFileGuardAbandoned) -gt 0 -and $sw.Elapsed.TotalSeconds -lt 15){ Start-Sleep -Milliseconds 200 }
Assert-That ((Clear-YumFileGuardAbandoned) -eq 0 -and $rs.RunspaceStateInfo.State -eq 'Closed') ('Once it stops, a later tick frees it (runspace {0}).' -f $rs.RunspaceStateInfo.State); Pass
$script:Yum['FileGuard']=$null
"SmallerFixes5288Test passed ($n checks; unlocked read failed $oldErrs times while the worker wrote)."
