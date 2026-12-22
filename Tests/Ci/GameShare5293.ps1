#requires -Version 5.1
# QA 22 Dec 2026, 17:25: since Q-082 a game that was never in front counts as "only open". The made-up game had no window, so the
# test failed on the fixed version. It now has a window that comes to the front (taken over from Engineering's copy, dce6fbf).
# QA 2026-12-22 (D-026, round one on the finished code and round two on the draft's exact files): ONE game noticed and
# shared by the real, installed YUMRAM - and NOTHING to the live results server. GitHub's Windows machine ONLY.
#   G1 YUMRAM installed and started like a user's (sharing already answered Yes, list 2). A made-up game (a small program
#      that only waits, in "C:\Program Files\Epic Games\QaRacer\") runs 100 s and closes. PASS =
#      - YUMRAM's log notices the game and its end; game-sessions.json holds it (>= 1 minute, shareable);
#      - the local stand-in received exactly one send, YUMRAM logged "shared game results";
#      - the send is accepted by the results server's own check (validate() in Server\community-worker.js);
#      - the send has no path, user name or PC name in it.
# Why nothing can reach the live server: CommunityEndpoint (config.json) points at https://localhost:8443, a stand-in in
# this script with a certificate trusted only on this throwaway machine; and the hosts file sends the live server's
# name to 0.0.0.0 for the whole run (put back at the end). Any "could not reach" line is reported.
# -Files <folder>: the draft's YUMRAM-<v>.zip, YUMRAM-Setup-<v>.exe and SHA256SUMS.txt, checked and used instead of a build.
#   G2 (-MemoryCareOn, 22 Dec): the same with memory care switched on (StartMonitoringAutomatically). Run 51027673904 showed G1
#      noticing no game on a new install, where memory care is off by default (Q-019). G1 stays as it is so that fault shows;
#      G2 shows whether the game is noticed and shared once memory care is on.
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out,[string]$Files='',[int]$GameSeconds=100,[switch]$MemoryCareOn,[switch]$NoticeUnseen)
$script:GId=$(if($MemoryCareOn){'G2'}else{'G1'})+$(if($NoticeUnseen){'-NOTICE'}else{''})
# G1-NOTICE / G2-NOTICE (-NoticeUnseen, 22 Dec, Q-019): sharing was answered Yes earlier, but no game was ever sent and nobody has seen
# the notice before the first game. The game must be noticed and saved, and NOTHING may be sent (nobody presses OK here).
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
$Repo=(Resolve-Path -LiteralPath $Repo).Path
if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }
New-Item -ItemType Directory -Path $Out | Out-Null
$script:Results=New-Object System.Collections.Generic.List[object]
$script:LogFile=Join-Path $Out 'game-share-5293.txt'
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath $script:LogFile -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail){ $script:Results.Add([pscustomobject]@{Id=$Id;Pass=$Pass;Detail=$Detail}); Say ('{0} {1}: {2}' -f $(if($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
# Q-021 (22 Dec): a start whose window timer stops seconds in still shows a running process. Heartbeat (Engineering, no app
# change): "Ransomware guard on" in YUMRAM.log within 60 s of "YUMRAM <version> starting." - written by the window timer
# 20 s after it begins (guard on by default; one YUMRAM guarding). It proves the timer lived ~20 s, not later.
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
}function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
Say ('Machine: {0}; image: {1}' -f [Environment]::OSVersion.VersionString,[string]$env:ImageOS)

$live='yumram-results.bmjsoftware.workers.dev'; $port=8443; $endpoint="https://localhost:$port"
$hostsPath=Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'; $hostsBefore=[IO.File]::ReadAllBytes($hostsPath)
$gameDir=Join-Path $env:ProgramFiles 'Epic Games\QaRacer'; $listener=$null; $cert=$null; $gameProc=$null; $dir=Join-Path $Out 'i-G1'
try{
    # ---------------------------------------------------------------- guard 1: the live server's name goes nowhere
    $e=[Text.Encoding]::GetEncoding(28591); $t=$e.GetString($hostsBefore); $sep=$(if($t.Length -and -not $t.EndsWith("`n")){"`r`n"}else{''})
    [IO.File]::WriteAllBytes($hostsPath,$e.GetBytes($t+$sep+"0.0.0.0 $live`r`n")); try{ Clear-DnsClientCache }catch{}
    $res=''; try{ $res=@([Net.Dns]::GetHostAddresses($live) | ForEach-Object { $_.IPAddressToString }) -join ',' }catch{ $res='not resolved' }
    Say ('guard: hosts sends {0} to 0.0.0.0 (it resolves to: {1})' -f $live,$res)
    if($res -notmatch '^(0\.0\.0\.0|not resolved)$'){ throw ('the hosts guard does not hold ({0}); stopping before anything starts' -f $res) }

    # ---------------------------------------------------------------- the candidate
    $v=([IO.File]::ReadAllText((Join-Path $Repo 'VERSION'))).Trim(); $cd=Join-Path $Out 'cand'; New-Item -ItemType Directory -Path $cd | Out-Null
    if($Files){
        $fd=(Resolve-Path -LiteralPath $Files).Path; $sums=@(Get-Content -LiteralPath (Join-Path $fd 'SHA256SUMS.txt') | ForEach-Object { $_.Trim() })
        foreach($n in @("YUMRAM-$v.zip","YUMRAM-Setup-$v.exe")){ Copy-Item -LiteralPath (Join-Path $fd $n) -Destination (Join-Path $cd $n) -Force; $h=(Get-FileHash -LiteralPath (Join-Path $cd $n) -Algorithm SHA256).Hash.ToLowerInvariant(); if($sums -notcontains "$h  $n"){ throw ('Candidate (given): {0} ({1}) is not the file in its SHA256SUMS.txt' -f $n,$h) }; Say ('Candidate (given) {0}: {1}, matches its SHA256SUMS.txt' -f $n,$h) }
    } else {
        $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Repo 'Tools\Build-Release.ps1') -OutDir $cd }
        if($LASTEXITCODE){ throw ('Build failed: {0}' -f (($o | Select-Object -Last 5) -join ' | ')) }
        Say ('Candidate built here: setup {0}' -f (Get-FileHash -LiteralPath (Join-Path $cd "YUMRAM-Setup-$v.exe")).Hash.ToLowerInvariant())
    }

    # ---------------------------------------------------------------- the stand-in results server (localhost only)
    $cert=New-SelfSignedCertificate -DnsName 'localhost' -CertStoreLocation 'Cert:\LocalMachine\My' -NotAfter (Get-Date).AddDays(1) -FriendlyName 'QA stand-in 5293'
    $cer=Join-Path $Out 'standin.cer'; [void](Export-Certificate -Cert $cert -FilePath $cer); [void](Import-Certificate -FilePath $cer -CertStoreLocation 'Cert:\LocalMachine\Root')
    $app='{6f1c2a51-5293-4a5e-9d3c-0a1b2c3d4e5f}'
    foreach($ip in @("0.0.0.0:$port","[::]:$port")){ $o=Invoke-Native { netsh http add sslcert ipport=$ip certhash=$($cert.Thumbprint) appid=$app }; if($LASTEXITCODE){ throw ('netsh sslcert {0}: {1}' -f $ip,($o -join ' ')) } }
    $got=Join-Path $Out 'stand-in'; New-Item -ItemType Directory -Path $got | Out-Null
    # Round one (run 51023244022, 22 Dec): G1's selftest timed out on both images. My fault: every loop below started a NEW
    # BeginGetContext while the old one was still waiting, and a request completes the OLDEST one, whose handle nobody
    # watched anymore, so no request was ever answered. Now one pending wait at a time, and the job says when it listens.
    $listener=Start-Job -ArgumentList $port,$got -ScriptBlock { param($Port,$Got)
        $l=New-Object Net.HttpListener; $l.Prefixes.Add("https://localhost:$Port/"); $l.Start(); $n=0; $end=(Get-Date).AddMinutes(25)
        [IO.File]::WriteAllText((Join-Path $Got 'listening.txt'),(Get-Date -Format 'HH:mm:ss')); $a=$null
        while((Get-Date) -lt $end){
            if($null -eq $a){ $a=$l.BeginGetContext($null,$null) }
            if(-not $a.AsyncWaitHandle.WaitOne(1000)){ continue }
            $c=$l.EndGetContext($a); $a=$null; $n++
            $body=(New-Object IO.StreamReader($c.Request.InputStream,[Text.Encoding]::UTF8)).ReadToEnd()
            $path=$c.Request.Url.AbsolutePath
            [IO.File]::WriteAllText((Join-Path $Got ('{0:D2}-{1}.json' -f $n,($path.Trim('/') -replace '[^a-z]',''))),$body,(New-Object Text.UTF8Encoding $false))
            Add-Content -LiteralPath (Join-Path $Got 'requests.txt') -Value ('{0:HH:mm:ss} {1} {2} {3} bytes UA={4}' -f (Get-Date),$c.Request.HttpMethod,$path,[Text.Encoding]::UTF8.GetByteCount($body),$c.Request.UserAgent)
            $out=[Text.Encoding]::UTF8.GetBytes($(if($path -in '/submit','/selftest'){'{"ok":true}'}else{'{"ok":false}'})); $c.Response.ContentType='application/json'; $c.Response.OutputStream.Write($out,0,$out.Length); $c.Response.Close()
        }
        $l.Stop()
    }
    $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 60 -and -not (Test-Path -LiteralPath (Join-Path $got 'listening.txt')) -and $listener.State -eq 'Running'){ Start-Sleep 1 }
    if(-not (Test-Path -LiteralPath (Join-Path $got 'listening.txt'))){ throw ('the stand-in did not start listening in 60 s (job {0}: {1}); stopping, nothing else tried' -f $listener.State,((Receive-Job $listener -ErrorAction SilentlyContinue 2>&1 | ForEach-Object { [string]$_ }) -join ' | ')) }
    # The stand-in must answer over HTTPS with a trusted certificate, as YUMRAM's WebClient needs; otherwise stop here.
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $r=$null; $errs=@()
    foreach($try in 1..3){
        try{ $rq=[Net.HttpWebRequest]::Create("$endpoint/selftest"); $rq.Method='POST'; $rq.Timeout=15000; $rq.ContentType='application/json'; $bd=[Text.Encoding]::UTF8.GetBytes('{}'); $rq.ContentLength=$bd.Length; $st=$rq.GetRequestStream(); $st.Write($bd,0,$bd.Length); $st.Close()
            $rs=$rq.GetResponse(); $r=(New-Object IO.StreamReader($rs.GetResponseStream())).ReadToEnd(); $rs.Close(); break }
        catch{ $errs+=('try {0}: {1}' -f $try,$_.Exception.Message); Start-Sleep 2 }
    }
    if($null -eq $r){
        $tcp=@(Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | ForEach-Object { $_.LocalAddress }) -join ','
        throw ('the HTTPS stand-in does not work here ({0}; listening on {1}; job {2}: {3}); stopping, nothing else tried' -f ($errs -join ' / '),$(if($tcp){$tcp}else{'nothing'}),$listener.State,((Receive-Job $listener -Keep -ErrorAction SilentlyContinue 2>&1 | ForEach-Object { [string]$_ }) -join ' | '))
    }
    Say ('stand-in: {0} answers {1} with a certificate trusted on this machine only' -f $endpoint,$r)

    # ---------------------------------------------------------------- YUMRAM installed and started like a user's
    Say ('installing {0} (setup /S, 3 minutes at most)' -f $v)
    $p=Start-Process -FilePath (Join-Path $cd "YUMRAM-Setup-$v.exe") -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru
    if(-not $p.WaitForExit(180000)){ try{ Stop-Process -Id $p.Id -Force }catch{}; throw 'the installer did not finish in 3 minutes' }
    if($p.ExitCode -or -not (Test-Path (Join-Path $dir 'YUMRAM.exe'))){ throw ('setup exit {0}, YUMRAM.exe there {1}' -f $p.ExitCode,(Test-Path (Join-Path $dir 'YUMRAM.exe'))) }
    # A user who answered Yes to "Share my game results" with the current list (and whose older settings were already
    # moved over by 5.28.7 and 5.28.9, so those one-time steps leave the answer alone). Nothing else is set.
    $cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityEndpoint=$endpoint;CommunityEndpoint5287=$true;CommunityOneSwitch5289=$true;CommunityShareResults=$true;CommunityShareAsked=$true;CommunityGamesListVersion=2}
    if(-not $NoticeUnseen){ $cfg['CommunityFirstSendNotice']=$true }   # Q-019: the notice before the first game was seen; older versions ignore it
    if($MemoryCareOn){ $cfg['StartMonitoringAutomatically']=$true }
    [IO.File]::WriteAllText((Join-Path $dir 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))
    $tYum=Get-Date; Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
    $run=$false; $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 90 -and -not $run){ $run=[bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" }); Start-Sleep 1 }
    if(-not $run){ throw 'YUMRAM did not start' }
    Start-Sleep 30
    $win=@(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -match 'YUMRAM' } | ForEach-Object { '"{0}"' -f $_.MainWindowTitle })
    Say ('YUMRAM running; windows: {0}' -f ($win -join ', '))

    # ---------------------------------------------------------------- the made-up game: a program that only waits
    New-Item -ItemType Directory -Path $gameDir -Force | Out-Null; $gameExe=Join-Path $gameDir 'QaRacer.exe'
    Add-Type -OutputAssembly $gameExe -OutputType WindowsApplication -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Windows.Forms;
public static class QaRacer {
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [STAThread] public static void Main(string[] a){
        int s=90, n=0; if(a.Length>0) int.TryParse(a[0], out s);
        Form f=new Form(); f.Text="QaRacer"; f.Width=900; f.Height=600; f.StartPosition=FormStartPosition.CenterScreen;
        Timer t=new Timer(); t.Interval=1000; t.Tick+=delegate { n++; if(n%5==1){ f.Activate(); SetForegroundWindow(f.Handle); } if(n>=s) f.Close(); }; t.Start();
        Application.Run(f);
    }
}
'@
    Add-Type -Namespace Qa -Name Front -MemberDefinition '[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);'
    $tg=Get-Date; $gameProc=Start-Process -FilePath $gameExe -ArgumentList "$GameSeconds" -PassThru
    Say ('game started: {0} (PID {1}) for {2} s' -f $gameExe,$gameProc.Id,$GameSeconds)
    for($q=0;$q -lt ($GameSeconds+30) -and -not $gameProc.HasExited;$q+=10){ [void]$gameProc.WaitForExit(10000); $fp=[uint32]0; [void][Qa.Front]::GetWindowThreadProcessId([Qa.Front]::GetForegroundWindow(),[ref]$fp); Say ('in front: {0}' -f $(try{ (Get-Process -Id $fp -ErrorAction Stop).ProcessName }catch{ 'nothing' })) }
    Say 'game ended'

    # ---------------------------------------------------------------- wait for YUMRAM to notice the end and send
    $logf=Join-Path $dir 'YUMRAM.log'; $sent=$false; $sw=[Diagnostics.Stopwatch]::StartNew()
    while($sw.Elapsed.TotalSeconds -lt $(if($NoticeUnseen){150}else{240}) -and -not $sent){ Start-Sleep 5; $sent=@(Get-ChildItem -LiteralPath $got -Filter '*-submit.json' -ErrorAction SilentlyContinue).Count -gt 0 }
    Start-Sleep 20   # a second send, if any, would show now
    $log=@(); if(Test-Path $logf){ $log=@(Read-LogShared $logf | Where-Object { $_ -match '^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)' -and [datetime]$Matches[1] -ge $tg.AddMinutes(-1) }) }
    $det=@($log | Where-Object { $_ -match 'Game detected:.*QaRacer' }); $closed=@($log | Where-Object { $_ -match 'Game closed' })
    $shared=@($log | Where-Object { $_ -match 'Community: shared game results' }); $reach=@($log | Where-Object { $_ -match '(?i)could not reach|refused it|did not confirm' })
    $sessions=@(); $sp=Join-Path $dir 'game-sessions.json'; if(Test-Path $sp){ try{ $sessions=@(Get-Content -LiteralPath $sp -Raw | ConvertFrom-Json) }catch{} }
    $mine=@($sessions | Where-Object { [string]$_.Name -match 'QaRacer' -or [string]$_.Title -match 'QaRacer' })
    $subs=@(Get-ChildItem -LiteralPath $got -Filter '*-submit.json' -ErrorAction SilentlyContinue)
    $body=$(if($subs.Count){ [IO.File]::ReadAllText($subs[0].FullName) }else{ '' })
    $inBody=$false; $leak=@()
    if($body){
        try{ $pj=$body | ConvertFrom-Json; $inBody=[bool](@($pj.Games) | Where-Object { [string]$_.Game -match 'QaRacer' }) }catch{}
        foreach($w in @($env:USERNAME,$env:COMPUTERNAME,'C:\\','Program Files','Epic Games\\',$dir)){ if($w -and $body.IndexOf($w,[StringComparison]::OrdinalIgnoreCase) -ge 0){ $leak+=$w } }
        [IO.File]::WriteAllText((Join-Path $Out 'sent-body.json'),$body,(New-Object Text.UTF8Encoding $false))
    }
    # the results server's own check, from this commit's Server\community-worker.js
    $verdict='not checked'
    if($body){
        $w=[IO.File]::ReadAllText((Join-Path $Repo 'Server\community-worker.js')); [IO.File]::WriteAllText((Join-Path $Out 'worker.mjs'),$w+"`nexport { validate };`n",(New-Object Text.UTF8Encoding $false))
        [IO.File]::WriteAllText((Join-Path $Out 'check.mjs'),"import { readFileSync } from 'node:fs'; import { validate } from './worker.mjs'; const b=readFileSync(process.argv[2],'utf8'); const n=Buffer.byteLength(b); let e; try{ e = n>16384 ? 'too large' : validate(JSON.parse(b)); }catch(x){ e='not json: '+x.message; } console.log(e ? 'REFUSED: '+e : 'ACCEPTED ('+n+' bytes)');",(New-Object Text.UTF8Encoding $false))
        $verdict=(Invoke-Native { node (Join-Path $Out 'check.mjs') (Join-Path $Out 'sent-body.json') }) -join ' '
    }
    $beat=Test-WindowBeat $logf $tYum; Say ('window timer alive after the start (Q-021): {0}' -f $beat)
    $req=@(); if(Test-Path (Join-Path $got 'requests.txt')){ $req=@(Get-Content -LiteralPath (Join-Path $got 'requests.txt')) }
    if($NoticeUnseen){
        $seen=@($log | Where-Object { $_ -match 'Sharing notice shown \(before the first game' }).Count
        Result $script:GId ($det.Count -gt 0 -and $closed.Count -gt 0 -and $mine.Count -ge 1 -and $subs.Count -eq 0 -and $shared.Count -eq 0) ('nobody has seen the notice: noticed {0}; sessions saved {1}; sends {2} (must be 0); "shared" lines {3} (must be 0); notice lines in the log {4} (information); stand-in requests: {5}' -f ($det.Count -gt 0),$mine.Count,$subs.Count,$shared.Count,$seen,($req -join ' / '))
    } else {
    Result $script:GId ($det.Count -gt 0 -and $closed.Count -gt 0 -and $mine.Count -ge 1 -and [double]$mine[-1].Minutes -ge 1 -and $subs.Count -eq 1 -and $inBody -and $shared.Count -eq 1 -and $verdict -like 'ACCEPTED*' -and $leak.Count -eq 0 -and $reach.Count -eq 0) ('noticed {0} ({1}); closed {2}; sessions saved {3} (minutes {4}, Local {5}); sends to the stand-in {6}, game in it {7}; "shared game results" lines {8}; server check {9}; path/user/PC words in the send {10}; "could not reach/refused" lines {11}; window timer alive {13}; stand-in requests: {12}' -f ($det.Count -gt 0),(($det | Select-Object -First 1) -join ''),($closed.Count -gt 0),$mine.Count,$(if($mine.Count){[string]$mine[-1].Minutes}else{'-'}),$(if($mine.Count){[string]$mine[-1].Local}else{'-'}),$subs.Count,$inBody,$shared.Count,$verdict,$(if($leak.Count){$leak -join ','}else{'none'}),$reach.Count,($req -join ' / '),$beat)
    }
}catch{ Result $script:GId $false $_.Exception.Message }finally{
    try{ Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$dir*" -or [string]$_.ExecutablePath -like "$dir*" } | ForEach-Object { try{ Stop-Process -Id $_.ProcessId -Force }catch{} } }catch{}
    if($gameProc -and -not $gameProc.HasExited){ try{ $gameProc.Kill() }catch{} }
    if($listener){ Stop-Job $listener -ErrorAction SilentlyContinue; Remove-Job $listener -Force -ErrorAction SilentlyContinue }
    foreach($ip in @("0.0.0.0:$port","[::]:$port")){ [void](Invoke-Native { netsh http delete sslcert ipport=$ip }) }
    if($cert){ foreach($st in 'Cert:\LocalMachine\My','Cert:\LocalMachine\Root'){ Get-ChildItem $st | Where-Object { $_.Thumbprint -eq $cert.Thumbprint } | Remove-Item -Force -ErrorAction SilentlyContinue } }
    try{ [IO.File]::WriteAllBytes($hostsPath,$hostsBefore); Clear-DnsClientCache }catch{ Say ('could not put the hosts file back: {0}' -f $_.Exception.Message) }
    if(Test-Path $gameDir){ Remove-Item -LiteralPath $gameDir -Recurse -Force -ErrorAction SilentlyContinue }; $ep=Split-Path $gameDir; if((Test-Path $ep) -and -not (Get-ChildItem -LiteralPath $ep -Force)){ Remove-Item -LiteralPath $ep -Force -ErrorAction SilentlyContinue }
    if(Test-Path (Join-Path $dir 'YUMRAM.log')){ Copy-Item -LiteralPath (Join-Path $dir 'YUMRAM.log') -Destination (Join-Path $Out 'YUMRAM.log') -Force }
}
$fail=@($script:Results | Where-Object { -not $_.Pass })
Say ('SUMMARY: {0} checks, {1} failed: {2}' -f $script:Results.Count,$fail.Count,(($fail | ForEach-Object Id) -join ', '))
$script:Results | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Out 'game-share-5293.json') -Encoding UTF8
if($env:GITHUB_STEP_SUMMARY){ Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding UTF8 -Value (@('### One game noticed and shared (stand-in server only)','','```')+@(Get-Content -LiteralPath $script:LogFile)+@('```')) }
exit $fail.Count
