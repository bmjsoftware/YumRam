#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.0 (user: "beat the competitors"; Autoruns / Advanced SystemCare / Startup Delayer):
#  * Start later: a startup app is switched off the Windows way (StartupApproved, like Task Manager) and YUMRAM - which
#    starts with Windows - opens it itself a minute after you sign in, so the desktop is usable first. No administrator
#    and no scheduled task (Windows only lets administrators create those). "Start normally" undoes it exactly.
#  * Ready after sign-in: each time Windows starts, YUMRAM times how long after you sign in the PC settles (the
#    processor stays under 25 % for 6 seconds) and keeps the last 20, so you can see what startup changes did.

$script:YumDelayedDefaultSeconds=60

function Get-YumDelayedStartPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'delayed-start.json') }
function Get-YumReadyHistoryPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'ready-after-signin.json') }
function Get-YumStartupAppKey { param($App) return ('{0}|{1}|{2}' -f $App.HiveName,$App.ApprovedKey,$App.Name) }

function Read-YumDelayedStartFile {
    param([string]$Path)
    $raw=[IO.File]::ReadAllText($Path)
    if([string]::IsNullOrWhiteSpace($raw)){ return @() }
    return @(@(ConvertFrom-Json -InputObject $raw) | ForEach-Object { $_ } | Where-Object { $null -ne $_ -and [string]$_.Key })
}
function Get-YumDelayedStarts {
    # 5.28.4 (#25): a damaged list falls back to the copy kept by the last good save (.bak), so apps are never forgotten.
    $p=Get-YumDelayedStartPath
    foreach($f in @($p,($p+'.bak'))){
        try{ if([IO.File]::Exists($f)){ return @(Read-YumDelayedStartFile -Path $f) } }catch{ try{ Write-YumLog ('Start later: {0} could not be read ({1}); trying the backup.' -f $f,$_.Exception.Message) }catch{} }
    }
    return @()
}
function Save-YumDelayedStarts {
    # 5.28.4 (#25): written to a temporary file, read back and checked, then swapped in (the old list kept as .bak) - a
    # full disk, a lock or a crash never leaves a half-written list. Throws when it could not be saved.
    param([object[]]$Items)
    $p=Get-YumDelayedStartPath; $tmp=$p+'.tmp'
    [IO.File]::WriteAllText($tmp,(ConvertTo-Json -InputObject @($Items) -Depth 4),(New-Object Text.UTF8Encoding $false))
    $back=@(Read-YumDelayedStartFile -Path $tmp)
    if($back.Count -ne @($Items).Count){ throw 'the saved Start later list did not read back correctly' }
    if([IO.File]::Exists($p)){ [IO.File]::Replace($tmp,$p,($p+'.bak')) }else{ [IO.File]::Move($tmp,$p) }
}
function Get-YumApprovedValue {
    # The StartupApproved bytes Windows has for this entry now, or $null when it has none (= on).
    param([string]$HiveName,[string]$ApprovedKey,[string]$Name)
    $hive=if($HiveName -eq 'HKLM'){[Microsoft.Win32.Registry]::LocalMachine}else{[Microsoft.Win32.Registry]::CurrentUser}
    $k=$null; try{ $k=$hive.OpenSubKey(('{0}\{1}' -f $script:YumStartupApprovedRoot,$ApprovedKey)); if($k){ $v=$k.GetValue($Name); if($v -is [byte[]]){ return ,([byte[]]$v) } } }catch{} finally{ if($k){$k.Close()} }
    return $null
}
function Get-YumDelayedRecordParts {
    # HiveName / ApprovedKey / Name of a record (records from before 5.28.4 only have Key = Hive|ApprovedKey|Name).
    param($Item)
    $p=([string]$Item.Key) -split '\|',3
    $h=[string]$Item.HiveName; if(-not $h){ $h=$p[0] }
    $a=[string]$Item.ApprovedKey; if(-not $a -and $p.Count -gt 1){ $a=$p[1] }
    $n=[string]$Item.Name; if(-not $n -and $p.Count -gt 2){ $n=$p[2] }
    return [pscustomobject]@{HiveName=$h;ApprovedKey=$a;Name=$n}
}
function Restore-YumDelayedApp {
    # Puts one app back exactly as Windows had it before Start later (the same StartupApproved bytes, or none).
    param($Item)
    $x=Get-YumDelayedRecordParts $Item
    if(-not $x.Name -or $x.ApprovedKey -in 'StoreTask','ScheduledTask'){ return [pscustomobject]@{Success=$false;Reason='This entry cannot be restored automatically.'} }
    if($x.HiveName -eq 'HKLM' -and -not (Test-YumIsElevated)){ return [pscustomobject]@{Success=$false;Reason=('{0} starts for all users, so putting it back needs YUMRAM to run as administrator.' -f $Item.Friendly)} }
    $hive=if($x.HiveName -eq 'HKLM'){[Microsoft.Win32.Registry]::LocalMachine}else{[Microsoft.Win32.Registry]::CurrentUser}
    $k=$null
    try{
        $k=$hive.CreateSubKey(('{0}\{1}' -f $script:YumStartupApprovedRoot,$x.ApprovedKey))
        $prev=$null; try{ if([string]$Item.PrevApproved){ $prev=[Convert]::FromBase64String([string]$Item.PrevApproved) } }catch{}
        if($null -ne $prev -and $prev.Length -and $prev[0] -ne 3 -and $prev[0] -ne 1){ $k.SetValue($x.Name,$prev,[Microsoft.Win32.RegistryValueKind]::Binary) }
        elseif($Item.PSObject.Properties['PrevApproved'] -and -not [string]$Item.PrevApproved){ $k.DeleteValue($x.Name,$false) }
        else{ $b=New-Object byte[] 12; $b[0]=2; $k.SetValue($x.Name,$b,[Microsoft.Win32.RegistryValueKind]::Binary) }
        try{ Write-YumLog ('Start later: {0} starts with Windows again ({1}\{2}).' -f $Item.Friendly,$x.HiveName,$x.ApprovedKey) }catch{}
        return [pscustomobject]@{Success=$true;Reason=('{0} starts with Windows again, straight away.' -f $Item.Friendly)}
    }catch{ return [pscustomobject]@{Success=$false;Reason=(Get-YumChangeFailedText $_.Exception)} }
    finally{ if($k){$k.Close()} }
}
function Restore-YumAllDelayedStarts {
    # Every app Start later manages goes back to normal Windows startup (YUMRAM's own sign-in start turned off,
    # YUMRAM uninstalled, or the list cannot be honoured). Returns @{Restored;Failed;Names}.
    param([string]$Why='')
    $left=@(); $ok=0; $names=@()
    foreach($i in @(Get-YumDelayedStarts)){
        $r=Restore-YumDelayedApp -Item $i
        if($r.Success){ $ok++; $names+=[string]$i.Friendly }else{ $left+=$i }
    }
    try{ Save-YumDelayedStarts -Items $left }catch{}
    if($ok){ try{ Write-YumLog ('Start later: {0} app(s) back to normal Windows startup{1}.' -f $ok,$(if($Why){' - '+$Why}else{''})) }catch{} }
    return [pscustomobject]@{Restored=$ok;Failed=$left.Count;Names=$names}
}
function Get-YumDelayedIdentity {
    # Who made the program (a valid signature) or, unsigned, its SHA-256 - checked again before YUMRAM opens it.
    param([string]$Path)
    $o=[pscustomobject]@{Signer='';Sha256=''}
    try{
        if(-not $Path -or -not [IO.File]::Exists($Path)){ return $o }
        $s=Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
        if($s.Status -eq 'Valid' -and $s.SignerCertificate){ $o.Signer=[string]$s.SignerCertificate.Subject }
        else{ $o.Sha256=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash }
    }catch{}
    return $o
}
function Test-YumAppDelayed { param($App) $k=Get-YumStartupAppKey $App; return (@(Get-YumDelayedStarts | Where-Object { [string]$_.Key -eq $k }).Count -gt 0) }

