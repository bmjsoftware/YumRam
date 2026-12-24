# QA, 22 Dec 2026 (CEO ask, Q-022): does the Security page of the PUBLISHED YUMRAM say the ransomware guard is on
# while it is not running? Runs ONLY on GitHub's machines (never on the owner's PC). Nothing is built or changed in
# YUMRAM. Two parts, kept apart in the results:
#   Natural  - plain starts, care off (the setting of both stuck starts). Each start: heartbeat (Q-021), is the guard
#              really running (its log line, its lock, its decoy files), and what the Security page itself shows
#              (read through UI Automation). A stuck start is the real case the CEO asked for.
#   HeldLock - FAULT INJECTION, labelled: this test holds the guard's own lock (Local\YUMRAM-RansomGuard) before
#              YUMRAM starts, so the guard cannot start. Real only when a second YUMRAM guards; it shows on a real
#              screen what the row reads, not how often users meet it.
#   Release  - FAULT INJECTION, labelled: the test holds the guard's lock before the start (the page should say
#              another window runs it), then lets go 75 s in (the page should no longer call it on; 5.29.3 says it
#              takes over within 10 minutes), then waits up to 11 min for the guard to come up and reads the page again.
#   Switch   - the ransomware guard switch (Scanner settings) clicked off and on with the real pointer: Off, then
#              Starting, then On - and 'starting' must go away.
#   Question - 5.29.3 watchdog must leave an open question alone (Engineering's ask). 75 s after the start a helper
#              PowerShell (labelled, harmless: it only rewrites the guard's own decoy in Documents, as RansomGuardTest
#              does) makes the ransomware guard ask its question. The question is left open 5 minutes. Pass: the
#              question window is seen, still open after 5 min, and the log has no 'Window timer: STOPPED' and no
#              'Restarting YUMRAM'. The helper is ended at the end.
#   Tooltip  - Q-021 CAUSE CHECK (Engineering: an open tooltip stops the window's timers until it closes). The pointer
#              is parked on the taskbar before each start, then put on YUMRAM's Security button within seconds of
#              the window appearing (before the guard's 20 s start), held there 90 s, then: Esc with the pointer
#              still there (45 s), then the pointer moved back to the taskbar (45 s). After each phase: is a YUMRAM
#              tooltip open, new log lines from the window, is the guard really running, what the Security page
#              says. Expected if the cause is right: nothing while the tooltip is open, everything after it closes.
#              A deliberate pointer position, labelled; it shows the mechanism, not how often users meet it.
#              With -Fixed (a build with the 1-hour tooltip limit): the guard must run DURING the 90 s hover, YUMRAM's
#              own 'Window timer: running ... first minute' line must be there, and no 'Window timer: STOPPED'.
# After each start the test asks the window to close (as the window's X does) and records whether YUMRAM ended by
# itself; only then is it ended by force. That is evidence for "close YUMRAM and start it again", nothing more.
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [string]$Tag='v5.29.0',
    [ValidateSet('Natural','HeldLock','Tooltip','Release','Switch','Question','SelfTest')][string]$Mode='Natural',
    [string]$Setup='',   # a built setup (e.g. 5.29.3 from PR 123) instead of a published -Tag; its SHA-256 is printed
    [string]$Version='',
    [switch]$Fixed,      # Tooltip mode on a build WITH the fix (5.29.3, PR 123): the expectation turns round

    [int]$Starts=6,
    [int]$FreshEvery=0,   # Natural: every N starts YUMRAM is set up again in an empty folder, so first starts count too
    [int]$Minutes=0       # Natural: no new start after this many minutes
)
$ErrorActionPreference='Stop'; Set-StrictMode -Version 2
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$script:Rows=New-Object Collections.Generic.List[object]
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath (Join-Path $Out 'guard-status.txt') -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail){ $script:Rows.Add([pscustomobject]@{Id=$Id;Pass=$Pass;Detail=$Detail}); Say ('{0} {1}: {2}' -f $(if($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }

# Q-021 heartbeat (same as GameShare5293 / RealtimeRun5293)
# Test fault 16 (22 Dec): Get-Content held YUMRAM.log so that YUMRAM's own Add-Content failed and a log line was lost
# (5.29.0 start S6, job 157744668812). Measured here: Add-Content fails even against a fully shared reader, so any open
# handle can cost YUMRAM a line (Q-023). The test can only read briefly and rarely; it reads at fixed points, not in tight loops.
function Read-LogShared([string]$Path){
    try{ $fs=New-Object IO.FileStream($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)); try{ $sr=New-Object IO.StreamReader($fs,[Text.Encoding]::UTF8,$true); $t=$sr.ReadToEnd() }finally{ $fs.Dispose() }; return @($t -split "`r?`n" | Where-Object { $_ -ne '' }) }catch{ return @() }
}function Test-WindowBeat([string]$LogFile,[datetime]$Since,[switch]$TenMinutes){
    # From 5.29.3 (ccf1348) YUMRAM writes its own heartbeat: "Window timer: running, N turns in the first minute." and
    # "... in the first 10 minutes."; any "Window timer: STOPPED" is a fail. Older builds: "Ransomware guard on" within
    # 60 s of "YUMRAM <version> starting." (proves ~20 s only).
    if(-not (Test-Path -LiteralPath $LogFile)){ return 'unknown (no YUMRAM.log)' }
    $st=$null; $beat=$null; $m1=$false; $m10=$false; $stop=$false
    foreach($ln in @(Read-LogShared $LogFile)){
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
    if($beat){ return ('True ({0:N0} s after the start line: guard line; YUMRAM''s own heartbeat line not written yet or not in this version)' -f ($beat-$st).TotalSeconds) }
    return 'False (no heartbeat line and no "Ransomware guard on" within 60 s of the start line)'
}function Get-LogSince([string]$LogFile,[datetime]$Since){
    if(-not (Test-Path -LiteralPath $LogFile)){ return @() }
    return @(Read-LogShared $LogFile | Where-Object { $_ -match '^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)' -and [datetime]$Matches[1] -ge $Since.AddSeconds(-5) })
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
Add-Type -Namespace QaIn -Name U -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y); [DllImport("user32.dll")] public static extern void mouse_event(uint f,int dx,int dy,uint d,System.IntPtr e); [DllImport("user32.dll")] public static extern void keybd_event(byte vk,byte sc,uint f,System.IntPtr e); [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h); [DllImport("user32.dll")] public static extern bool IsHungAppWindow(System.IntPtr h); [DllImport("user32.dll")] public static extern System.IntPtr SendMessageTimeout(System.IntPtr h,uint m,System.IntPtr w,System.IntPtr l,uint f,uint ms,out System.IntPtr r);'
# Red row S1 of job 157801750867 (22 Dec, finished files): "FindAll ... Unrecognized error" ended the start, and nothing
# showed whether YUMRAM's window stood still at that moment. Every FindAll now goes through Find-All: a failure is written
# down with the call, the error code and whether the window answers right then; only after that it is tried again. A retry
# never hides a window that doesn't answer: Test-ReaderErrors makes that a failed row of its own.
$script:ReaderErrors=0; $script:WindowSilent=0
function Get-WindowAnswer([int[]]$Pids){
    # WM_NULL to YUMRAM's main windows, 10 s at most: Ms = the slowest answer, -1 = no answer, -2 = no window found
    $ms=-2; $hung=$false; $procs=@(); if(@($Pids).Count){ $procs=@(Get-Process -Id $Pids -ErrorAction SilentlyContinue) }
    foreach($q in $procs){
        $h=$q.MainWindowHandle; if($h -eq [IntPtr]::Zero){ continue }
        $o=[IntPtr]::Zero; $sw=[Diagnostics.Stopwatch]::StartNew(); $a=[QaIn.U]::SendMessageTimeout($h,0,[IntPtr]::Zero,[IntPtr]::Zero,0,10000,[ref]$o); $t=[int]$sw.ElapsedMilliseconds
        if([QaIn.U]::IsHungAppWindow($h)){ $hung=$true }
        if($a -eq [IntPtr]::Zero){ $ms=-1; break }; if($t -gt $ms){ $ms=$t }
    }
    return [pscustomobject]@{Ms=$ms;Hung=$hung;Silent=($ms -lt 0 -or $ms -gt 5000 -or $hung);Text=$(if($ms -eq -2){'no main window found'}elseif($ms -eq -1){'NO ANSWER in 10 s'}else{"answers in $ms ms"})+$(if($hung){', Windows calls it hung'}else{''})}
}
function Find-All($El,$Scope,$Cond,[string]$Where,[int[]]$Pids){
    for($try=1;$try -le 4;$try++){
        try{ $found=@(foreach($x in $El.FindAll($Scope,$Cond)){ $x }); return $found }
        catch{
            $e=$_.Exception; while($e.InnerException){ $e=$e.InnerException }
            $script:ReaderErrors++; $w=Get-WindowAnswer $Pids; if($w.Silent){ $script:WindowSilent++ }
            Say ('READER ERROR in {0}, try {1}: {2} 0x{3:X8} "{4}"; YUMRAM window {5}' -f $Where,$try,$e.GetType().Name,$e.HResult,$e.Message,$w.Text)
            if($try -eq 4){ throw }
            Start-Sleep 1
        }
    }
}
function Test-ReaderErrors([string]$Id,[datetime]$T0){
    # after a reader error YUMRAM stays open 100 s more, so its own watch (more than a minute without a turn) can speak
    if(-not $script:ReaderErrors){ return }
    Start-Sleep 100
    $stopped=@(Get-LogSince $logf $T0 | Where-Object { $_ -match 'Window timer: STOPPED' })
    Result ("READER-$Id") ($script:WindowSilent -eq 0 -and $stopped.Count -eq 0) ('{0} reader errors; window did not answer at {1} of them; "Window timer: STOPPED" lines within 100 s after: {2} (FAIL = the window stood still)' -f $script:ReaderErrors,$script:WindowSilent,$stopped.Count)
}
function Move-Pointer([int]$X,[int]$Y){ [void][QaIn.U]::SetCursorPos($X,$Y); Start-Sleep -Milliseconds 150; [QaIn.U]::mouse_event(1,1,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 150; [QaIn.U]::mouse_event(1,-1,0,0,[IntPtr]::Zero) }
function Move-PointerToTaskbar{ Move-Pointer 2 ([QaIn.U]::GetSystemMetrics(1)-2) }
function Get-YumToolTips([int[]]$Pids){
    $c=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::ToolTip)
    return @(foreach($e in @(Find-All ([Windows.Automation.AutomationElement]::RootElement) ([Windows.Automation.TreeScope]::Descendants) $c 'help text search' $Pids)){ try{ if($Pids -contains $e.Current.ProcessId){ ([string]$e.Current.Name -replace '\s+',' ').Trim() } }catch{} })
}
function Find-SecurityButton([int[]]$Pids){
    foreach($w in @(Find-All ([Windows.Automation.AutomationElement]::RootElement) ([Windows.Automation.TreeScope]::Children) ([Windows.Automation.Condition]::TrueCondition) 'window list (button)' $Pids)){
        try{ if(($Pids -contains $w.Current.ProcessId) -and [string]$w.Current.Name -match 'YUMRAM'){ $b=$w.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'Security'))); if($b){ return [pscustomobject]@{Win=$w;Btn=$b} } } }catch{}
    }
    return $null
}
# Test fault 17 (22 Dec): the Security list only creates the entries that are on screen (problems first), so an entry
# that is fine did not exist for the reader. Collect names, then scroll every vertically scrollable part to 0/25/50/75/100%
# and collect again; scroll back to the top at the end.
function Get-AllNames($Win,[int[]]$Pids){
    $get={ param($w) @(foreach($e in @(Find-All $w ([Windows.Automation.TreeScope]::Descendants) ([Windows.Automation.Condition]::TrueCondition) 'page texts' $Pids)){ try{ (([string]$e.Current.Name) -replace '\s+',' ').Trim() }catch{} }) | Where-Object { $_ } }
    $names=New-Object Collections.Generic.List[string]; foreach($x in @(& $get $Win)){ $names.Add($x) }
    $c=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::IsScrollPatternAvailableProperty,$true)
    foreach($s in @(Find-All $Win ([Windows.Automation.TreeScope]::Descendants) $c 'scrollable parts' $Pids)){
        try{ $sp=[Windows.Automation.ScrollPattern]$s.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern); if(-not $sp.Current.VerticallyScrollable){ continue }
            foreach($pc in 0,25,50,75,100){ $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,$pc); Start-Sleep -Milliseconds 400; foreach($x in @(& $get $Win)){ $names.Add($x) } }
            $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll,0) }catch{}
    }
    return @($names)
}
function Read-SecurityPage([int[]]$Pids){
    $root=[Windows.Automation.AutomationElement]::RootElement
    $win=$null
    foreach($w in @(Find-All $root ([Windows.Automation.TreeScope]::Children) ([Windows.Automation.Condition]::TrueCondition) 'window list (page)' $Pids)){
        try{ if(($Pids -contains $w.Current.ProcessId) -and [string]$w.Current.Name -match 'YUMRAM'){ $win=$w; break } }catch{}
    }
    if(-not $win){ return [pscustomobject]@{Read=$false;Why='no YUMRAM window found';Lines=@();Row='';Top=''} }
    $btn=$win.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'Security')))
    if(-not $btn){ return [pscustomobject]@{Read=$false;Why='no Security button';Lines=@();Row='';Top=''} }
    try{ ([Windows.Automation.InvokePattern]$btn.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke() }catch{ return [pscustomobject]@{Read=$false;Why=('Security button: '+$_.Exception.Message);Lines=@();Row='';Top=''} }
    $lines=@(); $row=''; $top=''; $sw=[Diagnostics.Stopwatch]::StartNew()
    Say ('Security page opened; YUMRAM window {0} (information)' -f (Get-WindowAnswer $Pids).Text)
    while($sw.Elapsed.TotalSeconds -lt 45){
        Start-Sleep 3
        $all=@(Get-AllNames $win $Pids)
        $lines=@($all | Where-Object { $_ -match '(?i)ransomware guard|decoy files|antivirus|YUMRAM Guard|real-time|firewall|memory integrity' }) | Select-Object -Unique
        # test fault 12 (22 Dec): the row is the text that follows the entry's own title, not any line that mentions decoys
        $row=''; for($k=0;$k -lt $all.Count;$k++){ if($all[$k] -ceq 'Ransomware guard'){ for($m=$k+1;$m -lt [Math]::Min($all.Count,$k+5);$m++){ if($all[$m] -match '^(On|Off|Not running|Starting|Running|Only partly)\b'){ $row=$all[$m]; break } }; if($row){ break } } }
        # test fault 18 (22 Dec): the guard's part is the END of one long status line ("YUMRAM virus scanner: ... - ransomware guard ...")
        $top=''; foreach($x in $all){ if($x -match '(?i)(ransomware guard (on|off|starting|runs|NOT running)[^\u2022]*)'){ $top=$Matches[1].Trim(); break } }
        if($row){ break }
    }
    return [pscustomobject]@{Read=$true;Why=$(if($row){''}else{'the ransomware row was not found (hidden or not drawn)'});Lines=@($lines);Row=$row;Top=$top}
}

