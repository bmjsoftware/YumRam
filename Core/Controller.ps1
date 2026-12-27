#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
YUMRAM background controller worker (5.3.0).

Why this exists:
Earlier builds drove the cleanup controller and the reclaim verifier with
System.Timers.Timer + a PowerShell scriptblock (Add_Elapsed). In Windows
PowerShell 5.1 those handlers fire on thread-pool threads that have no
runspace, so the scriptblock never executes and the timer swallows the error.
Result: automatic target maintenance, queued "safe optimization" requests and
auto-clean-on-game-start silently never ran.

This worker runs Invoke-YumBackgroundController once per second inside its own
runspace. The runtime state ($script:Yum) is a shared reference; all
cross-thread state already goes through the existing Monitor locks
(CacheLock / RequestLock / CleanupLock / LogLock). The worker never touches
WPF objects: results are published to $script:Yum.CleanupResult and the UI
DispatcherTimer picks them up (Update-YumCleanupResultUI).
#>

$script:YumControllerWorkerScript = {
    param($Shared,[string]$Root,$StopEvent,[string[]]$Modules)
    $ErrorActionPreference = 'Continue'
    foreach($relative in $Modules){ . (Join-Path $Root $relative) }
    $script:Yum = $Shared
    try { Write-YumLog 'Controller worker started.' } catch {}
    $handles=[System.Threading.WaitHandle[]]@($StopEvent.WaitHandle,$script:Yum.ControllerWakeEvent)
    $warmed=$false; $turn=0; $quiet=$false
    while($true){
        # Wake every second, or immediately when the UI queues a request.
        if([System.Threading.WaitHandle]::WaitAny($handles,1000) -eq 0){break}
        $turn++; $quiet=($turn -gt 1); Write-YumStartStep -Who worker -Step ('turn {0}' -f $turn) -Quiet:$quiet   # 5.29.3 (D-190): logging only
        # 5.3.1: warm the executable-identity cache once (Authenticode checks cost ~4-7 s cold) so the
        # first Free RAM / automatic pass does not pay for it. Skipped if a request is already waiting.
        if(-not $warmed -and $null -eq $script:Yum.ReclaimRequest){
            $warmed=$true
            Write-YumStartStep -Who worker -Step 'program list' -Quiet:$quiet
            try{ [void](Get-YumFastReclaimCandidates -TopN 16) }catch{}
        }
        try {
            # 5.29.3 (Q-021): is the window's timer still running? First, so that nothing below can keep it from being asked.
            Write-YumStartStep -Who worker -Step 'start check and window watch' -Quiet:$quiet
            try{ Write-YumStartCheck; Write-YumWindowStandstill }catch{}   # log lines only
            try{ Invoke-YumWindowWatch }catch{ try{Write-YumLogException -Context 'Window watch failed' -Exception $_.Exception}catch{} }
            # Manual Free RAM / Deep Reclaim requests run here, off the UI thread (5.3.1).
            Write-YumStartStep -Who worker -Step 'reclaim request' -Quiet:$quiet
            $reclaimMode=$null
            [System.Threading.Monitor]::Enter($script:Yum.RequestLock)
            try{$reclaimMode=$script:Yum.ReclaimRequest;$script:Yum.ReclaimRequest=$null;if($null -ne $reclaimMode){$script:Yum.ReclaimTaken=$true}}finally{[System.Threading.Monitor]::Exit($script:Yum.RequestLock)}
            if($null -ne $reclaimMode){
                try{ if($reclaimMode -eq 'GamePrep'){ $gp=$script:Yum['GamePrepRequest']; [void](Invoke-YumMemoryReclaim -Mode GamePrep -Force -ProtectNames @($(if($gp){$gp.Protect}else{@()})) -BudgetSeconds $(if($gp){[int]$gp.Budget}else{8})) }else{ [void](Invoke-YumMemoryReclaim -Mode $reclaimMode -Force) } }
                catch{ try{Write-YumLogException -Context 'Queued RAM reclaim failed' -Exception $_.Exception}catch{} }
                finally{ $script:Yum.ReclaimTaken=$false; $script:Yum.ReclaimResultVersion++ }
            }
            # Q-019: a game is followed with Automatic care on and off (Core\Games.ps1).
            Write-YumStartStep -Who worker -Step 'game follow' -Quiet:$quiet
            Invoke-YumGameFollowTick
            # 5.28.4 (GitHub #27): Gaming power mode - a picked power plan while a game runs, the old one back after.
            Write-YumStartStep -Who worker -Step 'game power' -Quiet:$quiet
            try{ Invoke-YumGamePowerTick }catch{ try{Write-YumLogException -Context 'Gaming power mode tick failed' -Exception $_.Exception}catch{} }
            # 5.28.4 (GitHub #13): per-game CPU profiles (processors / priority), restored when the program closes.
            Write-YumStartStep -Who worker -Step 'game processor profile' -Quiet:$quiet
            try{ Invoke-YumGameCpuProfileTick }catch{ try{Write-YumLogException -Context 'Per-game CPU profile tick failed' -Exception $_.Exception}catch{} }
            Write-YumStartStep -Who worker -Step 'background care' -Quiet:$quiet
            Invoke-YumBackgroundController
            # 5.27.5: YUMRAM Guard checks programs as they start (every 3 s, quiet during games).
            Write-YumStartStep -Who worker -Step 'guard' -Quiet:$quiet
            try{ Invoke-YumGuardTick }catch{ try{Write-YumLogException -Context 'Guard tick failed' -Exception $_.Exception}catch{} }
            # 5.3.2: refresh the "reachable Available RAM" estimate: once at start, every 30 s while
            # monitoring, and right after a manual reclaim. ~0.5 s CPU (identities are cached).
            Write-YumStartStep -Who worker -Step 'memory estimate' -Quiet:$quiet
            $estimateAge=([datetime]::UtcNow-[datetime]$script:Yum.ReachableEstimateUtc).TotalSeconds
            # 5.8.1: ~0.5 s CPU per estimate; every 30 s only while the Overview is on screen, else every 120 s.
            $estimateEvery=30;try{if($null -ne $script:Yum.TelemetryCache -and $script:Yum.TelemetryCache.ContainsKey('UiWantsGpu') -and -not [bool]$script:Yum.TelemetryCache['UiWantsGpu']){$estimateEvery=120}}catch{}
            try{ if(Test-YumGameQuiet){ $estimateEvery=300 } }catch{}   # 5.27.5: quieter while a game runs
            if(-not [bool]$script:Yum.CleanupRunning -and ($null -eq $script:Yum.ReachableEstimate -or $null -ne $reclaimMode -or ([bool]$script:Yum.MonitoringActive -and $estimateAge -ge $estimateEvery))){
                $script:Yum.ReachableEstimateUtc=[datetime]::UtcNow
                try{ $script:Yum.ReachableEstimate=Get-YumReachableEstimate }catch{ try{Write-YumLogException -Context 'Reachable estimate failed' -Exception $_.Exception}catch{} }
            }
            Write-YumStartStep -Who worker -Step ('turn {0}' -f $turn) -When after -Quiet:$quiet
            $script:Yum.ControllerHeartbeatUtc = [datetime]::UtcNow
        } catch {
            try { Write-YumLogException -Context 'Controller worker tick failed' -Exception $_.Exception } catch {}
        }
    }
    try { Stop-YumFileGuard } catch {}   # 5.28.4 (#11): file watchers and the scanner thread
    try { Write-YumLog 'Controller worker stopped.' } catch {}
}