function Test-YumCanDelay {
    # Run-key and Startup-folder apps (they have a command line); not Store tasks, sign-in tasks or locked apps.
    param($App)
    if($null -eq $App -or [bool]$App.Locked){ return $false }
    if([string]$App.ApprovedKey -in 'StoreTask','ScheduledTask'){ return $false }
    if([bool]$App.NeedsAdmin -and -not (Test-YumIsElevated)){ return $false }
    return (-not [string]::IsNullOrWhiteSpace([string]$App.Command))
}

function Set-YumStartupDelay {
    # -On: switch it off at startup (Task Manager's switch) and remember to open it later. -Off: undo exactly.
    param([Parameter(Mandatory=$true)]$App,[bool]$On=$true,[int]$Seconds=$script:YumDelayedDefaultSeconds)
    $key=Get-YumStartupAppKey $App
    $list=@(Get-YumDelayedStarts | Where-Object { [string]$_.Key -ne $key })
    if($On){
        if(-not (Test-YumCanDelay $App)){ return [pscustomobject]@{Success=$false;Reason=('{0} cannot be started later by YUMRAM (only programs from the Run list or the Startup folder can).' -f $App.Friendly)} }
        if($script:Yum.Config['StartWithWindows'] -eq $false){ return [pscustomobject]@{Success=$false;Reason='YUMRAM does not start with Windows on this PC, so it could not open the app later. Turn on "Start with Windows" in Settings first.'} }
        # 5.28.4 (#25): the record is saved (and read back) BEFORE Windows' entry is switched off, with the exact
        # StartupApproved bytes it had; if Windows then refuses, the record is taken back. Either both happen or neither.
        $prev=Get-YumApprovedValue -HiveName ([string]$App.HiveName) -ApprovedKey ([string]$App.ApprovedKey) -Name ([string]$App.Name)
        $id=Get-YumDelayedIdentity -Path ([string]$App.ExePath)
        $list+=[pscustomobject]@{Key=$key;Friendly=[string]$App.Friendly;Command=[string]$App.Command;ExePath=[string]$App.ExePath;Seconds=[math]::Max(15,[math]::Min(600,$Seconds));Added=(Get-Date).ToString('o');HiveName=[string]$App.HiveName;ApprovedKey=[string]$App.ApprovedKey;Name=[string]$App.Name;PrevApproved=$(if($null -ne $prev){[Convert]::ToBase64String($prev)}else{''});Signer=$id.Signer;Sha256=$id.Sha256}
        try{ Save-YumDelayedStarts -Items $list }catch{ return [pscustomobject]@{Success=$false;Reason=('Nothing was changed: YUMRAM could not save its Start later list ({0}). {1} still starts with Windows as before.' -f $_.Exception.Message,$App.Friendly)} }
        $r=Set-YumStartupAppEnabled -App $App -Enabled $false
        if(-not $r.Success){
            try{ Save-YumDelayedStarts -Items @($list | Where-Object { [string]$_.Key -ne $key }) }catch{}
            return $r
        }
        try{ Write-YumLog ('Startup: {0} now opens {1} s after sign-in (YUMRAM opens it).' -f $App.Friendly,$Seconds) }catch{}
        return [pscustomobject]@{Success=$true;Reason=('{0} now opens about {1} seconds after you sign in, once the desktop is ready. Undo: "Start normally".' -f $App.Friendly,$Seconds)}
    }
    # Start normally: Windows' entry goes back exactly as it was, then the record goes. Works even when the list is
    # damaged (no record: the entry is simply switched back on).
    $rec=@(Get-YumDelayedStarts | Where-Object { [string]$_.Key -eq $key } | Select-Object -First 1)
    $r=if($rec.Count){ Restore-YumDelayedApp -Item $rec[0] }else{ Set-YumStartupAppEnabled -App $App -Enabled $true }
    if(-not $r.Success){ return [pscustomobject]@{Success=$false;Reason=[string]$r.Reason} }
    try{ Save-YumDelayedStarts -Items $list }catch{ try{ Write-YumLog ('Start later: list not saved after Start normally: {0}' -f $_.Exception.Message) }catch{} }
    return [pscustomobject]@{Success=$true;Reason=('{0} starts with Windows again, straight away.' -f $App.Friendly)}
}

