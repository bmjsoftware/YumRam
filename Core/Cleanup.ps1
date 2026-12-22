#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.

function Get-YumPressureDecision {
    param([Parameter(Mandatory)]$Memory,[Parameter(Mandatory)][string]$Mode)
    $target=Get-YumGoalNowGB   # 5.27.5: the game goal while a game runs
    $safeTarget=$target
    $emergency=[double]$script:Yum.Config.EmergencyAvailableGB
    $threshold=switch($Mode){'Safe'{[double]$script:Yum.Config.SafePressurePercent};'Aggressive'{[double]$script:Yum.Config.AggressivePressurePercent};default{[double]$script:Yum.Config.BalancedPressurePercent}}
    $below=$Memory.AvailableGB -lt $target
    $secondaryPressureFloor=[math]::Max($target, [double]$Memory.TotalGB * 0.15)
    $high=($Memory.UsedPercent -ge $threshold -and $Memory.AvailableGB -lt $secondaryPressureFloor)
    $emergencyHit=$Memory.AvailableGB -lt $emergency
    # 5.7: the Settings "Target hysteresis" value was saved but never used. Once cleaning starts it now aims
    # this far above the goal (0-2 GB), so memory that creeps back does not re-trigger cleanup seconds later.
    $hyst=0.0;try{$hyst=[math]::Max(0.0,[math]::Min(2.0,[double]$script:Yum.Config['TargetHysteresisGB']))}catch{}
    [pscustomobject]@{ShouldClean=($below -or $high -or $emergencyHit);Emergency=$emergencyHit;Reason=if($emergencyHit){'Emergency available-memory pressure'}elseif($below){'Available RAM below target'}elseif($high){'Memory usage above mode threshold'}else{'Pressure normal'};ThresholdPercent=$threshold;StopTargetGB=([math]::Min([double]$Memory.TotalGB,$safeTarget+$hyst));HysteresisGB=$hyst}
}


function Get-YumGainGB {
    # 5.29.2 (#116): the gain from one memory reading to the next, in GB, never below 0, with its decimals.
    # [math]::Max(0,$b-$a) gives a whole number in Windows PowerShell 5.1 when the first value is a whole number
    # and the second is worked out at run time: a gain of 0.13 GB became 0, and 0.7 GB became 1. So every automatic
    # clean reported its gain in whole GB, and the controller read a real 0.2-0.4 GB gain as "no progress".
    param([double]$From,[double]$To)
    [math]::Max([double]0,[double]($To-$From))
}

function Get-YumGoalNowGB {
    # 5.27.5: the goal automatic care aims for now - the measured game goal while a game runs (Core\Games.ps1).
    if(Get-Command Get-YumEffectiveGoalGB -ErrorAction SilentlyContinue){ return [double](Get-YumEffectiveGoalGB) }
    return [double]$script:Yum.Config.MinimumAvailableGB
}

function Get-YumModeProfile {
    # 5.3.1 retune, based on measurements on a 16 GB Windows 11 machine:
    # - Candidate score = (WS GB * 45) + idle (0-15) + priority + class bonus (Candidate 12, Safe 20).
    #   A typical idle 300-500 MB app scores 40-50, so the old Safe minimum (65) meant Safe mode
    #   never trimmed anything, and Balanced (38) skipped most mid-size idle apps.
    # - Only ~40% of a trimmed working set shows up as Available RAM, and only after 1-2 s, so the
    #   per-pass budgets were far too small to close a real gap.
    # 5.4: per-pass caps raised (were 4/6/10, which silently overrode larger values set in Settings)
    # and defaults raised to 6/10/16 after the 5.3 field test showed trimming could not keep up.
    switch([string]$script:Yum.Config.Mode){
        'Safe' {
            return [pscustomobject]@{Name='Safe';PassLimit=[math]::Min([int]$script:Yum.Config.SafeProcessesPerPass,10);CandidateScoreMinimum=34.0;OptionalApps=0;OptionalServices=0;FollowUpPasses=10;StepDelayMs=350;MaxPassMilliseconds=2200;MaxTrimMBPerPass=1024}
        }
        'Aggressive' {
            return [pscustomobject]@{Name='Aggressive';PassLimit=[math]::Min([int]$script:Yum.Config.AggressiveProcessesPerPass,24);CandidateScoreMinimum=12.0;OptionalApps=2;OptionalServices=0;FollowUpPasses=24;StepDelayMs=125;MaxPassMilliseconds=3200;MaxTrimMBPerPass=4096}
        }
        default {
            return [pscustomobject]@{Name='Balanced';PassLimit=[math]::Min([int]$script:Yum.Config.BalancedProcessesPerPass,16);CandidateScoreMinimum=24.0;OptionalApps=1;OptionalServices=0;FollowUpPasses=16;StepDelayMs=200;MaxPassMilliseconds=2800;MaxTrimMBPerPass=2048}
        }
    }
}

function Get-YumPassLimit {
    return [int](Get-YumModeProfile).PassLimit
}


function Get-YumGamingCleanupProfile {
    param([Parameter(Mandatory)]$BaseProfile)
    switch([string]$BaseProfile.Name){
        'Safe'      { return [pscustomobject]@{Name='Safe-Gaming';PassLimit=1;CandidateScoreMinimum=$BaseProfile.CandidateScoreMinimum;OptionalApps=0;OptionalServices=0;FollowUpPasses=$BaseProfile.FollowUpPasses;StepDelayMs=[math]::Max(400,[int]$script:Yum.Config.GamingCleanupStepDelayMs+100);MaxPassMilliseconds=[math]::Min(550,[int]$script:Yum.Config.GamingCleanupMaxPassMilliseconds);MaxTrimMBPerPass=[math]::Min(128,[int]$script:Yum.Config.GamingCleanupMaxTrimMBPerPass)} }
        'Aggressive' { return [pscustomobject]@{Name='Aggressive-Gaming';PassLimit=3;CandidateScoreMinimum=$BaseProfile.CandidateScoreMinimum;OptionalApps=0;OptionalServices=0;FollowUpPasses=$BaseProfile.FollowUpPasses;StepDelayMs=[math]::Max(200,[int]$script:Yum.Config.GamingCleanupStepDelayMs-75);MaxPassMilliseconds=[math]::Max(850,[int]$script:Yum.Config.GamingCleanupMaxPassMilliseconds+150);MaxTrimMBPerPass=[math]::Max(384,[int]$script:Yum.Config.GamingCleanupMaxTrimMBPerPass+128)} }
        default     { return [pscustomobject]@{Name='Balanced-Gaming';PassLimit=2;CandidateScoreMinimum=$BaseProfile.CandidateScoreMinimum;OptionalApps=0;OptionalServices=0;FollowUpPasses=$BaseProfile.FollowUpPasses;StepDelayMs=[int]$script:Yum.Config.GamingCleanupStepDelayMs;MaxPassMilliseconds=[int]$script:Yum.Config.GamingCleanupMaxPassMilliseconds;MaxTrimMBPerPass=[int]$script:Yum.Config.GamingCleanupMaxTrimMBPerPass} }
    }
}

