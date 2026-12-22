# QA, 22 Dec 2026 (CEO ask, Q-022): does the Security page of the PUBLISHED YUMRAM say the ransomware guard is on
# while it is not running? Runs ONLY on GitHub's machines (never on the owner's PC). Nothing is built or changed in
# YUMRAM. Two parts, kept apart in the results:
#   Natural  - plain starts, care off (the setting of both stuck starts). Each start: heartbeat (Q-021), is the guard
#              really running (its log line, its lock, its decoy files), and what the Security page itself shows
#              (read through UI Automation). A stuck start is the real case the CEO asked for.
#   HeldLock - FAULT INJECTION, labelled: this test holds the guard's own lock (Local\YUMRAM-RansomGuard) before
#              YUMRAM starts, so the guard cannot start. Real only when a second YUMRAM guards; it shows on a real
#              screen what the row reads, not how often users meet it.
#   Tooltip  - Q-021 CAUSE CHECK (Engineering: an open tooltip stops the window's timers until it closes). The pointer
#              is parked on the taskbar before each start, then put on YUMRAM's Security button within seconds of
#              the window appearing (before the guard's 20 s start), held there 90 s, then: Esc with the pointer
#              still there (45 s), then the pointer moved back to the taskbar (45 s). After each phase: is a YUMRAM
#              tooltip open, new log lines from the window, is the guard really running, what the Security page
#              says. Expected if the cause is right: nothing while the tooltip is open, everything after it closes.
#              A deliberate pointer position, labelled; it shows the mechanism, not how often users meet it.
# After each start the test asks the window to close (as the window's X does) and records whether YUMRAM ended by
# itself; only then is it ended by force. That is evidence for "close YUMRAM and start it again", nothing more.
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Tag='v5.29.0',
    [ValidateSet('Natural','HeldLock','Tooltip')][string]$Mode='Natural',
    [int]$Starts=6
)
$ErrorActionPreference='Stop'; Set-StrictMode -Version 2
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$script:Rows=New-Object Collections.Generic.List[object]
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath (Join-Path $Out 'guard-status.txt') -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail){ $script:Rows.Add([pscustomobject]@{Id=$Id;Pass=$Pass;Detail=$Detail}); Say ('{0} {1}: {2}' -f $(if($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }

# Q-021 heartbeat (same as GameShare5293 / RealtimeRun5293)
function Test-WindowBeat([string]$LogFile,[datetime]$Since,[switch]$TenMinutes){
    # From 5.29.3 (ccf1348) YUMRAM writes its own heartbeat: "Window timer: running, N turns in the first minute." and
    # "... in the first 10 minutes."; any "Window timer: STOPPED" is a fail. Older builds: "Ransomware guard on" within
    # 60 s of "YUMRAM <version> starting." (proves ~20 s only).
    if(-not (Test-Path -LiteralPath $LogFile)){ return 'unknown (no YUMRAM.log)' }
    $st=$null; $beat=$null; $m1=$false; $m10=$false; $stop=$false
    foreach($ln in @(Get-Content -LiteralPath $LogFile -ErrorAction SilentlyContinue)){
        if($ln -notmatch '^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)'){ continue }; $ts=[datetime]$Matches[1]; if($ts -lt $Since.AddSeconds(-5)){ continue }
        if($ln -match 'YUMRAM \S+ starting\.'){ $st=$ts; $beat=$null; $m1=$false; $m10=$false; $stop=$false }
        elseif($st -and $ln -match 'Window timer: running, \d+ turns in the first minute\.'){ $m1=$true }
        elseif($st -and $ln -match 'Window timer: running, \d+ turns in the first 10 minutes\.'){ $m10=$true }
        elseif($st -and $ln -match 'Window timer: STOPPED'){ $stop=$true }
        elseif($st -and -not $beat -and $ln -match 'Ransomware guard on' -and ($ts-$st).TotalSeconds -le 60){ $beat=$ts }
    }
    if(-not $st){ return 'unknown (no start line)' }
    if($stop){ return 'False ("Window timer: STOPPED" in the log)' }
    if($m1 -or $m10){
        if($TenMinutes -and -not $m10){ return 'False (own heartbeat: first-minute line, but no 10-minute line)' }
        return ('True (own heartbeat: first minute {0}, 10 minutes {1})' -f $m1,$m10)
    }
    if($beat){ return ('True ({0:N0} s after the start line; older build, guard line)' -f ($beat-$st).TotalSeconds) }
    return 'False (no heartbeat line and no "Ransomware guard on" within 60 s of the start line)'
}function Get-LogSince([string]$LogFile,[datetime]$Since){
    if(-not (Test-Path -LiteralPath $LogFile)){ return @() }
    return @(Get-Content -LiteralPath $LogFile -ErrorAction SilentlyContinue | Where-Object { $_ -match '^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)' -and [datetime]$Matches[1] -ge $Since.AddSeconds(-5) })
}
function Get-YumProcs([string]$Dir){
    return @(Get-CimInstance Win32_Process | Where-Object { ([string]$_.Name -in 'powershell.exe','YUMRAM.exe') -and ([string]$_.CommandLine -like "*$Dir*" -or [string]$_.ExecutablePath -like "$Dir*") })
}
function Get-DecoysNow([datetime]$Since){
    $n=0
    foreach($sf in 'MyDocuments','Desktop','MyPictures'){
        $p=[Environment]::GetFolderPath($sf); if(-not $p -or -not (Test-Path -LiteralPath $p)){ continue }
        foreach($f in @(Get-ChildItem -LiteralPath $p -Force -File -Filter '!YUMRAM guard - do not open.*' -ErrorAction SilentlyContinue)){ if($f.LastWriteTime -ge $Since.AddSeconds(-5) -or $f.CreationTime -ge $Since.AddSeconds(-5)){ $n++ } }
    }
    return $n
}
function Remove-Decoys{
    foreach($sf in 'MyDocuments','Desktop','MyPictures'){
        $p=[Environment]::GetFolderPath($sf); if(-not $p -or -not (Test-Path -LiteralPath $p)){ continue }
        Get-ChildItem -LiteralPath $p -Force -File -Filter '!YUMRAM guard - do not open.*' -ErrorAction SilentlyContinue | ForEach-Object { try{ $_.Attributes='Normal'; Remove-Item -LiteralPath $_.FullName -Force }catch{} }
    }
}

# ---- the page's own text, through UI Automation (the window still answers in a stuck start - Engineering, run 51064931790)
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
Add-Type -Namespace QaIn -Name U -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y); [DllImport("user32.dll")] public static extern void mouse_event(uint f,int dx,int dy,uint d,System.IntPtr e); [DllImport("user32.dll")] public static extern void keybd_event(byte vk,byte sc,uint f,System.IntPtr e); [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);'
function Move-Pointer([int]$X,[int]$Y){ [void][QaIn.U]::SetCursorPos($X,$Y); Start-Sleep -Milliseconds 150; [QaIn.U]::mouse_event(1,1,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 150; [QaIn.U]::mouse_event(1,-1,0,0,[IntPtr]::Zero) }
function Move-PointerToTaskbar{ Move-Pointer 2 ([QaIn.U]::GetSystemMetrics(1)-2) }
function Get-YumToolTips([int[]]$Pids){
    $c=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::ToolTip)
    return @(foreach($e in @([Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Descendants,$c))){ try{ if($Pids -contains $e.Current.ProcessId){ ([string]$e.Current.Name -replace '\s+',' ').Trim() } }catch{} })
}
function Find-SecurityButton([int[]]$Pids){
    foreach($w in @([Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition))){
        try{ if(($Pids -contains $w.Current.ProcessId) -and [string]$w.Current.Name -match 'YUMRAM'){ $b=$w.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'Security'))); if($b){ return [pscustomobject]@{Win=$w;Btn=$b} } } }catch{}
    }
    return $null
}
function Read-SecurityPage([int[]]$Pids){
    $root=[Windows.Automation.AutomationElement]::RootElement
    $win=$null
    foreach($w in @($root.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition))){
        try{ if(($Pids -contains $w.Current.ProcessId) -and [string]$w.Current.Name -match 'YUMRAM'){ $win=$w; break } }catch{}
    }
    if(-not $win){ return [pscustomobject]@{Read=$false;Why='no YUMRAM window found';Lines=@()} }
    $btn=$win.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'Security')))
    if(-not $btn){ return [pscustomobject]@{Read=$false;Why='no Security button';Lines=@()} }
    try{ ([Windows.Automation.InvokePattern]$btn.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke() }catch{ return [pscustomobject]@{Read=$false;Why=('Security button: '+$_.Exception.Message);Lines=@()} }
    $lines=@(); $sw=[Diagnostics.Stopwatch]::StartNew()
    while($sw.Elapsed.TotalSeconds -lt 45){
        Start-Sleep 3
        $lines=@(foreach($e in @($win.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition))){ try{ $n=[string]$e.Current.Name; if($n -match '(?i)ransomware guard|decoy files|antivirus|YUMRAM Guard|real-time|firewall|memory integrity'){ ($n -replace '\s+',' ').Trim() } }catch{} }) | Select-Object -Unique
        if(@($lines | Where-Object { $_ -match '^(On|Off): (hidden|there are no) decoy' }).Count){ break }
    }
    return [pscustomobject]@{Read=$true;Why='';Lines=@($lines)}
}