function Request-YumMemoryReclaim {
    # Queue a manual reclaim for the controller worker so the UI never blocks on it.
    param([ValidateSet('Quick','Deep','GamePrep')][string]$Mode='Quick')
    [System.Threading.Monitor]::Enter($script:Yum.RequestLock)
    try{
        if([bool]$script:Yum.ReclaimRunning -or [bool]$script:Yum['ReclaimTaken'] -or $null -ne $script:Yum.ReclaimRequest){return $false}
        $script:Yum.ReclaimRequest=$Mode
        $script:Yum.ReclaimRequestedAt=Get-Date
    }finally{[System.Threading.Monitor]::Exit($script:Yum.RequestLock)}
    try{Start-YumControllerWorker}catch{}
    try{[void]$script:Yum.ControllerWakeEvent.Set()}catch{}
    return $true
}

function Test-YumReclaimBusy {
    return ([bool]$script:Yum.ReclaimRunning -or [bool]$script:Yum['ReclaimTaken'] -or $null -ne $script:Yum.ReclaimRequest)
}

function Invoke-YumCliRequests {
    # 5.28.4 (GitHub #20): "yumram reclaim quick|deep" while YUMRAM runs hands the work to this app (cli-request.json),
    # so only one RAM engine acts. Only these two actions are accepted - the same as the Free RAM buttons, which pick
    # nothing themselves - and a request older than 2 minutes is ignored. Called from the window timer.
    $dir=[string]$script:Yum.ConfigDirectory
    $req=Join-Path $dir 'cli-request.json'; $res=Join-Path $dir 'cli-result.json'
    $writeResult={ param($o) try{ $t=$res+'.tmp'; [IO.File]::WriteAllText($t,(ConvertTo-Json -InputObject $o -Depth 4),(New-Object Text.UTF8Encoding($false))); if([IO.File]::Exists($res)){ [IO.File]::Delete($res) }; [IO.File]::Move($t,$res) }catch{} }
    $pending=$script:Yum['CliPending']
    if($null -ne $pending){
        if([int]$script:Yum.ReclaimResultVersion -ne [int]$pending.Version -and -not (Test-YumReclaimBusy)){
            $r=$script:Yum.LastReclaim; $script:Yum['CliPending']=$null
            $ok=($null -ne $r -and -not ($r.PSObject.Properties['Skipped'] -and [bool]$r.Skipped))
            $trimmed=0; try{ $trimmed=@($r.Rows | Where-Object { $_.Type -eq 'Process' -and $_.Result -eq 'Completed' }).Count }catch{}
            & $writeResult ([ordered]@{schema=1;id=[string]$pending.Id;status=$(if($ok){'done'}else{'failed'});summary=$(if($ok){[string]$r.Summary}else{'RAM reclaim did not finish.'})
                availableBeforeGB=$(try{[math]::Round([double]$r.Before.AvailableGB,2)}catch{$null});availableAfterGB=$(try{[math]::Round([double]$r.After.AvailableGB,2)}catch{$null});programsTrimmed=$trimmed})
        } elseif(((Get-Date)-[datetime]$pending.At).TotalMinutes -gt 10){ $script:Yum['CliPending']=$null }
        return
    }
    if(-not [IO.File]::Exists($req)){ return }
    $j=$null; try{ $j=[IO.File]::ReadAllText($req) | ConvertFrom-Json }catch{}
    try{ [IO.File]::Delete($req) }catch{ return }
    if($null -eq $j -or -not $j.PSObject.Properties['id'] -or -not $j.PSObject.Properties['verb'] -or -not $j.PSObject.Properties['mode']){ return }
    $id=[string]$j.id; if($id -notmatch '^[0-9a-f]{32}$' -or [string]$j.verb -ne 'reclaim' -or [string]$j.mode -notin 'Quick','Deep'){ return }
    $when=[datetime]::MinValue; try{ $when=[datetime]::Parse([string]$j.requestedUtc,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AdjustToUniversal) }catch{}
    if([math]::Abs(([datetime]::UtcNow-$when).TotalMinutes) -gt 2){ return }
    $version=[int]$script:Yum.ReclaimResultVersion
    if(-not (Request-YumMemoryReclaim -Mode ([string]$j.mode))){ & $writeResult ([ordered]@{schema=1;id=$id;status='busy';summary='YUMRAM is already freeing RAM.'}); return }
    try{ Write-YumLog ('Command line asked for {0} RAM reclaim.' -f [string]$j.mode) }catch{}
    $script:Yum['CliPending']=@{Id=$id;Version=$version;At=(Get-Date)}
}
function Get-YumControllerWorkerModules {
    # Tests\ControllerModulesTest.ps1 loads exactly these and checks every command the worker can reach is found.
    # 5.28.9: + Updates.ps1 - Guard's "YUMRAM's own updater" check (5.28.5) needs Test-YumUpdateWorkPath / Get-YumTrustedUpdateExe.
    @('Core\Logging.ps1','Core\Config.ps1','Core\Intelligence.ps1','Core\Native.ps1','Core\MemoryReclaim.ps1','Core\Games.ps1','Core\GamePower.ps1','Core\GameCpuProfiles.ps1','Core\Safety.ps1','Core\Bloatware.ps1','Core\Scanner.ps1','Core\Telemetry.ps1','Core\Cleanup.ps1','Core\Guard.ps1','Core\Updates.ps1')
}