function Get-YumTrimPlan {
    param(
        [object[]]$Candidates=@(),
        [Parameter(Mandatory)][double]$AvailableGB,
        [Parameter(Mandatory)][double]$TargetGB,
        [Parameter(Mandatory)][int]$PassLimit,
        [Parameter(Mandatory)][int]$MaxTrimMBPerPass,
        [switch]$FallbackMode
    )
    $gapMB=[math]::Max(0.0,($TargetGB-$AvailableGB)*1024.0)
    if($gapMB -le 0){ return @() }
    # 5.3.1: plan in working-set MB, not Available MB. Measured: trimming 726 MB of working set
    # raised Available RAM by ~280-315 MB (~40%) after it settled, so planning working-set MB equal
    # to the Available gap always under-trimmed and the controller stalled into fallback churn.
    # 5.3.2: use the ratio learned on this PC (Get-YumRetentionRatio) when available.
    $retention=0.4; try{ if($null -ne $script:Yum.Config['CleanupExpectedRetention']){ $retention=[double]$script:Yum.Config['CleanupExpectedRetention'] } }catch{}
    try{ if(Get-Command Get-YumRetentionRatio -ErrorAction SilentlyContinue){ $retention=Get-YumRetentionRatio } }catch{}
    $retention=[math]::Min(1.0,[math]::Max(0.15,$retention))
    $gapMB=$gapMB/$retention
    $selected=New-Object System.Collections.Generic.List[object]
    $plannedMB=0.0

    $selectionStrategy=[string]$script:Yum.Config.CleanupSelectionStrategy
    $useAdaptive=(-not $FallbackMode -and ([string]::IsNullOrWhiteSpace($selectionStrategy) -or $selectionStrategy -eq 'AdaptiveSmallestFirstThenLegacyFallback'))

    if(-not $useAdaptive){
        # Legacy/strong fallback: use the older broad ranking once the adaptive
        # path has stalled. Safety filtering still occurs before this planner.
        $ranked=@($Candidates | ForEach-Object {
            $item=$_
            $wsMB=[math]::Max(0,[double]$item.WorkingSet/1MB)
            if($wsMB -le 0){return}
            $cpu=[double]$item.CPU
            $idleBonus=[math]::Max(0,[math]::Min(25,15-$cpu))
            $sizeCenter=[math]::Max(160,[math]::Min(512,([double]$MaxTrimMBPerPass*0.75)))
            $sizeDistance=[math]::Abs($wsMB-$sizeCenter)/$sizeCenter
            $sizeBonus=[math]::Max(0,18-(18*$sizeDistance))
            $largePenalty=if($wsMB -gt 768){[math]::Min(22,($wsMB-768)/128)}else{0}
            $priority=[double]$item.Score + $idleBonus + $sizeBonus - $largePenalty
            [pscustomobject]@{Candidate=$item;Priority=$priority;WorkingSetMB=$wsMB}
        } | Sort-Object Priority -Descending)
    } else {
        # Adaptive path: prefer the smallest reclaimable working sets first,
        # then use safety/idle quality as tie-breakers. This reduces the chance
        # of evicting a large hot working set when several smaller candidates
        # can satisfy the same portion of the target gap.
        $ranked=@($Candidates | ForEach-Object {
            $item=$_
            $wsMB=[math]::Max(0,[double]$item.WorkingSet/1MB)
            if($wsMB -le 0){return}
            $cpu=[double]$item.CPU
            $idleScore=[math]::Max(0,15-[math]::Min(15,$cpu))
            $safety=[double]$item.Score
            [pscustomobject]@{Candidate=$item;Priority=$safety+$idleScore;WorkingSetMB=$wsMB}
        } | Sort-Object WorkingSetMB,@{Expression='Priority';Descending=$true})
        # 5.3.0: was "Sort-Object WorkingSetMB,Priority -Ascending"; -Ascending does not exist, so every
        # adaptive trim plan threw and automatic cleanup could never select a process.
    }

    foreach($entry in @($ranked)){
        if($selected.Count -ge $PassLimit -or $plannedMB -ge $gapMB){break}
        $wsMB=[double]$entry.WorkingSetMB
        if(($plannedMB + $wsMB) -gt $MaxTrimMBPerPass){continue}
        # Do not require the process working set to fit entirely inside the
        # remaining gap. A working-set trim is a request, not a promise to
        # reclaim the full working set, and refusing the only eligible
        # candidate can make the target mathematically unreachable.
        # Permit the first eligible candidate to exceed the remaining gap,
        # provided it stays inside the per-pass safety budget. After that,
        # keep the normal gap-aware selection rule to limit overshoot.
        $overshootMB=128.0; try{$overshootMB=[math]::Max(32,[double]$script:Yum.Config.CleanupTargetOvershootMB)}catch{}
        # 5.3.0: the first candidate is bounded only by the per-pass safety budget, as described above.
        # Previously it was also capped at gap+overshoot, so one large idle process could never be
        # chosen when Available RAM was only slightly below target.
        $allowedMB=if($selected.Count -eq 0){[double]$MaxTrimMBPerPass}else{[math]::Min([double]$MaxTrimMBPerPass,$gapMB+$overshootMB)}
        if(($plannedMB + $wsMB) -gt $allowedMB){continue}
        $already=$false
        foreach($x in $selected.ToArray()){
            try { if([int]$x.Process.Id -eq [int]$entry.Candidate.Process.Id){$already=$true;break} } catch {}
        }
        if($already){continue}
        [void]$selected.Add($entry.Candidate)
        $plannedMB += $wsMB
    }
    # 5.13.1: a program bigger than the per-pass budget could never be chosen, so one large browser tab
    # (measured here: a 2.7 GB Chrome renderer, the highest-scored candidate) was skipped forever while
    # small programs were trimmed, refilled, and the goal was never reached. Now, if the plan still
    # falls short, the best such program is trimmed PARTIALLY - only what the budget and gap allow.
    if($plannedMB -lt $gapMB -and $selected.Count -lt $PassLimit){
        $roomMB=[math]::Min([double]$MaxTrimMBPerPass-$plannedMB,($gapMB-$plannedMB)+128.0)
        if($roomMB -ge 128){
            $big=@($ranked | Where-Object { [double]$_.WorkingSetMB -gt [double]$MaxTrimMBPerPass } | Sort-Object @{Expression='Priority';Descending=$true} | Select-Object -First 1)
            if($big.Count -eq 1){
                $c=$big[0].Candidate
                $part=[pscustomobject]@{Process=$c.Process;WorkingSet=$c.WorkingSet;Score=$c.Score;CPU=$c.CPU;TrimMB=[math]::Round($roomMB)}
                foreach($p in $c.PSObject.Properties){ if(-not $part.PSObject.Properties[$p.Name]){ $part | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value } }
                [void]$selected.Add($part)
            }
        }
    }
    return $selected.ToArray()
}

function Get-YumIntelligentServiceCandidates {
    param([double]$AvailableGB,[double]$TargetGB,[int]$MaxStops=2)
    if(-not [bool]$script:Yum.Config.IntelligentServiceCleanupEnabled){return @()}
    if(($TargetGB-$AvailableGB) -lt [double]$script:Yum.Config.IntelligentServiceStopThresholdGB){return @()}
    $rows=New-Object System.Collections.Generic.List[object]
    try {
        foreach($svc in @(Get-Service -ErrorAction SilentlyContinue|Where-Object{$_.Status -eq 'Running'})){
            if($rows.Count -ge $MaxStops){break}
            if($svc.Name -in @('EventLog','RpcSs','DcomLaunch','RpcEptMapper','PlugPlay','Power','ProfSvc','SamSs','Schedule','Winmgmt','BITS','wuauserv','WinDefend','SecurityHealthService','LanmanWorkstation','LanmanServer','Dhcp','Dnscache','NlaSvc','Netman','AudioSrv','Audiosrv','CryptSvc','Winlogon','W32Time')){continue}
            if(-not $svc.CanStop){continue}
            if(@($svc.DependentServices|Where-Object{$_.Status -eq 'Running'}).Count -gt 0){continue}
            $cim=Get-CimInstance Win32_Service -Filter ("Name='{0}'" -f $svc.Name.Replace("'","''")) -ErrorAction SilentlyContinue
            if($null -eq $cim -or [string]$cim.StartMode -ne 'Manual'){continue}
            $path=[string]$cim.PathName;$exe='';if($path -match '^"([^"]+\.exe)'){ $exe=$Matches[1] }elseif($path -match '^([^\s]+\.exe)'){ $exe=$Matches[1] }
            if([string]::IsNullOrWhiteSpace($exe)-or-not(Test-Path -LiteralPath $exe -PathType Leaf)){continue}
            $vi=(Get-Item -LiteralPath $exe -ErrorAction SilentlyContinue).VersionInfo;$company=[string]$vi.CompanyName;$product=[string]$vi.ProductName
            if($company -match '(?i)Microsoft|Windows|NVIDIA|AMD|Intel|Realtek|Qualcomm|Broadcom|Valve|Epic|Riot|Ubisoft|EA|Blizzard|EAC|BattlEye|Discord'){continue}
            [void]$rows.Add([pscustomobject]@{Service=$svc;Name=$svc.Name;DisplayName=$svc.DisplayName;ExecutablePath=$exe;Company=$company;Product=$product;Reason='Manual-start third-party service; no running dependents; not core/security/driver/game vendor.'})
        }
    }catch{}
    $rows.ToArray()
}
function Invoke-YumIntelligentServiceStops {
    param([double]$AvailableGB,[double]$TargetGB)
    $max=2;try{$max=[math]::Max(0,[int]$script:Yum.Config.IntelligentServiceMaxStopsPerSession)}catch{};$count=0
    if($max -le 0 -or -not [bool]$script:Yum.Config.IntelligentServiceCleanupEnabled){return 0}
    foreach($item in @(Get-YumIntelligentServiceCandidates -AvailableGB $AvailableGB -TargetGB $TargetGB -MaxStops $max)){
        $result=Invoke-YumIntelligentStopService -Service $item.Service
        if($result.Success){$count++;Write-YumLog ("Intelligent target cleanup stopped service {0} ({1}) — {2}" -f $item.Name,$item.DisplayName,$item.Reason)}
        if($count -ge $max){break}
    }
    $count
}

# 5.29.2 (#119): the "grew back" guard for automatic care.
# What was wrong: the one rule that left a program alone after poor results (below, "5.27.5") ran only while a
# game was detected, and it read results that only the Free RAM / Deep buttons write, measured 1.5 s after the
# trim. Automatic care never recorded how its own trims went. So on the desktop a program in use was emptied,
# grew straight back, and was emptied again every time its 60 s wait ended - for as long as the goal was missed.
# Now every trim made through this engine is judged about 30 s later (RegrowJudgeSeconds): if half or more of what
# was taken is back in the program, automatic care leaves it alone for 15 minutes, then 60, then 4 hours. A program
# whose last trim has not been judged yet is not trimmed again automatically. That includes a trim the person asked
# for (a forced first pass): a program that grew straight back after their click would grow back after an automatic
# trim too. Their own clicks are never held back by it. The same holds while a game runs. Kept in memory only.
function Get-YumTrimWatch {
    if($null -eq $script:Yum['TrimWatch']){ $script:Yum['TrimWatch']=@{} }
    $script:Yum['TrimWatch']
}