function Get-YumSignInTime {
    # When this Windows session's desktop started: the first Explorer of this session (no administrator needed).
    try{
        $sid=[Diagnostics.Process]::GetCurrentProcess().SessionId
        $ex=@(Get-Process -Name explorer -ErrorAction Stop | Where-Object { $_.SessionId -eq $sid } | ForEach-Object { try{ $_.StartTime }catch{} } | Where-Object { $_ } | Sort-Object)
        if($ex.Count){ return [datetime]$ex[0] }
    }catch{}
    return $null
}

function Get-YumCpuTotalPercent {
    try{ return [double](Get-CimInstance -ClassName Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction Stop).PercentProcessorTime }catch{ return -1 }
}

function Get-YumWindowsBootMs {
    # Windows' own boot time for this start (administrator only - the log is protected). 0 when not readable.
    try{
        $boot=(Get-CimInstance Win32_OperatingSystem).LastBootUpTime
        $e=Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Diagnostics-Performance/Operational';Id=100;StartTime=$boot} -MaxEvents 1 -ErrorAction Stop
        $x=[xml]$e.ToXml(); foreach($d in $x.Event.EventData.Data){ if($d.Name -eq 'BootTime'){ return [int]$d.'#text' } }
    }catch{}
    return 0
}

function Get-YumReadyHistory { try{ $p=Get-YumReadyHistoryPath; if([IO.File]::Exists($p)){ $o=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json; return @(@($o) | ForEach-Object { $_ } | Where-Object { $null -ne $_ }) } }catch{}; return @() }
function Add-YumReadyHistory {
    param($Entry)
    $h=@(Get-YumReadyHistory | Where-Object { [string]$_.SignIn -ne [string]$Entry.SignIn })+@($Entry)
    $h=@($h | Select-Object -Last 20)
    try{ [IO.File]::WriteAllText((Get-YumReadyHistoryPath),(ConvertTo-Json -InputObject @($h) -Depth 3),(New-Object Text.UTF8Encoding $false)) }catch{}
}
function Get-YumReadySummary {
    # @{Last;Average;Count;Text} from the history; Text is $null when nothing was measured yet.
    $h=@(Get-YumReadyHistory | Where-Object { [int]$_.ReadySeconds -gt 0 })
    if(-not $h.Count){ return [pscustomobject]@{Last=0;Average=0;Count=0;BootMs=0;Text=$null} }
    $last=$h[-1]; $recent=@($h | Select-Object -Last 5); $avg=[math]::Round((@($recent | ForEach-Object { [int]$_.ReadySeconds }) | Measure-Object -Average).Average)
    $boot=0; try{ $boot=[int]$last.BootMs }catch{}
    $txt=('After sign-in your PC was ready in {0} s{1}{2}.' -f [int]$last.ReadySeconds,$(if($recent.Count -gt 1){' (last {0} starts: {1} s on average)' -f $recent.Count,$avg}else{''}),$(if($boot -gt 0){'; Windows itself took {0:N0} s to start' -f ($boot/1000)}else{''}))
    return [pscustomobject]@{Last=[int]$last.ReadySeconds;Average=$avg;Count=$h.Count;BootMs=$boot;Text=$txt}
}

