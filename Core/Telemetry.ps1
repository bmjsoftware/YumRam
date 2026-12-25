# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.

function Get-YumProcessCpuMap {
    # 5.15 review: CPU care already measures every program's CPU share once a second (one snapshot call).
    # Use that when it is fresh; the WMI performance class below took 0.46-0.78 s per call even when idle.
    try{
        $cb=$script:Yum['CpuBalance']
        if($null -ne $cb -and $null -ne $cb['Usage'] -and $null -ne $cb['UsageAt'] -and ([datetime]::UtcNow-[datetime]$cb['UsageAt']).TotalSeconds -le 3){
            $out=@{}; foreach($k in @($cb['Usage'].Keys)){ $out[[int]$k]=[math]::Min(100.0,[double]$cb['Usage'][$k]) }; return $out
        }
    }catch{}
    $map=@()
    try{
        $out=@{}
        foreach($perf in @(Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -ErrorAction Stop)){
            $id=0;try{$id=[int]$perf.IDProcess}catch{}
            if($id -gt 0){$out[$id]=[math]::Min(100.0,([double]$perf.PercentProcessorTime/[math]::Max(1,[Environment]::ProcessorCount)))}
        }
        return $out
    }catch{return @{}}
}

#requires -Version 5.1

function Get-YumMemoryTelemetry {
    try {
        $status=New-Object YumRamNative+MEMORYSTATUSEX
        if ([YumRamNative]::GlobalMemoryStatusEx($status)) {
            $total=[double]$status.ullTotalPhys/1GB;$available=[double]$status.ullAvailPhys/1GB;$used=[math]::Max(0.0,$total-$available);$pct=if($total -gt 0){$used/$total*100}else{0}
            return [pscustomobject]@{TotalBytes=[uint64]$status.ullTotalPhys;AvailableBytes=[uint64]$status.ullAvailPhys;UsedBytes=[uint64]($status.ullTotalPhys-$status.ullAvailPhys);TotalGB=$total;UsedGB=$used;AvailableGB=$available;UsedPercent=$pct}
        }
    } catch { Write-YumLog ("GlobalMemoryStatusEx failed: {0}" -f $_.Exception.Message) }
    try {
        $os=Get-CimInstance Win32_OperatingSystem -ErrorAction Stop;$total=[double]$os.TotalVisibleMemorySize/1MB;$available=[double]$os.FreePhysicalMemory/1MB;$used=[math]::Max(0.0,$total-$available);$pct=if($total -gt 0){$used/$total*100}else{0}
        return [pscustomobject]@{TotalBytes=[uint64]($os.TotalVisibleMemorySize*1KB);AvailableBytes=[uint64]($os.FreePhysicalMemory*1KB);UsedBytes=[uint64](($os.TotalVisibleMemorySize-$os.FreePhysicalMemory)*1KB);TotalGB=$total;UsedGB=$used;AvailableGB=$available;UsedPercent=$pct}
    } catch { return $null }
}

function Get-YumCPU {
    try {
        if($null -ne $script:Yum.CpuCounter){return [math]::Round([double]$script:Yum.CpuCounter.NextValue(),1)}
        $counter=New-Object System.Diagnostics.PerformanceCounter('Processor','% Processor Time','_Total');[void]$counter.NextValue();$script:Yum.CpuCounter=$counter;Start-Sleep -Milliseconds 900;return [math]::Round([double]$counter.NextValue(),1)
    } catch {
        try {$m=Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average;if($null -ne $m.Average){return [math]::Round([double]$m.Average,1)}}catch{}
        return 0.0
    }
}

function Get-YumGpu3D { try {$counter=Get-Counter '\GPU Engine(*)\Utilization Percentage' -ErrorAction Stop;$max=0.0;foreach($sample in $counter.CounterSamples){if(([string]$sample.InstanceName -match 'engtype_3D')){$max=[math]::Max($max,[double]$sample.CookedValue)}};return [math]::Round([math]::Min(100,$max),1)}catch{return 0.0} }

