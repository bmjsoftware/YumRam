#requires -Version 5.1
# Behavioral test for one automatic cleanup pass (Invoke-YumCleanupCore). Candidates and the
# working-set trim are faked, so nothing on the machine is touched.
# Regressions covered (all present in 5.2.90):
#  - Get-YumTrimPlan used "Sort-Object ... -Ascending" (no such parameter) and threw every time.
#  - The first candidate was capped at gap+overshoot, so one large idle process could never be picked.
#  - "-f $name,$id,$r.Before/1MB,..." divided an array (comma binds tighter than /), so the log line
#    after every successful trim threw and aborted the pass.
#  - @($genericList) "Argument types do not match" inside the trim plan.
#  - 5.29.3 (Q-178): the window in front and the running game were looked at only when a round started. A program somebody
#    switched to during the round could still be trimmed, or asked to close.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$true
$script:Yum.Config.LogFileName=(Join-Path $env:TEMP 'yumram-cleanup-core-test.log')
Remove-Item -LiteralPath $script:Yum.Config.LogFileName -ErrorAction SilentlyContinue
$script:Yum.Config.Mode='Balanced'
$script:Yum.Config.MinimumAvailableGB=4.0
$script:Yum.Config.EnableOptionalBackgroundCleanup=$false

$fakeMemory=[pscustomobject]@{TotalBytes=[uint64]16GB;AvailableBytes=[uint64]3.7GB;UsedBytes=[uint64]12.3GB;TotalGB=16.0;UsedGB=12.3;AvailableGB=3.7;UsedPercent=76.9}
Update-YumSnapshot -Changes @{Memory=$fakeMemory;CPU=5.0;GPU3D=0.0;ForegroundProcessId=0;Game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false}} -CoreTelemetry

function New-FakeCandidate([int]$Id,[string]$Name,[int64]$WorkingSet,[double]$Score){
    [pscustomobject]@{Process=[pscustomobject]@{Id=$Id;ProcessName=$Name};PID=$Id;WorkingSet=$WorkingSet;CPU=0.2;Score=$Score;Optional=$false;Classification='Apps';Risk='Candidate';Recommendation='Candidate under memory pressure'}
}
function Get-YumCandidateProcesses { param($ForegroundPid,$GamePid,$Mode) @((New-FakeCandidate 9001 'bigidle' 700MB 80),(New-FakeCandidate 9002 'smallidle' 150MB 70)) }
$script:Trimmed=New-Object System.Collections.Generic.List[int]
function Invoke-YumEmptyWorkingSet { param($Process) $script:Trimmed.Add([int]$Process.Id); [pscustomobject]@{Success=$true;Before=300MB;After=100MB;Reduced=200MB;Win32Error=0;Reason='fake'} }
function Get-YumMemoryTelemetry { $fakeMemory }

# Plan: smallest first, and a single large candidate must still be selectable when the gap is small.
$plan=@(Get-YumTrimPlan -Candidates @(New-FakeCandidate 1 'big' 700MB 90) -AvailableGB 3.7 -TargetGB 4.0 -PassLimit 2 -MaxTrimMBPerPass 1024)
if($plan.Count -ne 1){throw "Single large candidate was not selected (got $($plan.Count))."}
$plan2=@(Get-YumTrimPlan -Candidates @((New-FakeCandidate 1 'big' 300MB 90),(New-FakeCandidate 2 'small' 120MB 10)) -AvailableGB 3.0 -TargetGB 4.0 -PassLimit 1 -MaxTrimMBPerPass 1024)
if([int]$plan2[0].PID -ne 2){throw 'Trim plan did not prefer the smallest working set first.'}

$r=Invoke-YumCleanupCore -Force
if(-not $r.Success){throw "Cleanup pass failed: $($r.Reason)"}
if([int]$r.Processes -lt 1 -or $script:Trimmed.Count -lt 1){throw 'Cleanup pass did not trim any candidate.'}
$log=Get-Content -LiteralPath $script:Yum.Config.LogFileName -Raw
if($log -notmatch 'Trimmed \S+ PID \d+: 300 MB -> 100 MB; reduced 200 MB'){throw "Trim log line was not written correctly. Log: $log"}
if($log -match 'Cleanup failed'){throw "Cleanup logged a failure: $log"}
Remove-Item -LiteralPath $script:Yum.Config.LogFileName -ErrorAction SilentlyContinue