function Invoke-YumStartupWatch {
    # Called from the window timer. Only works in the first minutes after you sign in (YUMRAM started with Windows):
    # times "ready after sign-in" and opens the delayed apps. Then it stops for the rest of the session.
    try{
        $w=$script:Yum['StartupWatch']
        if($null -eq $w){
            $signIn=Get-YumSignInTime
            $fresh=($null -ne $signIn -and ((Get-Date)-$signIn).TotalMinutes -lt 8)
            $w=@{Done=($null -eq $signIn);SignIn=$signIn;Calm=0;CalmSince=$null;Ready=$(if($fresh){$null}else{-1});Next=0;Queue=@();Started=@();LastSample=[datetime]::MinValue;Late=(-not $fresh);Apps=$null;ImpactDone=(-not $fresh);ImpactJob=$null}
            # 5.28.4 (#25): the delayed apps are opened once per sign-in - also when YUMRAM itself starts late (it used to
            # skip them after 8 minutes, so they did not start at all that day). A YUMRAM restart (an update) in the
            # same session does not open them a second time.
            if($null -ne $signIn){
                $stampFile=Join-Path ([string]$script:Yum.ConfigDirectory) 'delayed-start-session.txt'; $stamp=([datetime]$signIn).ToUniversalTime().ToString('o')
                $seen=''; try{ if([IO.File]::Exists($stampFile)){ $seen=[IO.File]::ReadAllText($stampFile).Trim() } }catch{}
                if($seen -ne $stamp){
                    $w.Queue=@(Get-YumDelayedStarts)
                    try{ [IO.File]::WriteAllText($stampFile,$stamp) }catch{}
                    if($w.Late -and @($w.Queue).Count){ try{ Write-YumLog ('Start later: YUMRAM started {0:N0} min after sign-in; opening {1} delayed app(s) now.' -f ((Get-Date)-[datetime]$signIn).TotalMinutes,@($w.Queue).Count) }catch{} }
                }
            }
            $script:Yum['StartupWatch']=$w
        }
        if($w.Done){ return }
        $now=Get-Date; $since=($now-[datetime]$w.SignIn).TotalSeconds
        # 1. Ready after sign-in: CPU under 25 % for three samples 2 s apart (only measured right after sign-in).
        if($null -eq $w.Ready -and ($now-$w.LastSample).TotalSeconds -ge 2){
            $w.LastSample=$now; $cpu=Get-YumCpuTotalPercent
            if($cpu -ge 0 -and $cpu -lt 25){ if($w.Calm -eq 0){ $w.CalmSince=$now }; $w.Calm++ }else{ $w.Calm=0 }
            if($w.Calm -ge 3){ $w.Ready=[math]::Max(1,[int](([datetime]$w.CalmSince)-[datetime]$w.SignIn).TotalSeconds) }
            elseif($since -gt 300){ $w.Ready=300 }
            if($null -ne $w.Ready){ Add-YumReadyHistory -Entry ([pscustomobject]@{SignIn=([datetime]$w.SignIn).ToString('o');ReadySeconds=[int]$w.Ready;Delayed=@($w.Queue).Count;BootMs=(Get-YumWindowsBootMs)}); try{ Write-YumLog ('Ready after sign-in: {0} s ({1} app(s) started later).' -f $w.Ready,@($w.Queue).Count) }catch{} }
        }
        # 2. Delayed apps: each one when its time has come, one every 3 seconds (never all at once).
        $q=@($w.Queue)
        if($q.Count -and ($now-[datetime]::FromBinary([int64]$w.Next)).TotalSeconds -ge 3){
            $due=$q | Where-Object { $since -ge [int]$_.Seconds } | Select-Object -First 1
            if($due){
                $w.Queue=@($q | Where-Object { $_ -ne $due }); $w.Next=$now.ToBinary()
                if($null -eq $w.Apps){ $w.Apps=@(); try{ $w.Apps=@(Get-YumStartupApps -SkipExtras -NoAdvice) }catch{} }; Start-YumDelayedApp -Item $due -Apps $(if(@($w.Apps).Count){$w.Apps}else{$null})
            }
        }
        # 3. 5.28.4: startup impact per program, read once about 90 s after sign-in.
        $impactDone=$true; try{ $impactDone=Invoke-YumStartupImpactStep -Watch $w -Since $since }catch{ $w.ImpactDone=$true }
        if($null -ne $w.Ready -and -not @($w.Queue).Count -and $impactDone){ $w.Done=$true }
    }catch{ try{ Write-YumLogException -Context 'Startup watch failed' -Exception $_.Exception }catch{} }
}

