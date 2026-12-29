#requires -Version 5.1
# YUMRAM QA (27 Dec 2026, CEO D-190): lines 3 and 31 of group A. Many plain starts, each looked at once after 45 seconds.
# A start that does not show its marks is LOOKED AT (its two step files, the end of its log, processor time over ten
# seconds, whether it closes when asked) and counted; it is not explained away.
#   -Kind new : a build with the start-step logging (the setup is given with -Setup)
#   -Kind old : the published version -Tag, fetched inside this run and checked against the release's own SHA-256
# GitHub's machines only. It installs, starts and ends YUMRAM and empties its own folder.
# The log lines it prints are cut to 300 characters and the profile folder's name is taken out.
param(
    [Parameter(Mandatory=$true)][string]$Out,
    [Parameter(Mandatory=$true)][ValidateSet('new','old')][string]$Kind,
    [string]$Setup='',
    [string]$Tag='v5.29.0',
    [string]$Label='',
    [int]$Starts=150,
    [int]$FreshEvery=25,
    [int]$Minutes=165,
    [int]$ControlStart=0,   # the test of this test: YUMRAM is ended by force 8 s into that start, so its marks MUST be missing
    [int]$PageLookFirst=0,  # 28 Dec: on the first N starts the Security page is opened after the marks and its words are read
    [int]$PageEarly=0,      # 28 Dec: in that start the Security page is opened 9 s after the start and read again later
    [switch]$Walk,          # 28 Dec (CEO D-229): the public text followed word for word, nothing else
    [switch]$FaultyRow      # 28 Dec (CEO D-241): in a faulty start press "Check again" and "Exit YUMRAM", as the public text says
)
$ErrorActionPreference='Stop'; Set-StrictMode -Version 2
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC (it installs, starts and ends YUMRAM).' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$script:OutFile=Join-Path $Out 'start-hunt.txt'
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath $script:OutFile -Value $l }
function Note([string]$Title,[string]$Text){ Write-Host ('::notice title=QA start hunt {0} {1} {2}::{3}' -f $Kind,$Label,$Title,($Text -replace '[\r\n]+',' ')) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
function Clean([string]$t){ $t=($t -replace '(?i)[a-z]:\\Users\\[^\\\s"]+','<profile>') -replace '\S+@\S+','[address]'; if($t.Length -gt 300){ $t=$t.Substring(0,300) }; return $t }
# Any open handle on YUMRAM.log can cost YUMRAM a log line (test fault 16, 22 Dec), so the log is read rarely and briefly.
function Read-Shared([string]$Path){
    try{ $fs=New-Object IO.FileStream($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]'ReadWrite, Delete')); try{ $sr=New-Object IO.StreamReader($fs,[Text.Encoding]::UTF8,$true); return $sr.ReadToEnd() }finally{ $fs.Dispose() } }catch{ return $null }
}
function Get-LogSince([string]$LogFile,[datetime]$Since){
    $t=Read-Shared $LogFile; if($null -eq $t){ return @() }
    return @($t -split "`r?`n" | Where-Object { $_ -match '^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)' -and [datetime]$Matches[1] -ge $Since.AddSeconds(-3) })
}
function Get-YumProcs([string]$Dir){
    return @(Get-CimInstance Win32_Process | Where-Object { ([string]$_.Name -in 'powershell.exe','YUMRAM.exe') -and ([string]$_.CommandLine -like "*$Dir*" -or [string]$_.ExecutablePath -like "$Dir*") })
}
function Get-StepFile([string]$Dir,[string]$Who){
    $t=Read-Shared (Join-Path $Dir ('start-step-{0}.txt' -f $Who)); if($null -eq $t){ return 'not there' }
    return (($t -replace '[^\x20-\x7E]',' ') -replace '\s+',' ').Trim()
}
function Get-Marks([string[]]$Log){
    $m=[ordered]@{}
    $m['starting']=[bool]($Log | Where-Object { $_ -match 'YUMRAM \S+ starting\.' })
    $m['hotkey']=[bool]($Log | Where-Object { $_ -match 'Global hotkey' })
    $m['guard']=[bool]($Log | Where-Object { $_ -match 'Ransomware guard on' })
    if($Kind -eq 'new'){
        $m['start check']=[bool]($Log | Where-Object { $_ -match 'Start check: ' })
        $m['window loop']=[bool]($Log | Where-Object { $_ -match 'Start step \(window\): after message loop first turn' })
        $m['worker turn 1']=[bool]($Log | Where-Object { $_ -match 'Start step \(worker\): after turn 1' })
    }
    return $m
}
function Test-Marks($M){ foreach($k in @($M.Keys)){ if(-not [bool]$M[$k]){ return $false } }; return $true }
function Get-Cpu([int[]]$Pids){
    $r=@{}; foreach($id in $Pids){ try{ $p=Get-Process -Id $id -ErrorAction Stop; $r[$id]=[pscustomobject]@{Cpu=[double]$p.TotalProcessorTime.TotalSeconds;Threads=$p.Threads.Count;Responding=[bool]$p.Responding;Name=[string]$p.ProcessName;Waits=(@($p.Threads | Group-Object { if($_.ThreadState -eq 'Wait'){ 'wait '+[string]$_.WaitReason }else{ [string]$_.ThreadState } } | Sort-Object Count -Descending | ForEach-Object { '{0} x{1}' -f $_.Name,$_.Count }) -join ', ')} }catch{} }
    return $r
}

