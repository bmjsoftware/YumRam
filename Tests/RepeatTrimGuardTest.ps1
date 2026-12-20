#requires -Version 5.1
<#
5.29.2 (#119): automatic care no longer trims the same programs again and again.

What was wrong: with a goal the PC could not hold, automatic care emptied the same programs every minute. They grew
straight back, and a new clean started every few seconds, for hours.

This test checks, with stand-ins for Windows (nothing is trimmed, no program is started):
  1. a trim is judged about 30 s later; a program that took half or more back is left alone for 15, then 60, then
     240 minutes; one that stayed out is free to be trimmed again; nothing is trimmed twice before it is judged;
  2. a program that is working right now gives only what a small gap needs, and its whole working set for a big one;
  3. one automatic pass obeys both rules, with and without a game running, and a pass the person asked for still
     trims everything;
  4. after three cleans in a row that missed the goal without getting further, automatic care waits 5, 15, then
     60 minutes; reaching the goal, a new goal, or memory getting shorter ends the wait; short memory never waits;
     a clean that never ran (CPU safety limit) is not a miss, and the log says when nothing more could be freed.
#>
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
function Assert-That { param([bool]$Condition,[string]$Message) if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path $env:TEMP ('yumram-repeat-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
try {
    $script:Yum.ConfigDirectory=$tmp
    $script:Yum.Config.Mode='Balanced'
    $script:Yum.Config.MinimumAvailableGB=4.0
    $script:Yum.Config.EnableOptionalBackgroundCleanup=$false
    $script:Lines=New-Object System.Collections.Generic.List[string]
    function Write-YumLog { param([string]$Message) $script:Lines.Add($Message) }

    # ---- 1. The judgement -------------------------------------------------------------------------------------
    $t0=[datetime]'2026-01-01T12:00:00'
    $script:Sizes=@{}
    $sizeOf={ param($Id,$Ticks) if($script:Sizes.ContainsKey([int]$Id)){ [int64]$script:Sizes[[int]$Id] }else{ [int64]-1 } }

    $script:Yum['TrimWatch']=$null
    Add-YumTrimWatch -ProcessId 100 -StartTicks 5 -Name 'busy' -BeforeBytes 300MB -AfterBytes 20MB -Now $t0
    Assert-That (Test-YumTrimWatchBlocked -ProcessId 100 -StartTicks 5 -Now $t0.AddSeconds(1)) 'A program is not trimmed again before its last trim is judged.'
    $script:Sizes[100]=290MB
    Assert-That ((Update-YumTrimWatch -Now $t0.AddSeconds(10) -WorkingSetOf $sizeOf) -eq 0) 'Ten seconds after the trim is too early to judge.'
    Assert-That (Test-YumTrimWatchBlocked -ProcessId 100 -StartTicks 5 -Now $t0.AddSeconds(10)) 'Still waiting for the judgement at 10 s.'
    Assert-That ((Update-YumTrimWatch -Now $t0.AddSeconds(31) -WorkingSetOf $sizeOf) -eq 1) 'The trim is judged at the first look after 30 s.'
    Assert-That (Test-YumTrimWatchBlocked -ProcessId 100 -StartTicks 5 -Now $t0.AddMinutes(14)) 'A program that grew straight back is left alone for 15 minutes.'
    Assert-That (-not (Test-YumTrimWatchBlocked -ProcessId 100 -StartTicks 5 -Now $t0.AddMinutes(16))) 'After 15 minutes it may be tried once more.'
    Assert-That (@($script:Lines | Where-Object { $_ -match '^Left alone: busy PID 100 took back 270 of the 280 MB that were freed; no automatic trim of it for 15 min\.$' }).Count -eq 1) ("The log says why it is left alone. Lines: {0}" -f ($script:Lines -join ' | '))

    # The second and third poor result in a row: 60 minutes, then 4 hours, and it stays at 4 hours.
    $at=$t0.AddMinutes(16)
    foreach($minutes in 60,240,240){
        Add-YumTrimWatch -ProcessId 100 -StartTicks 5 -Name 'busy' -BeforeBytes 300MB -AfterBytes 20MB -Now $at
        [void](Update-YumTrimWatch -Now $at.AddSeconds(31) -WorkingSetOf $sizeOf)
        Assert-That (Test-YumTrimWatchBlocked -ProcessId 100 -StartTicks 5 -Now $at.AddMinutes($minutes-1)) ("Left alone for {0} minutes after the next poor result." -f $minutes)
        Assert-That (-not (Test-YumTrimWatchBlocked -ProcessId 100 -StartTicks 5 -Now $at.AddMinutes($minutes+1))) ("Free again after {0} minutes." -f $minutes)
        $at=$at.AddMinutes($minutes+1)
    }

    # A good result: most of it stayed out. Nothing is kept, and an earlier poor result is forgotten.
    $script:Sizes[100]=60MB
    Add-YumTrimWatch -ProcessId 100 -StartTicks 5 -Name 'busy' -BeforeBytes 300MB -AfterBytes 20MB -Now $at
    Assert-That ((Update-YumTrimWatch -Now $at.AddSeconds(31) -WorkingSetOf $sizeOf) -eq 1) 'A trim that held is judged too.'
    Assert-That (-not (Test-YumTrimWatchBlocked -ProcessId 100 -StartTicks 5 -Now $at.AddSeconds(32))) 'A program whose memory stayed out may be trimmed again.'
    Assert-That ((Get-YumTrimWatch).Count -eq 0) 'Nothing is kept about a program after a good result.'
    $script:Sizes[100]=290MB
    Add-YumTrimWatch -ProcessId 100 -StartTicks 5 -Name 'busy' -BeforeBytes 300MB -AfterBytes 20MB -Now $at.AddMinutes(5)
    [void](Update-YumTrimWatch -Now $at.AddMinutes(5).AddSeconds(31) -WorkingSetOf $sizeOf)
    Assert-That (-not (Test-YumTrimWatchBlocked -ProcessId 100 -StartTicks 5 -Now $at.AddMinutes(22))) 'After a good result the next poor one counts as the first again (15 minutes, not 60).'

    # Exactly half back is poor; just under half is good.
    $script:Yum['TrimWatch']=$null
    $script:Sizes[201]=200MB; $script:Sizes[202]=199MB
    Add-YumTrimWatch -ProcessId 201 -StartTicks 1 -Name 'half' -BeforeBytes 300MB -AfterBytes 100MB -Now $t0
    Add-YumTrimWatch -ProcessId 202 -StartTicks 1 -Name 'less' -BeforeBytes 300MB -AfterBytes 100MB -Now $t0
    [void](Update-YumTrimWatch -Now $t0.AddSeconds(40) -WorkingSetOf $sizeOf)
    Assert-That (Test-YumTrimWatchBlocked -ProcessId 201 -StartTicks 1 -Now $t0.AddSeconds(41)) 'Half of it back counts as grown back.'
    Assert-That (-not (Test-YumTrimWatchBlocked -ProcessId 202 -StartTicks 1 -Now $t0.AddSeconds(41))) 'Less than half back does not.'

    # A program that closed, a process number that went to another program, a look that came far too late, and a
    # trim too small to judge: none of them leaves anything blocked.
    $script:Yum['TrimWatch']=$null
    Add-YumTrimWatch -ProcessId 301 -StartTicks 1 -Name 'closed' -BeforeBytes 300MB -AfterBytes 20MB -Now $t0
    Add-YumTrimWatch -ProcessId 302 -StartTicks 1 -Name 'reused' -BeforeBytes 300MB -AfterBytes 20MB -Now $t0
    Add-YumTrimWatch -ProcessId 303 -StartTicks 1 -Name 'small' -BeforeBytes 110MB -AfterBytes 100MB -Now $t0
    $script:Sizes[303]=110MB
    Assert-That (-not (Test-YumTrimWatchBlocked -ProcessId 302 -StartTicks 9 -Now $t0.AddSeconds(1))) 'Another program with the same number is not held back.'
    Assert-That ((Update-YumTrimWatch -Now $t0.AddSeconds(31) -WorkingSetOf $sizeOf) -eq 0) 'A closed program and a tiny trim are not judged.'
    Assert-That ((Get-YumTrimWatch).Count -eq 0) 'Nothing is kept about them.'
    Add-YumTrimWatch -ProcessId 304 -StartTicks 1 -Name 'late' -BeforeBytes 300MB -AfterBytes 20MB -Now $t0
    $script:Sizes[304]=300MB
    Assert-That ((Update-YumTrimWatch -Now $t0.AddMinutes(30) -WorkingSetOf $sizeOf) -eq 0) 'A look half an hour later says nothing about "straight back".'
    Assert-That (-not (Test-YumTrimWatchBlocked -ProcessId 304 -StartTicks 1 -Now $t0.AddMinutes(30))) 'So the program is not held back.'

    # ---- 2. A program that is working right now ------------------------------------------------------------------
    Assert-That ((Get-YumInUseTrimMB -WorkingSetMB 800 -Cpu 0.2 -GapMB 100) -eq 0) 'An idle program is not affected.'
    Assert-That ((Get-YumInUseTrimMB -WorkingSetMB 800 -Cpu 5.0 -GapMB 100 -Retention 0.5) -eq 328) 'A working program gives what a 100 MB gap needs (100/0.5 + 128 = 328 MB), not all 800.'
    Assert-That ((Get-YumInUseTrimMB -WorkingSetMB 300 -Cpu 5.0 -GapMB 1024 -Retention 0.4) -eq 0) 'For a big gap its whole working set is wanted, as before.'
    Assert-That ((Get-YumInUseTrimMB -WorkingSetMB 800 -Cpu 5.0 -GapMB 0) -eq 0) 'No gap, nothing to take.'

    # ---- 3. One automatic pass --------------------------------------------------------------------------------
    $script:Avail=3.7
    function Get-YumMemoryTelemetry { [pscustomobject]@{TotalBytes=[uint64]16GB;AvailableBytes=[uint64]($script:Avail*1GB);UsedBytes=[uint64]((16.0-$script:Avail)*1GB);TotalGB=16.0;UsedGB=(16.0-$script:Avail);AvailableGB=$script:Avail;UsedPercent=(100.0*(16.0-$script:Avail)/16.0)} }
    function Set-TestMemory([double]$AvailableGB,[int]$GamePid=0){ $script:Avail=$AvailableGB; Update-YumSnapshot -Changes @{Memory=(Get-YumMemoryTelemetry);CPU=5.0;GPU3D=0.0;ForegroundProcessId=0;Game=[pscustomobject]@{ProcessId=$GamePid;ProcessName=$(if($GamePid -gt 0){'testgame'}else{$null});Detected=($GamePid -gt 0)}} -CoreTelemetry }
    function New-FakeCandidate([int]$Id,[string]$Name,[int64]$WorkingSet,[double]$Score,[double]$Cpu){
        [pscustomobject]@{Process=[pscustomobject]@{Id=$Id;ProcessName=$Name};PID=$Id;WorkingSet=$WorkingSet;CPU=$Cpu;Score=$Score;Optional=$false;Classification='Apps';Risk='Candidate';Recommendation='Candidate under memory pressure'}
    }
    $script:Candidates={ @((New-FakeCandidate 9001 'busy' 300MB 80 0.2),(New-FakeCandidate 9002 'idle' 300MB 70 0.2)) }
    function Get-YumCandidateProcesses { param($ForegroundPid,$GamePid,$Mode) & $script:Candidates }
    $script:Emptied=New-Object System.Collections.Generic.List[int]
    $script:Reduced=New-Object System.Collections.Generic.List[object]
    function Invoke-YumEmptyWorkingSet { param($Process) $script:Emptied.Add([int]$Process.Id); [pscustomobject]@{Success=$true;Before=300MB;After=20MB;Reduced=280MB;Win32Error=0;Reason='fake'} }
    function Invoke-YumReduceWorkingSet { param($Process,[int64]$ReduceBytes) $script:Reduced.Add([pscustomobject]@{Id=[int]$Process.Id;Bytes=$ReduceBytes}); [pscustomobject]@{Success=$true;Before=2000MB;After=(2000MB-$ReduceBytes);Reduced=$ReduceBytes;Win32Error=0;Reason='fake'} }
    function Get-Count([int]$Id){ @($script:Emptied | Where-Object { $_ -eq $Id }).Count }

    $script:Yum['TrimWatch']=$null; $script:Yum.ProcessCleanupTimes.Clear()
    Set-TestMemory 3.7
    $pass=Invoke-YumCleanupCore -Force -FollowUp
    Assert-That ([bool]$pass.Success -and (Get-Count 9001) -eq 1 -and (Get-Count 9002) -eq 1) ("The first pass trims both programs (result: {0})." -f $pass.Reason)

    # The 60 s wait per program is over, but neither trim has been judged: nothing is trimmed again.
    $script:Yum.ProcessCleanupTimes.Clear()
    $pass=Invoke-YumCleanupCore -Force -FollowUp
    Assert-That ([bool]$pass.Success -and $script:Emptied.Count -eq 2) 'A pass before the judgement trims nothing again.'

    # The next look: "busy" has its memory back, "idle" stayed small.
    $script:Sizes[9001]=300MB; $script:Sizes[9002]=20MB
    Assert-That ((Update-YumTrimWatch -Now (Get-Date).AddSeconds(31) -WorkingSetOf $sizeOf) -eq 2) 'Both trims are judged at the next look.'
    $script:Yum.ProcessCleanupTimes.Clear()
    $pass=Invoke-YumCleanupCore -Force -FollowUp
    Assert-That ([bool]$pass.Success -and (Get-Count 9001) -eq 1) 'The program that grew straight back is not trimmed again.'
    Assert-That ((Get-Count 9002) -eq 2) 'The program whose memory stayed out is still trimmed when memory is short.'

    # A pass the person asked for is not held back by the rule.
    $script:Yum.ProcessCleanupTimes.Clear()
    $pass=Invoke-YumCleanupCore -Force
    Assert-That ([bool]$pass.Success -and (Get-Count 9001) -eq 2) 'A clean the person asked for still trims every program.'

    # The same while a game runs (the in-game top-up goes through this pass too): one trim, the judgement, no second trim.
    $script:Yum['TrimWatch']=$null; $script:Yum.ProcessCleanupTimes.Clear(); $script:Emptied.Clear()
    $script:Candidates={ @(New-FakeCandidate 9101 'background' 110MB 80 0.2) }
    Set-TestMemory 3.7 -GamePid 7777
    $pass=Invoke-YumCleanupCore -Force -FollowUp
    Assert-That ([bool]$pass.Success -and (Get-Count 9101) -eq 1) ("With a game running the background program is trimmed once (result: {0})." -f $pass.Reason)
    $script:Sizes[9101]=300MB
    Assert-That ((Update-YumTrimWatch -Now (Get-Date).AddSeconds(31) -WorkingSetOf $sizeOf) -eq 1) 'Its trim is judged at the next look, game or not.'
    $script:Yum.ProcessCleanupTimes.Clear()
    $pass=Invoke-YumCleanupCore -Force -FollowUp
    Assert-That ([bool]$pass.Success -and (Get-Count 9101) -eq 1) 'With a game running, a program that grew straight back is not trimmed again.'
    Set-TestMemory 3.7

    # A working program and a small gap: part of it. The same program and a big gap: all of it.
    $script:Yum['TrimWatch']=$null; $script:Yum.ProcessCleanupTimes.Clear(); $script:Emptied.Clear()
    $script:Candidates={ @(New-FakeCandidate 9003 'working' 2000MB 90 5.0) }
    Set-TestMemory 3.9
    $stopAt=[double](Get-YumPressureDecision -Memory (Get-YumMemoryTelemetry) -Mode 'Balanced').StopTargetGB
    $expectMB=Get-YumInUseTrimMB -WorkingSetMB 2000 -Cpu 5.0 -GapMB (($stopAt-3.9)*1024.0) -Retention (Get-YumRetentionRatio)
    Assert-That ($expectMB -gt 200 -and $expectMB -lt 1900) ("The small gap asks for part of the program ({0} MB of 2,000)." -f $expectMB)
    $pass=Invoke-YumCleanupCore -Force -FollowUp
    Assert-That ([bool]$pass.Success -and $script:Emptied.Count -eq 0 -and $script:Reduced.Count -eq 1) 'A working program is not emptied whole for a small gap.'
    Assert-That ([int64]$script:Reduced[0].Bytes -eq [int64]($expectMB*1MB)) ("It gives what the gap needs ({0} MB asked, {1:N0} MB taken)." -f $expectMB,($script:Reduced[0].Bytes/1MB))
    $script:Yum['TrimWatch']=$null; $script:Yum.ProcessCleanupTimes.Clear(); $script:Reduced.Clear()
    Set-TestMemory 2.5
    $pass=Invoke-YumCleanupCore -Force -FollowUp
    Assert-That ([bool]$pass.Success -and $script:Emptied.Count -eq 1 -and $script:Reduced.Count -eq 0) 'For a big gap the whole working set is still taken.'

    # ---- 4. Stop trying when the goal keeps being missed ---------------------------------------------------------
    # 4a. The rule itself.
    $miss=[pscustomobject]@{Count=0;BestAfterGB=$null;Step=0;PausedAtGB=$null;PausedSince=$null;GoalGB=$null;LastMissAt=$null}
    $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.2 -AfterGB 7.70 -GoalGB 8.0 -Backoff 0 -Now $t0
    Assert-That (-not $w.Paused -and $w.Seconds -eq 0 -and $w.Misses -eq 1) 'The first miss with a real gain: no wait, as before.'
    $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.2 -AfterGB 7.70 -GoalGB 8.0 -Backoff 0 -Now $t0.AddSeconds(10)
    Assert-That (-not $w.Paused -and $w.Seconds -eq 0 -and $w.Misses -eq 2) 'The second miss that got no further: still no wait.'
    $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.2 -AfterGB 7.72 -GoalGB 8.0 -Backoff 0 -Now $t0.AddSeconds(20)
    Assert-That ($w.Paused -and $w.Seconds -eq 300 -and $w.Misses -eq 3 -and $null -ne $miss.PausedSince) 'The third: wait 5 minutes.'
    $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.2 -AfterGB 7.70 -GoalGB 8.0 -Backoff 300 -Now $t0.AddSeconds(330)
    Assert-That ($w.Paused -and $w.Seconds -eq 900) 'Missed again after the wait: 15 minutes.'
    $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.2 -AfterGB 7.70 -GoalGB 8.0 -Backoff 900 -Now $t0.AddSeconds(1240)
    Assert-That ($w.Paused -and $w.Seconds -eq 3600) 'And again: 60 minutes.'
    $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.2 -AfterGB 7.70 -GoalGB 8.0 -Backoff 3600 -Now $t0.AddSeconds(4850)
    Assert-That ($w.Paused -and $w.Seconds -eq 3600) 'It stays at 60 minutes.'
    # Really getting further (0.1 GB above the best clean so far) starts the count again.
    $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.3 -AfterGB 7.85 -GoalGB 8.0 -Backoff 3600 -Now $t0.AddSeconds(8460)
    Assert-That (-not $w.Paused -and $w.Misses -eq 1 -and $null -eq $miss.PausedSince) 'A clean that ends higher than any before is not "missed again".'
    # Reaching the goal clears everything.
    [void](Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.0 -AfterGB 7.85 -GoalGB 8.0 -Backoff 0 -Now $t0.AddSeconds(8470))
    $w=Get-YumCareNextWait -Miss $miss -Reached $true -GainGB 0.3 -AfterGB 8.1 -GoalGB 8.0 -Backoff 30 -Now $t0.AddSeconds(8500)
    Assert-That (-not $w.Paused -and $w.Seconds -eq 0 -and [int]$miss.Count -eq 0 -and $null -eq $miss.BestAfterGB) 'Reaching the goal clears the count.'
    # No gain at all: 30 s, 60 s, then the long wait.
    $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.0 -AfterGB 7.5 -GoalGB 8.0 -Backoff 0 -Now $t0.AddSeconds(8600)
    Assert-That (-not $w.Paused -and $w.Seconds -eq 30) 'A clean that gained nothing waits 30 s, as before.'
    $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.0 -AfterGB 7.5 -GoalGB 8.0 -Backoff 30 -Now $t0.AddSeconds(8640)
    Assert-That (-not $w.Paused -and $w.Seconds -eq 60) 'Then 60 s.'
    $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.0 -AfterGB 7.5 -GoalGB 8.0 -Backoff 60 -Now $t0.AddSeconds(8710)
    Assert-That ($w.Paused -and $w.Seconds -eq 300) 'Then 5 minutes.'
    # Really short memory and a clean that could not run never start the long wait.
    $miss=[pscustomobject]@{Count=0;BestAfterGB=$null;Step=0;PausedAtGB=$null;PausedSince=$null;GoalGB=$null;LastMissAt=$null}
    foreach($n in 1..6){ $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.0 -AfterGB 1.5 -GoalGB 8.0 -Backoff 120 -Emergency $true -Now $t0.AddSeconds(100*$n); Assert-That (-not $w.Paused -and $w.Seconds -eq 120) 'Really short memory is tried every two minutes at the latest.' }
    foreach($n in 1..6){ $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.0 -AfterGB 7.5 -GoalGB 8.0 -Backoff 0 -Valid $false -Now $t0.AddSeconds(100*$n); Assert-That (-not $w.Paused) 'A clean that could not run is not counted as a miss.' }
    # Misses from an earlier spell of low memory are not counted on.
    $miss=[pscustomobject]@{Count=0;BestAfterGB=$null;Step=0;PausedAtGB=$null;PausedSince=$null;GoalGB=$null;LastMissAt=$null}
    [void](Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.2 -AfterGB 7.7 -GoalGB 8.0 -Backoff 0 -Now $t0)
    [void](Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.2 -AfterGB 7.7 -GoalGB 8.0 -Backoff 0 -Now $t0.AddSeconds(5))
    $w=Get-YumCareNextWait -Miss $miss -Reached $false -GainGB 0.2 -AfterGB 7.7 -GoalGB 8.0 -Backoff 0 -Now $t0.AddMinutes(30)
    Assert-That (-not $w.Paused -and $w.Misses -eq 1) 'Two misses half an hour ago do not make this one the third.'

    # 4b. The controller.
    $realToTarget=${function:Invoke-YumCleanupToTarget}; $realSnapshotCopy=${function:Get-YumSnapshotCopy}; $realDecision=${function:Get-YumPressureDecision}   # for 4c
    $script:Yum['TrimWatch']=$null
    $script:TestErrors=@(); $script:TestCalls=0; $script:TestAfterGB=7.7; $script:TestReached=$false; $script:TestEmergency=$false; $script:TestAvail=7.5
    function Write-YumLogException { param($Context,$Exception) $script:TestErrors+=("{0}: {1}" -f $Context,$Exception.Message) }
    function Get-YumSnapshotCopy { [pscustomobject]@{Memory=[pscustomobject]@{TotalGB=16.0;AvailableGB=$script:TestAvail;UsedGB=(16.0-$script:TestAvail);UsedPercent=53.1};Game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false}} }
    function Test-YumGameRamHold { param($Snapshot) $false }
    function Get-YumPressureDecision { param($Memory,$Mode) [pscustomobject]@{ShouldClean=$true;Emergency=$script:TestEmergency;Reason='test';StopTargetGB=8.0} }
    function Publish-YumCleanupResult { param($Result) }
    function Invoke-YumCleanupToTarget { param([switch]$Force,[switch]$SafeOnly)
        $script:TestCalls++
        [pscustomobject]@{Success=$true;Skipped=$false;TargetReached=$script:TestReached;BeforeAvailableGB=$script:TestAvail;AfterAvailableGB=$script:TestAfterGB;TargetGB=8.0
            AvailableImprovementGB=(Get-YumGainGB -From 7.5 -To $script:TestAfterGB)} }
    function Invoke-Tick([double]$SecondsSinceLastClean){
        if($SecondsSinceLastClean -lt 0){ $script:Yum.LastControllerClean=[datetime]::MinValue }else{ $script:Yum.LastControllerClean=(Get-Date).AddSeconds(-$SecondsSinceLastClean) }
        Invoke-YumBackgroundController
        Assert-That ($script:TestErrors.Count -eq 0) ("The controller ran without an error: {0}" -f ($script:TestErrors -join '; '))
    }
    $script:Yum.MonitoringActive=$true
    $script:Yum.Config['TargetMaintenanceEnabled']=$true
    $script:Yum.Config.MinimumAvailableGB=8.0
    $script:Yum.GameSession=$null
    $script:Yum.CleanupRequested=$false; $script:Yum.CleanupForceRequested=$false; $script:Yum.CleanupSafeOnlyRequested=$false
    Reset-YumCareMissState; $script:Yum.ControllerBackoffSeconds=0.0; $script:Lines.Clear()

    Invoke-Tick -1; Invoke-Tick -1
    Assert-That ($script:TestCalls -eq 2 -and [double]$script:Yum.ControllerBackoffSeconds -eq 0) 'Two misses: two cleans, no wait yet.'
    Invoke-Tick -1
    Assert-That ($script:TestCalls -eq 3 -and [double]$script:Yum.ControllerBackoffSeconds -eq 300) ("After the third miss the controller waits 5 minutes (got {0} s)." -f $script:Yum.ControllerBackoffSeconds)
    Assert-That (@($script:Lines | Where-Object { $_ -match '^Automatic care is waiting: the goal of 8[.,]00 GB was missed 3 times in a row' -and $_ -match 'Next try in 5 min' }).Count -eq 1) ("The log says that it waits and for how long. Lines: {0}" -f ($script:Lines -join ' | '))
    Assert-That ($null -ne (Get-YumCareMissState).PausedSince) 'The app can tell that automatic care cannot help right now.'
    Invoke-Tick 60
    Assert-That ($script:TestCalls -eq 3) 'No clean during the wait.'
    Invoke-Tick 301
    Assert-That ($script:TestCalls -eq 4 -and [double]$script:Yum.ControllerBackoffSeconds -eq 900) 'One try after the wait; missed again, so 15 minutes.'

    # Memory gets shorter during the wait: one try at once.
    $script:TestAvail=6.9
    Invoke-Tick 10
    Assert-That ($script:TestCalls -eq 5) 'Available fell half a GB during the wait: the controller tries at once.'
    Assert-That ([double]$script:Yum.ControllerBackoffSeconds -eq 3600) ("That try missed too, so the next wait is the longest one (got {0} s)." -f $script:Yum.ControllerBackoffSeconds)
    Assert-That (@($script:Lines | Where-Object { $_ -match '^Automatic care tries again early' }).Count -eq 1) 'The log says why it tried early.'
    Invoke-Tick 10
    Assert-That ($script:TestCalls -eq 5) 'Without a further fall it waits.'

    # Really short memory is never left waiting an hour.
    $script:TestEmergency=$true
    Invoke-Tick 100
    Assert-That ($script:TestCalls -eq 5) 'Short memory: not sooner than two minutes after the last try.'
    Invoke-Tick 121
    Assert-That ($script:TestCalls -eq 6 -and [double]$script:Yum.ControllerBackoffSeconds -lt 300) 'Short memory: tried after two minutes, and no long wait follows.'
    $script:TestEmergency=$false

    # A new goal ends the wait and the count.
    Reset-YumCareMissState; $script:Yum.ControllerBackoffSeconds=0.0; $script:TestAvail=7.5
    Invoke-Tick -1; Invoke-Tick -1; Invoke-Tick -1
    Assert-That ([double]$script:Yum.ControllerBackoffSeconds -eq 300) 'Waiting again.'
    $before=$script:TestCalls
    $script:Yum.Config.MinimumAvailableGB=7.9
    Invoke-Tick 10
    Assert-That ($script:TestCalls -eq $before+1 -and [double]$script:Yum.ControllerBackoffSeconds -eq 0 -and [int](Get-YumCareMissState).Count -eq 1) 'A changed goal ends the wait and starts the count again.'

    # Reaching the goal ends it too.
    Invoke-Tick -1; Invoke-Tick -1
    Assert-That ([double]$script:Yum.ControllerBackoffSeconds -eq 300) 'Waiting once more.'
    $script:TestReached=$true; $script:TestAfterGB=8.1
    Invoke-Tick 301
    Assert-That ([double]$script:Yum.ControllerBackoffSeconds -eq 0 -and $null -eq (Get-YumCareMissState).PausedSince -and [int](Get-YumCareMissState).Count -eq 0) 'Reaching the goal clears the wait.'

    # The controller also does the "next look" once a second, with the real reading. This PowerShell itself stands in
    # for a program whose trim came straight back (its working set is far above the 1 MB it was "trimmed" to).
    $script:Yum['TrimWatch']=$null
    Add-YumTrimWatch -ProcessId $PID -StartTicks 0 -Name 'self' -BeforeBytes 21MB -AfterBytes 1MB -Now (Get-Date).AddSeconds(-40)
    $script:Yum.MonitoringActive=$false
    Invoke-Tick 0
    Assert-That (Test-YumTrimWatchBlocked -ProcessId $PID) 'The controller judged the waiting trim on its own tick, monitoring on or off.'
    $script:Yum['TrimWatch']=$null

    # 4c. The real clean through the controller (QA F1): a clean that never ran is not a miss. With the CPU over the
    # safety limit every pass is skipped but the clean still reports Success; before the fix three of them started
    # the 5-minute wait and the log said "what it freed did not stay free" although nothing was tried.
    Set-Item -Path function:Invoke-YumCleanupToTarget -Value $realToTarget
    Set-Item -Path function:Get-YumSnapshotCopy -Value $realSnapshotCopy
    Set-Item -Path function:Get-YumPressureDecision -Value $realDecision
    $script:Yum.Config['IntelligentServiceCleanupEnabled']=$false   # never stop a real service from a test
    $script:Yum.Config['AutoMemoryAreaAssist']=$false
    $script:Yum.Config.MinimumAvailableGB=8.0
    $script:Yum.Config.MaxCPUPercent=90
    # The controller worker runs without strict mode (Core\Controller.ps1 loads Get-YumControllerWorkerModules into a
    # runspace of its own, and none of those files sets it), so this part runs the same way.
    & {
    Set-StrictMode -Off
    function Set-TestCpu([double]$Cpu){ Update-YumSnapshot -Changes @{Memory=(Get-YumMemoryTelemetry);CPU=$Cpu;GPU3D=0.0;ForegroundProcessId=0;Game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false}} -CoreTelemetry }
    $script:Candidates={ @(New-FakeCandidate 9201 'background' 300MB 80 0.2) }
    $script:Yum['TrimWatch']=$null; $script:Yum.ProcessCleanupTimes.Clear(); $script:Emptied.Clear(); $script:Reduced.Clear()
    $script:Yum.LastCleanup=[datetime]::MinValue; $script:Yum.MonitoringActive=$true
    Reset-YumCareMissState; $script:Yum.ControllerBackoffSeconds=0.0; $script:Yum['CareSkipLog']=$null; $script:Lines.Clear()
    $script:Avail=7.5; Set-TestCpu 95.0
    $probe=Invoke-YumCleanupToTarget
    Assert-That ([bool]$probe.Success -and -not [bool]$probe.Tried -and [int]$probe.CorePasses -eq 0 -and [string]$probe.SkipReason -eq 'CPU safety limit') ("A clean stopped by the CPU limit says so (Tried {0}, passes {1}, reason '{2}')." -f $probe.Tried,$probe.CorePasses,$probe.SkipReason)
    foreach($n in 1..4){ Invoke-Tick -1 }
    Assert-That ($script:Emptied.Count -eq 0) 'Nothing is trimmed while the CPU is over the limit.'
    Assert-That ([double]$script:Yum.ControllerBackoffSeconds -lt 300 -and [int](Get-YumCareMissState).Count -eq 0 -and $null -eq (Get-YumCareMissState).PausedSince) ("Four cleans that never ran start no long wait (wait {0} s, misses {1})." -f $script:Yum.ControllerBackoffSeconds,(Get-YumCareMissState).Count)
    Assert-That (@($script:Lines | Where-Object { $_ -match '^Automatic clean did not run: CPU safety limit\. Not counted as a miss' }).Count -eq 1) ("The log says once why the clean did not run. Lines: {0}" -f ($script:Lines -join ' | '))
    Assert-That (@($script:Lines | Where-Object { $_ -match '^Automatic care is waiting' }).Count -eq 0) 'No "waiting" line for cleans that never ran.'

    # The CPU calms down: the clean runs and trims. The program's trim then waits to be judged, so the next two cleans
    # run but find nothing to trim: three misses, and the log says nothing more could be freed.
    Set-TestCpu 5.0; $script:Yum.ControllerBackoffSeconds=0.0
    Invoke-Tick -1
    Assert-That ($script:Emptied.Count -eq 1 -and [int](Get-YumCareMissState).Count -eq 1) ("Once the CPU is calm the clean runs and counts (trims {0}, misses {1})." -f $script:Emptied.Count,(Get-YumCareMissState).Count)
    Invoke-Tick -1; Invoke-Tick -1
    Assert-That ($script:Emptied.Count -eq 1 -and [double]$script:Yum.ControllerBackoffSeconds -eq 300) ("Three real misses: the 5-minute wait (trims {0}, wait {1} s)." -f $script:Emptied.Count,$script:Yum.ControllerBackoffSeconds)
    Assert-That (@($script:Lines | Where-Object { $_ -match '^Automatic care is waiting: .* and nothing more could be freed \(Available' }).Count -eq 1) ("When the last clean trimmed nothing the log says nothing more could be freed. Lines: {0}" -f ($script:Lines -join ' | '))
    $script:Yum['TrimWatch']=$null; Reset-YumCareMissState; $script:Yum.ControllerBackoffSeconds=0.0
    }

    'RepeatTrimGuardTest passed.'
}
finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