function Start-YumDelayedApp {
    # Opens one delayed app exactly as its startup entry would have (same program and arguments), unless it already runs.
    # 5.28.4 (#25): checked first - the startup entry must still be there with the same command, and the program must
    # still be the same (same signer, or same SHA-256 when unsigned); otherwise YUMRAM opens nothing and gives the app
    # back to Windows. When YUMRAM runs as administrator the app is opened with the signed-in user's normal rights
    # (the desktop's own token), never YUMRAM's; if that is not possible, the app goes back to normal Windows startup.
    param($Item,[object[]]$Apps)
    $giveBack={ param($why) $r=Restore-YumDelayedApp -Item $Item; if($r.Success){ try{ Save-YumDelayedStarts -Items @(Get-YumDelayedStarts | Where-Object { [string]$_.Key -ne [string]$Item.Key }) }catch{} }; try{ Write-YumLog ('Start later: {0} not opened by YUMRAM - {1}; {2}' -f $Item.Friendly,$why,$(if($r.Success){'it starts with Windows normally again.'}else{[string]$r.Reason})) }catch{} }
    try{
        if($null -ne $Apps){
            $now=@($Apps | Where-Object { (Get-YumStartupAppKey $_) -eq [string]$Item.Key } | Select-Object -First 1)
            if(-not $now.Count){
                try{ Save-YumDelayedStarts -Items @(Get-YumDelayedStarts | Where-Object { [string]$_.Key -ne [string]$Item.Key }) }catch{}
                try{ Write-YumLog ('Start later: {0} no longer has a startup entry (uninstalled?) - removed from the list.' -f $Item.Friendly) }catch{}
                return
            }
            if([string]$now[0].Command -ne [string]$Item.Command){ & $giveBack 'its startup command changed'; return }
        }
        $cmd=Split-YumCommandLine -Command ([Environment]::ExpandEnvironmentVariables([string]$Item.Command))
        $file=[string]$cmd.File
        if(-not $file){ return }
        if([string]$Item.Signer -or [string]$Item.Sha256){
            $id=Get-YumDelayedIdentity -Path ([string]$Item.ExePath)
            $same=if([string]$Item.Signer){ [string]$id.Signer -eq [string]$Item.Signer }else{ [string]$id.Sha256 -eq [string]$Item.Sha256 }
            if(-not $same){ & $giveBack 'the program file is not the same one as when Start later was chosen'; return }
        }
        $running=$false; try{ if([string]$Item.ExePath){ $running=(@(Get-Process -ErrorAction SilentlyContinue | Where-Object { try{ [string][YumRamProcActivity]::ImagePath($_.Id) -ieq [string]$Item.ExePath }catch{ $false } }).Count -gt 0) } }catch{}
        if($running){ return }
        $wd=$null; try{ if([IO.File]::Exists($file)){ $wd=[IO.Path]::GetDirectoryName($file) } }catch{}
        if(Test-YumIsElevated){
            try{ $procId=Start-YumAsDesktopUser -File $file -Arguments ([string]$cmd.Arguments) -WorkingDirectory $wd }
            catch{ & $giveBack ('it could not be opened with normal (not administrator) rights: '+$_.Exception.Message); return }
        } else {
            $p=@{FilePath=$file;ErrorAction='Stop'}; if([string]$cmd.Arguments){ $p.ArgumentList=[string]$cmd.Arguments }; if($wd){ $p.WorkingDirectory=$wd }
            Start-Process @p
        }
        try{ Write-YumLog ('Startup: opened {0} after sign-in (delayed by YUMRAM).' -f $Item.Friendly) }catch{}
    }catch{ try{ Write-YumLog ('Startup: could not open {0} later: {1}' -f $Item.Friendly,$_.Exception.Message) }catch{} }
}

function Start-YumAsDesktopUser {
    # 5.28.4 (#25): starts a program with the token of the desktop (Explorer) of this session - the signed-in user's
    # normal, not-elevated rights - instead of inheriting YUMRAM's administrator token. Returns the new process id.
    # 5.28.8 (#56): -Hidden - a console program (winget for a one-account program) runs without a window.
    # 5.28.9 (H, CEO): -InJob - returns a YumStart.JobRun instead of a process id: the program starts paused, is put in
    # its own job object, then runs. Stop / Release / Dispose act on that job only (see JobRun).
    param([Parameter(Mandatory=$true)][string]$File,[string]$Arguments='',[string]$WorkingDirectory,[switch]$Hidden,[switch]$InJob)
    Add-YumDesktopUserType
    if($InJob){ return [YumStart.DesktopUser]::StartInJob($File,$Arguments,$WorkingDirectory,[bool]$Hidden,$true) }
    if($Hidden){ return [YumStart.DesktopUser]::Start($File,$Arguments,$WorkingDirectory,$true) }
    return [YumStart.DesktopUser]::Start($File,$Arguments,$WorkingDirectory)
}