# ---- 28 Dec (CEO D-224, D-225): THE SECURITY PAGE'S OWN WORDS, read from the real window through Windows' accessibility
# interface (what a screen reader is given): the headline, the line under it and the status line with the guard's words,
# each with its place on the screen. Done on the first starts of a machine (a good start) and on every suspect start.
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$script:PageNotes=0
function Wide([string]$t){ $t=((($t -replace '\s+',' ') -replace '(?i)[a-z]:\\Users\\[^\\\s"]+','<profile>') -replace '\S+@\S+','[address]').Trim(); if($t.Length -gt 700){ $t=$t.Substring(0,700)+' (cut)' }; return $t }
function Get-YumWin([int[]]$Pids){
    try{
        foreach($w in [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition)){
            try{ if(($Pids -contains [int]$w.Current.ProcessId) -and [string]$w.Current.Name -match 'YUMRAM'){ return $w } }catch{}
        }
    }catch{}
    return $null
}
function Find-Id($Win,[string]$Id){ try{ return $Win.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::AutomationIdProperty,$Id))) }catch{ return $null } }
function Press-Id($Win,[string]$Id){
    $b=Find-Id $Win $Id; if($null -eq $b){ return ('no button named '+$Id) }
    try{ ([Windows.Automation.InvokePattern]$b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)).Invoke(); return 'pressed' }catch{ return ('press failed: '+(Clean ([string]$_.Exception.Message))) }
}
function Get-Rect($El){ try{ $r=$El.Current.BoundingRectangle; if($r.IsEmpty){ return 'no rectangle' }; return ('x {0:N0} y {1:N0} wide {2:N0} high {3:N0}' -f $r.X,$r.Y,$r.Width,$r.Height) }catch{ return 'rectangle not read' } }
function Read-Line([int]$i,[int[]]$Pids,[string]$When){
    try{
        $win=Get-YumWin $Pids; if($null -eq $win){ Say ('S{0}: PAGE {1}: no YUMRAM window found' -f $i,$When); return }
        Say ('S{0}: PAGE {1}: the window: {2}' -f $i,$When,(Get-Rect $win))
        foreach($id in 'SumState','SumFix','ClamStatus'){
            $e=Find-Id $win $id
            if($null -eq $e){ Say ('S{0}: PAGE {1}: {2}: not found' -f $i,$When,$id); continue }
            $off='?'; try{ $off=[string]$e.Current.IsOffscreen }catch{}
            $txt=Wide ([string]$e.Current.Name)
            Say ('S{0}: PAGE {1}: {2}: "{3}"; {4}; off screen: {5}' -f $i,$When,$id,$txt,(Get-Rect $e),$off)
            if($id -eq 'ClamStatus' -and $script:PageNotes -lt 14){ $script:PageNotes++; Note ("page S$i") ('{0}: {1}: "{2}"; {3}; off screen: {4}' -f $When,$id,$txt,(Get-Rect $e),$off) }
        }
        $seen=@{}
        foreach($e in $win.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
            try{ $n=[string]$e.Current.Name; if($n -match '(?i)ransomware guard' -and -not $seen.ContainsKey($n)){ $seen[$n]=1; $aid=''; try{ $aid=[string]$e.Current.AutomationId }catch{}; Say ('S{0}: PAGE {1}: a text that names the guard ({2}): "{3}"; {4}' -f $i,$When,$(if($aid){$aid}else{'no name of its own'}),(Wide $n),(Get-Rect $e)) } }catch{}
        }
    }catch{ Say ('S{0}: PAGE {1}: the look failed: {2}' -f $i,$When,(Clean ([string]$_.Exception.Message))) }
}
function Look-Page([int]$i,[int[]]$Pids,[string]$Why){
    try{
        $win=Get-YumWin $Pids; if($null -eq $win){ Say ('S{0}: PAGE look ({1}): no YUMRAM window found' -f $i,$Why); return }
        Say ('S{0}: PAGE look ({1}): Security button {2}' -f $i,$Why,(Press-Id $win 'Security'))
        Start-Sleep 6; Read-Line $i $Pids ('{0}, 6 s after the page was opened' -f $Why)
        Start-Sleep 60; Read-Line $i $Pids ('{0}, page left open for 66 s' -f $Why)
        $win=Get-YumWin $Pids
        if($null -ne $win){
            Say ('S{0}: PAGE look ({1}): Overview button {2}' -f $i,$Why,(Press-Id $win 'NavOverview')); Start-Sleep 3
            Say ('S{0}: PAGE look ({1}): Security button again {2}' -f $i,$Why,(Press-Id $win 'Security')); Start-Sleep 6
            Read-Line $i $Pids ('{0}, after leaving the page and coming back' -f $Why)
        }
    }catch{ Say ('S{0}: PAGE look ({1}) failed: {2}' -f $i,$Why,(Clean ([string]$_.Exception.Message))) }
}

