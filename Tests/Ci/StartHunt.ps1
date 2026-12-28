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
    [string]$What='the logging build',
    # 28 Dec: which log lines a good start must have. base = the three every version writes (starting, hotkey, guard);
    # steps = base plus the two start-step lines; all = steps plus the "Start check" line (the logging build). A build
    # judged by lines it does not write would count every start as suspect (my fault in runs 52253774512 and 52255205435).
    [ValidateSet('all','steps','base')][string]$Marks='all',
    [string]$Label='',
    [int]$Starts=150,
    [int]$FreshEvery=25,
    [int]$Minutes=165,
    [int]$ControlStart=0   # the test of this test: YUMRAM is ended by force 8 s into that start, so its marks MUST be missing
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
    if($Kind -eq 'new' -and $Marks -ne 'base'){
        if($Marks -eq 'all'){ $m['start check']=[bool]($Log | Where-Object { $_ -match 'Start check: ' }) }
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

# ---- the setup
if($Kind -eq 'new'){
    if(-not $Setup -or -not (Test-Path -LiteralPath $Setup)){ throw 'no setup given for -Kind new' }
    $setupFile=$Setup; $h=(Get-FileHash -LiteralPath $setupFile -Algorithm SHA256).Hash.ToLowerInvariant(); $src='built in this run (not published)'; $v=$What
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
$cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityShareAsked=$true;CommunityShareResults=$false;StartMonitoringAutomatically=$false;ViewMode='Detailed';CloseToBackground=$false}
function Install-Fresh{
    if(Test-Path -LiteralPath $dir){ $gone=$false; for($k=0;$k -lt 10 -and -not $gone;$k++){ try{ Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop; $gone=$true }catch{ Start-Sleep 3 } }; if(-not $gone){ return $false } }
    $p=Start-Process -FilePath $setupFile -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }
    if($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}' -f $p.ExitCode) }
    [IO.File]::WriteAllText((Join-Path $dir 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false)); return $true
}
$logf=Join-Path $dir 'YUMRAM.log'

$tip=@{}; $cTried=0; $cClean=0; $cSlow=0; $cSuspect=0; $cFresh=0; $cClosed=0; $cForced=0; $cErr=0; $noted=0; $all=[Diagnostics.Stopwatch]::StartNew()
for($i=1;$i -le $Starts;$i++){
    if($Minutes -gt 0 -and $all.Elapsed.TotalMinutes -ge $Minutes){ Say ('Time is up after {0:N0} minutes; {1} starts were asked for.' -f $all.Elapsed.TotalMinutes,$Starts); break }
    $fresh=$false
    try{
        if($i -eq 1 -or ($FreshEvery -gt 0 -and (($i-1) % $FreshEvery) -eq 0)){ if(Install-Fresh){ $fresh=$true; $cFresh++ } else { Say ('S{0}: the folder could not be emptied, so this is not a first start' -f $i) } }
        $cTried++; $t0=Get-Date
        Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
        if($ControlStart -eq $i){ Start-Sleep 8; foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }; Say ('S{0}: CONTROL: YUMRAM was ended by force 8 s into this start, on purpose' -f $i); Start-Sleep 37 } else { Start-Sleep 45 }
        $log=@(Get-LogSince $logf $t0); $m=Get-Marks $log; $ok=Test-Marks $m; $slow=$false
        if(-not $ok){ Start-Sleep 25; $log=@(Get-LogSince $logf $t0); $m=Get-Marks $log; $ok=Test-Marks $m; $slow=$ok }
        foreach($x in $log){ if($x -match 'Tooltip time before the limit: (-?\d+) ms'){ $tip[$Matches[1]]=1+[int]$tip[$Matches[1]] } }
        $procs=@(Get-YumProcs $dir); $pids=@($procs | ForEach-Object { [int]$_.ProcessId })
        $still=@($log | Where-Object { $_ -match 'Window: no answer|Window timer: STOPPED|Restarting YUMRAM' }).Count
        if($ok -and $still -eq 0 -and $pids.Count -gt 0){
            if($slow){ $cSlow++; Say ('S{0}: SLOW: the marks were there after 70 s, not after 45 s{1}' -f $i,$(if($fresh){' (first start)'}else{''})) }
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
$net='not read'; try{ $net=[string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction Stop).Release }catch{}
$tipText=(@($tip.Keys | Sort-Object | ForEach-Object { '{0} ms x{1}' -f $_,$tip[$_] }) -join ', '); if(-not $tipText){ $tipText='no such line in the log' }
Say ('TOOLTIP TIME before the limit, as YUMRAM logged it: {0}; .NET Framework release number {1}' -f $tipText,$net); Note 'tooltip time' ('{0}; .NET Framework release number {1}' -f $tipText,$net)
$count=('starts {0}, first starts in an empty folder {1}; clean {2} (slow among them {3}); SUSPECT {4}; closed by itself when asked {5}, ended by force {6}; test errors {7}; {8:N0} minutes; {9}; {10} build {11}' -f $cTried,$cFresh,$cClean,$cSlow,$cSuspect,$cClosed,$cForced,$cErr,$all.Elapsed.TotalMinutes,$v,$os.Caption,$os.BuildNumber)
Say ('COUNT: '+$count); Note 'count' $count
if($ControlStart -gt 0){ if($cSuspect -eq 1 -and $cErr -eq 0){ Say 'CONTROL PASS: the one start ended on purpose was counted as suspect, and no other.'; exit 0 }; Say ('CONTROL FAIL: {0} suspect start(s) counted, 1 expected' -f $cSuspect); exit 1 }
if($cSuspect -gt 0 -or $cErr -gt 0){ exit 1 }
exit 0