function Add-YumTrimWatch {
    param([Parameter(Mandatory)][int]$ProcessId,[int64]$StartTicks=0,[string]$Name='',[int64]$BeforeBytes=0,[int64]$AfterBytes=0,[datetime]$Now=(Get-Date))
    try{
        $watch=Get-YumTrimWatch; $key=[string]$ProcessId; $poor=0
        if($watch.ContainsKey($key) -and [int64]$watch[$key].StartTicks -eq $StartTicks){ $poor=[int]$watch[$key].Poor }
        $watch[$key]=[pscustomobject]@{ProcessId=$ProcessId;StartTicks=$StartTicks;Name=$Name;BeforeBytes=$BeforeBytes;AfterBytes=$AfterBytes;At=$Now;Pending=$true;Poor=$poor;Until=[datetime]::MinValue}
    }catch{}
}

function Update-YumTrimWatch {
    # The "next look". Returns how many trims it judged. -WorkingSetOf lets a test stand in for Windows: it gets
    # the process id and start time and returns the working set in bytes, or -1 when the program is gone.
    param([datetime]$Now=(Get-Date),[scriptblock]$WorkingSetOf=$null)
    $judged=0
    try{
        $watch=Get-YumTrimWatch
        if($watch.Count -eq 0){ return 0 }
        $judgeAfter=30.0; try{ if($null -ne $script:Yum.Config['RegrowJudgeSeconds']){ $judgeAfter=[math]::Max(0.0,[math]::Min(300.0,[double]$script:Yum.Config['RegrowJudgeSeconds'])) } }catch{}
        foreach($key in @($watch.Keys)){
            $entry=$watch[$key]
            if(-not [bool]$entry.Pending){
                # A settled entry is kept while it leaves the program alone, and one day longer so the next poor
                # result still counts as the second or third one.
                if([int]$entry.Poor -le 0 -or ($Now-[datetime]$entry.Until).TotalHours -ge 24){ $watch.Remove($key) }
                continue
            }
            $age=($Now-[datetime]$entry.At).TotalSeconds
            if($age -lt $judgeAfter){ continue }
            # Not looked at for ten minutes (the PC slept, or monitoring was off): too late to say "straight back".
            if($age -gt ($judgeAfter+600.0)){ $entry.Pending=$false; if([int]$entry.Poor -le 0){ $watch.Remove($key) }; continue }
            $nowBytes=[int64]-1
            try{
                if($null -ne $WorkingSetOf){ $nowBytes=[int64](& $WorkingSetOf ([int]$entry.ProcessId) ([int64]$entry.StartTicks)) }
                else{ $proc=Get-Process -Id ([int]$entry.ProcessId) -ErrorAction Stop; if([int64]$entry.StartTicks -le 0 -or (Get-YumProcessStartTicks $proc) -eq [int64]$entry.StartTicks){ $nowBytes=[int64]$proc.WorkingSet64 } }
            }catch{ $nowBytes=[int64]-1 }
            if($nowBytes -lt 0){ $watch.Remove($key); continue }   # it closed, or its number went to another program
            $takenBytes=[double]([int64]$entry.BeforeBytes-[int64]$entry.AfterBytes)
            if($takenBytes -lt 16MB){ $entry.Pending=$false; if([int]$entry.Poor -le 0){ $watch.Remove($key) }; continue }   # too little was taken to judge
            $backBytes=[math]::Max(0.0,[double]($nowBytes-[int64]$entry.AfterBytes))
            $judged++
            if(($backBytes/$takenBytes) -ge 0.5){
                $entry.Poor=[int]$entry.Poor+1; $entry.Pending=$false
                $minutes=@(15,60,240)[[math]::Min([int]$entry.Poor,3)-1]
                $entry.Until=$Now.AddMinutes($minutes)
                try{Write-YumLog ('Left alone: {0} PID {1} took back {2:N0} of the {3:N0} MB that were freed; no automatic trim of it for {4} min.' -f [string]$entry.Name,[int]$entry.ProcessId,($backBytes/1MB),($takenBytes/1MB),$minutes)}catch{}
            } else { $watch.Remove($key) }   # it stayed out: a good result, earlier poor ones are forgotten
        }
    }catch{ try{Write-YumLogException -Context 'Trim watch failed' -Exception $_.Exception}catch{} }
    $judged
}

function Test-YumTrimWatchBlocked {
    # $true while a program's last trim waits to be judged, or while it is being left alone.
    param([Parameter(Mandatory)][int]$ProcessId,[int64]$StartTicks=0,[datetime]$Now=(Get-Date))
    try{
        $watch=Get-YumTrimWatch; $key=[string]$ProcessId
        if(-not $watch.ContainsKey($key)){ return $false }
        $entry=$watch[$key]
        if($StartTicks -gt 0 -and [int64]$entry.StartTicks -gt 0 -and [int64]$entry.StartTicks -ne $StartTicks){ $watch.Remove($key); return $false }
        return ([bool]$entry.Pending -or [datetime]$entry.Until -gt $Now)
    }catch{ return $false }
}

function Get-YumInUseTrimMB {
    # 5.29.2 (#119): a program that is working right now is not emptied whole for a small gap. Returns how many MB
    # to take from it instead, or 0 when the gap is big enough that the whole working set is wanted anyway.
    # "Working right now" = 0.5 % of the processor or more in the last reading (the window in front and the game
    # are never candidates at all).
    param([double]$WorkingSetMB,[double]$Cpu,[double]$GapMB,[double]$Retention=0.4,[double]$OvershootMB=128.0)
    if($Cpu -lt 0.5 -or $GapMB -le 0 -or $WorkingSetMB -le 0){ return 0.0 }
    $needMB=[math]::Ceiling(($GapMB/[math]::Min(1.0,[math]::Max(0.15,$Retention)))+$OvershootMB)
    if($needMB -ge ($WorkingSetMB-64.0)){ return 0.0 }
    [math]::Max(32.0,[double]$needMB)
}

