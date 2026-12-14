# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Optional background reclamation. This module intentionally does NOT disable services.
# Automatic cleanup may stop only explicitly classified optional background processes.
# Services require explicit user configuration and dependency checks.


# 5.28.4 (GitHub #24): services YUMRAM stops for a moment are kept in a recovery journal (state.json): one entry per
# service with when it was stopped, its start type then and the Windows boot it happened in. Written atomically. An entry
# is removed only once its service is running again (or there is nothing left to restore); failures stay for the next try.
# Recovery runs in the YUMRAM that keeps running (after the administrator relaunch), never in the short-lived first one.
$script:YumServiceNamePattern='^[A-Za-z0-9_.\-][A-Za-z0-9_.\- ]{0,255}$'

function Get-YumBootTime {
    if($null -eq $script:YumBootTimeCache){ try{ $script:YumBootTimeCache=[datetime](Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime }catch{ $script:YumBootTimeCache=[datetime]::MinValue } }
    return $script:YumBootTimeCache
}
$script:YumBootTimeCache=$null

function Get-YumServiceJournal {
    # The saved entries, checked: a damaged, oversized or odd file is never passed on (bad entries are dropped).
    $out=@()
    try{
        $f=[string]$script:Yum.StateFile
        if(-not $f -or -not [IO.File]::Exists($f)){ return @() }
        if((New-Object IO.FileInfo $f).Length -gt 256KB){ Write-YumLog 'Service recovery: state.json is too large - ignored.'; return @() }
        $state=[IO.File]::ReadAllText($f) | ConvertFrom-Json
        $seen=@{}
        foreach($x in @($state.Services)){
            $name=if($x -is [string]){$x}else{[string]$x.Name}
            if(-not $name -or $name -notmatch $script:YumServiceNamePattern -or $seen.ContainsKey($name.ToLowerInvariant())){ continue }
            $seen[$name.ToLowerInvariant()]=$true
            $o=[pscustomobject]@{Name=$name;StoppedAt='';StartType='';Boot='';Attempts=0;LastError=''}
            if($x -isnot [string]){
                foreach($k in 'StoppedAt','StartType','Boot','LastError'){ try{ $o.$k=[string]$x.$k }catch{} }
                try{ $o.Attempts=[math]::Max(0,[math]::Min(1000,[int]$x.Attempts)) }catch{}
            } else { try{ $o.StoppedAt=[string]$state.Timestamp }catch{} }
            $out+=$o
            if($out.Count -ge 64){ break }
        }
    }catch{ try{ Write-YumLog ('Service recovery: state.json could not be read ({0}) - kept for a later try.' -f $_.Exception.Message) }catch{} }
    return @($out)
}

function Save-YumServiceJournal {
    param([object[]]$Entries)
    $f=[string]$script:Yum.StateFile; $tmp=$f+'.tmp'
    if(-not (Test-Path -LiteralPath $script:Yum.ConfigDirectory)){ New-Item -ItemType Directory -Path $script:Yum.ConfigDirectory -Force | Out-Null }
    if(-not @($Entries).Count){ Remove-Item -LiteralPath $f,$tmp -Force -ErrorAction SilentlyContinue; return }
    $json=ConvertTo-Json -InputObject ([pscustomobject]@{Version=2;Timestamp=(Get-Date).ToString('o');Services=@($Entries)}) -Depth 4
    [IO.File]::WriteAllText($tmp,$json,(New-Object Text.UTF8Encoding $false))
    if([IO.File]::Exists($f)){ [IO.File]::Replace($tmp,$f,[NullString]::Value) }else{ [IO.File]::Move($tmp,$f) }
}

function Save-YumStoppedServiceState {
    # Adds the services stopped in this session to the journal (older pending entries are kept).
    try {
        $j=@(Get-YumServiceJournal); $have=@{}; foreach($x in $j){ $have[$x.Name.ToLowerInvariant()]=$true }
        $boot=(Get-YumBootTime).ToUniversalTime().ToString('o')
        foreach($n in @($script:Yum.StoppedOptionalServices)){
            if(-not $n -or $n -notmatch $script:YumServiceNamePattern -or $have.ContainsKey(([string]$n).ToLowerInvariant())){ continue }
            $st=''; try{ $st=[string](Get-Service -Name $n -ErrorAction Stop).StartType }catch{}
            $j+=[pscustomobject]@{Name=[string]$n;StoppedAt=(Get-Date).ToUniversalTime().ToString('o');StartType=$st;Boot=$boot;Attempts=0;LastError=''}
            $have[([string]$n).ToLowerInvariant()]=$true
        }
        Save-YumServiceJournal -Entries $j
    } catch {
        Write-YumLogException 'Stopped-service state save failed' $_.Exception
    }
}

function Invoke-YumServiceRecovery {
    # Starts the journal's services again. Returns @{Restored;Pending;Dropped;Text}.
    # Left alone (entry dropped, nothing to restore): the service is gone, already running, now disabled, its start type
    # was changed since YUMRAM stopped it (a later choice by you or Windows), or the PC restarted since (Windows already
    # put it back to how it normally starts). Kept for later: anything that failed, e.g. without administrator rights.
    param([string]$Why='')
    $j=@(Get-YumServiceJournal)
    $res=[pscustomobject]@{Restored=@();Pending=@();Dropped=@();Text=''}
    if(-not $j.Count){ return $res }
    $boot=Get-YumBootTime; $elev=$false; try{ $elev=[bool](Test-YumIsElevated) }catch{}
    $keep=New-Object System.Collections.Generic.List[object]
    for($ix=0; $ix -lt $j.Count; $ix++){ $x=$j[$ix]
        $drop=$null
        try{
            $svc=Get-Service -Name $x.Name -ErrorAction SilentlyContinue
            if($null -eq $svc){ $drop='no longer exists' }
            elseif($svc.Status -eq 'Running' -or $svc.Status -eq 'StartPending'){ $drop='already running' }
            elseif([string]$svc.StartType -eq 'Disabled'){ $drop='disabled since' }
            elseif([string]$x.StartType -and [string]$svc.StartType -ne [string]$x.StartType){ $drop=('start type changed since ({0} -> {1})' -f $x.StartType,$svc.StartType) }
            elseif([string]$x.Boot -and $boot -ne [datetime]::MinValue -and [math]::Abs(([datetime]::Parse([string]$x.Boot,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)-$boot.ToUniversalTime()).TotalMinutes) -gt 2){ $drop='the PC restarted since' }
            else{
                Start-Service -Name $svc.Name -ErrorAction Stop
                $res.Restored+=$x.Name
                Write-YumLog ('Service recovery: started {0} again{1}.' -f $x.Name,$(if($Why){' ('+$Why+')'}else{''}))
            }
        }catch{
            $x.Attempts=[int]$x.Attempts+1; $x.LastError=$(if(-not $elev -and $_.Exception.Message -match 'denied|access|Cannot open'){'needs administrator rights'}else{[string]$_.Exception.Message})
            $keep.Add($x); $res.Pending+=$x.Name
            try{ Write-YumLog ('Service recovery: {0} not started yet - {1}; kept for the next try.' -f $x.Name,$x.LastError) }catch{}
        }
        if($drop){ $res.Dropped+=$x.Name; try{ Write-YumLog ('Service recovery: {0} left as it is - {1}.' -f $x.Name,$drop) }catch{} }
        # Durable after each service: what is done is written down before the next one is tried.
        try{ Save-YumServiceJournal -Entries (@($keep.ToArray())+@($j | Select-Object -Skip ($ix+1))) }catch{ try{ Write-YumLog ('Service recovery: journal not saved: {0}' -f $_.Exception.Message) }catch{} }
    }
    foreach($n in @($res.Restored)+@($res.Dropped)){ try{ [void]$script:Yum.StoppedOptionalServices.Remove([string]$n) }catch{} }
    $res.Text=('Service recovery: {0} restarted, {1} left as they are, {2} still to do.' -f @($res.Restored).Count,@($res.Dropped).Count,@($res.Pending).Count)
    try{ Write-YumLog $res.Text }catch{}
    return $res
}

function Restore-YumInterruptedServiceStops {
    try { [void](Invoke-YumServiceRecovery -Why 'after an interrupted YUMRAM session') }
    catch { Write-YumLogException 'Interrupted service-state recovery failed' $_.Exception }
}
function Get-YumOptionalBackgroundProcesses {
    @($script:Yum.Config.OptionalBackgroundProcesses)
}

function Test-YumOptionalBackgroundProcess {
    param([Parameter(Mandatory)][string]$Name)
    $clean=$Name -replace '\.exe$',''
    foreach($item in @(Get-YumOptionalBackgroundProcesses)) {
        if([string]$item -ieq $clean){return $true}
    }
    return $false
}

function Get-YumOptionalBackgroundProcessCandidates {
    param([int]$ForegroundPid=0,[int]$GamePid=0)
    $rows=New-Object System.Collections.Generic.List[object]
    $cpuMap=@{};try{if(Get-Command Get-YumProcessCpuMap -ErrorAction SilentlyContinue){$cpuMap=Get-YumProcessCpuMap}}catch{}
    foreach($p in @(Get-Process)) {
        try {
            if($p.Id -eq $PID -or $p.Id -eq $ForegroundPid -or $p.Id -eq $GamePid){continue}
            if(Test-YumProtectedProcess -Process $p){continue}
            if(-not (Test-YumOptionalBackgroundProcess -Name $p.ProcessName)){continue}
            if($p.PriorityClass -eq [System.Diagnostics.ProcessPriorityClass]::RealTime){continue}
            $cpu=0.0
            if($cpuMap.Contains([int]$p.Id)){ $cpu=[double]$cpuMap[[int]$p.Id] }
            else {
                try {
                    $cpuSeconds=[double]$p.TotalProcessorTime.TotalSeconds
                    $ageSeconds=1.0
                    try { $ageSeconds=[math]::Max(1.0,((Get-Date)-$p.StartTime).TotalSeconds) } catch {}
                    $cpu=[math]::Min(100.0,(($cpuSeconds/[math]::Max(1,[Environment]::ProcessorCount))/$ageSeconds)*100.0)
                } catch {}
            }
            $ws=[int64]$p.WorkingSet64
            if($ws -lt 50MB){continue}
            [void]$rows.Add([pscustomobject]@{Process=$p;WorkingSet=$ws;CPU=$cpu;Reason='Configured optional background process'})
        } catch {}
    }
    @($rows | Sort-Object WorkingSet -Descending)
}

function Invoke-YumStopOptionalBackgroundProcess {
    param([Parameter(Mandatory)][System.Diagnostics.Process]$Process)
    try {
        if(-not (Test-YumOptionalBackgroundProcess -Name $Process.ProcessName)){return [pscustomobject]@{Success=$false;Reason='YUMRAM only stops background programs it knows are optional.'}}
        if(Test-YumProtectedProcess -Process $Process){return [pscustomobject]@{Success=$false;Reason='Protected process'}}
        [void]$Process.CloseMainWindow()
        Start-Sleep -Milliseconds 250
        $Process.Refresh()
        if(-not $Process.HasExited){
            # Never use Kill here. Optional cleanup is cooperative only.
            return [pscustomobject]@{Success=$false;Reason='Process did not exit cooperatively'}
        }
        Write-YumLog ("Optional background process exited: {0} PID {1}" -f $Process.ProcessName,$Process.Id)
        return [pscustomobject]@{Success=$true;Reason='Exited cooperatively'}
    } catch {
        Write-YumLogException 'Optional background process stop failed' $_.Exception
        return [pscustomobject]@{Success=$false;Reason=$_.Exception.Message}
    }
}


function Test-YumOptionalServiceSafety {
    param([Parameter(Mandatory)][System.ServiceProcess.ServiceController]$Service)
    try {
        # Only user-approved, non-core, manually-started services are eligible.
        # Automatic/boot/system services are intentionally never stopped by YUMRAM.
        $protectedNames = @(
            'EventLog','RpcSs','DcomLaunch','RpcEptMapper','PlugPlay','Power','ProfSvc',
            'SamSs','Schedule','W32Time','Winmgmt','BITS','wuauserv','WinDefend',
            'SecurityHealthService','LanmanWorkstation','LanmanServer','Dhcp','Dnscache',
            'NlaSvc','Netman','AudioSrv','Audiosrv','Spooler','CryptSvc','Winlogon'
        )
        if ($protectedNames -contains $Service.Name) { return $false }
        if ($Service.CanStop -ne $true) { return $false }
        if (@($Service.DependentServices | Where-Object { $_.Status -eq 'Running' }).Count -gt 0) { return $false }
        $cim = Get-CimInstance Win32_Service -Filter ("Name='{0}'" -f ($Service.Name.Replace("'","''"))) -ErrorAction Stop
        if ($null -eq $cim) { return $false }
        if ([string]$cim.StartMode -ne 'Manual') { return $false }
        return $true
    } catch { return $false }
}

function Get-YumOptionalServiceCandidates {
    $rows=New-Object System.Collections.Generic.List[object]
    foreach($name in @(Get-YumOptionalServices)) {
        try {
            $svc=Get-Service -Name $name -ErrorAction Stop
            if($svc.Status -ne 'Running'){continue}
            if(-not (Test-YumOptionalServiceSafety -Service $svc)){continue}
            [void]$rows.Add([pscustomobject]@{Service=$svc;Name=$svc.Name;DisplayName=$svc.DisplayName;Reason='Explicitly user-approved optional service'})
        } catch {}
    }
    $rows.ToArray()
}

function Invoke-YumIntelligentStopService {
    param([Parameter(Mandatory)][System.ServiceProcess.ServiceController]$Service)
    try {
        # Intelligent target maintenance may stop a narrowly classified, manually-started
        # third-party service without requiring it to have been pre-listed by the user.
        # Safety is still mandatory: no core service, no automatic/boot service, no
        # running dependents, and the service must be stoppable. Startup configuration
        # is never changed; stopped services are restored on clean/interrupted shutdown.
        if(-not (Test-YumOptionalServiceSafety -Service $Service)){
            return [pscustomobject]@{Success=$false;Reason='Service did not pass YUMRAM intelligent-service safety policy'}
        }
        Stop-Service -Name $Service.Name -ErrorAction Stop
        if($script:Yum.StoppedOptionalServices -notcontains $Service.Name){
            [void]$script:Yum.StoppedOptionalServices.Add($Service.Name)
            Save-YumStoppedServiceState
        }
        Write-YumLog ("Intelligent target maintenance stopped service: {0} ({1})" -f $Service.Name,$Service.DisplayName)
        return [pscustomobject]@{Success=$true;Reason='Stopped temporarily; service startup configuration was not changed'}
    } catch {
        Write-YumLogException 'Intelligent service stop failed' $_.Exception
        return [pscustomobject]@{Success=$false;Reason=$_.Exception.Message}
    }
}

function Invoke-YumStopOptionalService {
    param([Parameter(Mandatory)][System.ServiceProcess.ServiceController]$Service)
    try {
        # Termination is intentionally disabled until the Intelligence database is proven stable.
        if($null -eq $script:Yum.Config.EnableServiceTermination -or -not [bool]$script:Yum.Config.EnableServiceTermination){return [pscustomobject]@{Success=$false;Reason='Service termination is disabled in the current stable build'}}
        if(-not (Get-YumOptionalServices | Where-Object {$_ -ieq $Service.Name})){return [pscustomobject]@{Success=$false;Reason='Service is not user-approved'}}
        if(-not (Test-YumOptionalServiceSafety -Service $Service)){return [pscustomobject]@{Success=$false;Reason='Service did not pass YUMRAM optional-service safety policy'}}
        Stop-Service -Name $Service.Name -ErrorAction Stop
        if($script:Yum.StoppedOptionalServices -notcontains $Service.Name){[void]$script:Yum.StoppedOptionalServices.Add($Service.Name);Save-YumStoppedServiceState}
        Write-YumLog ("Optional service stopped for reclaim: {0} ({1})" -f $Service.Name,$Service.DisplayName)
        return [pscustomobject]@{Success=$true;Reason='Stopped; service startup configuration was not changed'}
    } catch {
        Write-YumLogException 'Optional service stop failed' $_.Exception
        return [pscustomobject]@{Success=$false;Reason=$_.Exception.Message}
    }
}

function Restart-YumOptionalServices {
    # YUMRAM closing: same journal and rules as after a crash (#24) - only finished entries are removed.
    try{ Save-YumStoppedServiceState; [void](Invoke-YumServiceRecovery -Why 'YUMRAM closing') }catch{ Write-YumLogException 'Optional service restart failed' $_.Exception }
}
function Test-YumUserApprovedOptionalServiceName {
    param([string]$Name)
    if([string]::IsNullOrWhiteSpace($Name)){return $false}
    foreach($item in @(Get-YumOptionalServices)){if([string]$item -ieq $Name){return $true}}
    return $false
}