function Start-YumControllerWorker {
    if($null -ne $script:Yum.ControllerPowerShell){ return }
    $stop = New-Object System.Threading.ManualResetEventSlim($false)
    $runspace = [runspacefactory]::CreateRunspace()
    $runspace.ApartmentState = 'MTA'
    $runspace.ThreadOptions = 'ReuseThread'
    $runspace.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $runspace
    [void]$ps.AddScript($script:YumControllerWorkerScript.ToString())
    [void]$ps.AddArgument($script:Yum)
    [void]$ps.AddArgument([string]$script:Yum.Root)
    [void]$ps.AddArgument($stop)
    [void]$ps.AddArgument([string[]](Get-YumControllerWorkerModules))
    $script:Yum.ControllerStopEvent = $stop
    $script:Yum.ControllerRunspace = $runspace
    $script:Yum.ControllerPowerShell = $ps
    $script:Yum.ControllerAsync = $ps.BeginInvoke()
    # Kept for backward compatibility with code that tests "is the controller running".
    $script:Yum.ControllerTimer = $ps
}

function Stop-YumControllerWorker {
    param([int]$TimeoutMs = 5000)
    $ps = $script:Yum.ControllerPowerShell
    if($null -eq $ps){ return }
    try { if($null -ne $script:Yum.ControllerStopEvent){ $script:Yum.ControllerStopEvent.Set() } } catch {}
    try {
        $async = $script:Yum.ControllerAsync
        if($null -ne $async -and $async.AsyncWaitHandle.WaitOne($TimeoutMs)){ [void]$ps.EndInvoke($async) } else { $ps.Stop() }
    } catch {}
    try { $ps.Dispose() } catch {}
    try { $script:Yum.ControllerRunspace.Close(); $script:Yum.ControllerRunspace.Dispose() } catch {}
    try { $script:Yum.ControllerStopEvent.Dispose() } catch {}
    $script:Yum.ControllerPowerShell = $null
    $script:Yum.ControllerAsync = $null
    $script:Yum.ControllerRunspace = $null
    $script:Yum.ControllerStopEvent = $null
    $script:Yum.ControllerTimer = $null
}