function Invoke-YumCleanupCore {
    param([switch]$Force,[switch]$FollowUp,[switch]$SafeOnly,[switch]$FallbackMode)
    $entered=$false
    try {
        [System.Threading.Monitor]::Enter($script:Yum.CleanupLock,[ref]$entered)
        if($script:Yum.CleanupRunning){return [pscustomobject]@{Success=$true;Skipped=$true;Reason='Cleanup already running'}}
        $script:Yum.CleanupRunning=$true
        $snapshot=Get-YumSnapshotCopy
        if($null -eq $snapshot -or $null -eq $snapshot.Memory){return [pscustomobject]@{Success=$false;Reason='No telemetry available'}}
        $now=Get-Date
        [void](Update-YumTrimWatch -Now $now)   # 5.29.2 (#119): judge earlier trims before choosing again
        if(-not $Force -and -not $FollowUp -and (($now-$script:Yum.LastCleanup).TotalSeconds -lt [double]$script:Yum.Config.MinimumCleanIntervalSeconds)){return [pscustomobject]@{Success=$true;Skipped=$true;Reason='Cooldown'}}
        if($SafeOnly){$effectiveMode='Safe'}else{$effectiveMode=[string]$script:Yum.Config.Mode}
        $decision=Get-YumPressureDecision -Memory $snapshot.Memory -Mode $effectiveMode
        # 5.14: CPU used by programs CPU care is holding back (Below Normal / Idle) does not count here. They
        # only use CPU nobody else wants, so a held-back background hog no longer pauses RAM care for as long
        # as it runs (measured complaint: changing CPU care seemed to stop RAM cleaning).
        $cpuForSafety=[double]$snapshot.CPU
        try{ $cb=$script:Yum['CpuBalance']; if($null -ne $cb -and $null -ne $cb.Restrained){ $held=0.0; $rh=$cb.Restrained; [System.Threading.Monitor]::Enter($rh.SyncRoot); try{ $ra=New-Object object[] ($rh.Count); $rh.Values.CopyTo($ra,0) }finally{ [System.Threading.Monitor]::Exit($rh.SyncRoot) }; foreach($r in $ra){ try{$held+=[double]$r.LastPercent}catch{} }; $cpuForSafety=[math]::Max(0.0,$cpuForSafety-$held) } }catch{}
        if(-not $decision.Emergency -and $cpuForSafety -ge [double]$script:Yum.Config.MaxCPUPercent){return [pscustomobject]@{Success=$true;Skipped=$true;Reason='CPU safety limit'}}
        if(-not $Force -and -not $decision.ShouldClean){return [pscustomobject]@{Success=$true;Skipped=$true;Reason=$decision.Reason}}

        $before=[double]$snapshot.Memory.AvailableGB
        $fg=[int]$snapshot.ForegroundProcessId
        $gamePid=Get-YumGamePidToProtect -Snapshot $snapshot
        $candidates=Get-YumCandidateProcesses -ForegroundPid $fg -GamePid $gamePid -Mode $effectiveMode
        if($SafeOnly){$profile=[pscustomobject]@{Name='Safe';PassLimit=2;CandidateScoreMinimum=35.0;OptionalApps=0;OptionalServices=0;FollowUpPasses=8;StepDelayMs=[math]::Max(300,[int]$script:Yum.Config.CleanupStepDelayMs+150);MaxPassMilliseconds=[math]::Min(600,[int]$script:Yum.Config.CleanupMaxPassMilliseconds);MaxTrimMBPerPass=[math]::Min(192,[int]$script:Yum.Config.CleanupMaxTrimMBPerPass)}}else{$profile=Get-YumModeProfile}
        if($gamePid -gt 0){$profile=Get-YumGamingCleanupProfile -BaseProfile $profile}
        if($FallbackMode -and -not $SafeOnly){
            $fallbackPassLimit=[int]$script:Yum.Config.FallbackProcessesPerPass
            $fallbackMaxTrim=[int]$script:Yum.Config.FallbackMaxTrimMBPerPass
            $fallbackMinScore=[double]$script:Yum.Config.FallbackCandidateScoreMinimum
            if($decision.Emergency){$fallbackPassLimit=[math]::Min($fallbackPassLimit+1,6);$fallbackMaxTrim=[math]::Max($fallbackMaxTrim,768)}
            $limit=$fallbackPassLimit
            $maxTrimForPass=$fallbackMaxTrim
            $scoreFloor=$fallbackMinScore
        } else {
            $limit=$profile.PassLimit
            if($decision.Emergency){$limit=[math]::Min($limit+1,6)}
            $maxTrimForPass=[int]$profile.MaxTrimMBPerPass
            $scoreFloor=[double]$profile.CandidateScoreMinimum
        }
        $eligible=@($candidates | Where-Object {$_.Score -ge $scoreFloor})
        # 5.3.1: per-process cooldown. 5.2.x checked ProcessCleanupTimes but never wrote it, and
        # skipped the check on follow-up passes, so a hot process (e.g. a busy browser tab) was
        # trimmed on every pass, faulted straight back in, and the user felt it as lag.
        # Keyed by PID (not name) so one cooling chrome.exe does not block every other chrome.exe.
        # A user-forced first pass may ignore the cooldown; automatic and follow-up passes never do.
        $cooldownSeconds=60.0;try{$cooldownSeconds=[math]::Max(5.0,[double]$script:Yum.Config.ProcessCooldownSeconds)}catch{}
        $nowCool=Get-Date
        foreach($k in @($script:Yum.ProcessCleanupTimes.Keys)){ if((($nowCool-[datetime]$script:Yum.ProcessCleanupTimes[$k]).TotalSeconds) -ge $cooldownSeconds){ $script:Yum.ProcessCleanupTimes.Remove($k) } }
        if(-not ($Force -and -not $FollowUp)){
            $eligible=@($eligible | Where-Object { -not $script:Yum.ProcessCleanupTimes.ContainsKey([string][int]$_.Process.Id) })
            # 5.29.2 (#119): nor a program whose last trim is not judged yet, or that grew straight back.
            $eligible=@($eligible | Where-Object { $ticks=[int64]0; try{ if($_.PSObject.Properties['StartTicks']){ $ticks=[int64]$_.StartTicks } }catch{}; -not (Test-YumTrimWatchBlocked -ProcessId ([int]$_.Process.Id) -StartTicks $ticks -Now $nowCool) })
        }
        # 5.27.5: while a game runs, programs that grew straight back before (learned on this PC: 2+ samples, under
        # 10% of the trim stayed free) are left alone - trimming them only costs them page faults, mid-game.
        if($gamePid -gt 0 -and -not $decision.Emergency){
            $eligible=@($eligible | Where-Object { $keep=$true; try{ $l=Get-YumReclaimLearningForProcess -Process $_.Process; if([int]$l.Samples -ge 2 -and [double]$l.EwmaGainRatio -lt 0.10){ $keep=$false } }catch{}; $keep })
        }
        $selected=@(Get-YumTrimPlan -Candidates $eligible -AvailableGB $before -TargetGB ([double]$decision.StopTargetGB) -PassLimit $limit -MaxTrimMBPerPass $maxTrimForPass -FallbackMode:$FallbackMode)
        if($SafeOnly -and $selected.Count -eq 0){return [pscustomobject]@{Success=$true;Skipped=$false;Reason='Safe optimization found no eligible low-risk working sets within the gradual reclaim budget.';Candidates=@();BeforeAvailableGB=$before;AfterAvailableGB=$before;AvailableImprovementGB=0.0;WorkingSetReduced=0;Processes=0}}
        $gameActive=($gamePid -gt 0)
        $allowOptional=(-not $gameActive -and -not $SafeOnly)
        $remainingGapMB=[math]::Max(0.0,([double]$decision.StopTargetGB-$before)*1024.0)
        # 5.15 (audit F2): automatic care closes a listed program only if the user turned on AutoCloseOptionalApps.
        # Before, it could close Widgets / Steam or Epic web helpers although the app promises "trim, do not close".
        $autoClose=$false;try{$autoClose=[bool]$script:Yum.Config['AutoCloseOptionalApps']}catch{}
        if($allowOptional -and $autoClose -and $remainingGapMB -gt 0 -and [bool]$script:Yum.Config.EnableOptionalBackgroundCleanup){
            $optionalApps=@(Get-YumOptionalBackgroundProcessCandidates -ForegroundPid $fg -GamePid $gamePid | Where-Object {[double]$_.WorkingSet/1MB -le $remainingGapMB} | Sort-Object WorkingSet -Descending | Select-Object -First $profile.OptionalApps)
        }else{$optionalApps=@()}
        # Optional services are intentionally excluded from target reclaim; stopping a service has no reliable WorkingSet estimate and can overshoot the target.
        $optionalServices=@()
        $rows=New-Object System.Collections.Generic.List[object]

        $reduced=[int64]0;$used=0;$passStarted=Get-Date
        foreach($svc in $optionalServices){
            if((((Get-Date)-$passStarted).TotalMilliseconds) -ge [double]$profile.MaxPassMilliseconds){break}
            $current=Get-YumSnapshotCopy
            if($current -and $current.Memory.AvailableGB -ge [double]$decision.StopTargetGB){break}
            $r=Invoke-YumStopOptionalService -Service $svc.Service
            if($r.Success){$used++;[void]$rows.Add([pscustomobject]@{Time=(Get-Date).ToString('HH:mm:ss.fff');Type='Service';PID=0;Process=$svc.Name;BeforeMB=0;AfterMB=0;ReducedMB=0;Action='Stopped approved service';Result=if($r.Success){'Completed'}else{'Failed'};Reason=$r.Reason})}
            Start-Sleep -Milliseconds ([int]$profile.StepDelayMs)
            $fresh=Get-YumMemoryTelemetry
            if($fresh){Update-YumSnapshotMemory -Memory $fresh}
            if($fresh -and $fresh.AvailableGB -ge [double]$decision.StopTargetGB){break}
        }
        foreach($app in $optionalApps){
            if((((Get-Date)-$passStarted).TotalMilliseconds) -ge [double]$profile.MaxPassMilliseconds){break}
            $current=Get-YumSnapshotCopy
            if($current -and $current.Memory.AvailableGB -ge [double]$decision.StopTargetGB){break}
            if($current){
                $gapMB=[math]::Max(0.0,([double]$decision.StopTargetGB-[double]$current.Memory.AvailableGB)*1024.0)
                if(([double]$app.WorkingSet/1MB) -gt $gapMB){break}
            }
            $r=Invoke-YumStopOptionalBackgroundProcess -Process $app.Process
            if($r.Success){$used++;[void]$rows.Add([pscustomobject]@{Time=(Get-Date).ToString('HH:mm:ss.fff');Type='Optional App';PID=$app.Process.Id;Process=$app.Process.ProcessName;BeforeMB=[math]::Round($app.WorkingSet/1MB);AfterMB=0;ReducedMB=0;Action='Closed cooperatively';Result=if($r.Success){'Completed'}else{'Failed'};Reason=$r.Reason})}
            Start-Sleep -Milliseconds ([int]$profile.StepDelayMs)
            $fresh=Get-YumMemoryTelemetry
            if($fresh){Update-YumSnapshotMemory -Memory $fresh}
            if($fresh -and $fresh.AvailableGB -ge [double]$decision.StopTargetGB){break}
        }
        foreach($item in $selected){
            if((((Get-Date)-$passStarted).TotalMilliseconds) -ge [double]$profile.MaxPassMilliseconds){break}
            $current=Get-YumSnapshotCopy
            if($current -and $current.Memory.AvailableGB -ge [double]$decision.StopTargetGB){break}
            # 5.15 (audit F3): act only if this PID is still the process the candidate was built from.
            $tk=[int64]0;try{if($item.PSObject.Properties['StartTicks']){$tk=[int64]$item.StartTicks}}catch{}
            if(-not (Test-YumSameProcess -ProcessId ([int]$item.Process.Id) -StartTicks $tk)){ try{Write-YumLog ('Skipped PID {0}: it is no longer the process that was chosen (exited or PID reused).' -f $item.Process.Id)}catch{}; continue }
            $partialMB=0;try{if($item.PSObject.Properties['TrimMB']){$partialMB=[double]$item.TrimMB}}catch{}
            # 5.29.2 (#119): a program that is working right now gives only what the gap still needs.
            if($partialMB -le 0 -and -not $decision.Emergency){
                try{
                    $availNow=$before; if($current){ $availNow=[double]$current.Memory.AvailableGB }
                    $keepRatio=0.4; try{ if(Get-Command Get-YumRetentionRatio -ErrorAction SilentlyContinue){ $keepRatio=[double](Get-YumRetentionRatio) } }catch{}
                    $partialMB=Get-YumInUseTrimMB -WorkingSetMB ([double]$item.WorkingSet/1MB) -Cpu ([double]$item.CPU) -GapMB (([double]$decision.StopTargetGB-$availNow)*1024.0) -Retention $keepRatio
                }catch{ $partialMB=0 }
            }
            if($partialMB -gt 0){ $r=Invoke-YumReduceWorkingSet -Process $item.Process -ReduceBytes ([int64]($partialMB*1MB)) }
            else{ $r=Invoke-YumEmptyWorkingSet -Process $item.Process }
            # Record the attempt (success or failure) so neither a hot process nor one we cannot
            # open is retried on every pass.
            try{$script:Yum.ProcessCleanupTimes[[string][int]$item.Process.Id]=Get-Date}catch{}
            if($r.Success){ Add-YumTrimWatch -ProcessId ([int]$item.Process.Id) -StartTicks $tk -Name ([string]$item.Process.ProcessName) -BeforeBytes ([int64]$r.Before) -AfterBytes ([int64]$r.After) }
            if($r.Success){$reduced+=[int64]$r.Reduced;$used++;[void]$rows.Add([pscustomobject]@{Time=(Get-Date).ToString('HH:mm:ss.fff');Type='Process';PID=$item.Process.Id;Process=$item.Process.ProcessName;BeforeMB=[math]::Round($r.Before/1MB);AfterMB=[math]::Round($r.After/1MB);ReducedMB=[math]::Round($r.Reduced/1MB);Action='Trimmed';Result=if($r.Success){'Completed'}else{'Failed'}});Write-YumLog ("Trimmed {0} PID {1}: {2:N0} MB -> {3:N0} MB; reduced {4:N0} MB" -f $item.Process.ProcessName,$item.Process.Id,($r.Before/1MB),($r.After/1MB),($r.Reduced/1MB))}else{Write-YumLog ("Trim failed for {0} PID {1}; Win32Error={2}" -f $item.Process.ProcessName,$item.Process.Id,$r.Win32Error)}
            Start-Sleep -Milliseconds ([int]$profile.StepDelayMs)
            $fresh=Get-YumMemoryTelemetry
            if($fresh){Update-YumSnapshotMemory -Memory $fresh}
        }
        $afterSnapshot=Get-YumSnapshotCopy
        if($afterSnapshot){$after=[double]$afterSnapshot.Memory.AvailableGB}else{$after=$before}
        $improvement=Get-YumGainGB -From $before -To $after
        $script:Yum.LastCleanup=$now;$script:Yum.CleanCount++;$script:Yum.TotalWorkingSetReduced+=$reduced;$script:Yum.TotalAvailableImprovement+=$improvement
        [pscustomobject]@{Success=$true;Skipped=$false;Preview=$false;Reason=$decision.Reason;BeforeAvailableGB=$before;AfterAvailableGB=$after;TargetGB=[double]$decision.StopTargetGB;TargetReached=($after -ge [double]$decision.StopTargetGB);AvailableImprovementGB=$improvement;WorkingSetReduced=$reduced;Processes=$used;Candidates=$rows.ToArray()}
    } catch { Write-YumLogException -Context 'Cleanup failed' -Exception $_.Exception; return [pscustomobject]@{Success=$false;Skipped=$false;Reason=$_.Exception.Message} }
    finally { if($script:Yum){$script:Yum.CleanupRunning=$false}; if($entered){[System.Threading.Monitor]::Exit($script:Yum.CleanupLock)} }
}