function Update-YumSnapshot {
    param([hashtable]$Changes,[switch]$CoreTelemetry)
    [System.Threading.Monitor]::Enter($script:Yum.CacheLock);try{$current=$script:Yum.Snapshot;$next=[pscustomobject]@{Timestamp=if($current){$current.Timestamp}else{Get-Date};Memory=if($current){$current.Memory}else{$null};CPU=if($current){$current.CPU}else{0.0};GPU3D=if($current){$current.GPU3D}else{0.0};ForegroundProcessId=if($current){$current.ForegroundProcessId}else{0};Game=if($current){$current.Game}else{[pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false}}};foreach($k in $Changes.Keys){if($next.PSObject.Properties.Name -contains $k){$next.$k=$Changes[$k]}};$now=Get-Date;if($CoreTelemetry){$next.Timestamp=$now;$script:Yum.LastCoreTelemetryUpdate=$now};$script:Yum.LastTelemetryUpdate=$now;$script:Yum.Snapshot=$next;$script:Yum.SnapshotVersion++;$script:Yum.TelemetryCache['Snapshot']=$next}finally{[System.Threading.Monitor]::Exit($script:Yum.CacheLock)}
}
function Get-YumTelemetrySnapshot { param([switch]$IncludeGpu) $m=Get-YumMemoryTelemetry;if($null -eq $m){throw 'Memory telemetry unavailable'};$c=Get-YumCPU;[pscustomobject]@{Timestamp=Get-Date;Memory=$m;CPU=$c;GPU3D=if($IncludeGpu){Get-YumGpu3D}else{0.0};ForegroundProcessId=(Get-YumForegroundProcessId);Game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false}} }   # games: the telemetry worker (Core\TelemetryWorker.ps1)
function Publish-YumSnapshot { param([Parameter(Mandatory)]$Snapshot) Update-YumSnapshot -Changes @{Memory=$Snapshot.Memory;CPU=$Snapshot.CPU;GPU3D=$Snapshot.GPU3D;ForegroundProcessId=$Snapshot.ForegroundProcessId;Game=$Snapshot.Game} -CoreTelemetry }
function Get-YumSnapshotCopy {
    [System.Threading.Monitor]::Enter($script:Yum.CacheLock);try{$s=$script:Yum.TelemetryCache['Snapshot'];if($null -ne $s){$script:Yum.Snapshot=$s;$script:Yum.SnapshotVersion=[int]$script:Yum.TelemetryCache['SnapshotVersion'];$script:Yum.LastCoreTelemetryUpdate=$script:Yum.TelemetryCache['LastCore'];$script:Yum.LastGpuSample=$script:Yum.TelemetryCache['LastGpu'];$script:Yum.LastGameSample=$script:Yum.TelemetryCache['LastGame'];return $s};return $script:Yum.Snapshot}finally{[System.Threading.Monitor]::Exit($script:Yum.CacheLock)}
}

function New-YumTelemetryRunspace {
    param([ValidateSet('Core','Aux','Watch')][string]$Mode,$StopEvent=$script:Yum.TelemetryStopEvent)
    $runspace=[runspacefactory]::CreateRunspace();$runspace.ApartmentState='MTA';$runspace.ThreadOptions='ReuseThread';$runspace.Open();$ps=[powershell]::Create();$ps.Runspace=$runspace
    $workerPath=Join-Path $script:Yum.Root 'Core\TelemetryWorker.ps1';$workerText=[System.IO.File]::ReadAllText($workerPath,([System.Text.UTF8Encoding]::new($false,$true)))
    [void]$ps.AddScript($workerText);[void]$ps.AddArgument($script:Yum.TelemetryCache);[void]$ps.AddArgument($script:Yum.Config);[void]$ps.AddArgument($StopEvent);[void]$ps.AddArgument($Mode)
    return [pscustomobject]@{Runspace=$runspace;PowerShell=$ps;Async=$ps.BeginInvoke()}
}

function Start-YumTelemetry {
    if($null -ne $script:Yum.TelemetryTimer){return}
    $script:Yum.StopRequested=$false;$script:Yum.TelemetryStopEvent=New-Object System.Threading.ManualResetEventSlim($false)
    $script:Yum['GameLookSince']=Get-Date   # Q-019: the controller waits for a look at the games newer than this
    try {
        $core=New-YumTelemetryRunspace -Mode Core;$aux=New-YumTelemetryRunspace -Mode Aux
        $script:Yum.TelemetryCoreRunspace=$core.Runspace;$script:Yum.TelemetryCorePowerShell=$core.PowerShell;$script:Yum.TelemetryCoreAsync=$core.Async
        $script:Yum.TelemetryAuxRunspace=$aux.Runspace;$script:Yum.TelemetryAuxPowerShell=$aux.PowerShell;$script:Yum.TelemetryAuxAsync=$aux.Async
        $script:Yum.TelemetryTimer=$core.PowerShell;$script:Yum.GpuTimer=$aux.PowerShell
        Write-YumLog 'Telemetry worker runspaces started.'
    } catch { Stop-YumTelemetry;throw }
    Stop-YumGameWatch   # Automatic care looks for games itself; a running session goes on
}

