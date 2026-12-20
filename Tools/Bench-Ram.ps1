#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Memory bench, ONE run (5.30.0). Tools\Compare-RamVersions.ps1 calls it once per version, scenario and treatment.

It answers: under the same memory situation on the same machine, what does this version's automatic care do, and
what does it cost? It loads the engine code of the version in -CodeRoot (as Tools\Bench-CpuCare.ps1 does) and drives
the real controller (Invoke-YumBackgroundController) once a second after a fresh memory reading, as the app does.
It never goes through the app's window, its worker or the command line.

Everything it measures, it measures itself: Windows' own memory counters, each test program's working set and page
faults, the test game's frame times. It never uses the version's own "freed" or "gain" figures (until 5.30.0 those
were rounded to whole GB). Lines counted from the version's own log are kept apart and marked as such.

All programs are the bench's own (built by Compare-RamVersions.ps1 into -BinDir):
  yumgame.exe   the test game: holds memory, every 1/60 s frame touches random parts of it, records every frame time
  yumidle.exe   background programs that hold memory and sleep (the right things to trim)
  yumbusy.exe   background programs that hold memory and use all of it every 2 s (trimming them is wasted work)
  yumpress.exe  takes memory until Windows' "available" figure is at the scenario's level. Protected from cleaning.

Scenarios:
  DesktopOutOfReach  no game. Available sits about 1 GB under the goal and whatever is freed is used again, so the
                     goal cannot be reached. Memory is NOT short. (The owner's PC on 2026-12-19: 152 trims in 29 min.)
  DesktopReachable   no game. Available sits 0.4 GB under the goal; trimming the idle programs reaches it.
  GameShort          the test game runs and Available is pushed to 1 GB, then a little lower for 30 s. Memory IS short.

Treatments: Nothing (the engine is loaded but never called), Automatic (the controller, once a second) and
AutomaticNothingFiled (the controller, but the test programs are not filed, so it cannot trim them: what is left is
what its other steps do and cost).

THIS TRIMS REAL PROGRAMS AND FILLS MEMORY. It is made for a GitHub Actions runner. It refuses to run anywhere else
unless -OnThisPc is given, and it always refuses while a YUMRAM is running on the PC.
#>
param([Parameter(Mandatory)][string]$CodeRoot,[Parameter(Mandatory)][string]$BinDir,[Parameter(Mandatory)][string]$WorkDir,[Parameter(Mandatory)][string]$OutFile,
      [ValidateSet('DesktopOutOfReach','DesktopReachable','GameShort')][string]$Scenario='DesktopOutOfReach',
      [ValidateSet('Nothing','Automatic','AutomaticNothingFiled')][string]$Treatment='Nothing',
      [int]$Seconds=120,[double]$GoalGB=0,[int]$SettleSeconds=15,[switch]$OnThisPc)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -and -not $OnThisPc){ throw 'The memory bench trims real programs and fills memory. It runs on a GitHub Actions runner only. Nothing was started. (On a test PC of your own: -OnThisPc, with YUMRAM closed.)' }
if(@(Get-Process -Name powershell,pwsh -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -eq 'YUMRAM' }).Count -gt 0){ throw 'A YUMRAM is running on this PC. The memory bench would push it into cleaning and its test game could be noticed as a game. Nothing was started.' }

$scenarios=@{
    DesktopOutOfReach=@{ GameMB=0;    Idle=4; Busy=6; ProgramMB=300; GapUnderGoalMB=1024; KeepUnderGoalMB=300; AvailableTargetMB=0;    GrowMBPerSecond=0; GrowSeconds=0 }
    DesktopReachable =@{ GameMB=0;    Idle=6; Busy=2; ProgramMB=300; GapUnderGoalMB=400;  KeepUnderGoalMB=0;   AvailableTargetMB=0;    GrowMBPerSecond=0; GrowSeconds=0 }
    GameShort        =@{ GameMB=3072; Idle=6; Busy=2; ProgramMB=300; GapUnderGoalMB=0;    KeepUnderGoalMB=0;   AvailableTargetMB=1024; GrowMBPerSecond=8; GrowSeconds=30 }
}
$plan=$scenarios[$Scenario]
$engineOn=($Treatment -ne 'Nothing'); $fileThem=($Treatment -ne 'AutomaticNothingFiled')
$root=(Resolve-Path $CodeRoot).Path
New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
$stopFile=Join-Path $WorkDir 'stop.flag'; $wakeFile=Join-Path $WorkDir 'wake.flag'
foreach($old in $stopFile,$wakeFile){ if(Test-Path -LiteralPath $old){ Remove-Item -LiteralPath $old -Force } }
$runStart=[datetime]::UtcNow