function Update-YumSnapshotMemory {
    param([Parameter(Mandatory)]$Memory)
    [System.Threading.Monitor]::Enter($script:Yum.CacheLock)
    try {
        # 5.3.0: readers use Get-YumSnapshotCopy, which prefers TelemetryCache['Snapshot'].
        # Writing only $script:Yum.Snapshot was immediately overwritten by the stale cache copy.
        $base=$script:Yum.TelemetryCache['Snapshot'];if($null -eq $base){$base=$script:Yum.Snapshot}
        if($null -ne $base){
            $next=[pscustomobject]@{Timestamp=Get-Date;Memory=$Memory;CPU=$base.CPU;GPU3D=$base.GPU3D;ForegroundProcessId=$base.ForegroundProcessId;Game=$base.Game}
        } else {
            $next=[pscustomobject]@{Timestamp=Get-Date;Memory=$Memory;CPU=0.0;GPU3D=0.0;ForegroundProcessId=0;Game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false}}
        }
        $script:Yum.Snapshot=$next;$script:Yum.SnapshotVersion++
        $script:Yum.TelemetryCache['Snapshot']=$next
    } finally {[System.Threading.Monitor]::Exit($script:Yum.CacheLock)}
}



function Request-YumCleanup {
    param([switch]$Force,[switch]$SafeOnly)
    [System.Threading.Monitor]::Enter($script:Yum.RequestLock)
    try {$script:Yum.CleanupRequested=$true;$script:Yum.CleanupForceRequested=([bool]$Force);$script:Yum.CleanupSafeOnlyRequested=([bool]$SafeOnly)} finally {[System.Threading.Monitor]::Exit($script:Yum.RequestLock)}
    return [pscustomobject]@{Queued=$true;Success=$true;SafeOnly=[bool]$SafeOnly}
}

function Request-YumSafeOptimization {
    [System.Threading.Monitor]::Enter($script:Yum.RequestLock)
    try {
        $script:Yum.CleanupRequested=$true
        $script:Yum.CleanupForceRequested=$true
        $script:Yum.CleanupSafeOnlyRequested=$true
    } finally {[System.Threading.Monitor]::Exit($script:Yum.RequestLock)}
    # The controller worker runs for the whole app session (started with the main UI), so a
    # one-shot controller is no longer needed. Start it defensively if it is not running.
    try { Start-YumControllerWorker } catch { Write-YumLogException -Context 'Safe optimization controller start failed' -Exception $_.Exception }
    return [pscustomobject]@{Queued=$true;Success=$true;SafeOnly=$true;OneShotController=$false}
}

function Invoke-YumCleanup {
    param([switch]$Force)
    return Request-YumCleanup -Force:$Force
}

