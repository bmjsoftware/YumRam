#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #10): Diagnostics - local incident forensics for crashes, freezes, black screens and restarts.
#
#  Recorder: its own background runspace (never the CPU/RAM care workers, never the Overview sampler). Every 10 s it
#    reads CPU, memory, commit, GPU, VRAM and temperatures through the same functions the live readings use
#    (Core\LiveReadings.ps1); every 30 s it appends them to a daily CSV and refreshes the session heartbeat. A reading
#    that is not available is written as an empty field - never as 0. It runs while YUMRAM runs (also in the tray)
#    and stops when YUMRAM exits; a hard hang or power loss can stop it before the last write.
#  Sessions: start, heartbeat and a clean-end marker (exit, Windows shutting down, update). At the next start a
#    session without its marker is examined with Windows' own records (Kernel-Power, bug checks, unexpected shutdown,
#    planned shutdown, WHEA, display, storage, updates and drivers, crash dumps) and the last samples.
#  Incidents keep observed facts, the user's own answer, possible explanations and next steps apart, each with a
#    confidence. Nothing is a root cause unless Windows recorded one (a bug check code is a fact; what caused it is not).
#  Everything stays on this PC. Read-only: no repairs, no driver changes, no stress tests, no uploads.
#  Files (settings folder\diagnostics): diag-session.json, diag-sessions.json, diag-incidents.json, diag-state.json,
#    diag-samples-yyyyMMdd.csv. Kept 7 days (1-30) and at most 25 MB; damaged lines and files are skipped.