# ---------------------------------------------------------------- the version's engine, with its own state
. (Join-Path $root 'App\Bootstrap.ps1')
# The app's controller runs without strict mode; measure each version the way its users get it.
Set-StrictMode -Off
$null=Initialize-YumConfig
$cfgDir=Join-Path $WorkDir 'config'; New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
$script:Yum.ConfigDirectory=$cfgDir; $script:Yum.ConfigFile=(Join-Path $cfgDir 'config.json')
$engineLog=Join-Path $WorkDir 'engine.log'
$script:Yum.Config.LogFileName=$engineLog
$version=''; try{ $version=([IO.File]::ReadAllText((Join-Path $root 'VERSION'))).Trim() }catch{}
$totalGB=[double](Get-YumMemoryTelemetry).TotalGB
if($GoalGB -le 0){ $GoalGB=[math]::Round($totalGB,0)/2.0 }   # half of the PC's memory: the Balanced default since 5.28.9
$script:Yum.Config['Mode']='Balanced'
$script:Yum.Config['MinimumAvailableGB']=[double]$GoalGB
$script:Yum.Config['CleanupTargetAvailableGB']=[double]$GoalGB
$script:Yum.Config['TargetMaintenanceEnabled']=$true
$script:Yum.Config['ProtectedProcesses']=@(@($script:Yum.Config.ProtectedProcesses)+@('yumpress'))
$script:Yum.MonitoringActive=$engineOn
$goalSeen=[double](Get-YumGoalNowGB)

# ---------------------------------------------------------------- measuring, the bench's own
Add-Type -TypeDefinition @'
using System;using System.Runtime.InteropServices;
public static class YumRamBenchNative{
  [StructLayout(LayoutKind.Sequential)] public struct PMC{ public uint cb; public uint PageFaultCount; public UIntPtr PeakWorkingSetSize, WorkingSetSize, QuotaPeakPagedPoolUsage, QuotaPagedPoolUsage, QuotaPeakNonPagedPoolUsage, QuotaNonPagedPoolUsage, PagefileUsage, PeakPagefileUsage; }
  [DllImport("psapi.dll",SetLastError=true)] static extern bool GetProcessMemoryInfo(IntPtr h, out PMC c, uint cb);
  // { page faults so far (32-bit, wraps), working set in bytes } or null when the process is gone.
  public static long[] Read(IntPtr h){ PMC c=new PMC(); c.cb=(uint)Marshal.SizeOf(typeof(PMC)); if(!GetProcessMemoryInfo(h,out c,c.cb)) return null; return new long[]{ (long)c.PageFaultCount, (long)c.WorkingSetSize.ToUInt64() }; }
}
'@
$counterNames=[ordered]@{ Available='Available Bytes'; PagesInput='Pages Input/sec'; PageReads='Page Reads/sec'; TransitionFaults='Transition Faults/sec'; PageFaults='Page Faults/sec'
    Committed='Committed Bytes'; CommitLimit='Commit Limit'; Modified='Modified Page List Bytes'; StandbyCore='Standby Cache Core Bytes'; StandbyNormal='Standby Cache Normal Priority Bytes'
    StandbyReserve='Standby Cache Reserve Bytes'; FreeZero='Free & Zero Page List Bytes' }