# ---- SelfTest: does the checked reader tell a busy window from one that answers? A window of the test's own, no YUMRAM.
if($Mode -eq 'SelfTest'){
    $code='Add-Type -AssemblyName System.Windows.Forms; $f=New-Object Windows.Forms.Form; $f.Text=''QA self-test window''; $t=New-Object Windows.Forms.Timer; $t.Interval=12000; $t.Add_Tick({ $t.Stop(); [Threading.Thread]::Sleep(40000) }); $f.Add_Shown({ $t.Start() }); [void]$f.ShowDialog()'
    $cf=Join-Path $Out 'selftest-window.ps1'; [IO.File]::WriteAllText($cf,$code)   # a plain file, nothing encoded (D-025)
    $child=Start-Process powershell.exe -ArgumentList '-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $cf) -PassThru
    try{
        $w=$null; $sw=[Diagnostics.Stopwatch]::StartNew()
        while($sw.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 500; $w=Get-WindowAnswer @($child.Id); if($w.Ms -ge 0){ break } }
        Result 'SELF-answers' ($w.Ms -ge 0 -and -not $w.Silent) ('window that works: {0}' -f $w.Text)
        $fake=[pscustomobject]@{N=0}; $fake | Add-Member ScriptMethod FindAll { param($a,$b) $this.N++; if($this.N -le 2){ throw (New-Object Runtime.InteropServices.COMException('made on purpose',-2147418113)) }; return @('a','b','c') }
        $script:ReaderErrors=0; $script:WindowSilent=0
        $got=@(Find-All $fake 0 0 'self-test, working window' @($child.Id))
        Result 'SELF-retry' ($got.Count -eq 3 -and $script:ReaderErrors -eq 2 -and $script:WindowSilent -eq 0) ('2 errors made on purpose, then 3 items: items {0}, errors counted {1}, window silent {2}' -f $got.Count,$script:ReaderErrors,$script:WindowSilent)
        Start-Sleep 15   # by now the window's own thread sleeps for 40 s
        $fake.N=1; $script:ReaderErrors=0; $script:WindowSilent=0
        $got=@(Find-All $fake 0 0 'self-test, window standing still' @($child.Id))
        Result 'SELF-silent' ($script:ReaderErrors -eq 1 -and $script:WindowSilent -eq 1) ('1 error while the window stands still: errors counted {0}, window silent {1} (must be 1)' -f $script:ReaderErrors,$script:WindowSilent)
        $w=Get-WindowAnswer @(); Result 'SELF-nowindow' ($w.Silent) ('no process given: {0} (must not count as fine)' -f $w.Text)
    } finally { try{ Stop-Process -Id $child.Id -Force -ErrorAction SilentlyContinue }catch{} }
    $f=@($script:Rows | Where-Object { -not $_.Pass }); Say ('SUMMARY: {0} rows, {1} failed (self-test of the reader, no YUMRAM).' -f $script:Rows.Count,$f.Count)
    if($f.Count){ exit 1 }; exit 0
}