function Add-YumDesktopUserType {
    # YumStart.DesktopUser and YumStart.JobRun, compiled once (Start-YumAsDesktopUser; the tests load them this way).
    if(-not ('YumStart.DesktopUser' -as [type])){
        Add-Type -TypeDefinition @'
using System; using System.Text; using System.ComponentModel; using System.Runtime.InteropServices;
namespace YumStart {
public static class DesktopUser {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct SI { public int cb; public string r, desk, title; public int x, y, w, h, cx, cy, fill, flags; public short show, r2; public IntPtr r3, i, o, e; }
    [StructLayout(LayoutKind.Sequential)] struct PI { public IntPtr hP, hT; public int pid, tid; }
    [DllImport("user32.dll")] static extern IntPtr GetShellWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint a, bool inh, uint pid);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr p, uint a, out IntPtr t);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool DuplicateTokenEx(IntPtr t, uint a, IntPtr sa, int lvl, int type, out IntPtr nt);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool CreateProcessWithTokenW(IntPtr t, int logon, string app, StringBuilder cmd, uint flags, IntPtr env, string dir, ref SI si, out PI pi);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool CreateProcessW(string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string dir, ref SI si, out PI pi);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr t, int cls, out int val, int len, out int ret);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("userenv.dll", SetLastError = true)] static extern bool CreateEnvironmentBlock(out IntPtr env, IntPtr token, bool inherit);
    [DllImport("userenv.dll")] static extern bool DestroyEnvironmentBlock(IntPtr env);
    public static int Start(string file, string args, string dir) { return Start(file, args, dir, false); }
    public static int Start(string file, string args, string dir, bool hidden)
    {
        PI pi = Create(file, args, dir, hidden, false, true);
        CloseHandle(pi.hT); CloseHandle(pi.hP); return pi.pid;
    }
    // 5.28.9 (H, CEO): the same start, inside a new job object. asDesktop = false: with this process's own rights
    // (Tests\WingetUpdateAllTest.ps1 - a normal test cannot borrow the desktop's token).
    public static JobRun StartInJob(string file, string args, string dir, bool hidden, bool asDesktop)
    {
        JobRun j = JobRun.NewJob();
        try { PI pi = Create(file, args, dir, hidden, true, asDesktop); j.Take(pi.hP, pi.hT, pi.pid); return j; }
        catch { j.Dispose(); throw; }
    }
    static PI Create(string file, string args, string dir, bool hidden, bool suspended, bool asDesktop)
    {
        var cmd = new StringBuilder("\"" + file + "\"" + (string.IsNullOrEmpty(args) ? "" : " " + args));
        var si = new SI(); si.cb = Marshal.SizeOf(typeof(SI)); PI pi; uint flags = suspended ? 0x4u : 0u;   // CREATE_SUSPENDED
        if (hidden) { si.flags = 1; si.show = 0; flags |= 0x10; }   // STARTF_USESHOWWINDOW + SW_HIDE in a new, hidden console
        if (!asDesktop)
        {
            if (!CreateProcessW(file, cmd, IntPtr.Zero, IntPtr.Zero, false, flags, IntPtr.Zero, string.IsNullOrEmpty(dir) ? null : dir, ref si, out pi)) throw new Win32Exception();
            return pi;
        }
        IntPtr w = GetShellWindow(); if (w == IntPtr.Zero) throw new InvalidOperationException("no desktop is running for this user");
        uint pid; GetWindowThreadProcessId(w, out pid);
        IntPtr p = OpenProcess(0x1000, false, pid); if (p == IntPtr.Zero) throw new Win32Exception();
        IntPtr t = IntPtr.Zero, nt = IntPtr.Zero;
        try
        {
            if (!OpenProcessToken(p, 0x0002 | 0x0008, out t)) throw new Win32Exception();
            int el, ret; if (GetTokenInformation(t, 20, out el, 4, out ret) && el != 0) throw new InvalidOperationException("the desktop itself runs as administrator");
            if (!DuplicateTokenEx(t, 0x0001 | 0x0002 | 0x0008 | 0x0080 | 0x0100, IntPtr.Zero, 2, 1, out nt)) throw new Win32Exception();
            IntPtr env = IntPtr.Zero;
            // hidden: the user's own environment (their TEMP for downloads), not YUMRAM's administrator one
            if (hidden) { if (CreateEnvironmentBlock(out env, nt, false)) flags |= 0x400; else env = IntPtr.Zero; }
            try { if (!CreateProcessWithTokenW(nt, 0, file, cmd, flags, env, string.IsNullOrEmpty(dir) ? null : dir, ref si, out pi)) throw new Win32Exception(); }
            finally { if (env != IntPtr.Zero) DestroyEnvironmentBlock(env); }
            return pi;
        }
        finally { if (nt != IntPtr.Zero) CloseHandle(nt); if (t != IntPtr.Zero) CloseHandle(t); CloseHandle(p); }
    }
    public static bool IsElevated(int pid)
    {
        IntPtr p = OpenProcess(0x1000, false, (uint)pid); if (p == IntPtr.Zero) throw new Win32Exception();
        IntPtr t; try { if (!OpenProcessToken(p, 0x0008, out t)) throw new Win32Exception(); int el, ret; bool ok = GetTokenInformation(t, 20, out el, 4, out ret); CloseHandle(t); if (!ok) throw new Win32Exception(); return el != 0; } finally { CloseHandle(p); }
    }
}
// 5.28.9 (H, CEO): one started program and everything it starts, in a job object of its own (kill-on-close). Kill()
// ends exactly the processes in this job - never processes picked by a parent process id, which Windows can give to
// another program once the first one ends. Release() after a normal end lets what the program opened keep running
// (an installer that reopens its app). If YUMRAM closes without either, Windows ends what is left in the job.
public sealed class JobRun : IDisposable
{
    [StructLayout(LayoutKind.Sequential)] struct BASIC { public long PerProcessUserTimeLimit, PerJobUserTimeLimit; public uint LimitFlags; public UIntPtr MinimumWorkingSetSize, MaximumWorkingSetSize; public uint ActiveProcessLimit; public UIntPtr Affinity; public uint PriorityClass, SchedulingClass; }
    [StructLayout(LayoutKind.Sequential)] struct IOC { public ulong a, b, c, d, e, f; }
    [StructLayout(LayoutKind.Sequential)] struct EXT { public BASIC Basic; public IOC Io; public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemoryUsed, PeakJobMemoryUsed; }
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateJobObjectW(IntPtr sa, string name);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr job, int cls, ref EXT info, int len);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr p);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool TerminateJobObject(IntPtr job, uint code);
    [DllImport("kernel32.dll", SetLastError = true)] static extern uint ResumeThread(IntPtr t);
    [DllImport("kernel32.dll", SetLastError = true)] static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetExitCodeProcess(IntPtr p, out uint code);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint a, bool inh, uint pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    const uint KillOnJobClose = 0x2000; const int ExtendedLimits = 9;
    IntPtr job, proc; int pid;
    JobRun() { }
    internal static JobRun NewJob()
    {
        var j = new JobRun(); j.job = CreateJobObjectW(IntPtr.Zero, null); if (j.job == IntPtr.Zero) throw new Win32Exception();
        try { j.SetFlags(KillOnJobClose); } catch { j.Dispose(); throw; }
        return j;
    }
    void SetFlags(uint flags)
    {
        var e = new EXT(); e.Basic.LimitFlags = flags;
        if (!SetInformationJobObject(job, ExtendedLimits, ref e, Marshal.SizeOf(typeof(EXT)))) throw new Win32Exception();
    }
    // A process created paused (hT = its first thread) goes in the job, then runs. A process that cannot be put in the
    // job is ended before it ran.
    internal void Take(IntPtr hP, IntPtr hT, int id)
    {
        if (!AssignProcessToJobObject(job, hP))
        {
            // Ended before it ran. Its id cannot belong to another program yet: this handle still holds it.
            int err = Marshal.GetLastWin32Error(); try { using (var p = System.Diagnostics.Process.GetProcessById(id)) p.Kill(); } catch { } if (hT != IntPtr.Zero) CloseHandle(hT); CloseHandle(hP);
            throw new Win32Exception(err, "the program could not be put in its own job: " + new Win32Exception(err).Message);
        }
        proc = hP; pid = id;
        if (hT != IntPtr.Zero) { ResumeThread(hT); CloseHandle(hT); }
    }
    // A program that is already running (its children started before this are NOT in the job). Used by the tests.
    public static JobRun Adopt(int id)
    {
        IntPtr h = OpenProcess(0x0100 | 0x0001 | 0x00100000 | 0x1000, false, (uint)id); if (h == IntPtr.Zero) throw new Win32Exception();
        JobRun j; try { j = NewJob(); } catch { CloseHandle(h); throw; }
        try { j.Take(h, IntPtr.Zero, id); } catch { j.Dispose(); throw; }
        return j;
    }
    public int Pid { get { return pid; } }
    // From this run's own process handle, so it is always this program, never a later one with the same id.
    public bool HasExited { get { return proc == IntPtr.Zero || WaitForSingleObject(proc, 0) == 0; } }
    public int ExitCode { get { uint c; return proc != IntPtr.Zero && GetExitCodeProcess(proc, out c) ? (int)c : -1; } }
    public void Kill() { if (job != IntPtr.Zero) TerminateJobObject(job, 1); if (proc != IntPtr.Zero) WaitForSingleObject(proc, 5000); Dispose(); }
    public void Release() { if (job != IntPtr.Zero) { try { SetFlags(0); } catch { } } Dispose(); }
    // 5.28.9 (H follow-up, CEO): an uninstaller the user works through keeps running if YUMRAM closes; this run's
    // handle still tells when it ended (HasExited). Dispose() then only lets go of the handles.
    public void LetRunOnClose() { if (job != IntPtr.Zero) SetFlags(0); }
    public void Dispose()
    {
        if (proc != IntPtr.Zero) { CloseHandle(proc); proc = IntPtr.Zero; }
        if (job != IntPtr.Zero) { CloseHandle(job); job = IntPtr.Zero; }
    }
}
}
'@
    }
}