$memoryCategory=New-Object System.Diagnostics.PerformanceCounterCategory 'Memory'
function Read-MemoryCounters {
    # One read of Windows' "Memory" counters. The "/sec" ones are read raw: the count since Windows started.
    $data=$memoryCategory.ReadCategory(); $o=@{}
    foreach($k in $counterNames.Keys){ $v=$null; foreach($inst in $data[[string]$counterNames[$k]].Values){ $v=[double]$inst.RawValue; break }; $o[$k]=$v }
    $o
}
$programs=New-Object System.Collections.Generic.List[object]
$filedByHand=@{}
function Register-BenchProgram($Process){
    # The engine leaves a program it cannot name alone, and an unsigned test program is one (run 3: not one test
    # program was trimmed). A person can file such a program by hand in the app. The bench does the same, through the
    # version's own function and into the bench's own settings folder, so the test programs count as ordinary known
    # programs. The pressure program is never filed: it stays out of cleaning.
    $exePath=[string]$Process.MainModule.FileName
    if($filedByHand.ContainsKey($exePath)){ return }
    $identity=$null; try{ $identity=Get-YumCachedExecutableIdentity -Path $exePath -VerifySignature }catch{}
    $item=[pscustomobject]@{ Name=[string]$Process.ProcessName; Path=$exePath
        Publisher=$(if($identity){ [string]$identity.Company }else{ '' }); FileHash=$(if($identity){ [string]$identity.FileHash }else{ '' }); SignerThumbprint=$(if($identity){ [string]$identity.SignerThumbprint }else{ '' }) }
    $null=Set-YumManualOrganization -Item $item -Category 'Background Apps' -Placement 'Background' -ActionLane 'Trim when needed'
    $filedByHand[$exePath]=$true
}
function Start-BenchProgram([string]$Kind,[string]$Exe,[string[]]$Arguments,[string]$Ready,[string]$Out){
    $proc=Start-Process -FilePath (Join-Path $BinDir $Exe) -ArgumentList $Arguments -PassThru -WindowStyle Hidden
    $null=$proc.Handle
    if($Kind -ne 'Press' -and $fileThem){ try{ Register-BenchProgram $proc }catch{ $script:FilingErrors++ } }
    $entry=[pscustomobject]@{ Kind=$Kind; Name=('{0}-{1}' -f $Kind,$proc.Id); Process=$proc; Ready=$Ready; Out=$Out; LastFaults=$null; LastWsMB=$null; HeldMB=0.0 }
    $programs.Add($entry); $entry
}
function Wait-Ready([object[]]$Entries,[int]$TimeoutSeconds,[string]$What){
    $until=(Get-Date).AddSeconds($TimeoutSeconds)
    while(@($Entries | Where-Object { -not (Test-Path -LiteralPath $_.Ready) }).Count -gt 0){
        if(@($Entries | Where-Object { $_.Process.HasExited }).Count -gt 0){ throw "$What stopped before it was ready." }
        if((Get-Date) -gt $until){ throw "$What was not ready after $TimeoutSeconds s." }
        Start-Sleep -Milliseconds 200
    }
}
$series=New-Object System.Collections.Generic.List[object]
$totals=@{}   # per program: page faults and working-set drops, per phase
function Add-Sample([string]$Phase){
    $c=Read-MemoryCounters
    $row=[ordered]@{ T=[math]::Round(([datetime]::UtcNow-$runStart).TotalSeconds,2); Ph=$Phase; AvMB=[math]::Round($c.Available/1MB,1); PI=$c.PagesInput; PR=$c.PageReads; TF=$c.TransitionFaults; PF=$c.PageFaults
        CmMB=[math]::Round($c.Committed/1MB,0); ClMB=[math]::Round($c.CommitLimit/1MB,0); ModMB=[math]::Round($c.Modified/1MB,1); SbCMB=[math]::Round($c.StandbyCore/1MB,1); SbNMB=[math]::Round($c.StandbyNormal/1MB,1); SbRMB=[math]::Round($c.StandbyReserve/1MB,1); FrMB=[math]::Round($c.FreeZero/1MB,1) }
    foreach($e in $programs){
        $info=$null; try{ if(-not $e.Process.HasExited){ $info=[YumRamBenchNative]::Read($e.Process.Handle) } }catch{}
        if($null -eq $info){ continue }
        $faults=[double]$info[0]; $wsMB=[double]$info[1]/1MB
        if($wsMB -gt $e.HeldMB){ $e.HeldMB=$wsMB }
        if($null -ne $e.LastFaults){
            $delta=$faults-[double]$e.LastFaults; if($delta -lt 0){ $delta+=4294967296.0 }
            $key=$e.Name+'|'+$Phase; if(-not $totals.ContainsKey($key)){ $totals[$key]=@{ Faults=0.0; Drops=0; Falls=0; FallMB=0.0; LowPercent=100.0 } }
            $totals[$key].Faults+=$delta
            # A fall: the working set is at least 32 MB smaller than at the last look (a trim often takes only a part).
            # A drop: it also lost more than half of what the program holds (used for the pressure program's check).
            $lost=[double]$e.LastWsMB-$wsMB
            if($lost -ge 32.0){ $totals[$key].Falls++; $totals[$key].FallMB+=$lost }
            if($lost -ge 32.0 -and $lost -ge ($e.HeldMB*0.5)){ $totals[$key].Drops++ }
            # The smallest its working set got, as a share of what it holds: shows trims that take a part at a time.
            if($e.HeldMB -gt 0){ $share=100.0*$wsMB/$e.HeldMB; if($share -lt [double]$totals[$key].LowPercent){ $totals[$key].LowPercent=$share } }
        }
        # At the first look of the measurement, before the engine has been called: how much of its memory does each
        # test program still have? Windows itself sometimes trims them while memory is being filled (seen on the runner
        # with no engine at all); such a run says nothing about the version.
        if($Phase -eq 'Measure' -and -not $script:MeasureSeen -and $e.Kind -ne 'Press' -and $e.HeldMB -gt 0){ $shareNow=100.0*$wsMB/$e.HeldMB; if($null -eq $script:StartShare -or $shareNow -lt $script:StartShare){ $script:StartShare=$shareNow } }
        $e.LastFaults=$faults; $e.LastWsMB=$wsMB
    }
    if($Phase -eq 'Measure'){ $script:MeasureSeen=$true }
    $series.Add([pscustomobject]$row)
    $c
}
function Get-Median([double[]]$Values){ if($null -eq $Values -or $Values.Count -eq 0){ return $null }; $s=@($Values | Sort-Object); $n=$s.Count; if($n % 2 -eq 1){ return [double]$s[($n-1)/2] }; return ([double]$s[$n/2-1]+[double]$s[$n/2])/2.0 }
function Get-Percentile([double[]]$Values,[double]$Fraction){ if($null -eq $Values -or $Values.Count -eq 0){ return $null }; $s=@($Values | Sort-Object); $i=[int][math]::Ceiling($Fraction*$s.Count)-1; if($i -lt 0){ $i=0 }; if($i -ge $s.Count){ $i=$s.Count-1 }; return [double]$s[$i] }
function Set-BenchSnapshot {
    # What the app's telemetry does once a second: a fresh memory reading into the snapshot the controller reads.
    $fresh=Get-YumMemoryTelemetry; if($null -eq $fresh){ return }
    Update-YumSnapshotMemory -Memory $fresh
    if($null -ne $script:BenchGame){
        [System.Threading.Monitor]::Enter($script:Yum.CacheLock)
        try{
            $base=$script:Yum.TelemetryCache['Snapshot']
            if($null -ne $base -and -not [bool]$base.Game.Detected){
                $next=[pscustomobject]@{Timestamp=$base.Timestamp;Memory=$base.Memory;CPU=$base.CPU;GPU3D=$base.GPU3D;ForegroundProcessId=[int]$script:BenchGame.Process.Id;Game=[pscustomobject]@{ProcessId=[int]$script:BenchGame.Process.Id;ProcessName='yumgame';Detected=$true}}
                $script:Yum.Snapshot=$next; $script:Yum.TelemetryCache['Snapshot']=$next
            }
        } finally { [System.Threading.Monitor]::Exit($script:Yum.CacheLock) }
    }
}
function Invoke-Phase([string]$Phase,[int]$ForSeconds,[scriptblock]$Until=$null,[switch]$Engine){
    $phaseStart=[datetime]::UtcNow; $first=$null; $last=$null
    $sw=[Diagnostics.Stopwatch]::StartNew(); $n=0
    while($true){
        $tick=[Diagnostics.Stopwatch]::StartNew()
        $last=Add-Sample $Phase; if($null -eq $first){ $first=$last }
        if($Engine){
            $call=[Diagnostics.Stopwatch]::StartNew()
            try{ $null=Set-BenchSnapshot; $null=Invoke-YumBackgroundController }catch{ $script:EngineErrors++ }
            $ms=$call.Elapsed.TotalMilliseconds; $script:EngineMs+=$ms; if($ms -gt $script:EngineMaxMs){ $script:EngineMaxMs=$ms }; if($null -ne $script:BenchGame){ try{ if(-not [bool](Get-YumSnapshotCopy).Game.Detected){ $script:GameNotSeen++ } }catch{} }
        }
        $n++
        if($sw.Elapsed.TotalSeconds -ge $ForSeconds){ break }
        if($null -ne $Until -and (& $Until)){ break }
        $rest=1000-[int]$tick.Elapsed.TotalMilliseconds; if($rest -gt 0){ Start-Sleep -Milliseconds $rest }
    }
    [pscustomobject]@{ Phase=$Phase; StartUtc=$phaseStart; EndUtc=[datetime]::UtcNow; First=$first; Last=$last; Samples=$n }
}
$script:FilingErrors=0; $script:GameNotSeen=0; $script:MeasureSeen=$false; $script:StartShare=$null
$script:BenchGame=$null; $script:EngineMs=0.0; $script:EngineMaxMs=0.0; $script:EngineErrors=0
$me=[Diagnostics.Process]::GetCurrentProcess()
$result=[ordered]@{ Bench=1; Version=$version; CodeRoot=$root; Scenario=$Scenario; Treatment=$Treatment; Seconds=$Seconds; GoalGB=$GoalGB; GoalSeenByEngineGB=$goalSeen; TotalGB=[math]::Round($totalGB,2)
    Logical=[Environment]::ProcessorCount; StartedUtc=$runStart.ToString('o'); Valid=$true; Notes=@() }