# ---- 28 Dec (CEO D-241 point 1 c): THE PUBLIC TEXT'S OWN STEPS IN A FAULTY START. In a start whose guard mark is missing:
#   open the Security page, press "Check again", read the small text's last words; the same again three minutes after the
#   start (the text's own rule); then "Exit YUMRAM" from the icon next to the clock. One result line per faulty start.
#   The test of this test: in start 2 (a good one) the same "Exit YUMRAM" is tried, so a machine where the test itself can't
#   open the menu is told apart from a YUMRAM that does not close.
function Get-ClamLast([int[]]$Pids){
    try{
        $w=Get-YumWin $Pids; if($null -eq $w){ return '(no window)' }
        $e=Find-Id $w 'ClamStatus'; if($null -eq $e){ return '(text not found)' }
        $t=[string]$e.Current.Name; $d=[string][char]0x2022; $k=$t.LastIndexOf($d)
        if($k -lt 0){ return ('(other text) '+(Wide $t)) }
        return $t.Substring($k+1).Trim()
    }catch{ return ('(read failed: '+(Clean ([string]$_.Exception.Message))+')') }
}
function Exit-ByTray([int[]]$Pids){
    try{
        if(-not ([Management.Automation.PSTypeName]'QaTray.M').Type){
            Add-Type -Namespace QaTray -Name M -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y); [DllImport("user32.dll")] public static extern void mouse_event(uint f,int dx,int dy,uint d,System.IntPtr e); [DllImport("user32.dll")] public static extern void keybd_event(byte vk,byte scan,uint flags,System.IntPtr e);'
        }
        $root=[Windows.Automation.AutomationElement]::RootElement
        $all={ @(foreach($e in $root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){ $e }) }
        $click={ param($El,[bool]$Right) $r=$El.Current.BoundingRectangle; $x=[int]($r.X+$r.Width/2); $y=[int]($r.Y+$r.Height/2); [void][QaTray.M]::SetCursorPos($x-3,$y-3); Start-Sleep -Milliseconds 200; [void][QaTray.M]::SetCursorPos($x,$y); [QaTray.M]::mouse_event(1,1,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 400; if($Right){ [QaTray.M]::mouse_event(8,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 80; [QaTray.M]::mouse_event(16,0,0,0,[IntPtr]::Zero) }else{ [QaTray.M]::mouse_event(2,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 80; [QaTray.M]::mouse_event(4,0,0,0,[IntPtr]::Zero) } }
        $icon={ foreach($e in (& $all)){ try{ if(($Pids -notcontains [int]$e.Current.ProcessId) -and [string]$e.Current.Name -match '^YUMRAM' -and [string]$e.Current.Name -notmatch '(?i)running window|pinned' -and [string]$e.Current.AutomationId -notmatch '(?i)^Appid' -and -not $e.Current.BoundingRectangle.IsEmpty -and $e.Current.ControlType -eq [Windows.Automation.ControlType]::Button){ return $e } }catch{} }; return $null }
        $arrow={ foreach($e in (& $all)){ try{ if([string]$e.Current.Name -match '(?i)hidden icons|notification chevron' -and -not $e.Current.BoundingRectangle.IsEmpty){ & $click $e $false; Start-Sleep 2; return ([string]$e.Current.Name) } }catch{} }; return '' }
        $menu={ @(foreach($e in (& $all)){ try{ if($e.Current.ControlType -eq [Windows.Automation.ControlType]::MenuItem -and ($Pids -contains [int]$e.Current.ProcessId) -and [string]$e.Current.Name -cne 'System'){ $e } }catch{} }) }
        $how=''; $ic=& $icon; $behind=''
        if($null -eq $ic){ $behind=& $arrow; $ic=& $icon }
        if($null -eq $ic){
            $near=@(foreach($e in (& $all)){ try{ if(($Pids -notcontains [int]$e.Current.ProcessId) -and [string]$e.Current.Name -match '(?i)yumram'){ ('{0} "{1}" class "{2}"' -f ([string]$e.Current.ControlType.ProgrammaticName).Replace('ControlType.',''),(Wide ([string]$e.Current.Name)),[string]$e.Current.ClassName) } }catch{} }) | Select-Object -First 6
            return ('NOT FOLLOWED: the test found no icon named YUMRAM next to the clock (small arrow pressed: {0}); what names YUMRAM outside its own windows: {1}' -f $(if($behind){'"'+$behind+'"'}else{'none found'}),$(if(@($near).Count){ @($near) -join '; ' }else{'nothing'}))
        }
        $name=Wide ([string]$ic.Current.Name); $items=@()
        for($try=1;$try -le 3 -and @($items).Count -eq 0;$try++){
            if($try -gt 1){ $ic2=& $icon; if($null -eq $ic2){ [void](& $arrow); $ic2=& $icon }; if($null -eq $ic2){ break }; $ic=$ic2 }
            if($try -lt 3){ & $click $ic $true; $how=('right-click, try {0}' -f $try) }
            else { try{ $ic.SetFocus() }catch{}; Start-Sleep -Milliseconds 400; [QaTray.M]::keybd_event(0x5D,0,0,[IntPtr]::Zero); [QaTray.M]::keybd_event(0x5D,0,2,[IntPtr]::Zero); $how='the menu key on the keyboard' }
            $sw=[Diagnostics.Stopwatch]::StartNew()
            while($sw.Elapsed.TotalSeconds -lt 8 -and @($items).Count -eq 0){ Start-Sleep -Milliseconds 800; $items=@(& $menu) }
        }
        if(@($items).Count -eq 0){ return ('NOT FOLLOWED: the icon "{0}" was found (behind the small arrow: {1}) but neither two right-clicks nor the menu key opened a menu of YUMRAM' -f $name,[bool]$behind) }
        $exit=$items | Where-Object { [string]$_.Current.Name -ceq 'Exit YUMRAM' } | Select-Object -First 1
        if($null -eq $exit){ return ('FAIL: the menu opened by {0} has no entry that reads exactly "Exit YUMRAM"; it reads: {1}' -f $how,((@($items | ForEach-Object { '"'+([string]$_.Current.Name)+'"' }) -join ', '))) }
        try{ & $click $exit $false }catch{}
        $sw=[Diagnostics.Stopwatch]::StartNew(); $left=@(Get-Process -Id $Pids -ErrorAction SilentlyContinue).Count
        while($sw.Elapsed.TotalSeconds -lt 40 -and $left -gt 0){ Start-Sleep 1; $left=@(Get-Process -Id $Pids -ErrorAction SilentlyContinue).Count }
        return ('{0}: icon "{1}" (behind the small arrow: {2}), menu opened by {3}, "Exit YUMRAM" pressed: YUMRAM processes left after {4:N0} s: {5}' -f $(if($left -eq 0){'PASS'}else{'FAIL'}),$name,[bool]$behind,$how,$sw.Elapsed.TotalSeconds,$left)
    }catch{ return ('NOT FOLLOWED: the try failed: '+(Clean ([string]$_.Exception.Message))) }
}
function Faulty-Row([int]$i,[int[]]$Pids,[datetime]$T0){
    try{
        $win=Get-YumWin $Pids; if($null -eq $win){ Say ('S{0}: FAULTY ROW: no YUMRAM window found' -f $i); Note ("faulty S$i") 'NOT RUN: no YUMRAM window found'; return }
        $p1=Press-Id $win 'Security'; Start-Sleep 6; $s1=[int]((Get-Date)-$T0).TotalSeconds; $a=Get-ClamLast $Pids
        Say ('S{0}: FAULTY ROW 1: Security button {1}; {2} s after the start the last words are "{3}"' -f $i,$p1,$s1,$a)
        $p2=Press-Id (Get-YumWin $Pids) 'Reload'; Start-Sleep 5; $s2=[int]((Get-Date)-$T0).TotalSeconds; $b=Get-ClamLast $Pids
        Say ('S{0}: FAULTY ROW 2: "Check again" {1}; {2} s after the start the last words are "{3}"' -f $i,$p2,$s2,$b)
        $wait=185-((Get-Date)-$T0).TotalSeconds; if($wait -gt 0){ Start-Sleep -Seconds ([int][math]::Ceiling($wait)) }
        $p3=Press-Id (Get-YumWin $Pids) 'Reload'; Start-Sleep 5; $s3=[int]((Get-Date)-$T0).TotalSeconds; $c=Get-ClamLast $Pids
        $g=[bool](@(Get-LogSince $logf $T0) | Where-Object { $_ -match 'Ransomware guard on' })
        Say ('S{0}: FAULTY ROW 3: "Check again" {1}; {2} s after the start the last words are "{3}"; the guard''s own line in the log by now: {4}' -f $i,$p3,$s3,$c,$g)
        $x=Exit-ByTray $Pids
        Say ('S{0}: FAULTY ROW 4: Exit YUMRAM: {1}' -f $i,$x)
        Note ("faulty S$i") ('page opened at {0} s: "{1}" | after "Check again" ({2}) at {3} s: "{4}" | after "Check again" ({5}) at {6} s: "{7}" | guard line in the log by then: {8} | Exit YUMRAM: {9}' -f $s1,$a,$p2,$s2,$b,$p3,$s3,$c,$g,$x)
    }catch{ Say ('S{0}: FAULTY ROW failed: {1}' -f $i,(Clean ([string]$_.Exception.Message))); Note ("faulty S$i") ('NOT RUN: '+(Clean ([string]$_.Exception.Message))) }
}

# ---- the setup
if($Kind -eq 'new'){
    if(-not $Setup -or -not (Test-Path -LiteralPath $Setup)){ throw 'no setup given for -Kind new' }
    $setupFile=$Setup; $h=(Get-FileHash -LiteralPath $setupFile -Algorithm SHA256).Hash.ToLowerInvariant(); $src='built in this run (not published)'; $v='the logging build'
} else {
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"
    $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ('release {0}: {1}' -f $Tag,($o -join ' ')) }
    $rel=($o -join "`n") | ConvertFrom-Json; $want=''; foreach($a in @($rel.assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $want=$Matches[1] } }
    if(-not $want){ throw "$Tag has no published SHA-256 for $n" }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ('download: '+($o -join ' ')) }
    $setupFile=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $setupFile -Algorithm SHA256).Hash.ToLowerInvariant()
    if($h -ne $want){ throw "downloaded $n ($h) is not the published file ($want)" }
    $src='published (equals the release digest)'
}
$os=(Get-CimInstance Win32_OperatingSystem)
Say ('Machine: {0} build {1}, {2} processors; {3}; setup SHA-256 {4}, {5}; {6} starts asked, a first start in an empty folder every {7}' -f $os.Caption,$os.BuildNumber,[Environment]::ProcessorCount,$v,$h,$src,$Starts,$FreshEvery)
try{ $mp=Get-MpComputerStatus -ErrorAction Stop; Say ('Defender real-time protection on: {0}; definitions {1}' -f $mp.RealTimeProtectionEnabled,$mp.AntivirusSignatureVersion) }catch{ Say ('Defender state not read: '+$_.Exception.Message) }