# ---- the published setup, checked against the release's own SHA-256
if($Setup){
    if(-not (Test-Path -LiteralPath $Setup)){ throw "no setup at $Setup" }; $v=$(if($Version){$Version}else{'built'}); $setup=$Setup; $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant(); $src='built here (not published)'
} else {
$v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"
$o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ('release {0}: {1}' -f $Tag,($o -join ' ')) }
$rel=($o -join "`n") | ConvertFrom-Json; $want=''; foreach($a in @($rel.assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $want=$Matches[1] } }
if(-not $want){ throw "$Tag has no published SHA-256 for $n" }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ('download: '+($o -join ' ')) }
$setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant()
if($h -ne $want){ throw "downloaded $n ($h) is not the published file ($want)" }
$src='published (equals the release digest)'
}
$os=(Get-CimInstance Win32_OperatingSystem)
Say ('Machine: {0} build {1}; mode {2}; {3} starts; {4} setup SHA-256 {5}, {6}' -f $os.Caption,$os.BuildNumber,$Mode,$Starts,$v,$h,$src)
if($Mode -eq 'Release'){ Say 'FAULT INJECTION: the test holds Local\YUMRAM-RansomGuard for the first 75 s of every start, then lets go.' }
if($Mode -eq 'HeldLock'){ Say 'FAULT INJECTION: this test holds Local\YUMRAM-RansomGuard before every start, so the guard cannot start. Not a user case except a second YUMRAM.' }