# The machine before this run starts anything: tells drift on the runner apart from what the version did.
$beforeRun=Read-MemoryCounters
$result.BeforeAvailableMB=[math]::Round($beforeRun.Available/1MB,0); $result.BeforeCommittedMB=[math]::Round($beforeRun.Committed/1MB,0); $result.BeforeCommitLimitMB=[math]::Round($beforeRun.CommitLimit/1MB,0)
$notes=New-Object System.Collections.Generic.List[string]
if([math]::Abs($goalSeen-$GoalGB) -gt 0.01){ $notes.Add(('The engine works toward {0:N2} GB, not the {1:N2} GB the bench set.' -f $goalSeen,$GoalGB)); $result.Valid=$false }
$phases=@{}
try{
    # ------------------------------------------------------------ programs
    if($plan.GameMB -gt 0){
        $ready=Join-Path $WorkDir 'game.ready'; $frames=Join-Path $WorkDir 'game.frames'
        $script:BenchGame=Start-BenchProgram 'Game' 'yumgame.exe' @('game',[string]$plan.GameMB,[string]($Seconds+$SettleSeconds+600),('"{0}"' -f $frames),('"{0}"' -f $ready),'2000',('"{0}"' -f $stopFile),[string]$PID) $ready $frames
    }
    for($i=1;$i -le [int]$plan.Idle;$i++){
        $ready=Join-Path $WorkDir "idle$i.ready"; $out=Join-Path $WorkDir "idle$i.out"
        $null=Start-BenchProgram 'Idle' 'yumidle.exe' @('idle',[string]$plan.ProgramMB,('"{0}"' -f $ready),('"{0}"' -f $wakeFile),('"{0}"' -f $out),('"{0}"' -f $stopFile),[string]$PID) $ready $out
    }
    for($i=1;$i -le [int]$plan.Busy;$i++){
        $ready=Join-Path $WorkDir "busy$i.ready"; $out=Join-Path $WorkDir "busy$i.out"
        $null=Start-BenchProgram 'Busy' 'yumbusy.exe' @('busy',[string]$plan.ProgramMB,'2000',('"{0}"' -f $ready),('"{0}"' -f $out),('"{0}"' -f $stopFile),[string]$PID) $ready $out
    }
    Wait-Ready $programs.ToArray() 180 'A test program'   # not @($programs): on a typed list that fails in PowerShell 5.1 ("Argument types do not match")
    # Can the engine pick the idle and busy test programs at all? Asked once, in every arm, so every arm pays the same.
    $pickable=0
    $seenAs=''
    try{ $ownIds=@($programs | Where-Object { $_.Kind -ne 'Game' } | ForEach-Object { [int]$_.Process.Id }); $picked=@(Get-YumCandidateProcesses -Mode 'Balanced' | Where-Object { $ownIds -contains [int]$_.PID }); $pickable=$picked.Count; $seenAs=(@($picked | ForEach-Object { [string]$_.Risk } | Sort-Object -Unique) -join ', ') }catch{}
    $result.TestProgramsTheEngineMayClean=$pickable; $result.TestProgramsSeenAs=$seenAs; $result.FilingErrors=$script:FilingErrors
    if(-not $fileThem -and $pickable -gt 0){ $notes.Add(('The engine may clean {0} test programs although none was filed: this treatment is meant to show the engine without program trims.' -f $pickable)); $result.Valid=$false }
    # Which test programs the engine did not pick, with what they held and their CPU since start (QA asked what trips this check).
    $notPicked='';try{ $pickedIds=@($picked | ForEach-Object { [int]$_.PID }); $notPicked=(@($programs | Where-Object { $_.Kind -ne 'Game' -and $_.Kind -ne 'Press' -and $pickedIds -notcontains [int]$_.Process.Id } | ForEach-Object { $q=$_.Process; $q.Refresh(); $age=[math]::Max(1.0,((Get-Date)-$q.StartTime).TotalSeconds); '{0} {1:N0} MB, CPU {2:N1} %' -f $_.Kind,($q.WorkingSet64/1MB),(100.0*$q.TotalProcessorTime.TotalSeconds/[Environment]::ProcessorCount/$age) }) -join '; ') }catch{}
    $result.TestProgramsNotPicked=$notPicked
    if($fileThem -and $pickable -lt ([int]$plan.Idle+[int]$plan.Busy)){ $notes.Add(('The engine may clean only {0} of the {1} idle and busy test programs: this run says little about trims. Not picked: {2}.' -f $pickable,([int]$plan.Idle+[int]$plan.Busy),$(if($notPicked){$notPicked}else{'-'}))); $result.Valid=$false }
    $phases.Settle=Invoke-Phase 'Settle' $SettleSeconds

    # ------------------------------------------------------------ pressure
    $availableNowMB=[double]$phases.Settle.Last.Available/1MB
    $targetMB=if([int]$plan.AvailableTargetMB -gt 0){ [double]$plan.AvailableTargetMB }else{ $GoalGB*1024.0-[double]$plan.GapUnderGoalMB }
    $keepBelowMB=if([int]$plan.KeepUnderGoalMB -gt 0){ $GoalGB*1024.0-[double]$plan.KeepUnderGoalMB }else{ 0.0 }
    $result.PressureTargetMB=[math]::Round($targetMB,0); $result.PressureKeepBelowMB=[math]::Round($keepBelowMB,0); $result.AvailableBeforePressureMB=[math]::Round($availableNowMB,0)
    if($availableNowMB -le $targetMB){ $notes.Add(('Available was already {0:N0} MB, at or under the level this scenario asks for ({1:N0} MB): the machine is too small or too full for it.' -f $availableNowMB,$targetMB)); $result.Valid=$false }
    $ready=Join-Path $WorkDir 'press.ready'; $stat=Join-Path $WorkDir 'press.out'
    $press=Start-BenchProgram 'Press' 'yumpress.exe' @('press',[string][int]$targetMB,[string]$plan.GrowMBPerSecond,[string]$plan.GrowSeconds,[string][int]$keepBelowMB,'6144',('"{0}"' -f $ready),('"{0}"' -f $stat),('"{0}"' -f $stopFile),[string]$PID) $ready $stat
    $phases.Pressure=Invoke-Phase 'Pressure' 180 { Test-Path -LiteralPath $ready }
    if(-not (Test-Path -LiteralPath $ready)){ $notes.Add('The pressure program did not reach its level in 180 s.'); $result.Valid=$false }
    else{ $result.PressureReady=([IO.File]::ReadAllText($ready)).Trim(); if($result.PressureReady -match 'commit-short'){ $notes.Add('The pressure program stopped early: the machine was close to its commit limit.'); $result.Valid=$false } }

    # ------------------------------------------------------------ the treatment, measured
    if($engineOn -and $null -ne $script:BenchGame){ $null=Set-BenchSnapshot; $null=Start-YumGameSession -Snapshot (Get-YumSnapshotCopy) -Name 'yumgame' }
    $cpu0=$me.TotalProcessorTime.TotalSeconds
    $phases.Measure=Invoke-Phase 'Measure' $Seconds -Engine:$engineOn
    $me.Refresh(); $result.BenchProcessCpuSeconds=[math]::Round($me.TotalProcessorTime.TotalSeconds-$cpu0,2); $result.BenchProcessWorkingSetMB=[math]::Round($me.WorkingSet64/1MB,0); $result.BenchProcessPrivateMB=[math]::Round($me.PrivateMemorySize64/1MB,0)

    # ------------------------------------------------------------ give-back: the idle programs use everything again
    $idle=@($programs | Where-Object { $_.Kind -eq 'Idle' })
    [IO.File]::WriteAllText($wakeFile,'wake')
    $phases.Wake=Invoke-Phase 'Wake' 90 { @($idle | Where-Object { -not (Test-Path -LiteralPath $_.Out) }).Count -eq 0 }
    $phases.After=Invoke-Phase 'After' 5
} catch {
    $notes.Add('The run stopped: ' + $_.Exception.Message); $result.Valid=$false
} finally {
    try{ [IO.File]::WriteAllText($stopFile,'stop') }catch{}
    $until=(Get-Date).AddSeconds(30)
    while(@($programs | Where-Object { -not $_.Process.HasExited }).Count -gt 0 -and (Get-Date) -lt $until){ Start-Sleep -Milliseconds 200 }
    foreach($e in $programs){ if(-not $e.Process.HasExited){ try{ $e.Process.Kill() }catch{}; $notes.Add("$($e.Name) had to be stopped by force.") } }
}