# Q-178. Every program is asked for right before it is touched. The first one that is trimmed changes what is in front, or which game runs.
$script:Yum.Config.Logging=$false
$fakeMemory=[pscustomobject]@{TotalBytes=[uint64]16GB;AvailableBytes=[uint64]2.5GB;UsedBytes=[uint64]13.5GB;TotalGB=16.0;UsedGB=13.5;AvailableGB=2.5;UsedPercent=84.4}
function Set-Seen([int]$Front,[int]$Game,[int[]]$Games=@()){ $script:Front=$Front; $g=[pscustomobject]@{ProcessId=$Game;ProcessName='made up';Detected=($Game -gt 0);Pids=$Games}; Update-YumSnapshot -Changes @{Memory=$fakeMemory;CPU=5.0;GPU3D=0.0;ForegroundProcessId=$Front;Game=$g} -CoreTelemetry }
function Get-YumForegroundProcessId { $script:Front }
function Get-YumCandidateProcesses { param($ForegroundPid,$GamePid,$Mode) @((New-FakeCandidate 9001 'first' 300MB 80),(New-FakeCandidate 9002 'second' 320MB 80),(New-FakeCandidate 9003 'third' 340MB 80)) }
function Get-YumTrimPlan { param($Candidates,$AvailableGB,$TargetGB,$PassLimit,$MaxTrimMBPerPass,[switch]$FallbackMode) @($Candidates) }
function Invoke-YumEmptyWorkingSet { param($Process) $script:Trimmed.Add([int]$Process.Id); if($Process.Id -eq 9001){ & $script:Then }; [pscustomobject]@{Success=$true;Before=300MB;After=100MB;Reduced=200MB;Win32Error=0;Reason='fake'} }
function Invoke-YumReduceWorkingSet { param($Process,[int64]$ReduceBytes) Invoke-YumEmptyWorkingSet -Process $Process }
foreach($c in @(
    @('nothing changes','9001,9002,9003',{}),
    @('somebody switches to the second program','9001,9003',{ Set-Seen 9002 0 }),
    @('the second program turns out to be a game','9001,9003',{ Set-Seen 0 9002 }),
    @('the third one is a second running game','9001,9002',{ Set-Seen 0 7 @(7,9003) }))){
    Set-Seen 0 0; $script:Then=$c[2]; $script:Trimmed.Clear(); $script:Yum.ProcessCleanupTimes.Clear()
    $r=Invoke-YumCleanupCore -Force; $got=(@($script:Trimmed) -join ',')
    if(-not $r.Success -or $got -ne $c[1]){ throw ('FAIL: Automatic care looks again right before each program: {0}: trimmed {1} ({2})' -f $c[0],$got,$r.Reason) }
}
# The same for a listed program that may be asked to close (switched on by the person only).
$script:Yum.Config.EnableOptionalBackgroundCleanup=$true; $script:Yum.Config['AutoCloseOptionalApps']=$true
function Get-YumOptionalBackgroundProcessCandidates { param($ForegroundPid,$GamePid) @([pscustomobject]@{Process=[pscustomobject]@{Id=9009;ProcessName='listed'};WorkingSet=[int64]200MB}) }
function Invoke-YumStopOptionalBackgroundProcess { param($Process) $script:Asked++; [pscustomobject]@{Success=$false;Reason='fake'} }
foreach($c in @(@(0,1),@(9009,0))){ $script:Then={}; $script:Asked=0; Set-Seen 0 0; $script:Front=$c[0]; $r=Invoke-YumCleanupCore -Force; if(-not $r.Success -or $script:Asked -ne $c[1]){ throw ('FAIL: A listed program in front is not asked to close: front {0}, asked {1} ({2})' -f $c[0],$script:Asked,$r.Reason) } }
if((Test-YumInUseNow -ProcessId 0) -or -not (Test-YumInUseNow -ProcessId 9009)){ throw 'FAIL: Test-YumInUseNow: in front yes, no program no.' }
Write-Output ('PASS: cleanup pass trimmed {0} process(es); trim plan and trim logging work.' -f $script:Trimmed.Count)