function Stop-YumTelemetry {
    $script:Yum.StopRequested=$true
    if($null -ne $script:Yum.TelemetryStopEvent){try{$script:Yum.TelemetryStopEvent.Set()}catch{}}
    foreach($kind in @('Core','Aux')){
        $ps=$script:Yum.("Telemetry{0}PowerShell" -f $kind);$async=$script:Yum.("Telemetry{0}Async" -f $kind);$rs=$script:Yum.("Telemetry{0}Runspace" -f $kind)
        if($null -ne $ps){try{if($null -ne $async -and $async.IsCompleted){$ps.EndInvoke($async)|Out-Null}else{$ps.Stop()}}catch{};try{$ps.Dispose()}catch{}}
        if($null -ne $rs){try{$rs.Close();$rs.Dispose()}catch{}}
        $script:Yum.("Telemetry{0}PowerShell" -f $kind)=$null;$script:Yum.("Telemetry{0}Async" -f $kind)=$null;$script:Yum.("Telemetry{0}Runspace" -f $kind)=$null
    }
    if($null -ne $script:Yum.TelemetryStopEvent){try{$script:Yum.TelemetryStopEvent.Dispose()}catch{};$script:Yum.TelemetryStopEvent=$null}
    $script:Yum.TelemetryTimer=$null;$script:Yum.GpuTimer=$null;$script:Yum.GameTimer=$null
}

# ---------------------------------------------------------------- Q-019: games are noticed without Automatic care
# Looking for games was part of Automatic care, which is off on a new install: no game was noticed, so nothing was kept,
# shared or kept quiet, and Gaming power mode did nothing. While Automatic care is off, this one small worker (mode Watch
# of Core\TelemetryWorker.ps1) looks for a game (and at the free memory) every 5 seconds; more often only while one runs. It
# never frees memory and never reads the graphics card. Its state has its own names, because an empty TelemetryTimer means
# "Automatic care is off" everywhere in the window and the tray menu.
function Test-YumGameWatchWanted {
    # Whenever Automatic care doesn't look itself. Also with "Detect games automatically" off: a game is still left alone then
    # (Test-YumGameDetectionOn). -CareOn: stand-in for tests.
    param([bool]$CareOn=($null -ne $script:Yum.TelemetryTimer))
    return (-not $CareOn)
}

function Test-YumGameDetectionOn {
    # Q-019 (CEO, 22 Dec 2026): "Detect games automatically". Off: no game is detected - no session, nothing kept or shared, no
    # name in the log, no learning per game, no power plan, priority or start clean. Two protections stay, for the games
    # YUMRAM knows by name: the running game isn't trimmed or slowed down (Get-YumGamePidToProtect), and YUMRAM stays quiet
    # (Test-YumGameQuiet). A setting that is missing counts as on, as in the defaults.
    try{ if($script:Yum.Config.Contains('AutoDetectGames')){ return [bool]$script:Yum.Config['AutoDetectGames'] } }catch{}
    return $true
}

function Get-YumGamePidToProtect {
    # The process number of the running game, for leaving it alone: the detected one, or with detection off the one the
    # worker only gives a number for. 0 = no game. Everything else asks Game.Detected, which stays $false with detection off.
    param($Snapshot=(Get-YumSnapshotCopy))
    try{
        if($null -eq $Snapshot -or $null -eq $Snapshot.Game){ return 0 }
        if([bool]$Snapshot.Game.Detected){ return [int]$Snapshot.Game.ProcessId }
        if($null -ne $Snapshot.Game.PSObject.Properties['QuietPid']){ return [int]$Snapshot.Game.QuietPid }
    }catch{}
    return 0
}

function Test-YumRunningGamePid {
    # $true for every running game, not only the one YUMRAM follows: with two games open neither is trimmed or slowed down.
    param([int]$Id,$Snapshot=$script:Yum.Snapshot)
    try{ if($Id -gt 0 -and $null -ne $Snapshot -and $null -ne $Snapshot.Game -and $null -ne $Snapshot.Game.PSObject.Properties['Pids']){ return (@($Snapshot.Game.Pids) -contains $Id) } }catch{}
    return $false
}

function Start-YumGameWatch {
    if($null -ne $script:Yum['GameWatchPowerShell'] -or $null -ne $script:Yum.TelemetryTimer){ return }
    $script:Yum['GameLookSince']=Get-Date
    $stop=New-Object System.Threading.ManualResetEventSlim($false)
    try{
        $w=New-YumTelemetryRunspace -Mode Watch -StopEvent $stop
        $script:Yum['GameWatchStopEvent']=$stop;$script:Yum['GameWatchRunspace']=$w.Runspace;$script:Yum['GameWatchAsync']=$w.Async
        $script:Yum['GameWatchPowerShell']=$w.PowerShell   # last: the controller reads this one as "the watch runs"
    }catch{ try{ $stop.Dispose() }catch{}; throw }
    Write-YumLog 'Automatic care is off: YUMRAM only looks for games (no memory is freed).'
}