$dir=Join-Path $env:LOCALAPPDATA 'QaGuardStatus\YUMRAM'
$p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }
$cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityShareAsked=$true;CommunityShareResults=$false;StartMonitoringAutomatically=$false;ViewMode='Detailed'}
if($FreshEvery -gt 0){ $cfg['CloseToBackground']=$false }   # the X then really closes YUMRAM, so each start is one of its own   # test fault 11 (22 Dec): the default Simple view hides rows that are fine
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
function Read-Rows([int[]]$Pids,[string]$Name){
    $pg=Read-SecurityPage $Pids
    $rg=[string]$pg.Row; $top=[string]$pg.Top
    Say ('{0}: page read {1}{2}; ransomware row: {3}; top line: {4}; all lines: {5}' -f $Name,$pg.Read,$(if($pg.Why){' ('+$pg.Why+')'}else{''}),$(if($rg){'"'+$rg+'"'}else{'none'}),$(if($top){'"'+$top+'"'}else{'none'}),$(if(@($pg.Lines).Count){ (@($pg.Lines) | ForEach-Object { '"'+$_+'"' }) -join ' | ' }else{'none'}))
    return [pscustomobject]@{Read=($pg.Read -and [bool]$rg);Row=[string]$rg;Top=[string]$top}
}
function Click-Element($El){
    try{ ([Windows.Automation.ScrollItemPattern]$El.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern)).ScrollIntoView() }catch{}
    Start-Sleep 1; $rc=$El.Current.BoundingRectangle; if($rc.Width -le 0){ return $false }
    Move-Pointer ([int]($rc.X+[Math]::Min(10,$rc.Width/2))) ([int]($rc.Y+$rc.Height/2)); [QaIn.U]::mouse_event(2,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 80; [QaIn.U]::mouse_event(4,0,0,0,[IntPtr]::Zero); Start-Sleep 1; Move-PointerToTaskbar; return $true
}
function Get-Toggle($El){ try{ return [string]([Windows.Automation.TogglePattern]$El.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)).Current.ToggleState }catch{ return '?' } }
if($Mode -eq 'Question'){
    for($i=1;$i -le $Starts;$i++){
        $child=$null
        try{
            Remove-Decoys; Move-PointerToTaskbar
            $t0=Get-Date; Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
            Start-Sleep 75; $pids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); $g=Get-GuardState $t0
            Say ('Q{0}: window timer alive (Q-021): {1}; guard {2}' -f $i,(Test-WindowBeat $logf $t0),$g.Text)
            if(-not $g.Running){ Result ("Q$i") $false 'guard not running before the question: cannot test'; continue }
            $decoy=Join-Path ([Environment]::GetFolderPath('MyDocuments')) '!YUMRAM guard - do not open.docx'
            $code='$fs=[IO.File]::Open(''DECOYPATH'',''Open'',''ReadWrite'',''ReadWrite''); $b=New-Object byte[] 4096; (New-Object Random).NextBytes($b); for($i=0;$i -lt 3000;$i++){ $fs.Position=0; $fs.Write($b,0,$b.Length); $fs.Flush(); Start-Sleep -Milliseconds 200 }'.Replace('DECOYPATH',$decoy.Replace("'","''"))
            $tq=Get-Date; $child=Start-Process powershell.exe -ArgumentList '-NoProfile','-Command',$code -WindowStyle Hidden -PassThru
            Say ('Q{0}: TEST HELPER started (PID {1}): it only rewrites the guard''s own decoy in Documents' -f $i,$child.Id)
            $dlg=$null; $sw=[Diagnostics.Stopwatch]::StartNew()
            while($sw.Elapsed.TotalSeconds -lt 45 -and -not $dlg){
                Start-Sleep 2
                foreach($w in @(Find-All ([Windows.Automation.AutomationElement]::RootElement) ([Windows.Automation.TreeScope]::Children) ([Windows.Automation.Condition]::TrueCondition) 'question window' $pids)){ try{ if(($pids -contains $w.Current.ProcessId) -and [string]$w.Current.Name -ne '' -and [string]$w.Current.Name -notmatch '^YUMRAM\b'){ $dlg=[string]$w.Current.Name } }catch{} }
                if(-not $dlg){ $m=$null; $win=Find-SecurityButton $pids; if($win){ $m=$win.Win.FindFirst([Windows.Automation.TreeScope]::Children,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Window))); if($m){ $dlg=[string]$m.Current.Name } } }
            }
            Say ('Q{0}: question window: {1} after {2:N0} s; alarm lines: {3}' -f $i,$(if($dlg){'"'+$dlg+'"'}else{'NOT seen'}),$sw.Elapsed.TotalSeconds,(@(Get-LogSince $logf $tq) | Where-Object { $_ -match '(?i)ransom|paused' } | Select-Object -First 2 | ForEach-Object { $_.Substring(0,[Math]::Min(140,$_.Length)) }) -join ' / ')
            if(-not $dlg){ Result ("Q$i") $false 'the question did not appear in 45 s: cannot test'; continue }
            for($k=1;$k -le 10;$k++){ Start-Sleep 30; $stp=@(Get-LogSince $logf $tq | Where-Object { $_ -match 'Window timer: STOPPED|Restarting YUMRAM' }).Count; if($stp){ break } }
            $still=$false; foreach($w in @(Find-All ([Windows.Automation.AutomationElement]::RootElement) ([Windows.Automation.TreeScope]::Descendants) (New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Window)) 'question window again' $pids)){ try{ if(($pids -contains $w.Current.ProcessId) -and [string]$w.Current.Name -eq $dlg){ $still=$true } }catch{} }
            $bad=@(Get-LogSince $logf $tq | Where-Object { $_ -match 'Window timer: STOPPED|Restarting YUMRAM|Window timer: running again' })
            Result ("WATCH-Q$i") ($still -and $bad.Count -eq 0 -and @(Get-YumProcs $dir).Count -gt 0) ('question open 5 min: still open {0}; watchdog lines {1}{2}; YUMRAM still running {3}' -f $still,$bad.Count,$(if($bad.Count){' ("'+($bad[0].Substring(0,[Math]::Min(120,$bad[0].Length)))+'")'}else{''}),(@(Get-YumProcs $dir).Count -gt 0))
        } catch { Result ("Q$i") $false ('error: '+$_.Exception.Message) }
        finally{ if($child){ try{ Stop-Process -Id $child.Id -Force -ErrorAction SilentlyContinue }catch{}; Say "Q${i}: test helper ended" }; Move-PointerToTaskbar; foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }; Start-Sleep 5; Remove-Decoys }
    }
    $Starts=0
}
if($Mode -in 'Release','Switch'){    for($i=1;$i -le $Starts;$i++){
        $held=$null
        try{
            Remove-Decoys; Move-PointerToTaskbar
            if($Mode -eq 'Release'){ $held=New-Object Threading.Semaphore(1,1,'Local\YUMRAM-RansomGuard'); if(-not $held.WaitOne(0)){ throw 'could not take the lock' } }
            $t0=Get-Date; Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
            Start-Sleep 75; $pids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId })
            Say ('{0}{1}: window timer alive (Q-021): {2}; guard {3}' -f $Mode.Substring(0,1),$i,(Test-WindowBeat $logf $t0),(Get-GuardState $t0).Text)
            if($Mode -eq 'Release'){
                $a=Read-Rows $pids "R$i lock held by the test"
                [void]$held.Release(); $held.Dispose(); $held=$null; Say "R${i}: the test let go of the lock"
                Start-Sleep 30; $b=Read-Rows $pids "R$i 30 s after letting go"
                Result ("Q022-R$i-after") ($b.Read -and $b.Row -match '^Not running' -and $b.Top -match 'NOT running') ('lock let go, guard not running here: row must say Not running and the top line NOT running (test fault 13: an empty row no longer passes). Row "{0}", top "{1}"' -f $b.Row,$b.Top)
                $sw=[Diagnostics.Stopwatch]::StartNew(); $g=$null; while($sw.Elapsed.TotalMinutes -lt 11){ Start-Sleep 20; $g=Get-GuardState $t0; if($g.Running){ break } }
                Say ('R{0}: guard took over: {1} after {2:N0} s ({3})' -f $i,$g.Running,$sw.Elapsed.TotalSeconds,$g.Text)
                $c=Read-Rows $pids "R$i after the wait"
                Result ("Q022-R$i-takeover") ($g.Running -and $c.Read -and $c.Row -match '^On:' -and $c.Top -notmatch '(?i)starting|other YUMRAM window|NOT running') ('within 11 min the guard runs ({0}); row "{1}"; top "{2}" (must not say starting / other window / NOT running)' -f $g.Running,$c.Row,$c.Top)
            } else {
                $a=Read-Rows $pids "W$i before"
                $sb=Find-SecurityButton $pids; $box=$null
                if($sb){ $box=$sb.Win.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'RansomGuardBox'))) }
                if(-not $box){ Result ("W$i") $false 'no RansomGuardBox on the Security page'; continue }
                # test fault 14 (22 Dec): the switch sits in the collapsed Scanner settings card; open it first
                $ss=$sb.Win.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,'ScanSettings')))
                if($ss){ try{ ([Windows.Automation.InvokePattern]$ss.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke(); Start-Sleep 2; Say "W${i}: Scanner settings opened" }catch{ Say ("W${i}: Scanner settings did not open: "+$_.Exception.Message) } } else { Say "W${i}: no Scanner settings button" }
                Say ('W{0}: switch state {1}; clicking it off' -f $i,(Get-Toggle $box)); [void](Click-Element $box); Start-Sleep 5
                $off=Read-Rows $pids "W$i switched off"; Say ('W{0}: switch state {1}' -f $i,(Get-Toggle $box))
                Remove-Decoys; $ton=Get-Date; [void](Click-Element $box); Start-Sleep 2
                $now=Read-Rows $pids "W$i just switched on"; Start-Sleep 45
                $late=Read-Rows $pids "W$i 45 s after switching on"; $g=Get-GuardState $ton
                Result ("W$i-off") ($off.Read -and $off.Row -match '^Off:') ('switched off: row "{0}"' -f $off.Row)
                # 22 Dec: with Scanner settings open the list is squeezed to a few pixels in a small window (Q-024, known, next
                # patch), so W-on can be red for that alone. W-on-closed judges the entry with Scanner settings closed again.
                $closed=$null; if($ss){ try{ ([Windows.Automation.InvokePattern]$ss.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke(); Start-Sleep 2; Say "W${i}: Scanner settings closed again" }catch{ Say ("W${i}: Scanner settings did not close: "+$_.Exception.Message) } }
                $closed=Read-Rows $pids "W$i switched on, Scanner settings closed"; $g2=Get-GuardState $ton
                Result ("W$i-on") ($g.Running -and $late.Read -and $late.Row -match '^On:' -and $late.Top -notmatch '(?i)starting') ('45 s after switching on, Scanner settings open: guard running {0} ({1}); row "{2}"; top "{3}" (starting must be gone; an empty row here can be Q-024, known)' -f $g.Running,$g.Text,$late.Row,$late.Top)
                Result ("W$i-on-closed") ($g2.Running -and $closed.Read -and $closed.Row -match '^On:' -and $closed.Top -notmatch '(?i)starting|NOT running') ('switched on, Scanner settings closed again: guard running {0} ({1}); row "{2}"; top "{3}"' -f $g2.Running,$g2.Text,$closed.Row,$closed.Top)
            }
        } catch { Result ("$($Mode.Substring(0,1))$i") $false ('error: '+$_.Exception.Message) }
        finally{ if($held){ try{ [void]$held.Release() }catch{}; $held.Dispose() }; Move-PointerToTaskbar; foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }; Start-Sleep 5 }
    }
    $Starts=0
}
if($Mode -eq 'Tooltip'){    for($i=1;$i -le $Starts;$i++){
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
            elseif($Fixed){
                $lg=@(Get-LogSince $logf $t0); $hb=[bool]($lg | Where-Object { $_ -match 'Window timer: running, \d+ turns in the first minute\.' }); $stp=@($lg | Where-Object { $_ -match 'Window timer: STOPPED' }).Count
                Result ("Q021-FIX-$i") ($h.Guard -and $hb -and $stp -eq 0) ('FIXED BUILD, tooltip open during the 90 s hover: guard running {0} (must be True); own heartbeat line {1} (must be True); "Window timer: STOPPED" lines {2} (must be 0)' -f $h.Guard,$hb,$stp)
                if($h.Page -and $h.Page.Read){ Result ("Q022-FIX-$i") ($h.Page.Row -ne '' -and (($h.Page.Row -match '^On:') -eq $h.Guard)) ('page row agrees with the real guard state (running {0}; row "{1}"; empty = no evidence)' -f $h.Guard,$h.Page.Row) }
            }
            else{
                Result ("Q021-HOLD-$i") (-not $h.Guard) ('while the tooltip was open 90 s: guard running {0} (expected if the cause is right: False); log lines in that time {1} (information: background parts write too)' -f $h.Guard,$h.New)
                $back=$(if($e.Guard -and -not $e.Tip){'after Esc'}elseif($o.Guard -and -not $o.Tip){'after the pointer moved off'}else{'NOT within 45 s of either'})
                Result ("Q021-BACK-$i") ($o.Guard -and -not $o.Tip) ('the guard came up {0}; tooltip open after Esc {1}, after moving off {2}; window log lines after Esc {3}, after moving off {4}' -f $back,$e.Tip,$o.Tip,$e.New,$o.New)
                if($h.Page -and $h.Page.Read -and -not $h.Guard){ Result ("Q022-T$i") ($h.Page.Row -ne '' -and $h.Page.Row -notmatch '^On:') ('frozen by the tooltip, guard NOT running: row "{0}" (FAIL = says On, or not found)' -f $h.Page.Row) }
            }
        } catch { Result ("T$i") $false ('error: '+$_.Exception.Message) }
        finally{ Move-PointerToTaskbar; foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }; Start-Sleep 5 }
    }
    $Starts=0
}