function Invoke-YumCleanupToTarget {
    param([switch]$Force,[switch]$SafeOnly)
    $snapshot=Get-YumSnapshotCopy
    if($null -eq $snapshot -or $null -eq $snapshot.Memory){return [pscustomobject]@{Success=$false;Reason='No telemetry available';TargetReached=$false;BeforeAvailableGB=0;AfterAvailableGB=0;TargetGB=(Get-YumGoalNowGB);WorkingSetReduced=0;AvailableImprovementGB=0;Processes=0;Candidates=@()}}
    $target=Get-YumGoalNowGB
    $before=[double]$snapshot.Memory.AvailableGB
    $safeOnlyRequested=([bool]$SafeOnly -or [bool]$script:Yum.CleanupSafeOnlyRequested)
    if($safeOnlyRequested){$profile=[pscustomobject]@{Name='Safe';PassLimit=[int]$script:Yum.Config.SafeProcessesPerPass;CandidateScoreMinimum=65.0;OptionalApps=0;OptionalServices=0;FollowUpPasses=1}}else{$profile=Get-YumModeProfile}
    if($before -ge $target -and -not $safeOnlyRequested){return [pscustomobject]@{Success=$true;Skipped=$true;Preview=$false;Reason='Target already reached';BeforeAvailableGB=$before;AfterAvailableGB=$before;TargetGB=$target;TargetReached=$true;TargetShortfallGB=0;AvailableImprovementGB=0;WorkingSetReduced=0;Processes=0;Candidates=@()}}

    $previous=$before
    $stalled=0
    $stopReason='Target not yet reached.'
    $allRows=New-Object System.Collections.Generic.List[object]
    $totalReduced=[int64]0
    $totalProcesses=0
    $adaptivePasses=[int]$profile.FollowUpPasses
    $fallbackUsed=$false
    $fallbackReducedSession=[int64]0
    $serviceStops=0
    # 5.29.2 (#119, QA F1): count the passes that really ran. A pass skipped for the CPU safety limit, a clean
    # already running or the cooldown still reports Success; the controller must not count such a clean as a miss.
    $corePassesRun=0
    $skipReason=$null
    $assistRan=$false
    if(-not $safeOnlyRequested -and [bool]$script:Yum.Config.IntelligentServiceCleanupEnabled -and ($target-$before) -ge [double]$script:Yum.Config.IntelligentServiceStopThresholdGB){
        $serviceStops=Invoke-YumIntelligentServiceStops -AvailableGB $before -TargetGB $target
        if($serviceStops -gt 0){$freshSvc=Get-YumMemoryTelemetry;if($freshSvc){Update-YumSnapshotMemory -Memory $freshSvc;$beforeSvc=[double]$freshSvc.AvailableGB}else{$beforeSvc=$before};if($beforeSvc -ge $target){return [pscustomobject]@{Success=$true;Skipped=$false;Preview=$false;Reason='Target reached after intelligent optional-service reclamation';StopReason='Target reached';TargetShortfallGB=0;BeforeAvailableGB=$before;AfterAvailableGB=$beforeSvc;TargetGB=$target;TargetReached=$true;AvailableImprovementGB=(Get-YumGainGB -From $before -To $beforeSvc);WorkingSetReduced=0;Processes=0;ServiceStops=$serviceStops;FallbackUsed=$false;Candidates=@()}}}
    }

    # Phase 1: low-stutter adaptive cleanup.
    for($pass=0;$pass -lt $adaptivePasses;$pass++){
        # 5.7 (found by the full UI test): a Free RAM / Deep / hotkey request waited behind every remaining
        # automatic pass (up to minutes with an out-of-reach goal). Yield to it immediately.
        if($null -ne $script:Yum.ReclaimRequest){$stopReason='Stopped early so Free RAM now / Deep reclaim can run.';break}
        $last=Invoke-YumCleanupCore -Force:$Force -FollowUp:($pass -gt 0) -SafeOnly:$safeOnlyRequested -FallbackMode:$false
        $lastSkipped=$false;if($last -and $last.PSObject.Properties['Skipped']){$lastSkipped=[bool]$last.Skipped}; if($last -and [bool]$last.Success -and -not $lastSkipped){$corePassesRun++}elseif($lastSkipped){$skipReason=[string]$last.Reason}
        if($last -and $last.Candidates){foreach($r in @($last.Candidates)){[void]$allRows.Add($r)}}
        if($last){$totalReduced += [int64]$last.WorkingSetReduced;$totalProcesses += [int]$last.Processes}
        if($null -eq $last -or -not $last.Success){break}
        if($last -and [int]$last.Processes -eq 0 -and @($last.Candidates).Count -eq 0){break}
        # 5.3.1: let trimmed pages settle before judging the pass. Measured on Windows 11: a trim
        # shows +41 MB Available immediately but +290 MB after ~2 s. Measuring immediately made
        # every pass look like a stall and pushed the controller into fallback churn.
        if([int]$last.Processes -gt 0){
            $settleMs=1500;try{if($null -ne $script:Yum.Config['CleanupSettleMilliseconds']){$settleMs=[int]$script:Yum.Config['CleanupSettleMilliseconds']}}catch{}
            Start-Sleep -Milliseconds ([math]::Min(5000,[math]::Max(0,$settleMs)))
        }
        $fresh=Get-YumMemoryTelemetry
        if($fresh){Update-YumSnapshotMemory -Memory $fresh}
        $current=if($fresh){[double]$fresh.AvailableGB}else{$previous}
        if([int]$last.Processes -gt 0 -and (Get-Command Update-YumGlobalRetention -ErrorAction SilentlyContinue)){Update-YumGlobalRetention -AvailableGainGB ($current-$previous) -TrimmedMB ([double]$last.WorkingSetReduced/1MB)}
        # Aim for goal + hysteresis while passes are still gaining; the fallback/assist below only engage
        # when Available is under the goal itself.
        $aim=$target;try{$aim=$target+[math]::Max(0.0,[math]::Min(2.0,[double]$script:Yum.Config['TargetHysteresisGB']))}catch{}
        if($current -ge $aim){$stopReason='Target reached during adaptive cleanup.';break}
        if($current -ge $target -and ($current-$previous) -le 0.01){$stopReason='Target reached; no further gain toward the hysteresis margin.';break}
        $gain=$current-$previous
        if($gain -le 0.01){$stalled++}else{$stalled=0}
        if($stalled -ge [int]$script:Yum.Config.FallbackStallPasses){$stopReason='Adaptive cleanup stalled; entering configured fallback.';break}
        $previous=$current
        if($pass -lt ($adaptivePasses-1)){Start-Sleep -Milliseconds ([int][math]::Max(75,([double]$script:Yum.Config.ControllerNoGainBackoffSeconds*100)))}
    }

    $fresh=Get-YumMemoryTelemetry
    if($fresh){Update-YumSnapshotMemory -Memory $fresh}
    $afterAdaptive=if($fresh){[double]$fresh.AvailableGB}else{$previous}

    # 5.4 memory-area assist: trimming alone could not keep up with memory regrowth after a Deep reclaim
    # (log: "Target not reachable" every 30-120 s at 8.5-8.9 GB of a 9 GB goal). Trimming the system file
    # cache and flushing the modified list moves cached/dirty pages into Available without dropping the
    # cache. Administrator only, never while a game runs, at most once per AutoMemoryAreaAssistSeconds.
    $assistGainGB=0.0
    if($afterAdaptive -lt $target -and -not $safeOnlyRequested -and $null -eq $script:Yum.ReclaimRequest){
        $assistEnabled=$true;try{if($script:Yum.Config.Contains('AutoMemoryAreaAssist')){$assistEnabled=[bool]$script:Yum.Config['AutoMemoryAreaAssist']}}catch{}
        $assistEvery=600.0;try{if($script:Yum.Config.Contains('AutoMemoryAreaAssistSeconds')){$assistEvery=[math]::Max(120.0,[double]$script:Yum.Config['AutoMemoryAreaAssistSeconds'])}}catch{}
        $lastAssist=[datetime]::MinValue;try{if($script:Yum.Contains('LastMemoryAreaAssist')){$lastAssist=[datetime]$script:Yum.LastMemoryAreaAssist}}catch{}
        $gameNow=((Get-YumGamePidToProtect) -gt 0)
        if($assistEnabled -and -not $gameNow -and ((Get-Date)-$lastAssist).TotalSeconds -ge $assistEvery -and (Test-YumIsElevated)){
            $script:Yum.LastMemoryAreaAssist=Get-Date
            $assistRan=$true
            $assistBefore=$afterAdaptive
            $c1=Invoke-YumNativeMemoryCommand -Command TrimSystemFileCache
            # 5.15 (audit F1): automatic care no longer flushes the modified page list. Mem Reduct and WinMemClean
            # keep that "freeze-prone" step out of automatic cleaning: it forces page-file writes and the pages
            # then fault back from disk. Deep reclaim (user-pressed) still does it. File-cache trim runs at most
            # every AutoMemoryAreaAssistSeconds (default 600 s, was 45 s).
            $c2=$null
            # 5.12: combine identical pages too, at most every 30 min (measured +0.26 GB the first time).
            try{ $lc=[datetime]::MinValue;if($null -ne $script:Yum['LastMemoryCombine']){$lc=[datetime]$script:Yum['LastMemoryCombine']}; $co=$true;if($script:Yum.Config.Contains('ReclaimCombineMemory')){$co=[bool]$script:Yum.Config['ReclaimCombineMemory']}; if($co -and ((Get-Date)-$lc).TotalMinutes -ge 30){$cbr=Invoke-YumCombineMemory;$script:Yum['LastMemoryCombine']=Get-Date;try{Write-YumLog ('Memory-area assist: '+[string]$cbr.Reason)}catch{}} }catch{}
            Start-Sleep -Milliseconds 400
            $fresh=Get-YumMemoryTelemetry
            if($fresh){Update-YumSnapshotMemory -Memory $fresh;$afterAdaptive=[double]$fresh.AvailableGB}
            $assistGainGB=[math]::Max(0.0,$afterAdaptive-$assistBefore)
            try{Write-YumLog ('Memory-area assist: system file cache {0}, modified list {1}; Available {2:N2} -> {3:N2} GB (+{4:N2} GB).' -f $(if($c1.Success){'trimmed'}else{'skipped'}),$(if($null -ne $c2 -and $c2.Success){'flushed'}else{'skipped'}),$assistBefore,$afterAdaptive,$assistGainGB)}catch{}
            [void]$allRows.Add([pscustomobject]@{Name='System file cache';PID='—';Process='Memory areas';Score=0;Action='Memory-area assist';Result=$(if($c1.Success){'Completed'}else{'Skipped'});Reason=$c1.Reason;WorkingSetMB=0;ReducedMB=[math]::Round($assistGainGB*1024,0)})
            if($afterAdaptive -ge $target){$stopReason='Target reached with memory-area assist.'}
        }
    }

    # Phase 2: legacy/strong fallback. This is target-driven, not a new
    # automatic-cleaning policy: it is entered only after the adaptive path
    # stalls and only while the requested target is still unmet.
    if($afterAdaptive -lt $target -and -not $safeOnlyRequested -and [bool]$script:Yum.Config.EnableTargetFallbackCleanup -and $null -eq $script:Yum.ReclaimRequest){
        $fallbackUsed=$true
        $fallbackPasses=[int]$script:Yum.Config.FallbackFollowUpPasses
        $fallbackPrevious=$afterAdaptive
        $fallbackStalled=0
        $stopReason='Legacy fallback active.'
        $fallbackSessionCapMB=3072.0; try{$fallbackSessionCapMB=[math]::Max(512,[double]$script:Yum.Config.FallbackMaxTrimPerSessionMB)}catch{}
        for($pass=0;$pass -lt $fallbackPasses;$pass++){
            if($null -ne $script:Yum.ReclaimRequest){$stopReason='Stopped early so Free RAM now / Deep reclaim can run.';break}
            if(($fallbackReducedSession/1MB) -ge $fallbackSessionCapMB){$stopReason='Legacy fallback session cap reached; stopping to avoid excessive working-set churn.';break}
            $last=Invoke-YumCleanupCore -Force:$true -FollowUp:$true -SafeOnly:$false -FallbackMode:$true
            $lastSkipped=$false;if($last -and $last.PSObject.Properties['Skipped']){$lastSkipped=[bool]$last.Skipped}; if($last -and [bool]$last.Success -and -not $lastSkipped){$corePassesRun++}elseif($lastSkipped){$skipReason=[string]$last.Reason}
            if($last -and $last.Candidates){foreach($r in @($last.Candidates)){[void]$allRows.Add($r)}}
            if($last){$totalReduced += [int64]$last.WorkingSetReduced;$totalProcesses += [int]$last.Processes;$fallbackReducedSession += [int64]$last.WorkingSetReduced}
            if($null -eq $last -or -not $last.Success){break}
            if([int]$last.Processes -eq 0){$stopReason='No eligible processes left outside their cooldown; stopping fallback.';break}
            $settleMs=1500;try{if($null -ne $script:Yum.Config['CleanupSettleMilliseconds']){$settleMs=[int]$script:Yum.Config['CleanupSettleMilliseconds']}}catch{}
            Start-Sleep -Milliseconds ([math]::Min(5000,[math]::Max(0,$settleMs)))
            $fresh=Get-YumMemoryTelemetry
            if($fresh){Update-YumSnapshotMemory -Memory $fresh}
            $current=if($fresh){[double]$fresh.AvailableGB}else{$fallbackPrevious}
            if($current -ge $target){$stopReason='Target reached during legacy fallback.';break}
            $gain=$current-$fallbackPrevious
            if($gain -le 0.005){$fallbackStalled++}else{$fallbackStalled=0}
            if($fallbackStalled -ge [int]$script:Yum.Config.FallbackStallPasses){$stopReason='Legacy fallback stalled; no additional measurable Available RAM gain.';break}
            $fallbackPrevious=$current
            Start-Sleep -Milliseconds 100
        }
    }

    $final=Get-YumMemoryTelemetry
    if($final){Update-YumSnapshotMemory -Memory $final}
    $after=if($final){[double]$final.AvailableGB}else{$previous}
    if($totalProcesses -gt 0){try{if(Get-Command Save-YumReclaimLearning -ErrorAction SilentlyContinue){[void](Save-YumReclaimLearning)}}catch{}}
    $reason=if($after -ge $target){if($fallbackUsed){'Target reached using adaptive cleanup + legacy fallback'}else{'Target reached'}}elseif($fallbackUsed){'Target not reached after adaptive cleanup and legacy fallback; no meaningful further reclaim was observed'}else{'Adaptive cleanup stalled before target'}
    $shortfall=Get-YumGainGB -From $after -To $target
    $tried=($corePassesRun -gt 0 -or $serviceStops -gt 0 -or $assistRan)
    if($tried){$skipReason=$null}elseif([string]::IsNullOrEmpty($skipReason)){$skipReason=$stopReason}
    return [pscustomobject]@{Success=$true;Skipped=$false;Preview=$false;Reason=$reason;StopReason=$stopReason;TargetShortfallGB=$shortfall;BeforeAvailableGB=$before;AfterAvailableGB=$after;TargetGB=$target;TargetReached=($after -ge $target);AvailableImprovementGB=(Get-YumGainGB -From $before -To $after);WorkingSetReduced=$totalReduced;Processes=$totalProcesses;ServiceStops=$serviceStops;FallbackUsed=$fallbackUsed;CorePasses=$corePassesRun;Tried=$tried;SkipReason=$skipReason;Candidates=$allRows.ToArray()}
}