# ---------------------------------------------------------------- what was measured
function Get-PhaseNumbers($Ph){
    if($null -eq $Ph -or $null -eq $Ph.First -or $null -eq $Ph.Last){ return $null }
    [ordered]@{ Seconds=[math]::Round(($Ph.EndUtc-$Ph.StartUtc).TotalSeconds,1); HardFaultPages=($Ph.Last.PagesInput-$Ph.First.PagesInput); PageReads=($Ph.Last.PageReads-$Ph.First.PageReads)
        TransitionFaults=($Ph.Last.TransitionFaults-$Ph.First.TransitionFaults); PageFaults=($Ph.Last.PageFaults-$Ph.First.PageFaults)
        AvailableStartMB=[math]::Round($Ph.First.Available/1MB,0); AvailableEndMB=[math]::Round($Ph.Last.Available/1MB,0); CommittedStartMB=[math]::Round($Ph.First.Committed/1MB,0); CommittedEndMB=[math]::Round($Ph.Last.Committed/1MB,0) }
}
foreach($name in 'Settle','Pressure','Measure','Wake','After'){ $result[$name]=Get-PhaseNumbers $phases[$name] }
$measureRows=@($series | Where-Object { $_.Ph -eq 'Measure' })
if($measureRows.Count -gt 0){
    $t0=[double]$measureRows[0].T
    $at={ param([double]$sec) $hit=@($measureRows | Where-Object { ([double]$_.T-$t0) -ge $sec } | Select-Object -First 1); if($hit.Count){ [double]$hit[0].AvMB }else{ $null } }
    $result.AvailableAt30sMB=& $at 30.0; $result.AvailableAt60sMB=& $at 60.0
    $result.AvailableLowestMB=[double](@($measureRows | ForEach-Object { [double]$_.AvMB }) | Measure-Object -Minimum).Minimum
    $result.CommitPeakPercent=[math]::Round([double](@($measureRows | ForEach-Object { 100.0*[double]$_.CmMB/[double]$_.ClMB }) | Measure-Object -Maximum).Maximum,2)
}
# per kind of program and phase: page faults (pages it had to get back) and working-set drops (trims seen)
$byKind=[ordered]@{}
foreach($kind in 'Game','Idle','Busy','Press'){
    $o=[ordered]@{ Programs=@($programs | Where-Object { $_.Kind -eq $kind }).Count }
    foreach($ph in 'Settle','Pressure','Measure','Wake'){
        $f=0.0; $d=0; $low=100.0; $falls=0; $fallMB=0.0; $again=0
        foreach($e in @($programs | Where-Object { $_.Kind -eq $kind })){ $key=$e.Name+'|'+$ph; if($totals.ContainsKey($key)){ $f+=[double]$totals[$key].Faults; $d+=[int]$totals[$key].Drops; $falls+=[int]$totals[$key].Falls; if([int]$totals[$key].Falls -gt 1){ $again+=[int]$totals[$key].Falls-1 }; $fallMB+=[double]$totals[$key].FallMB; if([double]$totals[$key].LowPercent -lt $low){ $low=[double]$totals[$key].LowPercent } } }
        $o[$ph+'FaultPages']=$f; $o[$ph+'WorkingSetDrops']=$d; $o[$ph+'WorkingSetFalls']=$falls; $o[$ph+'RepeatFalls']=$again; $o[$ph+'WorkingSetFallMB']=[math]::Round($fallMB,0); $o[$ph+'LowestWorkingSetPercent']=[math]::Round($low,1)
    }
    $byKind[$kind]=$o
}
$result.Programs=$byKind
# the test game's frames, split by phase
if($null -ne $script:BenchGame -and (Test-Path -LiteralPath $script:BenchGame.Out)){
    $lines=[IO.File]::ReadAllLines($script:BenchGame.Out); $gameStart=[datetime]::Parse(($lines[0] -split "`t")[1],[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)
    $inv=[Globalization.CultureInfo]::InvariantCulture; $frameSets=@{ Settle=(New-Object System.Collections.Generic.List[double]); Measure=(New-Object System.Collections.Generic.List[double]) }
    $bounds=@{}; foreach($ph in 'Settle','Measure'){ if($phases[$ph]){ $bounds[$ph]=@(($phases[$ph].StartUtc-$gameStart).TotalMilliseconds,($phases[$ph].EndUtc-$gameStart).TotalMilliseconds) } }
    for($i=1;$i -lt $lines.Count;$i++){ $parts=$lines[$i] -split "`t"; if($parts.Count -lt 2){ continue }; $tMs=[double]::Parse($parts[0],$inv); foreach($ph in $bounds.Keys){ if($tMs -ge $bounds[$ph][0] -and $tMs -lt $bounds[$ph][1]){ $frameSets[$ph].Add([double]::Parse($parts[1],$inv)) } } }
    $game=[ordered]@{}
    foreach($ph in 'Settle','Measure'){
        $fr=[double[]]$frameSets[$ph].ToArray(); if($fr.Count -eq 0){ continue }
        $med=Get-Median $fr
        $game[$ph]=[ordered]@{ Frames=$fr.Count; MedianMs=[math]::Round($med,3); P99Ms=[math]::Round((Get-Percentile $fr 0.99),3); LongestMs=[math]::Round([double]($fr | Measure-Object -Maximum).Maximum,3); FramesOverTwiceMedian=@($fr | Where-Object { $_ -gt 2.0*$med }).Count; FramesOver20Ms=@($fr | Where-Object { $_ -gt 20.0 }).Count; FramesOver33Ms=@($fr | Where-Object { $_ -gt 33.0 }).Count }
    }
    $result.Game=$game
} elseif($null -ne $script:BenchGame){ $notes.Add('The test game left no frame times.'); $result.Valid=$false }
# idle programs: how long each took to use all its memory again
$wake=New-Object System.Collections.Generic.List[double]
foreach($e in @($programs | Where-Object { $_.Kind -eq 'Idle' })){ if(Test-Path -LiteralPath $e.Out){ try{ $wake.Add([double]::Parse(([IO.File]::ReadAllText($e.Out)).Trim(),[Globalization.CultureInfo]::InvariantCulture)) }catch{} } }
if($wake.Count -gt 0){ $result.IdleWakeMs=@($wake | ForEach-Object { [math]::Round($_,1) }); $result.IdleWakeMedianMs=[math]::Round((Get-Median ([double[]]$wake.ToArray())),1) }
if($wake.Count -lt [int]$plan.Idle){ $notes.Add(('{0} of {1} idle programs reported a wake time.' -f $wake.Count,[int]$plan.Idle)); $result.Valid=$false }
# busy programs: how long each use of all its memory took, before and during the treatment
$busySettle=New-Object System.Collections.Generic.List[double]; $busyMeasure=New-Object System.Collections.Generic.List[double]
foreach($e in @($programs | Where-Object { $_.Kind -eq 'Busy' })){
    if(-not (Test-Path -LiteralPath $e.Out)){ continue }
    $lines=[IO.File]::ReadAllLines($e.Out); if($lines.Count -lt 2){ continue }
    $busyStart=[datetime]::Parse(($lines[0] -split "`t")[1],[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)
    for($i=1;$i -lt $lines.Count;$i++){ $parts=$lines[$i] -split "`t"; if($parts.Count -lt 2){ continue }
        $when=$busyStart.AddMilliseconds([double]::Parse($parts[0],[Globalization.CultureInfo]::InvariantCulture)); $ms=[double]::Parse($parts[1],[Globalization.CultureInfo]::InvariantCulture)
        if($phases.Settle -and $when -ge $phases.Settle.StartUtc -and $when -lt $phases.Settle.EndUtc){ $busySettle.Add($ms) }
        if($phases.Measure -and $when -ge $phases.Measure.StartUtc -and $when -lt $phases.Measure.EndUtc){ $busyMeasure.Add($ms) } }
}
if($busyMeasure.Count -gt 0){
    $baseMs=Get-Median ([double[]]$busySettle.ToArray()); if($null -eq $baseMs){ $baseMs=Get-Median ([double[]]$busyMeasure.ToArray()) }
    $result.BusyTouch=[ordered]@{ SettleMedianMs=[math]::Round($baseMs,2); MeasureMedianMs=[math]::Round((Get-Median ([double[]]$busyMeasure.ToArray())),2); MeasureLongestMs=[math]::Round([double]($busyMeasure | Measure-Object -Maximum).Maximum,2)
        MeasureCount=$busyMeasure.Count; MeasureSlow=@($busyMeasure | Where-Object { $_ -gt (3.0*$baseMs+5.0) }).Count }
}
# pressure program: what it held, and how much it had to add to keep Available under the situation's ceiling (if it has one).
# Once the ceiling is reached, Available is set by the bench: what the engine frees, the pressure program takes straight back.
foreach($e in @($programs | Where-Object { $_.Kind -eq 'Press' })){
    if(-not (Test-Path -LiteralPath $e.Out)){ continue }
    try{ $pressSaid=[IO.File]::ReadAllText($e.Out); if($pressSaid -match 'heldAtReady=(\d+) grown=(\d+) extra=(\d+) held=(\d+)'){ $result.PressureProgram=[ordered]@{ HeldAtStartMB=[int]$Matches[1]; GrownOnPlanMB=[int]$Matches[2]; AddedToStayUnderCeilingMB=[int]$Matches[3]; HeldAtEndMB=[int]$Matches[4] } } }catch{}
}
# the controller's own cost, and what the version wrote in its own log (information only, never a gate)
$result.EngineCallMsTotal=[math]::Round($script:EngineMs,0); $result.EngineCallMsLongest=[math]::Round($script:EngineMaxMs,0); $result.EngineErrors=$script:EngineErrors; $result.CallsAfterWhichTheEngineSawNoGame=$script:GameNotSeen
$logLines=@(); try{ if(Test-Path -LiteralPath $engineLog){ $logLines=[IO.File]::ReadAllLines($engineLog) } }catch{}
$result.VersionsOwnLog=[ordered]@{ Lines=$logLines.Count; Trimmed=@($logLines | Where-Object { $_ -match 'Trimmed ' }).Count; EmptiedToZero=@($logLines | Where-Object { $_ -match '-> 0 MB' }).Count
    NotReachable=@($logLines | Where-Object { $_ -match 'Target not reachable' }).Count; Reached=@($logLines | Where-Object { $_ -match '(?i)target reached' }).Count
    CareWaiting=@($logLines | Where-Object { $_ -match 'Automatic care is waiting' }).Count; CleanNotRun=@($logLines | Where-Object { $_ -match 'Automatic clean did not run' }).Count
    CleanNotRunCpu=@($logLines | Where-Object { $_ -match 'Automatic clean did not run: CPU safety limit' }).Count }
# The same program trimmed more than once in this run, by the version's own "Trimmed" lines: counts only.
$trimsByProgram=@{}; foreach($line in $logLines){ if($line -match 'Trimmed .*?PID (\d+)'){ $trimsByProgram[$Matches[1]]=1+[int]$trimsByProgram[$Matches[1]] } }
$result.VersionsOwnLog.ProgramsTrimmed=$trimsByProgram.Count; $result.VersionsOwnLog.RepeatTrims=[int](@($trimsByProgram.Values | ForEach-Object { [int]$_-1 }) | Measure-Object -Sum).Sum
# The engine's "memory-area assist" (file cache trim, joining identical pages): how often it ran and what its own lines say it gave.
# A lift in Available can then be put down to its cause. Counts only; the numbers are the version's own.
$assistRuns=0; $assistJoinedMB=0.0; $assistGainMB=0.0; $assistCacheTrims=0
foreach($line in $logLines){
    if($line -match 'Memory-area assist: Combined [\d.,\s]+ identical pages \(([\d.,\s]+) MB\)'){ $digits=($Matches[1] -replace '[^\d]',''); if($digits){ $assistJoinedMB+=[double]$digits } }
    elseif($line -match 'Memory-area assist: system file cache (\w+).*\(\+([\d.,]+) GB\)'){ $assistRuns++; if($Matches[1] -eq 'trimmed'){ $assistCacheTrims++ }
        try{ $assistGainMB+=1024.0*[double]::Parse(($Matches[2] -replace ',','.'),[Globalization.CultureInfo]::InvariantCulture) }catch{} }
}
$result.VersionsOwnLog.AssistRuns=$assistRuns; $result.VersionsOwnLog.AssistFileCacheTrims=$assistCacheTrims; $result.VersionsOwnLog.AssistJoinedMB=[math]::Round($assistJoinedMB,0); $result.VersionsOwnLog.AssistGainMB=[math]::Round($assistGainMB,0)
if($null -ne $script:StartShare){
    $result.SmallestShareWhenMeasurementBeganPercent=[math]::Round([double]$script:StartShare,1)
    if([double]$script:StartShare -lt 90.0){ $notes.Add(('When the measurement began, before the engine had been called, a test program held only {0:N0} % of its memory: Windows itself had trimmed it. The run says nothing about the version.' -f [double]$script:StartShare)); $result.Valid=$false }
}
if($byKind.Press.MeasureWorkingSetDrops -gt 0){ $notes.Add('The pressure program lost its working set during the measurement: the pressure was not steady.'); $result.Valid=$false }
$result.Notes=@($notes.ToArray())
$result.Series=@($series.ToArray())
$json=ConvertTo-Json -InputObject ([pscustomobject]$result) -Depth 6 -Compress
[IO.File]::WriteAllText($OutFile,$json,(New-Object Text.UTF8Encoding $false))
('{0} {1} {2}: valid={3}, trims seen idle/busy/game {4}/{5}/{6}, hard-fault pages {7}' -f $version,$Scenario,$Treatment,$result.Valid,$byKind.Idle.MeasureWorkingSetFalls,$byKind.Busy.MeasureWorkingSetFalls,$byKind.Game.MeasureWorkingSetFalls,$(if($result.Measure){$result.Measure.HardFaultPages}else{'-'}))