$dir=Join-Path $env:LOCALAPPDATA 'QaStartHunt\YUMRAM'
$cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityShareAsked=$true;CommunityShareResults=$false;StartMonitoringAutomatically=$false;CloseToBackground=$false}
function Install-Fresh{
    if(Test-Path -LiteralPath $dir){ $gone=$false; for($k=0;$k -lt 10 -and -not $gone;$k++){ try{ Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop; $gone=$true }catch{ Start-Sleep 3 } }; if(-not $gone){ return $false } }
    $p=Start-Process -FilePath $setupFile -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
    if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }
    [IO.File]::WriteAllText((Join-Path $dir 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false)); return $true
}
$logf=Join-Path $dir 'YUMRAM.log'

# ---- 28 Dec (CEO D-229): THE PUBLIC TEXT FOLLOWED WORD FOR WORD, as a person would, in a good start.
#  A  three minutes after the start: open the Security page, press "Check again", read the small text's last words.
#  B  the page opened in the first seconds, left, come back three minutes after the start: read, press "Check again", read.
#  C  while an update of the threat list runs the text shows its progress; when it has finished, read again.
#  D  "Exit YUMRAM" in the menu of the icon next to the clock closes YUMRAM completely (tried; said plainly if the icon is not found).
if($Walk){
    $dot=[string][char]0x2022; $script:t0=Get-Date; $script:WalkBad=0
    function Last-Words([string]$t){ $i=$t.LastIndexOf($dot); if($i -lt 0){ return '(no dot in the text)' }; return $t.Substring($i+1).Trim() }
    function Get-Status([int[]]$Pids){ try{ $w=Get-YumWin $Pids; if($null -eq $w){ return $null }; $e=Find-Id $w 'ClamStatus'; if($null -eq $e){ return $null }; $off='?'; try{ $off=[string]$e.Current.IsOffscreen }catch{}; return [pscustomobject]@{Text=(Wide ([string]$e.Current.Name));Rect=(Get-Rect $e);Off=$off} }catch{ return $null } }
    function Show-Status($s){ if($null -eq $s){ return 'the text was not found' }; return ('"{0}"; begins with YUMRAM virus scanner: {1}; LAST WORDS "{2}"; {3}; off screen: {4}' -f $s.Text,$s.Text.StartsWith('YUMRAM virus scanner'),(Last-Words $s.Text),$s.Rect,$s.Off) }
    function Walk-Say([string]$Step,[string]$Text){ Say ('WALK {0}: {1}' -f $Step,$Text); if($Step -in 'A4','B2','B5','B7','C2.1','C3','E2','E3','D3','D5','END','ERROR','A','B','D'){ Note ('walk '+$Step) $Text } }   # GitHub shows ten notices of a step: the ten that matter
    function Walk-Row([string]$Step,[bool]$Ok,[string]$Text){ if(-not $Ok){ $script:WalkBad++ }; Walk-Say $Step ('{0}: {1}' -f $(if($Ok){'PASS'}else{'FAIL'}),$Text) }
    function Start-Yum{ $script:t0=Get-Date; Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null }
    function Yum-Pids{ return @(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }) }
    function Guard-InLog{ return [bool](@(Get-LogSince $logf $script:t0) | Where-Object { $_ -match 'Ransomware guard on' }) }
    function Stop-Yum{ foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }; Start-Sleep 3 }
    function Wait-Since([int]$Seconds){ $left=$Seconds-((Get-Date)-$script:t0).TotalSeconds; if($left -gt 0){ Start-Sleep -Seconds ([int][math]::Ceiling($left)) } }
    function Button-Text($Win,[string]$Id){ $b=Find-Id $Win $Id; if($null -eq $b){ return ('no button named '+$Id) }; $n='?'; try{ $n=([string]$b.Current.Name).Trim() }catch{}; return ('reads "{0}"; {1}' -f $n,(Get-Rect $b)) }
    $good='^ransomware guard on \(.+\)$'
    try{
        [void](Install-Fresh)
        # ---- A
        Start-Yum; Wait-Since 180; $p=Yum-Pids; $w=Get-YumWin $p
        if($null -eq $w){ Walk-Row 'A' $false 'no YUMRAM window three minutes after the start' } else {
            Walk-Say 'A1' ('three minutes after the start: the window {0}; Security button {1}' -f (Get-Rect $w),(Press-Id $w 'Security')); Start-Sleep 4
            Walk-Say 'A2' ('the button: {0}; before it is pressed the text is {1}' -f (Button-Text $w 'Reload'),(Show-Status (Get-Status $p)))
            Walk-Say 'A3' ('that button {0}' -f (Press-Id $w 'Reload')); Start-Sleep 5
            $s=Get-Status $p; $inLog=Guard-InLog
            Walk-Row 'A4' ($null -ne $s -and $s.Text.StartsWith('YUMRAM virus scanner') -and (Last-Words $s.Text) -match $good -and $inLog) ('5 s after the button: {0}; the guard really runs by its log line: {1}' -f (Show-Status $s),$inLog)
        }
        Stop-Yum
        # ---- B
        Start-Yum; Wait-Since 9; $p=Yum-Pids; $w=Get-YumWin $p
        while($null -eq $w -and ((Get-Date)-$script:t0).TotalSeconds -lt 60){ Start-Sleep 1; $p=Yum-Pids; $w=Get-YumWin $p }
        if($null -eq $w){ Walk-Say 'B' 'NOT RUN: no YUMRAM window within 60 seconds of the second start on this machine' } else {
            Walk-Say 'B1' ('{0:N0} s after the start: Security button {1}' -f ((Get-Date)-$script:t0).TotalSeconds,(Press-Id $w 'Security')); Start-Sleep 4
            Walk-Say 'B2' ('{0:N0} s after the start the text is {1}' -f ((Get-Date)-$script:t0).TotalSeconds,(Show-Status (Get-Status $p)))
            Walk-Say 'B3' ('Overview button {0}' -f (Press-Id $w 'NavOverview'))
            Wait-Since 180; $w=Get-YumWin $p
            Walk-Say 'B4' ('three minutes after the start: Security button {0}' -f (Press-Id $w 'Security')); Start-Sleep 4
            $old=Get-Status $p; $inLog=Guard-InLog
            Walk-Say 'B5' ('back on the page, nothing pressed: {0}; the guard really runs by its log line: {1}' -f (Show-Status $old),$inLog)
            Walk-Say 'B6' ('the button {0}' -f (Press-Id $w 'Reload')); Start-Sleep 5
            $s=Get-Status $p
            Walk-Row 'B7' ($null -ne $s -and (Last-Words $s.Text) -match $good -and $inLog) ('5 s after the button: {0}' -f (Show-Status $s))
            # ---- C
            Walk-Say 'C1' ('the button for the threat list: {0}; pressed: {1}' -f (Button-Text $w 'ClamUpdate'),(Press-Id $w 'ClamUpdate'))
            $seen=@{}; $sw=[Diagnostics.Stopwatch]::StartNew(); $back=$false; $shown=0
            while($sw.Elapsed.TotalSeconds -lt 600){
                Start-Sleep -Milliseconds 700; $s=Get-Status $p; if($null -eq $s){ continue }
                if($s.Text.StartsWith('YUMRAM virus scanner')){ if($seen.Count -gt 0 -or $sw.Elapsed.TotalSeconds -gt 20){ $back=$true; break } }
                elseif(-not $seen.ContainsKey($s.Text)){ $seen[$s.Text]=1; if($shown -lt 4){ $shown++; Walk-Say ('C2.'+$shown) ('{0:N0} s after the press the text shows: "{1}"; names the guard: {2}' -f $sw.Elapsed.TotalSeconds,$s.Text,($s.Text -match 'ransomware guard')) } }
            }
            $s=Get-Status $p
            Walk-Row 'C3' ($back -and $seen.Count -gt 0 -and $null -ne $s -and (Last-Words $s.Text) -match $good) ('other texts seen meanwhile: {0}; the usual text was back after {1:N0} s: {2}; now: {3}' -f $seen.Count,$sw.Elapsed.TotalSeconds,$back,(Show-Status $s))
            # ---- E: the text while a scan runs, and after it was stopped
            Walk-Say 'E1' ('the scan button: {0}; pressed: {1}' -f (Button-Text $w 'ClamQuick'),(Press-Id $w 'ClamQuick'))
            $sw=[Diagnostics.Stopwatch]::StartNew(); $prog=$null
            while($sw.Elapsed.TotalSeconds -lt 60 -and $null -eq $prog){ Start-Sleep -Milliseconds 700; $s=Get-Status $p; if($null -ne $s -and -not $s.Text.StartsWith('YUMRAM virus scanner')){ $prog=$s } }
            Walk-Say 'E2' $(if($null -eq $prog){ 'no progress text within 60 s of the press' }else{ ('{0:N0} s after the press the text shows: "{1}"; names the guard: {2}' -f $sw.Elapsed.TotalSeconds,$prog.Text,($prog.Text -match 'ransomware guard')) })
            Start-Sleep 5; $stop=Press-Id $w 'ClamStop'; $sw=[Diagnostics.Stopwatch]::StartNew(); $back=$false
            while($sw.Elapsed.TotalSeconds -lt 180 -and -not $back){ Start-Sleep 1; $s=Get-Status $p; if($null -ne $s -and $s.Text.StartsWith('YUMRAM virus scanner')){ $back=$true } }
            $s=Get-Status $p
            Walk-Row 'E3' ($null -ne $prog -and $back -and $null -ne $s -and (Last-Words $s.Text) -match $good) ('the Stop button {0}; the usual text was back after {1:N0} s: {2}; now: {3}' -f $stop,$sw.Elapsed.TotalSeconds,$back,(Show-Status $s))
            # ---- D
            try{
                Add-Type -Namespace QaWalk -Name M -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y); [DllImport("user32.dll")] public static extern void mouse_event(uint f,int dx,int dy,uint d,System.IntPtr e);'
                $root=[Windows.Automation.AutomationElement]::RootElement
                $all={ @(foreach($e in $root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){ $e }) }
                $click={ param($El,[bool]$Right) $r=$El.Current.BoundingRectangle; $x=[int]($r.X+$r.Width/2); $y=[int]($r.Y+$r.Height/2); [void][QaWalk.M]::SetCursorPos($x,$y); Start-Sleep -Milliseconds 300; if($Right){ [QaWalk.M]::mouse_event(8,0,0,0,[IntPtr]::Zero); [QaWalk.M]::mouse_event(16,0,0,0,[IntPtr]::Zero) }else{ [QaWalk.M]::mouse_event(2,0,0,0,[IntPtr]::Zero); [QaWalk.M]::mouse_event(4,0,0,0,[IntPtr]::Zero) } }
                $icon={ foreach($e in (& $all)){ try{ if(($p -notcontains [int]$e.Current.ProcessId) -and [string]$e.Current.Name -match '^YUMRAM' -and [string]$e.Current.Name -notmatch '(?i)running window|pinned' -and [string]$e.Current.AutomationId -notmatch '(?i)^Appid' -and -not $e.Current.BoundingRectangle.IsEmpty -and $e.Current.ControlType -eq [Windows.Automation.ControlType]::Button){ return $e } }catch{} }; return $null }
                Walk-Say 'D1' ('Windows shell running (explorer): {0}' -f (@(Get-Process explorer -ErrorAction SilentlyContinue).Count -gt 0))
                $ic=& $icon; $behind=$false
                if($null -eq $ic){ foreach($e in (& $all)){ try{ if([string]$e.Current.Name -match '(?i)hidden icons|notification chevron'){ Walk-Say 'D2' ('the small arrow: "{0}"; {1}; clicked' -f ([string]$e.Current.Name),(Get-Rect $e)); & $click $e $false; $behind=$true; Start-Sleep 2; break } }catch{} }; $ic=& $icon }
                if($null -eq $ic){ Walk-Say 'D3' 'NOT FOLLOWED: no icon named YUMRAM was found next to the clock on this machine, so this step is from the code only' } else {
                    Walk-Say 'D3f' ('the icon next to the clock: "{0}"; {1}; behind the small arrow: {2}; right-clicked' -f (Wide ([string]$ic.Current.Name)),(Get-Rect $ic),$behind); & $click $ic $true; Start-Sleep 2
                    $items=@(foreach($e in (& $all)){ try{ if($e.Current.ControlType -eq [Windows.Automation.ControlType]::MenuItem -and ($p -contains [int]$e.Current.ProcessId)){ $e } }catch{} })
                    Walk-Say 'D4' ('the menu reads: {0}' -f ((@($items | ForEach-Object { '"'+([string]$_.Current.Name)+'"' }) -join ', ')))
                    $exit=$items | Where-Object { [string]$_.Current.Name -ceq 'Exit YUMRAM' } | Select-Object -First 1
                    if(@($items).Count -eq 0){ Walk-Say 'D5' 'NOT FOLLOWED: the right-click opened no menu of YUMRAM on this machine, so this step is from the code only' } elseif($null -eq $exit){ Walk-Row 'D5' $false 'the menu has no entry that reads exactly "Exit YUMRAM"' } else {
                        & $click $exit $false; $sw=[Diagnostics.Stopwatch]::StartNew(); $left=@(Yum-Pids).Count
                        while($sw.Elapsed.TotalSeconds -lt 40 -and $left -gt 0){ Start-Sleep 1; $left=@(Yum-Pids).Count }
                        Walk-Row 'D5' ($left -eq 0) ('"Exit YUMRAM" clicked: YUMRAM processes left after {0:N0} s: {1}' -f $sw.Elapsed.TotalSeconds,$left)
                    }
                }
            }catch{ Walk-Say 'D' ('NOT FOLLOWED: the try failed: {0}' -f (Clean ([string]$_.Exception.Message))) }
        }
    }catch{ $script:WalkBad++; Walk-Say 'ERROR' (Clean ([string]$_.Exception.Message)) }
    finally{ Stop-Yum }
    Walk-Say 'END' ('rows failed: {0}; {1}; {2} build {3}' -f $script:WalkBad,$v,$os.Caption,$os.BuildNumber)
    if($script:WalkBad -gt 0){ exit 1 }; exit 0
}