if (-not ('YumDiagNative' -as [type])) {
    Add-YumCompiledType -TypeName 'YumDiagNative' -Source @"
using System; using System.Runtime.InteropServices;
public static class YumDiagNative {
    [StructLayout(LayoutKind.Sequential)] public struct MEMEX { public uint Len, Load; public ulong TotalPhys, AvailPhys, TotalPage, AvailPage, TotalVirt, AvailVirt, AvailExt; }
    [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx(ref MEMEX m);
    [DllImport("kernel32.dll")] static extern ulong GetTickCount64();
    // { memory load %, total MB, available MB, commit limit MB, commit available MB }
    public static double[] Memory() { var m = new MEMEX(); m.Len = (uint)Marshal.SizeOf(typeof(MEMEX)); if (!GlobalMemoryStatusEx(ref m)) return null;
        return new double[] { m.Load, m.TotalPhys / 1048576.0, m.AvailPhys / 1048576.0, m.TotalPage / 1048576.0, m.AvailPage / 1048576.0 }; }
    public static ulong Uptime() { return GetTickCount64(); }
}
"@
}

$script:YumDiagColumns=@('Time','CpuPct','MemPct','AvailMB','CommitPct','GpuPct','VramMB','DiskPct','DiskMs','CpuTempC','GpuTempC')
$script:YumDiagApi=@{
    Events={ param([string]$Log,[datetime]$StartUtc,[datetime]$EndUtc) Get-YumDiagWindowsEvents -Log $Log -StartUtc $StartUtc -EndUtc $EndUtc }
    Dumps={ param([datetime]$StartUtc,[datetime]$EndUtc) Get-YumDiagDumps -StartUtc $StartUtc -EndUtc $EndUtc }
    Now={ [datetime]::UtcNow }
    Boot={ Get-YumBootTimeUtc }
}

function Get-YumDiagDir {
    $d=Join-Path ([string]$script:Yum.ConfigDirectory) 'diagnostics'
    if(-not [IO.Directory]::Exists($d)){ [void][IO.Directory]::CreateDirectory($d) }
    return $d
}
function Get-YumDiagSettings {
    $on=$true; $days=7
    try{ if($script:Yum.Config.Contains('DiagnosticsRecording')){ $on=[bool]$script:Yum.Config['DiagnosticsRecording'] } }catch{}
    try{ if($script:Yum.Config.Contains('DiagnosticsRetentionDays')){ $days=[int]$script:Yum.Config['DiagnosticsRetentionDays'] } }catch{}
    return @{Enabled=$on;RetentionDays=[math]::Max(1,[math]::Min(30,$days));MaxMB=25;SampleSeconds=10;FlushSeconds=30;TempSeconds=60;EventScanSeconds=600}
}
function Get-YumBootTimeUtc { return [datetime]::UtcNow.AddMilliseconds(-[double][YumDiagNative]::Uptime()) }

function Write-YumDiagJson {
    # Write to a temporary file first, then replace: a power cut leaves the old file, never half a file.
    param([string]$Name,$Object,[int]$Depth=8)
    $p=Join-Path (Get-YumDiagDir) $Name; $t=$p+'.tmp'
    [IO.File]::WriteAllText($t,(ConvertTo-Json -InputObject $Object -Depth $Depth),(New-Object Text.UTF8Encoding($false)))
    if([IO.File]::Exists($p)){ [IO.File]::Replace($t,$p,[NullString]::Value) }else{ [IO.File]::Move($t,$p) }
}
function Read-YumDiagJson {
    param([string]$Name)
    $p=Join-Path (Get-YumDiagDir) $Name
    if(-not [IO.File]::Exists($p)){ return $null }
    $text=$null
    for($i=0;$i -lt 5 -and $null -eq $text;$i++){ try{ $text=[IO.File]::ReadAllText($p) }catch [IO.FileNotFoundException]{ return $null }catch{ Start-Sleep -Milliseconds 40 } }
    if($null -eq $text){ return $null }
    try{ return ($text | ConvertFrom-Json) }catch{ try{ Write-YumLog ('Diagnostics: {0} was damaged and is started again.' -f $Name) }catch{}; try{ Move-Item -LiteralPath $p -Destination ($p+'.damaged') -Force }catch{}; return $null }
}

#---------------------------------------------------------------- sessions
function Start-YumDiagSession {
    # Returns the previous session when it ended without its marker (to be examined), else $null.
    $prev=Read-YumDiagJson 'diag-session.json'
    $now=& $script:YumDiagApi.Now
    $s=[ordered]@{Schema=1;Id=[guid]::NewGuid().ToString('N');Started=$now.ToString('o');Heartbeat=$now.ToString('o');Pid=$PID;Version=[string]$script:Yum.Config.Version;BootUtc=(& $script:YumDiagApi.Boot).ToString('o');Clean=$false;Reason=''}
    if($null -ne $prev){
        $hist=@(); $h=Read-YumDiagJson 'diag-sessions.json'; if($null -ne $h){ $hist=@($h.Sessions) }
        $hist=@($hist)+@([pscustomobject]@{Id=[string]$prev.Id;Started=[string]$prev.Started;Heartbeat=[string]$prev.Heartbeat;Clean=[bool]$prev.Clean;Reason=[string]$prev.Reason;Version=[string]$prev.Version})
        if($hist.Count -gt 100){ $hist=@($hist | Select-Object -Last 100) }
        Write-YumDiagJson 'diag-sessions.json' ([ordered]@{Schema=1;Sessions=$hist})
    }
    Write-YumDiagJson 'diag-session.json' $s
    $script:Yum['DiagSession']=$s
    if($null -ne $prev -and -not [bool]$prev.Clean){ return $prev }
    return $null
}
function Update-YumDiagHeartbeat {
    $s=$script:Yum['DiagSession']; if($null -eq $s){ return }
    $s.Heartbeat=(& $script:YumDiagApi.Now).ToString('o')
    Write-YumDiagJson 'diag-session.json' $s
}
function Stop-YumDiagSession {
    # The clean-end marker: exit, Windows shutting down, update, restart.
    param([string]$Reason='exit')
    $s=$script:Yum['DiagSession']; if($null -eq $s -or [bool]$s.Clean){ return }
    $s.Heartbeat=(& $script:YumDiagApi.Now).ToString('o'); $s.Clean=$true; $s.Reason=$Reason
    try{ Write-YumDiagJson 'diag-session.json' $s }catch{}
}

#---------------------------------------------------------------- samples
function ConvertTo-YumDiagCsvLine {
    param($Sample)
    $f=foreach($c in $script:YumDiagColumns){
        $v=$Sample.$c
        if($c -eq 'Time'){ ([datetime]$v).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
        elseif($null -eq $v){ '' }   # not available: empty, never 0
        else{ ([double]$v).ToString('0.#',[Globalization.CultureInfo]::InvariantCulture) }
    }
    return ($f -join ',')
}
function ConvertFrom-YumDiagCsvLine {
    param([string]$Line)
    $p=$Line.Split(','); if($p.Count -ne $script:YumDiagColumns.Count){ return $null }
    $t=[datetime]::MinValue
    if(-not [datetime]::TryParseExact($p[0],'yyyy-MM-ddTHH:mm:ssZ',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]'AdjustToUniversal,AssumeUniversal',[ref]$t)){ return $null }
    $o=[ordered]@{Time=$t}
    for($i=1;$i -lt $p.Count;$i++){ $d=0.0; $o[$script:YumDiagColumns[$i]]=$(if($p[$i] -ne '' -and [double]::TryParse($p[$i],[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$d)){$d}else{$null}) }
    return [pscustomobject]$o
}
function Add-YumDiagSamples {
    param([object[]]$Samples)
    if(-not @($Samples).Count){ return }
    $dir=Get-YumDiagDir
    foreach($g in @($Samples | Group-Object { ([datetime]$_.Time).ToUniversalTime().ToString('yyyyMMdd') })){
        $p=Join-Path $dir ('diag-samples-{0}.csv' -f $g.Name)
        $lines=@($g.Group | ForEach-Object { ConvertTo-YumDiagCsvLine $_ })
        if(-not [IO.File]::Exists($p)){ $lines=@($script:YumDiagColumns -join ',')+$lines }
        [IO.File]::AppendAllText($p,(($lines -join "`r`n")+"`r`n"),(New-Object Text.UTF8Encoding($false)))
    }
}
function Get-YumDiagSamples {
    param([datetime]$FromUtc,[datetime]$ToUtc=([datetime]::UtcNow))
    $dir=Get-YumDiagDir; $out=New-Object System.Collections.Generic.List[object]
    for($d=$FromUtc.Date;$d -le $ToUtc.Date;$d=$d.AddDays(1)){
        $p=Join-Path $dir ('diag-samples-{0}.csv' -f $d.ToString('yyyyMMdd'))
        if(-not [IO.File]::Exists($p)){ continue }
        $lines=@(); try{ $fs=New-Object IO.FileStream($p,'Open','Read','ReadWrite'); try{ $sr=New-Object IO.StreamReader($fs); $lines=$sr.ReadToEnd() -split "`r?`n" }finally{ $fs.Dispose() } }catch{ continue }
        foreach($l in $lines){ if(-not $l -or $l.StartsWith('Time')){ continue }; $s=ConvertFrom-YumDiagCsvLine $l; if($null -ne $s -and $s.Time -ge $FromUtc -and $s.Time -le $ToUtc){ $out.Add($s) } }
    }
    return $out.ToArray()
}
function Invoke-YumDiagRetention {
    # Older than the retention days -> removed; then the oldest sample days until all of it fits in MaxMB.
    param([int]$Days=7,[int]$MaxMB=25)
    $dir=Get-YumDiagDir; $cut=[datetime]::UtcNow.Date.AddDays(-$Days)
    $files=@(Get-ChildItem -LiteralPath $dir -Filter 'diag-samples-*.csv' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    foreach($f in $files){ $dt=[datetime]::MinValue; if([datetime]::TryParseExact(($f.BaseName -replace '^diag-samples-',''),'yyyyMMdd',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$dt) -and $dt -lt $cut){ Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue } }
    $files=@(Get-ChildItem -LiteralPath $dir -Filter 'diag-samples-*.csv' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    $total=0L; foreach($f in $files){ $total+=[int64]$f.Length }   # Measure-Object has no .Sum on an empty list (strict mode)
    $i=0; while($total -gt [int64]$MaxMB*1MB -and $i -lt $files.Count-1){ $total-=$files[$i].Length; Remove-Item -LiteralPath $files[$i].FullName -Force -ErrorAction SilentlyContinue; $i++ }
}
function Get-YumDiagStorageMB {
    try{ return [math]::Round(((Get-ChildItem -LiteralPath (Get-YumDiagDir) -File -ErrorAction Stop | Measure-Object Length -Sum).Sum+0)/1MB,1) }catch{ return 0.0 }
}

function Get-YumDiagSample {
    # One reading of everything this PC offers. $null fields = not available here (shown as such, never as 0).
    param([hashtable]$Live)
    $o=[ordered]@{Time=[datetime]::UtcNow;CpuPct=$null;MemPct=$null;AvailMB=$null;CommitPct=$null;GpuPct=$null;VramMB=$null;DiskPct=$null;DiskMs=$null;CpuTempC=$null;GpuTempC=$null}
    try{ $c=Get-YumLiveCpu; if($null -ne $c){ $o.CpuPct=[double]$c.Percent } }catch{}
    try{ $m=[YumDiagNative]::Memory(); if($null -ne $m){ $o.MemPct=$m[0]; $o.AvailMB=[math]::Round($m[2],0); if($m[3] -gt 0){ $o.CommitPct=[math]::Round(100*($m[3]-$m[4])/$m[3],1) } } }catch{}
    try{ $g=Get-YumLiveGpu; $Live.Gpu=$g; if($null -ne $g -and @($g.Adapters).Count){ $o.GpuPct=[double]$g.Busiest; if($null -ne $g.Main -and $null -ne $g.Main.VramUsedGB){ $o.VramMB=[math]::Round([double]$g.Main.VramUsedGB*1024,0) } } }catch{}
    try{ $k=Get-YumLiveDisk; $rd=@($k.Disks | Where-Object { $null -ne $_.ActivePercent }); if($rd.Count){ $o.DiskPct=[double]$k.Busiest; $o.DiskMs=[math]::Round([double](($rd | Measure-Object ResponseMs -Maximum).Maximum),1) } }catch{}
    if(((Get-Date)-[datetime]$Live.TempsAt).TotalSeconds -ge 55){ $Live.TempsAt=Get-Date; try{ $Live.Temps=Get-YumLiveTemps -Gpu $Live.Gpu -Previous $Live.Temps }catch{ $Live.Temps=$null } }
    if($null -ne $Live.Temps){ $o.CpuTempC=$Live.Temps.CpuC; $o.GpuTempC=$Live.Temps.GpuC }
    return [pscustomobject]$o
}

#---------------------------------------------------------------- Windows evidence
# (Provider, event id) -> what it means. Ids repeat across providers, so both are matched.
$script:YumDiagEventKinds=@(
    @{P='Microsoft-Windows-Kernel-Power';Ids=@(41);K='KernelPower41'}
    @{P='EventLog';Ids=@(6008);K='UnexpectedShutdown'}
    @{P='EventLog';Ids=@(6006);K='CleanStop'}
    @{P='User32';Ids=@(1074);K='PlannedShutdown'}
    @{P='Microsoft-Windows-Kernel-General';Ids=@(13);K='CleanStop'}
    @{P='Microsoft-Windows-Kernel-General';Ids=@(12);K='Boot'}
    @{P='Microsoft-Windows-WER-SystemErrorReporting';Ids=@(1001);K='Bugcheck'}
    @{P='BugCheck';Ids=@(1001);K='Bugcheck'}
    @{P='Microsoft-Windows-WHEA-Logger';Ids=@(1,17,18,19,20,46,47);K='Whea'}
    @{P='Display';Ids=@(4101);K='Tdr'}
    @{P='disk';Ids=@(7,11,51,153);K='Storage'}
    @{P='stornvme';Ids=@(11,129);K='Storage'}
    @{P='storahci';Ids=@(129);K='Storage'}
    @{P='Ntfs';Ids=@(55,98,140);K='Storage'}
    @{P='Microsoft-Windows-Ntfs';Ids=@(55,98,140);K='Storage'}
    @{P='Microsoft-Windows-WindowsUpdateClient';Ids=@(19);K='Update'}
    @{P='Microsoft-Windows-UserPnp';Ids=@(20001,20003);K='Driver'}
    @{P='Application Error';Ids=@(1000);K='AppCrash'}
    @{P='Application Hang';Ids=@(1002);K='AppHang'}
    @{P='Windows Error Reporting';Ids=@(1001);K='Wer'}
)
function Get-YumDiagEventKind {
    param([string]$Provider,[int]$Id,[string]$Message='')
    foreach($k in $script:YumDiagEventKinds){ if($k.P -eq $Provider -and $k.Ids -contains $Id){
        if($k.K -eq 'Wer'){ if($Message -match '(?i)LiveKernelEvent'){ return 'LiveKernel' }; return '' }
        if($k.K -eq 'Whea' -and $Id -in 1,18){ return 'WheaFatal' }
        return $k.K } }
    return ''
}
function Get-YumDiagWindowsEvents {
    # System or Application log, one bounded time window. Returns @{Rows;Available;Reason}.
    param([ValidateSet('System','Application')][string]$Log,[datetime]$StartUtc,[datetime]$EndUtc)
    # Windows refuses a query with more than about 20 event ids, so the ids go in small groups.
    $app=@(1000,1001,1002)
    $ids=@($script:YumDiagEventKinds | ForEach-Object { $_.Ids } | Select-Object -Unique | Where-Object { if($Log -eq 'Application'){ $app -contains $_ }else{ $_ -notin 1000,1002 } })
    $ev=@()
    for($i=0;$i -lt $ids.Count;$i+=12){
        $idx=(@($ids[$i..([math]::Min($i+11,$ids.Count-1))]) | ForEach-Object { 'EventID={0}' -f $_ }) -join ' or '
        $xp=("*[System[({0}) and TimeCreated[@SystemTime>='{1}' and @SystemTime<='{2}']]]" -f $idx,$StartUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ'),$EndUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ'))
        try{ $ev+=@(Get-WinEvent -LogName $Log -FilterXPath $xp -MaxEvents 400 -ErrorAction Stop) }
        catch{ if($_.FullyQualifiedErrorId -notmatch 'NoMatchingEventsFound'){ return @{Rows=@();Available=$false;Reason=$_.Exception.Message} } }
    }
    $rows=foreach($e in $ev){
        $msg=''; try{ $msg=[string]$e.Message }catch{}
        $kind=Get-YumDiagEventKind -Provider ([string]$e.ProviderName) -Id ([int]$e.Id) -Message $msg
        if(-not $kind){ continue }
        $lv=0; try{ $lv=[int]$e.Level }catch{}
        if($kind -eq 'Storage' -and ($lv -eq 4 -or $lv -eq 0)){ continue }   # e.g. Ntfs 98 "volume is healthy" - information, not a problem
        $data=@{}; try{ foreach($d in @(([xml]$e.ToXml()).Event.EventData.Data)){ if($d -and $d.Name){ $data[[string]$d.Name]=[string]$d.'#text' } } }catch{}
        [pscustomobject]@{Time=$e.TimeCreated.ToUniversalTime();Log=$Log;Provider=[string]$e.ProviderName;Id=[int]$e.Id;Kind=$kind;Level=[string]$e.LevelDisplayName;LevelNum=$lv;Message=$(if($msg.Length -gt 400){$msg.Substring(0,400)+'…'}else{$msg});Data=$data}
    }
    return @{Rows=@($rows);Available=$true;Reason=''}
}
function Get-YumDiagDumps {
    # Crash dump files Windows wrote (names, times, sizes only - never their contents). Usually administrator only.
    param([datetime]$StartUtc,[datetime]$EndUtc)
    $out=@(); $ok=$true; $why=''
    foreach($p in @((Join-Path $env:WINDIR 'Minidump'),(Join-Path $env:WINDIR 'MEMORY.DMP'))){
        try{
            if([IO.Directory]::Exists($p)){ $out+=@(Get-ChildItem -LiteralPath $p -Filter *.dmp -File -ErrorAction Stop | Where-Object { $_.LastWriteTimeUtc -ge $StartUtc -and $_.LastWriteTimeUtc -le $EndUtc } | ForEach-Object { [pscustomobject]@{Path=$_.FullName;TimeUtc=$_.LastWriteTimeUtc;SizeMB=[math]::Round($_.Length/1MB,1)} }) }
            elseif([IO.File]::Exists($p)){ $f=Get-Item -LiteralPath $p -ErrorAction Stop; if($f.LastWriteTimeUtc -ge $StartUtc -and $f.LastWriteTimeUtc -le $EndUtc){ $out+=[pscustomobject]@{Path=$f.FullName;TimeUtc=$f.LastWriteTimeUtc;SizeMB=[math]::Round($f.Length/1MB,1)} } }
        }catch{ $ok=$false; $why='Windows keeps crash dump files for administrators only.' }
    }
    return @{Rows=$out;Available=$ok;Reason=$why}
}

$script:YumBugcheckNames=@{
    '0x0000000a'=@('IRQL_NOT_LESS_OR_EQUAL','often a driver; sometimes memory')
    '0x0000001a'=@('MEMORY_MANAGEMENT','memory (RAM, its settings) or a driver')
    '0x0000001e'=@('KMODE_EXCEPTION_NOT_HANDLED','usually a driver')
    '0x0000003b'=@('SYSTEM_SERVICE_EXCEPTION','usually a driver, sometimes security or anti-cheat software')
    '0x00000050'=@('PAGE_FAULT_IN_NONPAGED_AREA','a driver, memory or a damaged system file')
    '0x0000007a'=@('KERNEL_DATA_INPAGE_ERROR','the drive or its cable, or memory')
    '0x0000007e'=@('SYSTEM_THREAD_EXCEPTION_NOT_HANDLED','usually a driver')
    '0x0000009f'=@('DRIVER_POWER_STATE_FAILURE','a driver during sleep, wake or power changes')
    '0x000000d1'=@('DRIVER_IRQL_NOT_LESS_OR_EQUAL','usually a network, storage or graphics driver')
    '0x000000ef'=@('CRITICAL_PROCESS_DIED','damaged system files or the drive')
    '0x000000f4'=@('CRITICAL_OBJECT_TERMINATION','the drive or damaged system files')
    '0x00000101'=@('CLOCK_WATCHDOG_TIMEOUT','the processor, its settings (overclock/undervolt) or the BIOS')
    '0x00000109'=@('CRITICAL_STRUCTURE_CORRUPTION','a driver, memory, or overclocking')
    '0x00000116'=@('VIDEO_TDR_FAILURE','the graphics driver or graphics card')
    '0x00000117'=@('VIDEO_TDR_TIMEOUT_DETECTED','the graphics driver or graphics card')
    '0x00000124'=@('WHEA_UNCORRECTABLE_ERROR','hardware: processor, memory, power or overclocking')
    '0x00000133'=@('DPC_WATCHDOG_VIOLATION','a driver (often storage) or the drive''s firmware')
    '0x00000139'=@('KERNEL_SECURITY_CHECK_FAILURE','a driver or damaged memory')
    '0x00000141'=@('VIDEO_ENGINE_TIMEOUT_DETECTED','the graphics driver or graphics card')
    '0x00000154'=@('UNEXPECTED_STORE_EXCEPTION','the drive or memory')
    '0x000000c2'=@('BAD_POOL_CALLER','a driver')
    '0x00000019'=@('BAD_POOL_HEADER','a driver or memory')
}
function Format-YumBugcheck {
    param([string]$Code)
    $c=$Code.ToLowerInvariant(); if($c -match '^0x([0-9a-f]+)$'){ $c='0x'+$Matches[1].PadLeft(8,'0') }
    $n=$script:YumBugcheckNames[$c]
    return @{Code=$c;Name=$(if($n){$n[0]}else{''});Hint=$(if($n){$n[1]}else{''})}
}

#---------------------------------------------------------------- the incident model
function New-YumDiagIncident {
    param([string]$Kind,[string]$Title,[string]$Confidence,[datetime]$FromUtc,[datetime]$ToUtc)
    return [pscustomobject][ordered]@{Schema=1;Id=[guid]::NewGuid().ToString('N');Kind=$Kind;Title=$Title;Detected=([datetime]::UtcNow).ToString('o');FromUtc=$FromUtc.ToString('o');ToUtc=$ToUtc.ToString('o')
        Confidence=$Confidence;Summary='';Facts=@();UserSymptom='';NeedsSymptom=$false;Possible=@();NextSteps=@();Timeline=@();Technical=@();Gaps=@();Sources=@()}
}
function Add-YumDiagFact { param($Incident,[datetime]$TimeUtc,[string]$Source,[string]$Text) $Incident.Facts=@($Incident.Facts)+@([pscustomobject]@{Time=$TimeUtc.ToString('o');Source=$Source;Text=$Text}) }
function Add-YumDiagPossible { param($Incident,[string]$Text,[string]$Confidence,[string]$For,[string]$Against='') $Incident.Possible=@($Incident.Possible)+@([pscustomobject]@{Text=$Text;Confidence=$Confidence;For=$For;Against=$Against}) }
function Add-YumDiagStep { param($Incident,[string]$Text,[string]$Why,[string]$Page='',[string]$Url='') if(@($Incident.NextSteps | Where-Object { $_.Text -eq $Text }).Count){ return }; $Incident.NextSteps=@($Incident.NextSteps)+@([pscustomobject]@{Text=$Text;Why=$Why;Page=$Page;Url=$Url}) }

$script:YumDiagSymptoms=[ordered]@{BlueScreen='Blue screen';BlackScreen='Screen went black / no signal';Froze='PC froze / stopped responding';Restarted='PC restarted by itself';PoweredOff='PC powered off';YumramOnly='YUMRAM closed but Windows kept running';Other='Something else';NotSure='I''m not sure'}

function Get-YumDiagIncidentFromEvidence {
    # The previous session ended without its marker. Decide what can be said about it - deterministic, testable.
    # Returns $null when it was not an incident (Windows shut down or restarted normally, or YUMRAM was updated).
    param($Previous,[datetime]$BootUtc,[object[]]$Events=@(),[object[]]$Samples=@(),[object[]]$Dumps=@(),[hashtable]$Coverage=@{},[datetime]$UpdatedUtc=[datetime]::MinValue)
    $hb=([datetime]$Previous.Heartbeat).ToUniversalTime(); $st=([datetime]$Previous.Started).ToUniversalTime()
    $ev=@($Events | Sort-Object Time)
    $around=@($ev | Where-Object { $_.Time -ge $hb.AddMinutes(-2) -and $_.Time -le $BootUtc.AddMinutes(5) })
    $restarted=($BootUtc -gt $hb)
    if(-not $restarted){
        if($UpdatedUtc -ge $hb.AddMinutes(-1)){ return $null }   # YUMRAM updated itself and started again
        # Fast Startup keeps the uptime across a shutdown: a planned shutdown after the last heartbeat is still no incident.
        if(@($ev | Where-Object { $_.Kind -in 'PlannedShutdown','CleanStop' -and $_.Time -ge $hb.AddMinutes(-2) }).Count){ return $null }
        $inc=New-YumDiagIncident -Kind 'YumramEnded' -Title 'YUMRAM stopped, Windows kept running' -Confidence 'Confirmed' -FromUtc $hb -ToUtc ([datetime]::UtcNow)
        Add-YumDiagFact $inc $hb 'YUMRAM' 'YUMRAM''s last sign of life; Windows was not restarted afterwards.'
        $own=@($ev | Where-Object { $_.Kind -eq 'AppCrash' -and $_.Message -match '(?i)powershell\.exe' -and $_.Time -ge $hb.AddMinutes(-1) })
        if($own.Count){ Add-YumDiagFact $inc $own[0].Time 'Application log' 'Windows recorded that YUMRAM''s program (powershell.exe) crashed.'; $inc.Summary='YUMRAM itself crashed. The PC was fine. If it happens again, send a problem report from About.' ; Add-YumDiagStep $inc 'Send a problem report (About > Report a problem)' 'It includes YUMRAM''s log, so the crash can be fixed.' 'About' }
        else{ $inc.Summary='YUMRAM was ended without closing normally (for example from Task Manager, or Windows signed you out). The PC itself kept running.' }
        $inc.Sources=@('YUMRAM session markers','Application log')
        return $inc
    }
    $planned=@($around | Where-Object { $_.Kind -in 'PlannedShutdown','CleanStop' -and $_.Time -ge $hb.AddMinutes(-2) -and $_.Time -le $BootUtc })
    $k41=@($around | Where-Object { $_.Kind -eq 'KernelPower41' -and $_.Time -ge $hb })
    $bug=@($around | Where-Object { $_.Kind -eq 'Bugcheck' -and $_.Time -ge $hb })
    $u6008=@($around | Where-Object { $_.Kind -eq 'UnexpectedShutdown' -and $_.Time -ge $hb })
    if($planned.Count -and -not $k41.Count -and -not $bug.Count -and -not $u6008.Count){ return $null }   # Windows shut down / restarted normally (updates included)

    $code=''
    foreach($b in $bug){ if($b.Message -match '0x[0-9a-fA-F]{8}'){ $code=$Matches[0]; break } }
    if(-not $code){ foreach($k in $k41){ $bc=0L; if($k.Data.ContainsKey('BugcheckCode') -and [int64]::TryParse([string]$k.Data['BugcheckCode'],[ref]$bc) -and $bc -ne 0){ $code=('0x{0:x8}' -f $bc); break } } }
    $button=@($k41 | Where-Object { $_.Data.ContainsKey('PowerButtonTimestamp') -and [string]$_.Data['PowerButtonTimestamp'] -notin '','0' })
    if($code){
        $bc=Format-YumBugcheck $code
        $inc=New-YumDiagIncident -Kind 'BlueScreen' -Title ('Blue screen ({0})' -f $(if($bc.Name){$bc.Name}else{$bc.Code})) -Confidence 'Confirmed' -FromUtc $hb -ToUtc $BootUtc
        $inc.Summary=('Windows stopped with a blue screen (bug check {0}{1}) and restarted.' -f $bc.Code,$(if($bc.Name){' '+$bc.Name}else{''}))
        Add-YumDiagFact $inc $(if($bug.Count){$bug[0].Time}else{$k41[0].Time}) 'System log' ('Bug check {0}{1} was recorded.' -f $bc.Code,$(if($bc.Name){' ('+$bc.Name+')'}else{''}))
        if($bc.Hint){ Add-YumDiagPossible $inc ('This stop code is most often caused by {0}.' -f $bc.Hint) 'Possible' ('Bug check '+$bc.Code) 'A stop code points to an area, not to one part: it needs the other evidence below.' }
        Add-YumDiagStep $inc 'Check for driver and BIOS updates for this PC' 'Many blue screens are fixed by the device maker''s newer driver or BIOS. Install only what matches your exact model.' 'Updates'
        if($bc.Code -in '0x00000124','0x00000101','0x0000001a'){ Add-YumDiagStep $inc 'Undo any overclock, undervolt or XMP/EXPO memory profile, then test' 'These stop codes are common when hardware runs past what it can do reliably.' }
        if($bc.Code -in '0x0000001a','0x00000050','0x00000139','0x00000019'){ Add-YumDiagStep $inc 'Run Windows Memory Diagnostic (search for it in Start; it restarts the PC)' 'It tests the RAM itself, which YUMRAM cannot do from inside Windows.' }
        if($bc.Code -in '0x0000007a','0x00000154','0x000000ef','0x000000f4'){ Add-YumDiagStep $inc 'Check the drive in Health check' 'This stop code often involves the drive or damaged system files.' 'Health' }
    } elseif($button.Count){
        $inc=New-YumDiagIncident -Kind 'ForcedPowerOff' -Title 'PC was switched off with the power button' -Confidence 'Strong evidence' -FromUtc $hb -ToUtc $BootUtc
        $inc.Summary='Windows recorded that the power button was held until the PC switched off. That usually means the PC had frozen or the screen had gone black - tell YUMRAM which.'
        Add-YumDiagFact $inc $button[0].Time 'System log' 'Kernel-Power 41: the system restarted without shutting down cleanly, and the power button was pressed.'
        $inc.NeedsSymptom=$true
    } elseif($k41.Count -or $u6008.Count){
        $inc=New-YumDiagIncident -Kind 'UnexpectedRestart' -Title 'PC restarted or lost power unexpectedly' -Confidence 'Insufficient evidence' -FromUtc $hb -ToUtc $BootUtc
        $inc.Summary='Windows restarted without shutting down first. Windows did not record why - this alone does not show a cause (power loss, a freeze, or a hardware fault all look the same).'
        foreach($e in @($k41+$u6008 | Select-Object -First 2)){ Add-YumDiagFact $inc $e.Time 'System log' $(if($e.Kind -eq 'KernelPower41'){'Kernel-Power 41: the system rebooted without cleanly shutting down first.'}else{'Event 6008: the previous shutdown was unexpected.'}) }
        $inc.NeedsSymptom=$true
    } else {
        $inc=New-YumDiagIncident -Kind 'Unknown' -Title 'Previous session ended without a trace' -Confidence 'Insufficient evidence' -FromUtc $hb -ToUtc $BootUtc
        $inc.Summary='YUMRAM could not confirm how the previous session ended, and Windows recorded nothing about it.'
        $inc.NeedsSymptom=$true
    }
    Add-YumDiagFact $inc $hb 'YUMRAM' ('Last sign of life from YUMRAM (this session had started {0:g}).' -f $st.ToLocalTime())
    Add-YumDiagFact $inc $BootUtc 'Windows' 'Windows started again.'
    # Supporting evidence around the incident (30 minutes before the last heartbeat .. a few minutes after start).
    $near=@($ev | Where-Object { $_.Time -ge $hb.AddMinutes(-30) -and $_.Time -le $BootUtc.AddMinutes(5) })
    $whea=@($near | Where-Object { $_.Kind -in 'Whea','WheaFatal' })
    if(@($whea | Where-Object { $_.Kind -eq 'WheaFatal' }).Count){ Add-YumDiagFact $inc $whea[0].Time 'WHEA' 'Windows recorded a fatal hardware error.'; Add-YumDiagPossible $inc 'A hardware fault (processor, memory, PCIe device or power).' 'Strong evidence' 'A fatal WHEA hardware error was recorded around this time.'; Add-YumDiagStep $inc 'Undo any overclock or undervolt; check that the PC gets enough power' 'Fatal hardware errors are most often caused by unstable settings or power.' }
    elseif($whea.Count){ Add-YumDiagFact $inc $whea[0].Time 'WHEA' ('Windows corrected {0} hardware error(s) around this time.' -f $whea.Count); Add-YumDiagPossible $inc 'Hardware running at its limit (corrected errors are a warning sign).' 'Possible' ('{0} corrected WHEA error(s).' -f $whea.Count) 'Corrected errors are handled by Windows and can be harmless.' }
    $tdr=@($near | Where-Object { $_.Kind -in 'Tdr','LiveKernel' })
    if($tdr.Count){ Add-YumDiagFact $inc $tdr[0].Time $tdr[0].Provider 'The graphics driver stopped responding and was restarted by Windows.'; Add-YumDiagPossible $inc 'The graphics driver or graphics card.' 'Possible' 'Windows restarted the graphics driver shortly before.' ; Add-YumDiagStep $inc 'Update or reinstall the graphics driver from the card maker' 'The graphics driver had stopped responding.' 'Updates' }
    $sto=@($near | Where-Object { $_.Kind -eq 'Storage' })
    if($sto.Count){ Add-YumDiagFact $inc $sto[0].Time $sto[0].Provider ('{0} drive or file-system error(s) were recorded.' -f $sto.Count); Add-YumDiagPossible $inc 'The drive, its cable or its driver.' 'Possible' ('{0} storage error(s) around this time.' -f $sto.Count); Add-YumDiagStep $inc 'Check the drive in Health check' 'Storage errors were recorded.' 'Health' }
    if($Dumps.Count){ Add-YumDiagFact $inc $Dumps[0].TimeUtc 'Crash dump' ('Windows saved a crash dump: {0} ({1} MB).' -f [IO.Path]::GetFileName($Dumps[0].Path),$Dumps[0].SizeMB) }
    # The last readings before the end.
    $last=@($Samples | Where-Object { $_.Time -le $hb.AddMinutes(1) -and $_.Time -ge $hb.AddMinutes(-10) })
    if($last.Count){
        $hotC=@($last | Where-Object { $null -ne $_.CpuTempC } | Measure-Object CpuTempC -Maximum); $hotG=@($last | Where-Object { $null -ne $_.GpuTempC } | Measure-Object GpuTempC -Maximum)
        $tc=$(if($hotC.Count -and $hotC[0].Count){[double]$hotC[0].Maximum}else{$null}); $tg=$(if($hotG.Count -and $hotG[0].Count){[double]$hotG[0].Maximum}else{$null})
        $cm=($last | Where-Object { $null -ne $_.CommitPct } | Measure-Object CommitPct -Maximum).Maximum
        Add-YumDiagFact $inc $last[-1].Time 'YUMRAM recording' ('Last 10 minutes: CPU up to {0} %, memory up to {1} %{2}{3}.' -f [math]::Round((($last | Where-Object { $null -ne $_.CpuPct } | Measure-Object CpuPct -Maximum).Maximum+0),0),[math]::Round((($last | Where-Object { $null -ne $_.MemPct } | Measure-Object MemPct -Maximum).Maximum+0),0),$(if($null -ne $tc){', CPU area up to {0} °C' -f $tc}else{', CPU temperature not available'}),$(if($null -ne $tg){', graphics up to {0} °C' -f $tg}else{''}))
        if(($null -ne $tc -and $tc -ge 95) -or ($null -ne $tg -and $tg -ge 90)){ Add-YumDiagPossible $inc 'Overheating.' 'Possible' 'Temperatures were very high just before.' 'One high reading is not proof: some parts are designed to run hot.'; Add-YumDiagStep $inc 'Clean the vents and fans; keep a laptop on a hard surface' 'It was running very hot just before.' }
        if($null -ne $cm -and [double]$cm -ge 95){ Add-YumDiagPossible $inc 'Running out of memory (the page file was nearly full).' 'Possible' ('Committed memory reached {0} %.' -f [math]::Round([double]$cm,0)) 'Running out of memory usually stops programs, not Windows.' }
        $gapMin=($hb-$last[-1].Time).TotalMinutes; if($gapMin -gt 2){ $inc.Gaps=@($inc.Gaps)+@(('No readings for the last {0:N0} minutes before the end.' -f $gapMin)) }
    } else { $inc.Gaps=@($inc.Gaps)+@('No YUMRAM readings from the minutes before the end (recording was off, or YUMRAM had just started).') }
    # Changes in the 3 days before: drivers and Windows updates.
    $chg=@($ev | Where-Object { $_.Kind -in 'Driver','Update' -and $_.Time -le $hb -and $_.Time -ge $hb.AddDays(-3) })
    if($chg.Count){ Add-YumDiagFact $inc $chg[-1].Time 'Windows' ('{0} driver or Windows update installation(s) in the 3 days before.' -f $chg.Count); Add-YumDiagPossible $inc 'A recent driver or Windows update.' 'Possible' ('{0} change(s) shortly before.' -f $chg.Count) 'Updates happen all the time; this only matters if problems started right after one.' }
    if(-not @($inc.Possible).Count -and $inc.Kind -ne 'BlueScreen'){ $inc.Gaps=@($inc.Gaps)+@('Windows recorded no hardware, graphics or drive errors around this time, so YUMRAM cannot point to a cause. If it happens again, the readings before it will help.') }
    foreach($c in @($Coverage.Keys)){ if(-not [bool]$Coverage[$c].Available){ $inc.Gaps=@($inc.Gaps)+@(('{0}: {1}' -f $c,[string]$Coverage[$c].Reason)) } }
    Add-YumDiagStep $inc 'If it happens again, note what you were doing just before' 'Two incidents with the same pattern say much more than one, and YUMRAM keeps recording the readings before them.'
    $inc.Timeline=@($ev | Where-Object { $_.Time -ge $hb.AddMinutes(-30) -and $_.Time -le $BootUtc.AddMinutes(5) } | ForEach-Object { [pscustomobject]@{Time=$_.Time.ToString('o');Source=('{0} {1}' -f $_.Provider,$_.Id);Text=$(if($_.Message){($_.Message -split "`r?`n")[0]}else{$_.Kind})} })
    $inc.Technical=@($around | ForEach-Object { '{0:u}  {1} {2}  {3}' -f $_.Time,$_.Provider,$_.Id,(($_.Data.GetEnumerator() | Sort-Object Key | ForEach-Object { '{0}={1}' -f $_.Key,$_.Value }) -join ' ') })
    $inc.Sources=@('YUMRAM session markers','YUMRAM recording','System log','Application log','Crash dump folder')
    return $inc
}

function Get-YumDiagLiveIncidents {
    # While YUMRAM runs: hardware, graphics, drive and program-crash records since the last look, one incident per
    # kind per hour (a burst of 30 identical WHEA records is one incident).
    param([object[]]$Events=@())
    $out=@()
    foreach($g in @($Events | Where-Object { $_.Kind -in 'Whea','WheaFatal','Tdr','LiveKernel','Storage','AppCrash','AppHang' } | Group-Object { '{0}|{1}' -f $(if($_.Kind -in 'Tdr','LiveKernel'){'Tdr'}elseif($_.Kind -like 'Whea*'){'Whea'}elseif($_.Kind -in 'AppCrash','AppHang'){'App'}else{$_.Kind}),$_.Time.ToString('yyyyMMddHH') })){
        $e=@($g.Group | Sort-Object Time); $k=$g.Name.Split('|')[0]; $inc=$null
        switch($k){
            'Whea'{ $fatal=@($e | Where-Object { $_.Kind -eq 'WheaFatal' }).Count
                    $inc=New-YumDiagIncident -Kind 'HardwareError' -Title $(if($fatal){'Fatal hardware error'}else{'Hardware errors corrected by Windows'}) -Confidence 'Confirmed' -FromUtc $e[0].Time -ToUtc $e[-1].Time
                    $inc.Summary=$(if($fatal){'Windows recorded a fatal hardware error.'}else{('Windows corrected {0} hardware error(s). Corrected errors kept nothing from working, but many of them are a warning sign.' -f $e.Count)})
                    Add-YumDiagPossible $inc 'Hardware at its limit: overclock/undervolt, memory settings, a PCIe device or power.' $(if($fatal){'Strong evidence'}else{'Possible'}) ('{0} WHEA record(s).' -f $e.Count) 'A few corrected errors can be harmless.'
                    Add-YumDiagStep $inc 'Undo any overclock, undervolt or XMP/EXPO memory profile if problems follow' 'Unstable settings are the most common cause of hardware errors.' }
            'Tdr' { $inc=New-YumDiagIncident -Kind 'GraphicsReset' -Title 'Graphics driver stopped responding' -Confidence 'Confirmed' -FromUtc $e[0].Time -ToUtc $e[-1].Time
                    $inc.Summary=('Windows restarted the graphics driver {0} time(s): the screen may have gone black or frozen for a few seconds.' -f $e.Count)
                    Add-YumDiagPossible $inc 'The graphics driver, the graphics card, its power or its temperature.' 'Possible' 'Windows recorded the driver reset.'
                    Add-YumDiagStep $inc 'Update or reinstall the graphics driver from the card maker' 'The graphics driver stopped responding.' 'Updates' }
            'Storage'{ # one retried read is normal; an error, or many warnings in an hour, is worth a look
                    if(@($e | Where-Object { $_.PSObject.Properties['LevelNum'] -and [int]$_.LevelNum -in 1,2 }).Count -eq 0 -and $e.Count -lt 5){ break }
                    $inc=New-YumDiagIncident -Kind 'StorageError' -Title 'Drive or file-system errors' -Confidence 'Confirmed' -FromUtc $e[0].Time -ToUtc $e[-1].Time
                    $inc.Summary=('Windows recorded {0} drive or file-system error(s).' -f $e.Count)
                    Add-YumDiagPossible $inc 'The drive, its cable or connector, or its driver.' 'Possible' ('{0} storage record(s).' -f $e.Count) 'A drive removed while in use (USB) also causes these.'
                    Add-YumDiagStep $inc 'Check the drive in Health check, and back up important files' 'Drive errors can come before a drive fails.' 'Health' }
            'App' { $names=@($e | ForEach-Object { if($_.Message -match '(?i)(?:application name|faulting application name|program)\s*:?\s*([\w .\-]+\.exe)'){ $Matches[1] }elseif($_.Data.ContainsKey('param1')){ [string]$_.Data['param1'] } } | Where-Object { $_ } | Select-Object -Unique)
                    $inc=New-YumDiagIncident -Kind 'AppCrash' -Title ('Program crash: {0}' -f $(if($names.Count){($names | Select-Object -First 3) -join ', '}else{'a program'})) -Confidence 'Confirmed' -FromUtc $e[0].Time -ToUtc $e[-1].Time
                    $inc.Summary=('{0} program crash(es) or hang(s) were recorded. The PC itself kept running.' -f $e.Count)
                    Add-YumDiagStep $inc 'Update the program, or reinstall it if it keeps crashing' 'Crashes of one program are almost always that program.' }
        }
        if($null -eq $inc){ continue }
        foreach($x in $e | Select-Object -First 5){ Add-YumDiagFact $inc $x.Time ('{0} {1}' -f $x.Provider,$x.Id) $(if($x.Message){($x.Message -split "`r?`n")[0]}else{$x.Kind}) }
        $inc.Technical=@($e | ForEach-Object { '{0:u}  {1} {2}  {3}' -f $_.Time,$_.Provider,$_.Id,(($_.Data.GetEnumerator() | Sort-Object Key | ForEach-Object { '{0}={1}' -f $_.Key,$_.Value }) -join ' ') })
        $inc.Sources=@('System log','Application log')
        $out+=$inc
    }
    return $out
}

#---------------------------------------------------------------- incident store
function Invoke-YumDiagLocked {
    # The recorder and the page both change diag-incidents.json: one at a time.
    param([scriptblock]$Script)
    if($null -eq $script:Yum['DiagLock']){ $script:Yum['DiagLock']=New-Object object }
    $l=$script:Yum['DiagLock']; [System.Threading.Monitor]::Enter($l)
    try{ & $Script }finally{ [System.Threading.Monitor]::Exit($l) }
}
function Clear-YumDiagData {
    # Settings > Delete recorded readings and incidents. The running session's marker stays (it is not history).
    Invoke-YumDiagLocked {
        foreach($f in @(Get-ChildItem -LiteralPath (Get-YumDiagDir) -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'diag-session.json' })){ Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
    }
    $script:Yum['DiagAsk']=''
    $script:Yum['DiagIncidentsVersion']=[int]$script:Yum['DiagIncidentsVersion']+1
}
function Get-YumDiagIncidents { $d=Read-YumDiagJson 'diag-incidents.json'; if($null -eq $d){ return @() }; return @($d.Incidents | Where-Object { $_ -and $_.Id }) }
function Save-YumDiagIncidents { param([object[]]$Incidents) $all=@($Incidents | Sort-Object { [datetime]$_.FromUtc } | Select-Object -Last 200); Write-YumDiagJson 'diag-incidents.json' ([ordered]@{Schema=1;Incidents=$all}) 10 }
function Add-YumDiagIncidents {
    param([object[]]$New)
    if(-not @($New).Count){ return }
    Invoke-YumDiagLocked {
    $all=@(Get-YumDiagIncidents)
    foreach($n in $New){
        # Same kind within the hour: merge (a live scan never doubles an incident). The same program crashing again
        # within a week is one incident that counts its crashes, not a new one every day.
        $win=$(if($n.Kind -eq 'AppCrash'){ 7*24*60 }else{ 60 })
        $dup=@($all | Where-Object { $_.Kind -eq $n.Kind -and $n.Kind -ne 'BlueScreen' -and ($n.Kind -ne 'AppCrash' -or $_.Title -eq $n.Title) -and ([datetime]$n.FromUtc-[datetime]$_.ToUtc).TotalMinutes -lt $win -and ([datetime]$_.FromUtc-[datetime]$n.ToUtc).TotalMinutes -lt $win })
        if($dup.Count){
            $known=@($dup[0].Facts | ForEach-Object { [string]$_.Time+'|'+[string]$_.Text })
            $add=@($n.Facts | Where-Object { $known -notcontains ([string]$_.Time+'|'+[string]$_.Text) })
            if(-not $add.Count){ continue }
            if([datetime]$n.ToUtc -gt [datetime]$dup[0].ToUtc){ $dup[0].ToUtc=$n.ToUtc }
            $dup[0].Facts=@(@($dup[0].Facts)+$add | Select-Object -Last 20)
            if($n.Kind -eq 'AppCrash'){ $dup[0].Summary=('{0} crash(es) or hang(s) of this program since {1:g}. The PC itself kept running.' -f @($dup[0].Facts).Count,([datetime]$dup[0].FromUtc).ToLocalTime()) }
            continue
        }
        $all+=$n
    }
    Save-YumDiagIncidents -Incidents $all
    }
    $script:Yum['DiagIncidentsVersion']=[int]$script:Yum['DiagIncidentsVersion']+1
}
function Set-YumDiagSymptom {
    # The user's own answer: kept apart from what Windows recorded, and never turned into a diagnosis by itself.
    param([string]$Id,[string]$Symptom)
    if(-not $script:YumDiagSymptoms.Contains($Symptom)){ throw 'Unknown answer.' }
    Invoke-YumDiagLocked {
    $all=@(Get-YumDiagIncidents); $i=@($all | Where-Object { $_.Id -eq $Id }); if(-not $i.Count){ return }
    $i[0].UserSymptom=$Symptom; $i[0].NeedsSymptom=$false
    switch($Symptom){
        'BlueScreen'  { Add-YumDiagStep $i[0] 'Turn on small memory dumps (System > About > Advanced system settings > Startup and Recovery)' 'You saw a blue screen but Windows saved no stop code; a dump records it next time.' }
        'BlackScreen' { Add-YumDiagStep $i[0] 'Update or reinstall the graphics driver from the card maker' 'A black screen with the PC still on often points to the graphics driver or card.' 'Updates'; Add-YumDiagStep $i[0] 'Check the display cable and try another port' 'A loose cable or a failing port also causes "no signal".' }
        'Froze'       { Add-YumDiagStep $i[0] 'Run the CPU/RAM stability test in Health check (it is started by you, and you can stop it)' 'A freeze under load can be unstable hardware.' 'Health' }
        'Restarted'   { Add-YumDiagStep $i[0] 'Check power: wall socket, power strip, PSU cables; on a laptop, the battery and charger' 'Restarts without any record are most often power.' }
        'PoweredOff'  { Add-YumDiagStep $i[0] 'Check power and temperatures (vents, fans, dust)' 'A PC switching off by itself is power or overheating protection.' }
    }
    Save-YumDiagIncidents -Incidents $all
    }
    $script:Yum['DiagIncidentsVersion']=[int]$script:Yum['DiagIncidentsVersion']+1
}

#---------------------------------------------------------------- recovery and live scans (run in the recorder)
function Get-YumDiagCoverage {
    # Which evidence sources this PC offers right now - shown as "x of y available", never as a score.
    param($Latest=$null)
    $adm=$false; try{ $adm=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }catch{}
    $has={ param($n) $null -ne $Latest -and $null -ne $Latest.$n }
    $c=[ordered]@{}
    $c['CPU load']=@{Available=(& $has 'CpuPct');Reason='Windows did not report it.'}
    $c['Memory']=@{Available=(& $has 'MemPct');Reason='Windows did not report it.'}
    $c['Graphics load and memory']=@{Available=(& $has 'GpuPct');Reason='No graphics adapter reported load (remote desktop or basic display driver?).'}
    $c['Drive activity']=@{Available=(& $has 'DiskPct');Reason='Windows did not report drive counters (they can be turned off with diskperf).'}
    $c['CPU-area temperature']=@{Available=(& $has 'CpuTempC');Reason='This PC does not expose a thermal zone to Windows.'}
    $c['Graphics temperature']=@{Available=(& $has 'GpuTempC');Reason='Only NVIDIA cards report it, and only while awake.'}
    $c['System event log']=@{Available=$true;Reason=''}
    $c['Application event log']=@{Available=$true;Reason=''}
    $c['Crash dump files']=@{Available=$adm;Reason='Readable only when YUMRAM runs as administrator.'}
    return $c
}
function Invoke-YumDiagRecovery {
    # Called once by the recorder at start: examines a previous session that ended without its marker.
    param($Previous)
    if($null -eq $Previous){ return $null }
    $hb=([datetime]$Previous.Heartbeat).ToUniversalTime(); $boot=& $script:YumDiagApi.Boot; $now=& $script:YumDiagApi.Now
    $from=$hb.AddDays(-3); $ev=@()
    $cov=Get-YumDiagCoverage -Latest $null
    foreach($log in 'System','Application'){ $r=& $script:YumDiagApi.Events $log $from $now; $ev+=@($r.Rows); if(-not $r.Available){ $cov[('{0} event log' -f $log)]=@{Available=$false;Reason=[string]$r.Reason} } }
    $d=& $script:YumDiagApi.Dumps ($hb.AddMinutes(-5)) $now; if(-not $d.Available){ $cov['Crash dump files']=@{Available=$false;Reason=[string]$d.Reason} }
    $smp=@(); try{ $smp=@(Get-YumDiagSamples -FromUtc $hb.AddMinutes(-15) -ToUtc $hb.AddMinutes(1)) }catch{}
    $live=@{}; foreach($k in @($cov.Keys)){ if($k -match 'event log|dump'){ $live[$k]=$cov[$k] } }
    $inc=Get-YumDiagIncidentFromEvidence -Previous $Previous -BootUtc $boot -Events $ev -Samples $smp -Dumps @($d.Rows) -Coverage $live
    if($null -ne $inc){ Add-YumDiagIncidents -New @($inc); if([bool]$inc.NeedsSymptom){ $script:Yum['DiagAsk']=$inc.Id }; try{ Write-YumLog ('Diagnostics: previous session - {0} ({1}).' -f $inc.Title,$inc.Confidence) }catch{} }
    else{ try{ Write-YumLog 'Diagnostics: previous session ended with a normal Windows shutdown or a YUMRAM update.' }catch{} }
    return $inc
}
function Invoke-YumDiagEventScan {
    $st=Read-YumDiagJson 'diag-state.json'
    $now=& $script:YumDiagApi.Now
    $since=$now.AddMinutes(-15); try{ if($null -ne $st -and $st.LastScan){ $since=([datetime]$st.LastScan).ToUniversalTime() } }catch{}
    if(($now-$since).TotalDays -gt 2){ $since=$now.AddDays(-2) }
    $ev=@(); foreach($log in 'System','Application'){ $r=& $script:YumDiagApi.Events $log $since $now; $ev+=@($r.Rows) }
    $new=@(Get-YumDiagLiveIncidents -Events $ev)
    if($new.Count){ Add-YumDiagIncidents -New $new }
    Write-YumDiagJson 'diag-state.json' ([ordered]@{Schema=1;LastScan=$now.ToString('o')})
    return $new.Count
}

#---------------------------------------------------------------- the recorder (own runspace)
function Start-YumDiagRecorder {
    if($null -ne $script:Yum['DiagRecorder']){ return }
    $cfg=Get-YumDiagSettings
    if($null -eq $script:Yum['DiagLock']){ $script:Yum['DiagLock']=New-Object object }
    $prev=$null; try{ $prev=Start-YumDiagSession }catch{ try{ Write-YumLogException -Context 'Diagnostics session start failed' -Exception $_.Exception }catch{} }
    $sh=[hashtable]::Synchronized(@{Stop=$false;Status=$(if($cfg.Enabled){'Starting'}else{'Paused'});Enabled=$cfg.Enabled;LastWrite=[datetime]::MinValue;LastSample=$null;Samples=0;Error='';Recovered=$false;Previous=$prev;Wake=(New-Object System.Threading.AutoResetEvent($false));TickMs=0.0})
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param($S,$Y,[string]$Root)
        foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\LiveReadings.ps1','Core\Diagnostics.ps1'){ . (Join-Path $Root $m) }
        $script:Yum=$Y
        try{ [System.Threading.Thread]::CurrentThread.Priority=[System.Threading.ThreadPriority]::BelowNormal }catch{}
        $live=@{Gpu=$null;Temps=$null;TempsAt=[datetime]::MinValue}
        $buf=New-Object System.Collections.Generic.List[object]
        $lastFlush=Get-Date; $lastScan=(Get-Date).AddSeconds(-540); $lastRet=[datetime]::MinValue
        try{ [void](Invoke-YumDiagRecovery -Previous $S.Previous) }catch{ $S.Error='recovery: '+$_.Exception.Message; try{ Write-YumLogException -Context 'Diagnostics recovery failed' -Exception $_.Exception }catch{} }
        $S.Recovered=$true
        try{ [void](Get-YumDiagSample -Live $live) }catch{}   # warm-up: counters need a first sample, the graphics helper loads once
        while(-not $S.Stop){
            $c=Get-YumDiagSettings
            try{
                if([bool]$S.Enabled){
                    $sw=[Diagnostics.Stopwatch]::StartNew()
                    $smp=Get-YumDiagSample -Live $live; $buf.Add($smp); $S.LastSample=$smp; $S.Samples=[int]$S.Samples+1
                    $ms=$sw.Elapsed.TotalMilliseconds; $S.TickMs=$(if([double]$S.TickMs -le 0){ [math]::Round($ms,1) }else{ [math]::Round(0.8*[double]$S.TickMs+0.2*$ms,1) })   # running average
                    $S.Status='Recording'
                }
                if(((Get-Date)-$lastFlush).TotalSeconds -ge $c.FlushSeconds -or $S.Stop){
                    if($buf.Count){ Add-YumDiagSamples -Samples $buf.ToArray(); $buf.Clear(); $S.LastWrite=Get-Date }
                    Update-YumDiagHeartbeat; $lastFlush=Get-Date
                }
                if(((Get-Date)-$lastScan).TotalSeconds -ge $c.EventScanSeconds){ $lastScan=Get-Date; try{ [void](Invoke-YumDiagEventScan) }catch{ $S.Error='events: '+$_.Exception.Message } }
                if(((Get-Date)-$lastRet).TotalHours -ge 6){ $lastRet=Get-Date; try{ Invoke-YumDiagRetention -Days $c.RetentionDays -MaxMB $c.MaxMB }catch{} }
                if(-not [bool]$S.Enabled){ $S.Status='Paused' }
                $S.Error=''
            }catch{ $S.Error=$_.Exception.Message; $S.Status='Needs attention' }
            [void]$S.Wake.WaitOne([int]($c.SampleSeconds*1000))
        }
        try{ if($buf.Count){ Add-YumDiagSamples -Samples $buf.ToArray() } }catch{}
    }).AddArgument($sh).AddArgument($script:Yum).AddArgument([string]$script:Yum.Root)
    $h=$ps.BeginInvoke()
    $script:Yum['DiagRecorder']=@{Shared=$sh;Ps=$ps;Handle=$h}
}
function Stop-YumDiagRecorder {
    # YUMRAM is closing (or Windows is shutting down): write what is buffered, then the clean-end marker.
    param([string]$Reason='exit')
    try{
        $r=$script:Yum['DiagRecorder']
        if($null -ne $r){ $r.Shared.Stop=$true; [void]$r.Shared.Wake.Set(); [void]$r.Handle.AsyncWaitHandle.WaitOne(3000); try{ $r.Ps.Dispose() }catch{}; $script:Yum['DiagRecorder']=$null }
    }catch{}
    Stop-YumDiagSession -Reason $Reason
}
function Set-YumDiagRecording {
    param([bool]$On,[int]$RetentionDays=0)
    Update-YumConfigValue -Name DiagnosticsRecording -Value $On
    if($RetentionDays -gt 0){ Update-YumConfigValue -Name DiagnosticsRetentionDays -Value ([math]::Max(1,[math]::Min(30,$RetentionDays))) }
    $r=$script:Yum['DiagRecorder']; if($null -ne $r){ $r.Shared.Enabled=$On; $r.Shared.Status=$(if($On){'Recording'}else{'Paused'}); [void]$r.Shared.Wake.Set() }
}
function Get-YumDiagStatus {
    $r=$script:Yum['DiagRecorder']; $s=$script:Yum['DiagSession']
    if($null -eq $r){ return [pscustomobject]@{State='Not running';LastWrite=$null;Started=$(if($s){[datetime]$s.Started}else{$null});StorageMB=(Get-YumDiagStorageMB);Latest=$null;Error='';TickMs=0} }
    $sh=$r.Shared
    $state=[string]$sh.Status; if($state -eq 'Recording'){ $state='Recording locally' }
    if($sh.Error -and $state -ne 'Paused'){ $state='Needs attention' }
    return [pscustomobject]@{State=$state;LastWrite=$(if([datetime]$sh.LastWrite -gt [datetime]::MinValue){[datetime]$sh.LastWrite}else{$null});Started=$(if($s){([datetime]$s.Started).ToLocalTime()}else{$null});StorageMB=(Get-YumDiagStorageMB);Latest=$sh.LastSample;Error=[string]$sh.Error;TickMs=[double]$sh.TickMs}
}

#---------------------------------------------------------------- hardware inventory and report export
function Get-YumDiagHardware {
    # Read-only inventory (CIM). Runs in the background page job; a part that cannot be read says so.
    $o=[ordered]@{}
    $try={ param($sb) try{ & $sb }catch{ @('Could not be read: '+$_.Exception.Message) } }
    $o['Processor']=& $try { @(Get-CimInstance Win32_Processor -ErrorAction Stop | ForEach-Object { '{0} - {1} cores / {2} threads' -f ([string]$_.Name).Trim(),$_.NumberOfCores,$_.NumberOfLogicalProcessors }) }
    $o['Graphics']=& $try { @(Get-CimInstance Win32_VideoController -ErrorAction Stop | ForEach-Object { '{0} - driver {1}{2}' -f $_.Name,$_.DriverVersion,$(if($_.DriverDate){' ('+([datetime]$_.DriverDate).ToString('yyyy-MM-dd')+')'}else{''}) }) }
    $o['Motherboard and BIOS']=& $try { $b=Get-CimInstance Win32_BaseBoard -ErrorAction Stop | Select-Object -First 1; $bi=Get-CimInstance Win32_BIOS -ErrorAction Stop | Select-Object -First 1; $cs=Get-CimInstance Win32_ComputerSystem -ErrorAction Stop | Select-Object -First 1
        @(('{0} {1}' -f $cs.Manufacturer,$cs.Model),('Board: {0} {1}' -f $b.Manufacturer,$b.Product),('BIOS: {0} ({1})' -f $bi.SMBIOSBIOSVersion,$(if($bi.ReleaseDate){([datetime]$bi.ReleaseDate).ToString('yyyy-MM-dd')}else{'date unknown'}))) }
    $o['Memory']=& $try { $m=@(Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop); @(('{0:N0} GB in {1} module(s)' -f (($m | Measure-Object Capacity -Sum).Sum/1GB),$m.Count))+@($m | ForEach-Object { '{0} {1} GB {2} MT/s {3}' -f ([string]$_.Manufacturer).Trim(),[math]::Round([double]$_.Capacity/1GB),$_.ConfiguredClockSpeed,([string]$_.PartNumber).Trim() }) }
    $o['Drives']=& $try { @(Get-CimInstance -Namespace root\Microsoft\Windows\Storage -ClassName MSFT_PhysicalDisk -ErrorAction Stop | ForEach-Object { '{0} - {1:N0} GB, {2}, health: {3}' -f $_.FriendlyName,([double]$_.Size/1GB),$(switch([int]$_.MediaType){4{'SSD'};3{'HDD'};default{'drive'}}),$(switch([int]$_.HealthStatus){0{'healthy'};1{'warning'};2{'unhealthy'};default{'unknown'}}) }) }
    $o['Windows']=& $try { $os=Get-CimInstance Win32_OperatingSystem -ErrorAction Stop; @(('{0} {1} (build {2})' -f $os.Caption,$os.Version,$os.BuildNumber),('Started {0:g}' -f $os.LastBootUpTime)) }
    $chg=@(); try{ $r=Get-YumDiagWindowsEvents -Log System -StartUtc ([datetime]::UtcNow.AddDays(-30)) -EndUtc ([datetime]::UtcNow); $chg=@($r.Rows | Where-Object { $_.Kind -in 'Driver','Update' } | Sort-Object Time -Descending | Select-Object -First 25 | ForEach-Object { '{0:yyyy-MM-dd HH:mm}  {1}' -f $_.Time.ToLocalTime(),(($_.Message -split "`r?`n")[0]) }) }catch{}
    $o['Driver and update changes (30 days)']=$(if($chg.Count){$chg}else{@('None recorded by Windows in the last 30 days.')})
    return $o
}
function Protect-YumDiagText {
    # Redaction for export: user name, profile folder and PC name are replaced.
    param([string]$Text)
    $t=$Text
    foreach($pair in @(@([string]$env:USERPROFILE,'%USERPROFILE%'),@([string]$env:USERNAME,'<user>'),@([string]$env:COMPUTERNAME,'<pc>'))){ if($pair[0].Length -ge 2){ $t=[regex]::Replace($t,[regex]::Escape($pair[0]),$pair[1],'IgnoreCase') } }
    return $t
}
function Get-YumDiagReportText {
    param([object[]]$Incidents,$Hardware=$null)
    $sb=New-Object Text.StringBuilder
    [void]$sb.AppendLine(('YUMRAM Diagnostics report - {0:g} - YUMRAM {1}' -f (Get-Date),[string]$script:Yum.Config.Version)).AppendLine('Made on this PC. Nothing was sent anywhere. User name, profile folder and PC name are replaced.').AppendLine()
    foreach($i in $Incidents){
        [void]$sb.AppendLine(('== {0} ({1})' -f $i.Title,$i.Confidence)).AppendLine(('   {0:g} - {1:g}' -f ([datetime]$i.FromUtc).ToLocalTime(),([datetime]$i.ToUtc).ToLocalTime())).AppendLine('   '+$i.Summary)
        if($i.UserSymptom){ [void]$sb.AppendLine('   You reported: '+$script:YumDiagSymptoms[[string]$i.UserSymptom]) }
        [void]$sb.AppendLine('   What was recorded:'); foreach($f in @($i.Facts | Sort-Object { [datetime]$_.Time })){ [void]$sb.AppendLine(('    - {0:g} [{1}] {2}' -f ([datetime]$f.Time).ToLocalTime(),$f.Source,$f.Text)) }
        if(@($i.Possible).Count){ [void]$sb.AppendLine('   Possible explanations:'); foreach($p in @($i.Possible)){ [void]$sb.AppendLine(('    - {0} ({1}; {2}{3})' -f $p.Text,$p.Confidence,$p.For,$(if($p.Against){'; but: '+$p.Against}else{''}))) } }
        if(@($i.Gaps).Count){ [void]$sb.AppendLine('   Not known:'); foreach($g in @($i.Gaps)){ [void]$sb.AppendLine('    - '+$g) } }
        if(@($i.NextSteps).Count){ [void]$sb.AppendLine('   Next steps:'); $n=1; foreach($s in @($i.NextSteps)){ [void]$sb.AppendLine(('    {0}. {1} - {2}' -f $n,$s.Text,$s.Why)); $n++ } }
        if(@($i.Technical).Count){ [void]$sb.AppendLine('   Technical details:'); foreach($t in @($i.Technical)){ [void]$sb.AppendLine('    '+$t) } }
        [void]$sb.AppendLine()
    }
    if($null -ne $Hardware){ [void]$sb.AppendLine('== This PC'); foreach($k in $Hardware.Keys){ [void]$sb.AppendLine('   '+$k+':'); foreach($l in @($Hardware[$k])){ [void]$sb.AppendLine('    - '+$l) } } }
    return (Protect-YumDiagText $sb.ToString())
}

function Start-YumUiLagProbe {
    # 5.28.8 (CEO: "fix what is visibly slow, or close with numbers"): how long the window's own thread is busy - what a
    # user feels as lag, whatever caused it (a page's timer, a job's redraw, a slow click). A timer at input priority asks
    # for a turn every 250 ms; when its turn comes late, the window could not react for that long. Every 5 minutes one
    # log line, only if something was late by more than 250 ms: how often, the worst, and on which page. Costs one
    # tiny tick 4 times a second; nothing leaves the PC.
    param([int]$IntervalMs=250,[int]$ReportSeconds=300)
    $s=@{Clock=[Diagnostics.Stopwatch]::StartNew();Last=0L;Start=0L;Ticks=0;Over100=0;Over250=0;Over1000=0;Worst=0;WorstPage='';Interval=$IntervalMs;Report=$ReportSeconds}
    $t=New-Object System.Windows.Threading.DispatcherTimer ([System.Windows.Threading.DispatcherPriority]::Input)
    $t.Interval=[TimeSpan]::FromMilliseconds($IntervalMs)
    # No GetNewClosure: it would give the tick its own script scope, without $script:Yum (like the other window timers).
    $t.Add_Tick({
        try{
            $s=$script:Yum['UiLagProbe']; if($null -eq $s){ return }
            $now=$s.Clock.ElapsedMilliseconds; $late=[int]($now-$s.Last-$s.Interval); $s.Last=$now; $s.Ticks++
            if($late -gt 100){ $s.Over100++ }; if($late -gt 250){ $s.Over250++ }; if($late -gt 1000){ $s.Over1000++ }
            if($late -gt $s.Worst){ $s.Worst=$late; $s.WorstPage=$(try{ [string]$script:Yum.CurrentPage }catch{ '' }) }
            if(($now-$s.Start) -ge ($s.Report*1000)){ Write-YumUiLagSummary -Probe $s }
        }catch{}
    })
    $s.Last=$s.Clock.ElapsedMilliseconds; $s.Start=$s.Last
    $script:Yum['UiLagProbe']=$s
    $t.Start()
    return $t
}

function Write-YumUiLagSummary {
    # One plain line for YUMRAM.log (and $script:Yum['UiLagLast'] for the Diagnostics page / tests), then the counters
    # start again.
    param($Probe)
    $s=$Probe; $mins=[math]::Max(1,[math]::Round(($s.Clock.ElapsedMilliseconds-$s.Start)/60000.0))
    $sum=[pscustomobject]@{Minutes=$mins;Checks=$s.Ticks;Over100=$s.Over100;Over250=$s.Over250;Over1000=$s.Over1000;WorstMs=$s.Worst;WorstPage=$s.WorstPage}
    $script:Yum['UiLagLast']=$sum
    if($s.Over250 -gt 0){
        try{ Write-YumLog ('Window responsiveness (last {0} min): late {1} times over 250 ms ({2} over 1 s), worst {3} ms on the {4} page.' -f $mins,$s.Over250,$s.Over1000,$s.Worst,$(if($s.WorstPage){$s.WorstPage}else{'(none)'})) }catch{}
    }
    $s.Start=$s.Clock.ElapsedMilliseconds; $s.Ticks=0; $s.Over100=0; $s.Over250=0; $s.Over1000=0; $s.Worst=0; $s.WorstPage=''
    return $sum
}