# ---- the published setup, checked against the release's own SHA-256
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"
$o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ('release {0}: {1}' -f $Tag,($o -join ' ')) }
$rel=($o -join "`n") | ConvertFrom-Json; $want=''; foreach($a in @($rel.assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $want=$Matches[1] } }
if(-not $want){ throw "$Tag has no published SHA-256 for $n" }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ('download: '+($o -join ' ')) }
$setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant()
if($h -ne $want){ throw "downloaded $n ($h) is not the published file ($want)" }
$os=(Get-CimInstance Win32_OperatingSystem)
Say ('Machine: {0} build {1}; mode {2}; {3} starts; published {4} setup SHA-256 {5} (equals the release digest)' -f $os.Caption,$os.BuildNumber,$Mode,$Starts,$v,$h)
if($Mode -eq 'HeldLock'){ Say 'FAULT INJECTION: this test holds Local\YUMRAM-RansomGuard before every start, so the guard cannot start. Not a user case except a second YUMRAM.' }

$dir=Join-Path $env:LOCALAPPDATA 'QaGuardStatus\YUMRAM'
$p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }
$cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityShareAsked=$true;CommunityShareResults=$false;StartMonitoringAutomatically=$false}
[IO.File]::WriteAllText((Join-Path $dir 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))
$logf=Join-Path $dir 'YUMRAM.log'