# 5.29.2 (#119): stop trying when the goal keeps being missed.
# Before, a clean that gained 0.05 GB counted as progress even when the gain was gone again seconds later, so with
# a goal the PC could not hold automatic care started a new clean every 1 to 4 seconds, for hours. Now it counts
# cleans in a row that ended under the goal without ending at least 0.1 GB higher than the best one before. After
# three it waits 5 minutes, then 15, then 60. A clean that reaches the goal, a changed goal, or Available falling
# half a GB under where it stood before the last clean ends the wait. PausedSince is set while it waits: that is "automatic care cannot help right now".
function Get-YumCareMissState {
    if($null -eq $script:Yum['CareMiss']){ $script:Yum['CareMiss']=[pscustomobject]@{Count=0;BestAfterGB=$null;Step=0;PausedAtGB=$null;PausedSince=$null;GoalGB=$null;LastMissAt=$null} }
    $script:Yum['CareMiss']
}

function Reset-YumCareMissState { $script:Yum['CareMiss']=$null }

function Get-YumCareNextWait {
    # Takes the result of one automatic clean and returns how long to wait before the next one:
    # Seconds, Paused ($true for the long wait) and Misses. Changes -Miss (Get-YumCareMissState).
    param([Parameter(Mandatory)]$Miss,[bool]$Reached,[double]$GainGB,[double]$AfterGB,[double]$GoalGB,[double]$Backoff=0.0,[double]$BeforeGB=-1.0,[bool]$Valid=$true,[bool]$Emergency=$false,[datetime]$Now=(Get-Date))
    if($Reached){
        $Miss.Count=0;$Miss.BestAfterGB=$null;$Miss.Step=0;$Miss.PausedAtGB=$null;$Miss.PausedSince=$null;$Miss.LastMissAt=$null;$Miss.GoalGB=$GoalGB
        return [pscustomobject]@{Seconds=0.0;Paused=$false;Misses=0}
    }
    # The short wait as it was: none while a clean still gains, else 30, 60, 120 s.
    $short=0.0
    if($GainGB -lt 0.05){ if($Backoff -le 0){$short=30.0}elseif($Backoff -ge 120){$short=120.0}else{$short=[math]::Min(120.0,$Backoff*2)} }
    # A clean that could not run, and really short memory, never start the long wait.
    if(-not $Valid -or $Emergency){ return [pscustomobject]@{Seconds=$short;Paused=$false;Misses=[int]$Miss.Count} }
    # Misses from an earlier spell of low memory do not count toward this one.
    if($null -ne $Miss.LastMissAt -and ($Now-[datetime]$Miss.LastMissAt).TotalSeconds -gt ($Backoff+600.0)){ $Miss.Count=0;$Miss.BestAfterGB=$null;$Miss.Step=0;$Miss.PausedAtGB=$null;$Miss.PausedSince=$null }
    if($null -eq $Miss.BestAfterGB){ $Miss.BestAfterGB=$AfterGB; $Miss.Count=[int]$Miss.Count+1 }
    elseif($AfterGB -ge ([double]$Miss.BestAfterGB+0.10)){ $Miss.Count=1; $Miss.Step=0; $Miss.BestAfterGB=$AfterGB; $Miss.PausedSince=$null }
    else{ $Miss.Count=[int]$Miss.Count+1 }
    $Miss.GoalGB=$GoalGB; $Miss.LastMissAt=$Now
    if([int]$Miss.Count -ge 3){
        $step=[math]::Min([int]$Miss.Step,2)
        $seconds=@(300.0,900.0,3600.0)[$step]
        $Miss.Step=$step+1; $Miss.PausedAtGB=$(if($BeforeGB -ge 0){[math]::Min($BeforeGB,$AfterGB)}else{$AfterGB})   # where Available stood before this clean: what it freed may well be gone again in a minute
        if($null -eq $Miss.PausedSince){ $Miss.PausedSince=$Now }
        return [pscustomobject]@{Seconds=$seconds;Paused=$true;Misses=[int]$Miss.Count}
    }
    [pscustomobject]@{Seconds=$short;Paused=$false;Misses=[int]$Miss.Count}
}