$cTried=0; $cClean=0; $cSlow=0; $cSuspect=0; $cFresh=0; $cClosed=0; $cForced=0; $cErr=0; $noted=0; $all=[Diagnostics.Stopwatch]::StartNew()
for($i=1;$i -le $Starts;$i++){
    if($Minutes -gt 0 -and $all.Elapsed.TotalMinutes -ge $Minutes){ Say ('Time is up after {0:N0} minutes; {1} starts were asked for.' -f $all.Elapsed.TotalMinutes,$Starts); break }
    $fresh=$false
    try{
        if($i -eq 1 -or ($FreshEvery -gt 0 -and (($i-1) % $FreshEvery) -eq 0)){ if(Install-Fresh){ $fresh=$true; $cFresh++ } else { Say ('S{0}: the folder could not be emptied, so this is not a first start' -f $i) } }
        $cTried++; $t0=Get-Date
        Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
        if($PageEarly -eq $i){ Start-Sleep 9; $ep=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); $ew=Get-YumWin $ep; Say ('S{0}: PAGE early: Security button {1}' -f $i,$(if($null -ne $ew){ Press-Id $ew 'Security' }else{ 'no window yet' })); Start-Sleep 4; Read-Line $i $ep 'opened 9 s after the start, read at 13 s'; Start-Sleep 32 }
        elseif($ControlStart -eq $i){ Start-Sleep 8; foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }; Say ('S{0}: CONTROL: YUMRAM was ended by force 8 s into this start, on purpose' -f $i); Start-Sleep 37 } else { Start-Sleep 45 }
        $log=@(Get-LogSince $logf $t0); $m=Get-Marks $log; $ok=Test-Marks $m; $slow=$false
        if(-not $ok){ Start-Sleep 25; $log=@(Get-LogSince $logf $t0); $m=Get-Marks $log; $ok=Test-Marks $m; $slow=$ok }
        $procs=@(Get-YumProcs $dir); $pids=@($procs | ForEach-Object { [int]$_.ProcessId })
        $still=@($log | Where-Object { $_ -match 'Window: no answer|Window timer: STOPPED|Restarting YUMRAM' }).Count
        if($ok -and $still -eq 0 -and $pids.Count -gt 0){
            if($PageEarly -eq $i){ Read-Line $i $pids 'opened 9 s after the start, page left open, read after the marks'; Start-Sleep 60; Read-Line $i $pids 'opened 9 s after the start, page left open one more minute'; $bw=Get-YumWin $pids; if($null -ne $bw){ Say ('S{0}: PAGE early: Overview button {1}' -f $i,(Press-Id $bw 'NavOverview')); Start-Sleep 3; Say ('S{0}: PAGE early: Security button again {1}' -f $i,(Press-Id $bw 'Security')); Start-Sleep 6; Read-Line $i $pids 'opened 9 s after the start, after leaving the page and coming back'; $rb=Find-Id $bw 'Reload'; if($null -ne $rb){ $rn='?'; try{ $rn=([string]$rb.Current.Name).Trim() }catch{}; Say ('S{0}: PAGE early: the button named Reload on the page reads "{1}"; {2}' -f $i,$rn,(Get-Rect $rb)); Note ("page S$i") ('the button reads "{0}"; {1}' -f $rn,(Get-Rect $rb)) }; Say ('S{0}: PAGE early: that button {1}' -f $i,(Press-Id $bw 'Reload')); Start-Sleep 3; Read-Line $i $pids 'opened 9 s after the start, 3 s after pressing that button'; Start-Sleep 12; Read-Line $i $pids 'opened 9 s after the start, 15 s after pressing that button' } }
            elseif($i -le $PageLookFirst){ Look-Page $i $pids 'good start' }
            if($slow){ $cSlow++; Say ('S{0}: SLOW: the marks were there after 70 s, not after 45 s{1}' -f $i,$(if($fresh){' (first start)'}else{''})) }
            if($FaultyRow -and $i -eq 2){ $x=Exit-ByTray $pids; Say ('S2: CONTROL in a good start: Exit YUMRAM: '+$x); Note 'control' ('Exit YUMRAM in a good start: '+$x) }
            $cClean++
        } else {
            $cSuspect++
            $miss=@($m.Keys | Where-Object { -not [bool]$m[$_] }) -join ', '
            Say ('S{0}: SUSPECT{1}: marks missing after 70 s: {2}; lines about a window that stands still: {3}; YUMRAM processes: {4}' -f $i,$(if($fresh){' (first start)'}else{''}),$(if($miss){$miss}else{'none'}),$still,$pids.Count)
            # 1. both step files whole (fixed words from YUMRAM's code)
            $w1=Get-StepFile $dir 'window'; $k1=Get-StepFile $dir 'worker'
            Say ('S{0}: LOOK 1 step file window: {1}' -f $i,$w1); Say ('S{0}: LOOK 1 step file worker: {1}' -f $i,$k1)
            # 2. the end of this start's log
            foreach($x in @($log | Select-Object -Last 30)){ Say ('S{0}: LOOK 2 LOG {1}' -f $i,(Clean $x)) }
            # 3. processor time over ten seconds, threads, answer
            $a=Get-Cpu $pids; Start-Sleep 10; $b=Get-Cpu $pids
            foreach($id in $pids){ if($a.ContainsKey($id) -and $b.ContainsKey($id)){ Say ('S{0}: LOOK 3 process {1}: processor time {2:N1} s, in ten seconds +{3:N2} s; threads {4}; answers Windows: {5}; threads by state: {6}' -f $i,$b[$id].Name,$b[$id].Cpu,($b[$id].Cpu-$a[$id].Cpu),$b[$id].Threads,$b[$id].Responding,$b[$id].Waits) } else { Say ('S{0}: LOOK 3 a process was gone within the ten seconds' -f $i) } }
            # 4. the step files again: did anything move
            $w2=Get-StepFile $dir 'window'; $k2=Get-StepFile $dir 'worker'
            Say ('S{0}: LOOK 4 after ten more seconds: window file {1}; worker file {2}' -f $i,$(if($w2 -ceq $w1){'UNCHANGED'}else{'moved: '+$w2}),$(if($k2 -ceq $k1){'UNCHANGED'}else{'moved: '+$k2}))
            if($FaultyRow){ Faulty-Row $i $pids $t0 } else { Look-Page $i $pids 'SUSPECT start' }
            if($noted -lt 8){ $noted++; Note ("suspect S$i") ('marks missing: {0}; window file: {1}; worker file: {2}; after ten more seconds window {3}, worker {4}' -f $miss,$w1,$k1,$(if($w2 -ceq $w1){'unchanged'}else{'moved'}),$(if($k2 -ceq $k1){'unchanged'}else{'moved'})) }
            Copy-Item -LiteralPath $logf -Destination (Join-Path $Out ('YUMRAM-suspect-{0}.txt' -f $i)) -Force -ErrorAction SilentlyContinue
        }
        # closing it the way the window's X does
        $main=@(); if($pids.Count){ $main=@(Get-Process -Id $pids -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }) }
        foreach($x in $main){ [void]$x.CloseMainWindow() }
        $sw=[Diagnostics.Stopwatch]::StartNew(); $left=$pids.Count
        while($sw.Elapsed.TotalSeconds -lt 30 -and $left -gt 0){ Start-Sleep 1; $left=@(Get-Process -Id $pids -ErrorAction SilentlyContinue).Count }
        if($left -gt 0){ $cForced++; Say ('S{0}: asked to close ({1} window(s)): still running after 30 s ({2} process(es)); ended by force' -f $i,$main.Count,$left) } else { $cClosed++ }
        if(($i % 10) -eq 0){ Say ('S{0}: so far {1} starts, clean {2}, slow {3}, suspect {4}, closed by itself {5}, ended by force {6}; {7:N0} minutes' -f $i,$cTried,$cClean,$cSlow,$cSuspect,$cClosed,$cForced,$all.Elapsed.TotalMinutes) }
    } catch { $cErr++; Say ('S{0}: TEST ERROR: {1}' -f $i,(Clean ([string]$_.Exception.Message))) }
    finally{
        foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }
        Start-Sleep 3
    }
}
$count=('starts {0}, first starts in an empty folder {1}; clean {2} (slow among them {3}); SUSPECT {4}; closed by itself when asked {5}, ended by force {6}; test errors {7}; {8:N0} minutes; {9}; {10} build {11}' -f $cTried,$cFresh,$cClean,$cSlow,$cSuspect,$cClosed,$cForced,$cErr,$all.Elapsed.TotalMinutes,$v,$os.Caption,$os.BuildNumber)
Say ('COUNT: '+$count); Note 'count' $count
if($ControlStart -gt 0){ if($cSuspect -eq 1 -and $cErr -eq 0){ Say 'CONTROL PASS: the one start ended on purpose was counted as suspect, and no other.'; exit 0 }; Say ('CONTROL FAIL: {0} suspect start(s) counted, 1 expected' -f $cSuspect); exit 1 }
if($cSuspect -gt 0 -or $cErr -gt 0){ exit 1 }
exit 0