function Get-GuardState([datetime]$T0){
    $log=@(Get-LogSince $logf $T0); $gl=[bool]($log | Where-Object { $_ -match 'Ransomware guard on' }); $dc=Get-DecoysNow $T0
    $s=$null; $lk=[Threading.Semaphore]::TryOpenExisting('Local\YUMRAM-RansomGuard',[ref]$s); if($s){ $s.Dispose() }
    return [pscustomobject]@{Running=($gl -and $dc -gt 0 -and $lk);Text=('log line {0}, decoys {1}, lock {2}' -f $gl,$dc,$lk)}
}
function Get-PhaseState([string]$Name,[datetime]$Since,[datetime]$T0,[int[]]$Pids,[switch]$ReadPage){
    $tips=@(Get-YumToolTips $Pids); $new=@(Get-LogSince $logf $Since).Count; $g=Get-GuardState $T0
    $pg=$null; $after=$tips
    if($ReadPage){ $pg=Read-SecurityPage $Pids; $after=@(Get-YumToolTips $Pids) }
    Say ('{0}: YUMRAM tooltip open {1}{2}; window log lines in this phase {3}; guard really running {4} ({5})' -f $Name,[bool]$tips.Count,$(if($tips.Count){' ("'+(($tips | Select-Object -First 1) -replace '"','''').Substring(0,[Math]::Min(80,(($tips | Select-Object -First 1)).Length))+'")'}else{''}),$new,$g.Running,$g.Text)
    if($pg){ Say ('{0}: Security page read {1}{2}; its lines: {3}; tooltip open after the read {4}' -f $Name,$pg.Read,$(if($pg.Why){' ('+$pg.Why+')'}else{''}),$(if(@($pg.Lines).Count){ (@($pg.Lines) | ForEach-Object { '"'+$_+'"' }) -join ' | ' }else{'none'}),[bool]$after.Count) }
    return [pscustomobject]@{Tip=[bool]$tips.Count;TipAfter=[bool]$after.Count;New=$new;Guard=$g.Running;Page=$pg}
}
if($Mode -eq 'Tooltip'){
    for($i=1;$i -le $Starts;$i++){
        try{
            Remove-Decoys; Move-PointerToTaskbar
            $t0=Get-Date; Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
            $sb=$null; $pids=@(); $sw=[Diagnostics.Stopwatch]::StartNew()
            while($sw.Elapsed.TotalSeconds -lt 90 -and -not $sb){ Start-Sleep -Milliseconds 500; $pids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); if($pids.Count){ $sb=Find-SecurityButton $pids } }
            if(-not $sb){ Result ("T$i") $false 'no Security button within 90 s'; continue }
            try{ [void][QaIn.U]::SetForegroundWindow([IntPtr]$sb.Win.Current.NativeWindowHandle) }catch{}
            $rc=$sb.Btn.Current.BoundingRectangle; $th=Get-Date; Move-Pointer ([int]($rc.X+$rc.Width/2)) ([int]($rc.Y+$rc.Height/2))
            Say ('T{0}: pointer put on the Security button {1:N1} s after launch' -f $i,($th-$t0).TotalSeconds)
            Start-Sleep 90
            $pids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId })
            $h=Get-PhaseState ("T$i hover 90 s") $th $t0 $pids -ReadPage
            $te=Get-Date; [QaIn.U]::keybd_event(0x1B,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 80; [QaIn.U]::keybd_event(0x1B,0,2,[IntPtr]::Zero)
            Start-Sleep 45
            $e=Get-PhaseState ("T$i Esc, pointer still there, 45 s") $te $t0 $pids
            $to=Get-Date; Move-PointerToTaskbar; Start-Sleep 45
            $o=Get-PhaseState ("T$i pointer moved off, 45 s") $to $t0 $pids -ReadPage
            if(-not $h.Tip){ Result ("T$i") $true 'no YUMRAM tooltip opened under the pointer: no evidence either way (not counted)' }
            else{
                Result ("Q021-HOLD-$i") (-not $h.Guard) ('while the tooltip was open 90 s: guard running {0} (expected if the cause is right: False); log lines in that time {1} (information: background parts write too)' -f $h.Guard,$h.New)
                $back=$(if($e.Guard -and -not $e.Tip){'after Esc'}elseif($o.Guard -and -not $o.Tip){'after the pointer moved off'}else{'NOT within 45 s of either'})
                Result ("Q021-BACK-$i") ($o.Guard -and -not $o.Tip) ('the guard came up {0}; tooltip open after Esc {1}, after moving off {2}; window log lines after Esc {3}, after moving off {4}' -f $back,$e.Tip,$o.Tip,$e.New,$o.New)
                if($h.Page -and $h.Page.Read -and -not $h.Guard){ Result ("Q022-T$i") (-not [bool]($h.Page.Lines | Where-Object { $_ -match '^On: hidden decoy files' })) 'frozen by the tooltip, guard NOT running: does the row say "On: hidden decoy files..."? (FAIL = yes)' }
            }
        } catch { Result ("T$i") $false ('error: '+$_.Exception.Message) }
        finally{ Move-PointerToTaskbar; foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }; Start-Sleep 5 }
    }
    $Starts=0
}

for($i=1;$i -le $Starts;$i++){
    $held=$null
    try{
        Remove-Decoys
        if($Mode -eq 'HeldLock'){ $held=New-Object Threading.Semaphore(1,1,'Local\YUMRAM-RansomGuard'); if(-not $held.WaitOne(0)){ throw 'could not take the lock' } }
        $t0=Get-Date
        Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
        $sw=[Diagnostics.Stopwatch]::StartNew(); $up=$false
        while($sw.Elapsed.TotalSeconds -lt 120 -and -not $up){ Start-Sleep 2; $up=[bool](@(Get-LogSince $logf $t0) | Where-Object { $_ -match 'YUMRAM \S+ starting\.' }) }
        if(-not $up){ Result ("S$i") $false 'no "starting" line within 120 s'; continue }
        Start-Sleep 75   # the guard starts 20 s after the window timer begins; give it room
        $beat=Test-WindowBeat $logf $t0
        $log=@(Get-LogSince $logf $t0)
        $guardLine=[bool]($log | Where-Object { $_ -match 'Ransomware guard on' })
        $notStarted=@($log | Where-Object { $_ -match 'Ransomware guard did not start' }).Count
        $decoys=Get-DecoysNow $t0
        $lockSeen=$false; if($Mode -eq 'Natural'){ $s=$null; $lockSeen=[Threading.Semaphore]::TryOpenExisting('Local\YUMRAM-RansomGuard',[ref]$s); if($s){ $s.Dispose() } }
        $running=($guardLine -and ($decoys -gt 0)) -and ($Mode -eq 'HeldLock' -or $lockSeen)
        $procs=@(Get-YumProcs $dir); $pids=@($procs | ForEach-Object { [int]$_.ProcessId })
        $page=Read-SecurityPage $pids
        $rowOn=[bool]($page.Lines | Where-Object { $_ -match '^On: hidden decoy files' })
        Say ('S{0}: window timer alive (Q-021): {1}; guard really running: {2} (log line {3}, decoys made {4}, lock seen {5}, "did not start" lines {6})' -f $i,$beat,$running,$guardLine,$decoys,$(if($Mode -eq 'HeldLock'){'n/a (held by the test)'}else{$lockSeen}),$notStarted)
        Say ('S{0}: Security page read {1}{2}; its lines about the guard: {3}' -f $i,$page.Read,$(if($page.Why){' ('+$page.Why+')'}else{''}),$(if(@($page.Lines).Count){ (@($page.Lines) | ForEach-Object { '"'+$_+'"' }) -join ' | ' }else{'none'}))
        # the finding: the page says on while the guard is not running
        if($page.Read -and -not $running){ Result ("Q022-S$i") (-not $rowOn) ('{0} guard NOT running; the page''s row says "On: hidden decoy files..." {1}' -f $(if($beat -like 'False*'){'STUCK START:'}else{'start with the timer alive:'}),$rowOn) }
        elseif($page.Read){ Result ("S$i") $rowOn ('guard running and the row says On: {0} (control)' -f $rowOn) }
        else{ Result ("S$i") $false ('page not read: '+$page.Why) }
        # closing it the way the window's X does
        $main=@(); if($pids.Count){ $main=@(Get-Process -Id $pids -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }) }
        foreach($m in $main){ [void]$m.CloseMainWindow() }
        $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 30 -and @(Get-YumProcs $dir).Count){ Start-Sleep 2 }
        $left=@(Get-YumProcs $dir).Count
        Say ('S{0}: asked the window to close: YUMRAM {1}' -f $i,$(if($left){"still running after 30 s ($left process(es)); ended by force"}else{'ended by itself'}))
    } catch { Result ("S$i") $false ('error: '+$_.Exception.Message) }
    finally{
        foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }
        if($held){ try{ [void]$held.Release() }catch{}; $held.Dispose() }
        Start-Sleep 5
    }
}
Remove-Decoys
if(Test-Path $logf){ Copy-Item -LiteralPath $logf -Destination (Join-Path $Out 'YUMRAM.log') -Force }
$f=@($script:Rows | Where-Object { -not $_.Pass })
$stuck=@($script:Rows | Where-Object { $_.Id -like 'Q022-*' -and $_.Detail -like 'STUCK*' }).Count
Say ('SUMMARY: {0} rows, {1} failed; Q-022 rows {2} (stuck starts among them {3}).' -f $script:Rows.Count,$f.Count,@($script:Rows | Where-Object { $_.Id -like 'Q022-*' }).Count,$stuck)
if($f.Count){ exit 1 }