function Invoke-YumBackgroundController {
    try {
        $request=$false;$force=$false
        [System.Threading.Monitor]::Enter($script:Yum.RequestLock)
        try {$request=$script:Yum.CleanupRequested;$force=$script:Yum.CleanupForceRequested;$safeOnly=[bool]$script:Yum.CleanupSafeOnlyRequested;$script:Yum.CleanupRequested=$false;$script:Yum.CleanupForceRequested=$false;$script:Yum.CleanupSafeOnlyRequested=$false} finally {[System.Threading.Monitor]::Exit($script:Yum.RequestLock)}
        if($request){
            # Explicit requests run even while monitoring is paused, so refresh memory first
            # instead of acting on a stale telemetry snapshot.
            try{$fresh=Get-YumMemoryTelemetry;if($fresh){Update-YumSnapshotMemory -Memory $fresh}}catch{}
            $result=Invoke-YumCleanupToTarget -Force:$force -SafeOnly:$safeOnly
            Publish-YumCleanupResult -Result $result
            return
        }
        # 5.29.2 (#119): judge earlier automatic trims here too, once a second, so "did it grow back" is always read
        # about 30 s after the trim and not whenever the next clean happens to start.
        try{ if((Get-YumTrimWatch).Count -gt 0 -and -not [bool]$script:Yum.CleanupRunning){ [void](Update-YumTrimWatch) } }catch{}
        # Automatic target maintenance only while the user has monitoring switched on.
        if(-not [bool]$script:Yum.MonitoringActive){return}
        if($script:Yum.Config.Contains('TargetMaintenanceEnabled') -and -not [bool]$script:Yum.Config.TargetMaintenanceEnabled){return}
        $snapshot=Get-YumSnapshotCopy
        if($null -eq $snapshot -or $null -eq $snapshot.Memory){return}
        # 5.27.5 (in-game test, Helldivers 2 on 16 GB with an 8 GB goal): the goal could never be reached while the
        # game held ~4.5 GB, so YUMRAM trimmed background programs about every 35 s for nothing - they grew straight
        # back. While a game runs it works toward the measured game goal, tops up at most every few minutes and acts
        # at once only below GameMinimumAvailableGB (Test-YumGameRamHold).
        if(Test-YumGameRamHold -Snapshot $snapshot){return}
        $decision=Get-YumPressureDecision -Memory $snapshot.Memory -Mode $script:Yum.Config.Mode
        $profile=Get-YumModeProfile
        # Below-target memory is a cleanup condition. Hysteresis is retained as a
        # configuration value for re-engagement tuning, but it must never suppress
        # a target-driven cleanup while Available RAM is actually below target.
        $interval=[double]$script:Yum.Config.ControllerMinIntervalSeconds
        if($snapshot.Memory.TotalGB -gt 0){$distance=Get-YumGainGB -From $snapshot.Memory.AvailableGB -To (Get-YumGoalNowGB);$ratio=[math]::Min(1.0,$distance/[math]::Max(1.0,[double]$snapshot.Memory.TotalGB*0.15));$interval=[double]$script:Yum.Config.ControllerMaxIntervalSeconds-(([double]$script:Yum.Config.ControllerMaxIntervalSeconds-$interval)*$ratio)}
        if($script:Yum.LastControllerClean -eq [datetime]::MinValue){$elapsed=99999}else{$elapsed=((Get-Date)-$script:Yum.LastControllerClean).TotalSeconds}
        # 5.3.1: no-progress backoff. With an unreachable target the controller used to restart a
        # full cleanup (process enumeration + classification) every 1-4 s indefinitely.
        $backoff=0.0;try{if($script:Yum.Contains('ControllerBackoffSeconds')){$backoff=[double]$script:Yum.ControllerBackoffSeconds}}catch{}
        # 5.29.2 (#119): a long wait (below) ends early when the goal changed - the person moved it, or a game
        # started or ended - or when Available fell half a GB under where it stood before the last clean. Memory
        # that is really short (the emergency level) is tried every two minutes at the latest, as before.
        $miss=Get-YumCareMissState
        $goalNow=Get-YumGoalNowGB
        if($null -ne $miss.GoalGB -and [math]::Abs($goalNow-[double]$miss.GoalGB) -gt 0.01){
            if($backoff -ge 300){ $backoff=0.0; $script:Yum.ControllerBackoffSeconds=0.0 }
            Reset-YumCareMissState; $miss=Get-YumCareMissState
        } elseif($backoff -ge 300){
            if($null -ne $miss.PausedAtGB -and [double]$snapshot.Memory.AvailableGB -le ([double]$miss.PausedAtGB-0.5)){
                try{Write-YumLog ('Automatic care tries again early: Available fell from {0:N2} to {1:N2} GB while it waited.' -f [double]$miss.PausedAtGB,[double]$snapshot.Memory.AvailableGB)}catch{}
                $backoff=0.0; $script:Yum.ControllerBackoffSeconds=0.0; $miss.PausedAtGB=$null; $miss.BestAfterGB=$null
            } elseif([bool]$decision.Emergency){ $backoff=[math]::Min($backoff,120.0) }
        }
        $interval=[math]::Max($interval,$backoff)
        if($decision.ShouldClean -and $elapsed -ge $interval){
            $script:Yum.LastControllerClean=Get-Date
            $lastResult=Invoke-YumCleanupToTarget -Force:$false
            Publish-YumCleanupResult -Result $lastResult
            if($null -ne $script:Yum.GameSession -and -not [bool]$lastResult.Skipped){ Add-YumGameSessionTopUp -Result $lastResult }
            # A clean in which no pass ran (CPU safety limit, a clean already running, stopped for Free RAM) is not a
            # miss (QA F1): it gets the short wait as before and one log line with the reason.
            $tried=$true;try{ if($null -ne $lastResult -and $lastResult.PSObject.Properties['Tried']){ $tried=[bool]$lastResult.Tried } }catch{}
            $next=Get-YumCareNextWait -Miss $miss -Reached ([bool]$lastResult.TargetReached) -GainGB ([double]$lastResult.AvailableImprovementGB) -AfterGB ([double]$lastResult.AfterAvailableGB) -GoalGB $goalNow -Backoff $backoff -BeforeGB ([double]$lastResult.BeforeAvailableGB) -Valid ([bool]$lastResult.Success -and $tried) -Emergency ([bool]$decision.Emergency)
            if(-not $tried -and -not [bool]$lastResult.TargetReached){
                $why='';try{$why=[string]$lastResult.SkipReason}catch{}; if([string]::IsNullOrEmpty($why)){$why='no pass ran'}
                # Once per reason, then at most every 10 minutes while the same reason holds (a busy CPU can last hours).
                $skipLog=$script:Yum['CareSkipLog']; $nowSkip=Get-Date
                if($null -eq $skipLog -or [string]$skipLog.Reason -ne $why -or ($nowSkip-[datetime]$skipLog.At).TotalMinutes -ge 10){
                    $script:Yum['CareSkipLog']=[pscustomobject]@{Reason=$why;At=$nowSkip}
                    try{Write-YumLog ('Automatic clean did not run: {0}. Not counted as a miss; next automatic attempt in {1:N0}s.' -f $why,[double]$next.Seconds)}catch{}
                }
            } elseif([bool]$next.Paused){
                $trimmedNow=0;try{ if($lastResult.PSObject.Properties['Processes']){ $trimmedNow=[int]$lastResult.Processes } }catch{}; if($trimmedNow -gt 0){ $what='what it freed did not stay free' }else{ $what='nothing more could be freed' }
                try{Write-YumLog ('Automatic care is waiting: the goal of {0:N2} GB was missed {1} times in a row and {2} (Available {3:N2} GB). Next try in {4:N0} min, sooner if memory gets shorter.' -f [double]$lastResult.TargetGB,[int]$next.Misses,$what,[double]$lastResult.AfterAvailableGB,([double]$next.Seconds/60.0))}catch{}
            } elseif([double]$next.Seconds -gt 0 -and [double]$next.Seconds -ne $backoff){
                try{Write-YumLog ('Target not reachable right now (Available {0:N2} GB, target {1:N2} GB); next automatic attempt in {2:N0}s.' -f [double]$lastResult.AfterAvailableGB,[double]$lastResult.TargetGB,[double]$next.Seconds)}catch{}
            }
            $script:Yum.ControllerBackoffSeconds=[double]$next.Seconds
        }
    } catch {Write-YumLogException -Context 'Background controller failed' -Exception $_.Exception}
}

function Test-YumGameRamHold {
    # 5.27.5: $true when automatic freeing should wait because a game runs (see Core\Games.ps1 "game sessions"):
    #  - free RAM below the game floor (GameMinimumAvailableGB, 2 GB): never wait - that is real memory shortage;
    #  - game goal not measured yet (first ~25 s, after the start-of-game clean): wait;
    #  - at or above the game goal: wait;
    #  - below it: at most one top-up every GameTopUpMinutes (3).
    param($Snapshot)
    try{
        if([bool]$script:Yum['GameIdle']){ return $false }   # 5.29.3: the game is only open, nobody plays it
        $s=$script:Yum.GameSession
        $quiet=($null -eq $s -and [bool]$script:Yum['QuietGameRunning'])   # Q-019: detection off - no goal is measured, only the pace stays
        if(($null -eq $s -and -not $quiet) -or $null -eq $Snapshot -or $null -eq $Snapshot.Memory){ return $false }
        $avail=[double]$Snapshot.Memory.AvailableGB
        if($avail -lt (Get-YumGameFloorGB)){ return $false }
        if(-not $quiet -and -not [bool]$s['GoalMeasured']){ return $true }
        if($avail -ge (Get-YumEffectiveGoalGB)){ return $true }
        $every=3.0; try{ if($script:Yum.Config.Contains('GameTopUpMinutes')){ $every=[math]::Max(0.5,[double]$script:Yum.Config.GameTopUpMinutes) } }catch{}
        $last=[datetime]::MinValue; try{ $last=$(if($quiet){ [datetime]$script:Yum.LastCleanup }else{ [datetime]$s['LastTopUp'] }) }catch{}
        return (((Get-Date)-$last).TotalMinutes -lt $every)
    }catch{ return $false }
}

function Publish-YumCleanupResult {
    param([Parameter(Mandatory)]$Result)
    [System.Threading.Monitor]::Enter($script:Yum.CacheLock)
    try {$script:Yum.CleanupResult=$Result;$script:Yum.CleanupResultVersion++} finally {[System.Threading.Monitor]::Exit($script:Yum.CacheLock)}
}