# ------------------------------------------------------------------ 5.28.4: startup impact per program
# What each startup program costs at sign-in, like Task Manager's "Startup impact" (Autoruns and Advanced SystemCare
# show the same idea). About 90 seconds after you sign in (only when YUMRAM itself started with Windows), YUMRAM reads,
# for every program started since sign-in, the processor time it used and the data it read and wrote. Task Manager's
# own thresholds turn that into High / Medium / Low; the last 5 sign-ins are averaged, so one slow start does not
# label a program for good. Read in a background thread (one Windows query), kept in startup-impact.json, nothing sent.
$script:YumStartupImpactKeep=5
function Get-YumStartupImpactPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'startup-impact.json') }

function Get-YumStartupImpactLevel {
    # Task Manager: High = over 1 s of CPU or over 3 MB of disk I/O; Medium = 300 ms-1 s or 300 KB-3 MB; Low = less.
    param([double]$CpuMs,[double]$IoMB)
    if($CpuMs -gt 1000 -or $IoMB -gt 3){ return 'High' }
    if($CpuMs -ge 300 -or $IoMB -ge 0.3){ return 'Medium' }
    return 'Low'
}

function Get-YumStartupImpactHistory {
    $p=Get-YumStartupImpactPath
    try{ if([IO.File]::Exists($p)){ $o=[IO.File]::ReadAllText($p) | ConvertFrom-Json; return @(@($o) | ForEach-Object { $_ } | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Programs'] }) } }catch{}
    return @()
}

function Add-YumStartupImpactHistory {
    param([string]$SignIn,[object[]]$Programs)
    $h=@(Get-YumStartupImpactHistory | Where-Object { [string]$_.SignIn -ne $SignIn })+@([pscustomobject]@{SignIn=$SignIn;Programs=@($Programs)})
    $h=@($h | Select-Object -Last $script:YumStartupImpactKeep)
    try{ [IO.File]::WriteAllText((Get-YumStartupImpactPath),(ConvertTo-Json -InputObject @($h) -Depth 4 -Compress),(New-Object Text.UTF8Encoding $false)) }catch{}
}

$script:YumStartupCostScript={
    # Runs in a background thread: @(@{Path;CpuMs;IoMB}) for the programs started since -Since (one row per program file).
    param([datetime]$Since)
    $by=@{}
    foreach($p in @(Get-CimInstance -ClassName Win32_Process -Property ExecutablePath,CreationDate,KernelModeTime,UserModeTime,ReadTransferCount,WriteTransferCount -ErrorAction SilentlyContinue)){
        try{
            $path=[string]$p.ExecutablePath; if(-not $path -or $null -eq $p.CreationDate -or [datetime]$p.CreationDate -lt $Since){ continue }
            $k=$path.ToLowerInvariant()
            if(-not $by.ContainsKey($k)){ $by[$k]=@{Path=$path;Cpu=[double]0;Io=[double]0} }
            $by[$k].Cpu+=([double]$p.KernelModeTime+[double]$p.UserModeTime)/10000   # 100-ns units -> ms
            $by[$k].Io+=([double]$p.ReadTransferCount+[double]$p.WriteTransferCount)/1MB
        }catch{}
    }
    foreach($v in $by.Values){ [pscustomobject]@{Path=$v.Path;CpuMs=[math]::Round($v.Cpu);IoMB=[math]::Round($v.Io,2)} }
}

function Get-YumStartupImpactMap {
    # path (lower case) -> @{Level;CpuMs;IoMB;Seen;Of}; averages over the sign-ins where the program ran. $null = never measured.
    $h=@(Get-YumStartupImpactHistory)
    if(-not $h.Count){ return $null }
    $sum=@{}
    foreach($s in $h){ foreach($p in @($s.Programs)){ try{ $k=([string]$p.Path).ToLowerInvariant(); if(-not $sum.ContainsKey($k)){ $sum[$k]=@{Cpu=0.0;Io=0.0;Seen=0} }; $sum[$k].Cpu+=[double]$p.CpuMs; $sum[$k].Io+=[double]$p.IoMB; $sum[$k].Seen++ }catch{} } }
    $map=@{}
    foreach($k in $sum.Keys){ $v=$sum[$k]; $cpu=$v.Cpu/$v.Seen; $io=$v.Io/$v.Seen; $map[$k]=[pscustomobject]@{Level=(Get-YumStartupImpactLevel -CpuMs $cpu -IoMB $io);CpuMs=[math]::Round($cpu);IoMB=[math]::Round($io,1);Seen=$v.Seen;Of=$h.Count} }
    $map['?signins']=$h.Count
    return $map
}

function Get-YumStartupImpactFor {
    # One startup entry: its measured impact, or $null. A folder (Store apps) counts every program inside it.
    param($Map,[string]$ExePath)
    if($null -eq $Map -or -not $ExePath){ return $null }
    $k=$ExePath.ToLowerInvariant()
    if($Map.ContainsKey($k)){ return $Map[$k] }
    $pre=$k.TrimEnd('\')+'\'; $cpu=0.0; $io=0.0; $seen=0; $of=1
    foreach($x in $Map.Keys){ if($x -ne '?signins' -and $x.StartsWith($pre)){ $v=$Map[$x]; $cpu+=[double]$v.CpuMs; $io+=[double]$v.IoMB; $seen=[math]::Max($seen,[int]$v.Seen); $of=[int]$v.Of } }
    if($seen -eq 0){ return $null }
    return [pscustomobject]@{Level=(Get-YumStartupImpactLevel -CpuMs $cpu -IoMB $io);CpuMs=[math]::Round($cpu);IoMB=[math]::Round($io,1);Seen=$seen;Of=$of}
}

function Invoke-YumStartupImpactStep {
    # Part of the startup watch: starts the reading 90 s after sign-in and saves it when it is back. $true = finished.
    param($Watch,[double]$Since)
    if($Watch.ImpactDone){ return $true }
    $j=$Watch['ImpactJob']
    if($null -eq $j){
        if($Since -lt 90){ return $false }
        if($Since -gt 240){ $Watch.ImpactDone=$true; return $true }   # too late: the numbers would include normal use
        $ps=[powershell]::Create(); [void]$ps.AddScript($script:YumStartupCostScript.ToString()).AddArgument(([datetime]$Watch.SignIn).AddSeconds(-30))
        $Watch['ImpactJob']=@{Ps=$ps;Handle=$ps.BeginInvoke();Started=Get-Date}
        return $false
    }
    if(-not $j.Handle.IsCompleted){ if(((Get-Date)-[datetime]$j.Started).TotalSeconds -gt 60){ try{ $j.Ps.Stop(); $j.Ps.Dispose() }catch{}; $Watch.ImpactDone=$true; return $true }; return $false }
    $rows=@(); try{ $rows=@($j.Ps.EndInvoke($j.Handle) | Where-Object { $null -ne $_ }) }catch{}
    try{ $j.Ps.Dispose() }catch{}
    $Watch.ImpactDone=$true
    if($rows.Count){
        Add-YumStartupImpactHistory -SignIn (([datetime]$Watch.SignIn).ToString('o')) -Programs $rows
        try{ Write-YumLog ('Startup impact measured for {0} program(s) started after sign-in.' -f $rows.Count) }catch{}
    }
    return $true
}