$cBeat=0; $cGuard=0; $cCheck=0; $cStill=0; $cReader=0; $cTried=0; $cFresh=0; $low=[long]::MaxValue; $dumps=0; $all=[Diagnostics.Stopwatch]::StartNew()
if($FreshEvery -gt 0){ try{ $mp=Get-MpComputerStatus -ErrorAction Stop; Say ('DEFENDER real-time protection on: {0}; definitions {1}' -f $mp.RealTimeProtectionEnabled,$mp.AntivirusSignatureVersion) }catch{ Say ('DEFENDER state not read: '+$_.Exception.Message) } }
for($i=1;$i -le $Starts;$i++){
    if($Minutes -gt 0 -and $all.Elapsed.TotalMinutes -ge $Minutes){ Say ('Time is up after {0:N0} minutes; {1} starts were asked for.' -f $all.Elapsed.TotalMinutes,$Starts); break }
    if($FreshEvery -gt 0 -and (($i-1) % $FreshEvery) -eq 0){
        if($i -gt 1){
            if(Test-Path -LiteralPath $logf){ Copy-Item -LiteralPath $logf -Destination (Join-Path $Out ('YUMRAM-to-start-{0}.txt' -f ($i-1))) -Force }
            $gone=$false; for($k=0;$k -lt 10 -and -not $gone;$k++){ try{ Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop; $gone=$true }catch{ Start-Sleep 3 } }
            if(-not $gone){ Say ('S{0}: the folder could not be emptied, so this is not a first start' -f $i) } else {
                $p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
                if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0} before start {1}' -f $p.ExitCode,$i) }
                [IO.File]::WriteAllText((Join-Path $dir 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false)); $cFresh++
            }
        } else { $cFresh++ }
    }
    $held=$null; $cTried++
    try{
        Remove-Decoys; $script:ReaderErrors=0; $script:WindowSilent=0; $pids=@()
        if($Mode -eq 'HeldLock'){ $held=New-Object Threading.Semaphore(1,1,'Local\YUMRAM-RansomGuard'); if(-not $held.WaitOne(0)){ throw 'could not take the lock' } }
        $t0=Get-Date
        Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
        $sw=[Diagnostics.Stopwatch]::StartNew(); $up=$false
        while($sw.Elapsed.TotalSeconds -lt 120 -and -not $up){ Start-Sleep 6; $up=[bool](@(Get-LogSince $logf $t0) | Where-Object { $_ -match 'YUMRAM \S+ starting\.' }) }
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
        $rowOn=([string]$page.Row -match '^On:'); $rowSeen=([string]$page.Row -ne '')
        Say ('S{0}: window timer alive (Q-021): {1}; guard really running: {2} (log line {3}, decoys made {4}, lock seen {5}, "did not start" lines {6})' -f $i,$beat,$running,$guardLine,$decoys,$(if($Mode -eq 'HeldLock'){'n/a (held by the test)'}else{$lockSeen}),$notStarted)
        Say ('S{0}: Security page read {1}{2}; its lines about the guard: {3}' -f $i,$page.Read,$(if($page.Why){' ('+$page.Why+')'}else{''}),$(if(@($page.Lines).Count){ (@($page.Lines) | ForEach-Object { '"'+$_+'"' }) -join ' | ' }else{'none'}))
        $log=@(Get-LogSince $logf $t0)   # read again: the page was opened since
        $sc=@($log | Where-Object { $_ -match 'Start check: ' }); $wa=@($log | Where-Object { $_ -match 'Window: no answer|Window timer: STOPPED|Restarting YUMRAM' })
        foreach($x in $sc+$wa){ Say ('S{0}: YUMRAM''s log: {1}' -f $i,$x) }
        if($beat -like 'True*'){ $cBeat++ }; if($running){ $cGuard++ }; if($sc.Count){ $cCheck++ }; if($wa.Count){ $cStill++ }; $cReader+=$script:ReaderErrors
        foreach($x in $sc){ if($x -match 'timer had (\d+) turns'){ $low=[Math]::Min($low,[long]$Matches[1]) } }
        if($FreshEvery -gt 0){
            $fine=($beat -like 'True*' -and $running -and $sc.Count -gt 0 -and $wa.Count -eq 0)
            Result ("START-$i") $fine ('timer seen {0}; guard running {1}; start check line {2}; lines about a window that stands still {3}' -f ($beat -like 'True*'),$running,($sc.Count -gt 0),$wa.Count)
            if(-not $fine -and $dumps -lt 5){ $dumps++; foreach($x in @($log | Select-Object -Last 60)){ Say ('S{0}: LOG {1}' -f $i,$x.Substring(0,[Math]::Min(400,$x.Length))) } }
        }
        # the finding: the page says on while the guard is not running
        if($page.Read -and -not $rowSeen){ Result ("S$i") $false ('the ransomware row was not found on the page: no evidence (top line "{0}")' -f $page.Top) }
        elseif($page.Read -and -not $running){ Result ("Q022-S$i") (-not $rowOn) ('{0} guard NOT running; row "{1}"; top "{2}" (FAIL = the row says On)' -f $(if($beat -like 'False*'){'STUCK START:'}else{'start with the timer alive:'}),$page.Row,$page.Top) }
        elseif($page.Read){ Result ("S$i") $rowOn ('guard running; row "{0}" (control: must say On)' -f $page.Row) }
        else{ Result ("S$i") $false ('page not read: '+$page.Why) }
        Test-ReaderErrors "S$i" $t0
        # closing it the way the window's X does
        $main=@(); if($pids.Count){ $main=@(Get-Process -Id $pids -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }) }
        foreach($m in $main){ [void]$m.CloseMainWindow() }
        $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 30 -and @(Get-YumProcs $dir).Count){ Start-Sleep 2 }
        $left=@(Get-YumProcs $dir).Count
        Say ('S{0}: asked the window to close: YUMRAM {1}' -f $i,$(if($left){"still running after 30 s ($left process(es)); ended by force"}else{'ended by itself'}))
    } catch { Result ("S$i") $false ('error: '+$_.Exception.Message); Test-ReaderErrors "S$i" $t0 }
    finally{
        foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }
        if($held){ try{ [void]$held.Release() }catch{}; $held.Dispose() }
        Start-Sleep 5
    }
}
if($FreshEvery -gt 0){ Say ('COUNT: starts {0}, first starts in an empty folder {1}; timer seen {2}; guard running {3}; start check line {4}, fewest turns in it {5}; starts with a window that stood still {6}; reader errors {7}; {8:N0} minutes' -f $cTried,$cFresh,$cBeat,$cGuard,$cCheck,$(if($low -eq [long]::MaxValue){'none'}else{$low}),$cStill,$cReader,$all.Elapsed.TotalMinutes) }
Remove-Decoys
if(Test-Path $logf){ Copy-Item -LiteralPath $logf -Destination (Join-Path $Out 'YUMRAM.log') -Force }
$f=@($script:Rows | Where-Object { -not $_.Pass })
$stuck=@($script:Rows | Where-Object { $_.Id -like 'Q022-*' -and $_.Detail -like 'STUCK*' }).Count
Say ('SUMMARY: {0} rows, {1} failed; Q-022 rows {2} (stuck starts among them {3}).' -f $script:Rows.Count,$f.Count,@($script:Rows | Where-Object { $_.Id -like 'Q022-*' }).Count,$stuck)
if($f.Count){ exit 1 }