function Stop-YumGameWatch {
    # -ForGood: YUMRAM is closing, so the window's timer must not start it again.
    param([switch]$ForGood)
    if($ForGood){ $script:Yum['GameWatchClosed']=$true }
    $ps=$script:Yum['GameWatchPowerShell']; if($null -eq $ps){ return }
    $async=$script:Yum['GameWatchAsync'];$rs=$script:Yum['GameWatchRunspace'];$stop=$script:Yum['GameWatchStopEvent']
    $script:Yum['GameWatchPowerShell']=$null;$script:Yum['GameWatchAsync']=$null;$script:Yum['GameWatchRunspace']=$null;$script:Yum['GameWatchStopEvent']=$null
    try{ $stop.Set() }catch{}
    try{ if($null -ne $async -and $async.AsyncWaitHandle.WaitOne(300)){ [void]$ps.EndInvoke($async) }else{ $ps.Stop() } }catch{}
    try{ $ps.Dispose() }catch{}
    try{ $rs.Close();$rs.Dispose() }catch{}
    try{ $stop.Dispose() }catch{}
}

function Update-YumGameWatch {
    # The window's timer, about once a second: the watch runs exactly while it is wanted, whichever switch was changed and
    # wherever. One that stopped by itself or could not start is tried again after a minute.
    if([bool]$script:Yum['GameWatchClosed']){ return }
    $running=($null -ne $script:Yum['GameWatchPowerShell'])
    if(-not (Test-YumGameWatchWanted)){ if($running){ Stop-YumGameWatch }; return }
    if($running){
        $done=$false; try{ $done=[bool]$script:Yum['GameWatchAsync'].IsCompleted }catch{}
        if(-not $done){ return }
        Stop-YumGameWatch; $script:Yum['GameWatchRetryAt']=(Get-Date).AddSeconds(60)
        Write-YumLog 'Looking for games stopped by itself; it is started again in a minute.'; return
    }
    if($null -ne $script:Yum['GameWatchRetryAt'] -and (Get-Date) -lt [datetime]$script:Yum['GameWatchRetryAt']){ return }
    try{ Start-YumGameWatch; $script:Yum['GameWatchRetryAt']=$null }
    catch{ $script:Yum['GameWatchRetryAt']=(Get-Date).AddSeconds(60); Write-YumLogException -Context 'Looking for games could not start' -Exception $_.Exception }
}

function Clear-YumGameReading {
    # Nothing looks for games any more: the last "game running" must not stay, or cleans, update checks and other
    # background jobs would keep waiting for a game that closed long ago.
    # Memory is read once more: the low reading of a game that closed must not stay either (a false "RAM is low").
    $cache=$script:Yum.TelemetryCache; $mem=$null; try{ $mem=Get-YumMemoryTelemetry }catch{}
    [System.Threading.Monitor]::Enter($script:Yum.CacheLock)
    try{
        [System.Threading.Monitor]::Enter($cache.SyncRoot)
        try{
            $old=$cache['Snapshot']; if($null -eq $old){ $old=$script:Yum.Snapshot }; if($null -eq $old){ return }
            $next=[pscustomobject]@{Timestamp=$old.Timestamp;Memory=$(if($null -ne $mem){$mem}else{$old.Memory});CPU=0.0;GPU3D=$old.GPU3D;ForegroundProcessId=$old.ForegroundProcessId;Game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Title='';Detected=$false;Local=$false}}
            $cache['Snapshot']=$next; $script:Yum.Snapshot=$next
        }finally{ [System.Threading.Monitor]::Exit($cache.SyncRoot) }
    }finally{ [System.Threading.Monitor]::Exit($script:Yum.CacheLock) }
}

function Start-YumControllerTimer {
    # 5.3.0: System.Timers.Timer scriptblock handlers never execute in Windows PowerShell 5.1
    # (thread-pool threads have no runspace). The controller now runs in its own runspace.
    Start-YumControllerWorker
}

# 5.28.9: lives here (it was in Core\CpuBalance.ps1) because the main window, the controller worker (game checks) and the
# CPU care worker all load this file; the controller does not load CpuBalance.ps1, so its game checks failed on laptops.
function Get-YumOnBattery {
    try{ Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop; return ([System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -eq [System.Windows.Forms.PowerLineStatus]::Offline) }catch{ return $false }
}
