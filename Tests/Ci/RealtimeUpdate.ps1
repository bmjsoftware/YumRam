#requires -Version 5.1
# QA 2026-12-22 (CEO decision (i), Q-011): what a user's PC with Microsoft Defender's real-time protection does with
# YUMRAM. The user saw "the zip ran about a minute, then it was removed": an on-demand scan alone doesn't show that.
# GitHub's machine ONLY. Protection only goes UP here (real-time, behavior monitoring, cloud, no exclusions); nothing
# is excluded or switched off, and nothing found is restored.
# Steps:
#   RT0 Defender's state after turning protection up; the definitions are updated.
#   RT1 Control: the harmless test file from eicar.org, saved to disk, must be caught by real-time protection by itself.
#   RT2 The 5.29.3 candidate: installed with its setup, YUMRAM started and kept running for -Minutes, then started a
#       second time. PASS = no Defender detection for any YUMRAM file and YUMRAM ran the whole time.
#   RT3 5.29.1, RT4 5.29.2 and RT5 5.29.0 (the PUBLISHED installers, checked against the release's SHA-256): the same run, reported by date, never a lasting
#       pass line (Microsoft's verdict on them can change).
# -Account Standard (CEO 2026-12-22): RTA makes a normal local account (not an administrator) and checks it can NOT read
#   the runner's own Temp folder; then every install, start and second start runs AS THAT ACCOUNT, with its own profile,
#   Temp and %LOCALAPPDATA%\Programs install, as most users have it. Reason: with YUMRAM running as the runner's
#   administrator, YUMRAM's real-time file check reads the runner's Temp, Defender quarantines GitHub's own provjobd.exe
#   (run 51017860747) and the machine stops reporting. No Defender exclusion. Its rows are their own line: they never
#   stand in for a start with administrator rights (that stays on the not-tested list), and a failed RTA says nothing.
#   The account's password is random, made here, kept only in memory and never written or printed.
# -Account UserLike (CEO 22 Dec: the MAIN row of the deciding test, closest to a user): (a) every setup is copied to
#   Downloads with the internet mark a browser writes (Zone.Identifier, ZoneId=3, the release download address); (b) the
#   setup runs without /D, so it installs where a double-click does (%LOCALAPPDATA%\Programs\YUMRAM); (c) YUMRAM is then
#   started with administrator rights, as after Yes to Windows' question. Different from a user's PC, so on the "Not
#   tested" list: the setup itself also runs with administrator rights here (a user's runs without), and Windows' question
#   is never shown (GitHub's runner never asks).
# Every row writes three PHASE lines as they happen: setup, first minute, -Minutes. A lost machine leaves the later ones out.
# -Only RT2 (deciding test, 22 Dec): only the given file (RT2) is judged. The published 5.29.1/5.29.2/5.29.0 (RT3-RT5) are
#   neither fetched nor run, so no extra downloads count on GitHub and each job judges one file. The 5.29.0 comparison
#   then runs as its own job: -Repo a v5.29.0 checkout, -Files the published files.
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out,[int]$Minutes=10,[string]$Files='',[ValidateSet('Admin','Standard','UserLike')][string]$Account='Admin',[ValidateSet('','RT2')][string]$Only='',[ValidateSet('Inside','Over')][string]$Way='Inside')
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
$Repo=(Resolve-Path -LiteralPath $Repo).Path
if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }
New-Item -ItemType Directory -Path $Out | Out-Null
$script:Rows=New-Object System.Collections.Generic.List[object]
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath (Join-Path $Out 'realtime-update.txt') -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail,[switch]$Dated){ $script:Rows.Add([pscustomobject]@{Id=$Id;Pass=$Pass;Dated=[bool]$Dated;Detail=$Detail}); Say ('{0} {1}: {2}' -f $(if($Dated){'DATED'}elseif($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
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
Say ('Machine: {0}; image: {1}; YUMRAM runs as: {2}' -f [Environment]::OSVersion.VersionString,[string]$env:ImageOS,$(switch($Account){'Standard'{'a normal account (not an administrator)'}'UserLike'{'like a user: downloaded setup with the internet mark, default folder, then started with administrator rights'}default{'the runner''s administrator account'}}))

# ---- builds first (before protection goes up), so the build itself is not what is being judged
function Invoke-Build([string]$Src,[string]$Dir){ $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Src 'Tools\Build-Release.ps1') -OutDir $Dir }; if($LASTEXITCODE){ throw ('Build failed in {0}: {1}' -f $Src,(($o | Select-Object -Last 5) -join ' | ')) }; $v=([IO.File]::ReadAllText((Join-Path $Src 'VERSION'))).Trim(); return [pscustomobject]@{Version=$v;Setup=(Join-Path $Dir "YUMRAM-Setup-$v.exe");Zip=(Join-Path $Dir "YUMRAM-$v.zip")} }
$builds=[ordered]@{}
# D-026: -Files <folder> = the draft's exact YUMRAM-<v>.zip, YUMRAM-Setup-<v>.exe and SHA256SUMS.txt; checked against that
# SHA256SUMS.txt and used as the candidate instead of a build (the run stops on any difference).
if($Files){
    $v=([IO.File]::ReadAllText((Join-Path $Repo 'VERSION'))).Trim(); $fd=(Resolve-Path -LiteralPath $Files).Path; $d=Join-Path $Out 'b-new'; New-Item -ItemType Directory -Path $d -Force | Out-Null
    $sums=@(Get-Content -LiteralPath (Join-Path $fd 'SHA256SUMS.txt') | ForEach-Object { $_.Trim() })
    foreach($n in @("YUMRAM-$v.zip","YUMRAM-Setup-$v.exe")){ Copy-Item -LiteralPath (Join-Path $fd $n) -Destination (Join-Path $d $n) -Force; $h=(Get-FileHash -LiteralPath (Join-Path $d $n) -Algorithm SHA256).Hash.ToLowerInvariant(); if($sums -notcontains "$h  $n"){ throw ('Candidate (given): {0} ({1}) is not the file in its SHA256SUMS.txt' -f $n,$h) } }
    $builds['RT2']=[pscustomobject]@{Version=$v;Setup=(Join-Path $d "YUMRAM-Setup-$v.exe");Zip=(Join-Path $d "YUMRAM-$v.zip");From='candidate, the given files, match their SHA256SUMS.txt'}
} else { $b=Invoke-Build $Repo (Join-Path $Out 'b-new'); $b | Add-Member -NotePropertyName From -NotePropertyValue 'candidate, built here'; $builds['RT2']=$b }
# Run #2 (2026-12-22): a tag build on windows-2022 was NOT byte-equal to the published file. The dated reference runs
# must use what users download. To keep the public download counts honest: build from the tag, compare with the
# release's own SHA-256 (API asset digest, no download); only if different, download the published setup and check it.
function Get-Published([string]$Tag){
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"
    $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ('release {0}: {1}' -f $Tag,($o -join ' ')) }
    $r=($o -join "`n") | ConvertFrom-Json; $want=''; foreach($a in @($r.assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $want=$Matches[1] } }
    if(-not $want -or $r.draft){ throw ('{0}: no published SHA-256 for {1}' -f $Tag,$n) }
    $wt=Join-Path $Out ('src-'+$Tag); $o=Invoke-Native { git -C $Repo worktree add --detach $wt $Tag }
    if(-not $LASTEXITCODE){
        try{ $b=Invoke-Build $wt (Join-Path $Out ('b-'+$v)); if((Get-FileHash -LiteralPath $b.Setup -Algorithm SHA256).Hash.ToLowerInvariant() -eq $want){ [void](Invoke-Native { git -C $Repo worktree remove --force $wt }); return [pscustomobject]@{Version=$v;Setup=$b.Setup;Zip='';From='published: the tag build here equals the release SHA-256, nothing downloaded'} } }catch{}
        [void](Invoke-Native { git -C $Repo worktree remove --force $wt })
    }
    $d=Join-Path $Out ('pub-'+$v)
    $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ('download {0}: {1}' -f $Tag,($o -join ' ')) }
    $s=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $s -Algorithm SHA256).Hash.ToLowerInvariant(); if($h -ne $want){ throw ('{0}: downloaded {1} ({2}) is not the published file ({3})' -f $Tag,$n,$h,$want) }
    return [pscustomobject]@{Version=$v;Setup=$s;Zip='';From='published: downloaded (the tag build here differs), equals the release SHA-256'}
}
if($Only -eq 'RT2'){ Say 'Only RT2: the published 5.29.1, 5.29.2 and 5.29.0 are not fetched or run in this job.' }
else{ $builds['RT5']=Get-Published 'v5.29.0' }
# D-052: YUMRAM.exe's own checksum, read inside the zip and before protection goes up, so the reading can't change what Defender does later.
Add-Type -AssemblyName System.IO.Compression.FileSystem
function Get-ZipExeSum([string]$Zip){ $z=[IO.Compression.ZipFile]::OpenRead($Zip); try{ $e=$z.GetEntry('YUMRAM.exe'); if(-not $e){ return 'not in the zip' }; $m=$e.Open(); $sha=[Security.Cryptography.SHA256]::Create(); try{ return ((@($sha.ComputeHash($m)) | ForEach-Object { $_.ToString('x2') }) -join '') }finally{ $m.Dispose(); $sha.Dispose() } }finally{ $z.Dispose() } }
foreach($k in $builds.Keys){ $b=$builds[$k]; if($b.Zip){ $sum=$(try{ Get-ZipExeSum $b.Zip }catch{ 'not readable: '+$_.Exception.Message }); Say ('{0}: {1} YUMRAM.exe in the zip of the same build: SHA-256 {2}' -f $k,$b.Version,$sum) } }
foreach($k in $builds.Keys){ $b=$builds[$k]; Say ('{0}: {1} setup SHA-256 {2} ({3})' -f $k,$b.Version,(Get-FileHash -LiteralPath $b.Setup).Hash.ToLowerInvariant(),$b.From) }
# ---- RT0: protection up, as on a user's PC
$was=Get-MpPreference
foreach($x in @($was.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }
foreach($x in @($was.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
foreach($x in @($was.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }
Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -DisableArchiveScanning $false -DisableBlockAtFirstSeen $false -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples -PUAProtection Enabled
$mp=Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
$u=Invoke-Native { & $mp -SignatureUpdate }; if($LASTEXITCODE){ $u=Invoke-Native { & $mp -SignatureUpdate -MMPC } }
Start-Sleep -Seconds 10
# Run 51033030676 (22 Dec, test fault 10): RT0 read 'real-time False' 13 s in, in the same second as Defender's event 5000
# (protection on). Wait up to a minute for the three to read True; how long it took is logged.
$w0=Get-Date; do{ $s=Get-MpComputerStatus; if([bool]$s.RealTimeProtectionEnabled -and [bool]$s.BehaviorMonitorEnabled -and [bool]$s.OnAccessProtectionEnabled){ break }; Start-Sleep -Seconds 3 }while(((Get-Date)-$w0).TotalSeconds -lt 60)
Say ('RT0: protection read after {0:N0} s more' -f ((Get-Date)-$w0).TotalSeconds)
$s=Get-MpComputerStatus; $p=Get-MpPreference; $left=@(@($p.ExclusionPath)+@($p.ExclusionExtension)+@($p.ExclusionProcess) | Where-Object { $_ })
$maps=Invoke-Native { & $mp -ValidateMapsConnection }; $cloud=($LASTEXITCODE -eq 0)
$rt0=([bool]$s.RealTimeProtectionEnabled -and [bool]$s.BehaviorMonitorEnabled -and [bool]$s.OnAccessProtectionEnabled -and $left.Count -eq 0 -and $cloud -and ((Get-Date)-$s.AntivirusSignatureLastUpdated).TotalHours -le 48)
Result 'RT0' $rt0 ('real-time {0}, behavior {1}, on-access {2}, IOAV {3}, cloud reachable {4}, exclusions left {5}, definitions {6} ({7})' -f $s.RealTimeProtectionEnabled,$s.BehaviorMonitorEnabled,$s.OnAccessProtectionEnabled,$s.IoavProtectionEnabled,$cloud,$left.Count,$s.AntivirusSignatureVersion,$s.AntivirusSignatureLastUpdated)
if(-not $rt0){ Say 'Protection could not be brought to a user PC''s level here, so this run says nothing. Stopping.'; exit 1 }

function Get-Detections([datetime]$Since){ return @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $Since.AddSeconds(-2) }) }
# D-052: Defender's definitions can change while the test runs, so they are read again at each start. This asks Defender only and opens no file.
function Say-Definitions([string]$Id,[string]$When){ try{ $q=Get-MpComputerStatus -ErrorAction Stop; Say ('{0}: DEFINITIONS {1}: {2} ({3}); real-time {4}' -f $Id,$When,$q.AntivirusSignatureVersion,$q.AntivirusSignatureLastUpdated,$q.RealTimeProtectionEnabled) }catch{ Say ('{0}: DEFINITIONS {1}: not readable: {2}' -f $Id,$When,$_.Exception.Message) } }
function Get-Sum([string]$File){ try{ return (Get-FileHash -LiteralPath $File -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{ return ('not readable: '+$_.Exception.Message) } }
function Get-ThreatName($d){ try{ return [string](Get-MpThreat -ThreatID $d.ThreatID -ErrorAction Stop).ThreatName }catch{ return ('ThreatID '+$d.ThreatID) } }

# ---- RT1: does real-time protection act here at all?
$t0=Get-Date; $ctl=Join-Path $Out 'control'; New-Item -ItemType Directory -Path $ctl | Out-Null
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
# Round one (run 51023243714, 22 Dec): RT1 failed on both images and the log could not say why: a download error was
# swallowed here (on windows-2025 the file was not on disk) and Get-MpThreatDetection can lag behind Defender's own event
# log. Now: the download result is logged, and a failed download is "no result" (no local copy is made: D-025, nothing
# encoded); after 20 s without a hit the file is opened once (an on-access read); Defender's event log (1116/1117) counts
# as well as Get-MpThreatDetection; 120 s in all.
$eicarFile=Join-Path $ctl 'eicar.com'; $how=''; $dlFailed=$false
try{ $wr=Invoke-WebRequest -Uri 'https://secure.eicar.org/eicar.com' -OutFile $eicarFile -UseBasicParsing -PassThru -TimeoutSec 30; $how=('downloaded from eicar.org (HTTP {0})' -f [int]$wr.StatusCode) }catch{ $dlFailed=$true; $how=('download failed ({0})' -f $_.Exception.Message) }
Say ('RT1: test file {0}; on disk now {1}' -f $how,(Test-Path -LiteralPath $eicarFile))
# A download that Defender itself blocked is a catch, not a failure: the event log decides below. Only a download that failed
# with nothing reported by Defender is "no result".
function Get-EicarEvents([datetime]$Since){ return @(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';Id=1116,1117;StartTime=$Since.AddSeconds(-2)} -ErrorAction SilentlyContinue | Where-Object { $_.Message -match '(?i)eicar' }) }
$sw=[Diagnostics.Stopwatch]::StartNew(); $hit=@(); $ev=@(); $read=$false
while($sw.Elapsed.TotalSeconds -lt 120 -and -not ($hit.Count -or $ev.Count)){
    Start-Sleep 2
    $hit=@(Get-Detections $t0 | Where-Object { ($_.Resources -join ';') -match 'eicar' }); $ev=@(Get-EicarEvents $t0)
    if(-not $read -and $sw.Elapsed.TotalSeconds -ge 20 -and -not ($hit.Count -or $ev.Count)){ $read=$true; try{ [void][IO.File]::ReadAllBytes($eicarFile); Say 'RT1: no report after 20 s; the file was opened once (on-access read)' }catch{ Say ('RT1: opening the file was refused ({0})' -f $_.Exception.Message) } }
}
$gone=-not (Test-Path -LiteralPath $eicarFile); $caught=($hit.Count -gt 0 -or $ev.Count -gt 0)
$name=$(if($hit.Count){ Get-ThreatName $hit[0] }elseif($ev.Count){ ([regex]::Match($ev[0].Message,'(?i)Virus:DOS/EICAR[^\s]*')).Value }else{'-'})
# Run #2: the test file was caught but still on disk after 60 s on windows-2022. Caught is what counts here.
Result 'RT1' $caught ('test file caught by real-time protection {0} ({1}; in Defender''s list {2}, in its event log {3}) after {4:N0} s; opened once {5}; removed from disk {6} (information)' -f $caught,$name,($hit.Count -gt 0),($ev.Count -gt 0),$sw.Elapsed.TotalSeconds,$read,$gone)
if(-not $caught){ if($dlFailed -and $gone){ Say 'The test file could not be downloaded and Defender reported nothing: no result, the runs below would prove nothing. Stopping.' }else{ Say 'Real-time protection did not act on the test file, so the runs below would prove nothing. Stopping.' }; exit 1 }

# ---- RTA (only with -Account Standard): a normal account that can't see the runner's own files
$script:Cred=$null; $script:UserHome=''; $script:Share=''; $script:UserName=''
function Start-NoShell([string]$File,[string[]]$ArgList,[string]$Work){
    # Run 51033030676 (22 Dec, test fault 9): in the UserLike row Start-Process (the Windows shell) never came back for the
    # setup with the internet mark - most likely Windows' 'Open File - Security Warning' question, which nobody can answer
    # on GitHub's machine. Started directly instead: the mark stays on the file for Defender; the question itself (and
    # SmartScreen) is on the not-tested list.
    $si=New-Object System.Diagnostics.ProcessStartInfo; $si.FileName=$File; $si.WorkingDirectory=$Work; $si.UseShellExecute=$false
    if($ArgList -and $ArgList.Count){ $si.Arguments=($ArgList -join ' ') }
    return [System.Diagnostics.Process]::Start($si)
}
function Start-As([string]$File,[string[]]$ArgList,[string]$Work){
    if($Account -eq 'UserLike'){ return Start-NoShell $File $ArgList $Work }
    # As the normal account when -Account Standard, else as the runner (as before). Returns the process.
    $a=@{FilePath=$File;WorkingDirectory=$Work;PassThru=$true}; if($ArgList -and $ArgList.Count){ $a.ArgumentList=$ArgList }
    if($script:Cred){ $a.Credential=$script:Cred; $a.LoadUserProfile=$true }
    $p=Start-Process @a
    # Run 51027674106 (22 Dec): with -Credential the exit code came back empty ("installer finished, exit "), which made the
    # pass rule fail for a fine install. Opening the process handle right away keeps the exit code readable afterwards.
    try{ [void]$p.Handle }catch{ Say ('note: no handle for process {0} ({1}); its exit code may be unknown' -f $p.Id,$_.Exception.Message) }
    return $p
}
if($Account -eq 'Standard'){
    $script:UserName='yumqa'+(Get-Random -Minimum 1000 -Maximum 9999)
    $rng=New-Object Security.Cryptography.RNGCryptoServiceProvider; $bytes=New-Object byte[] 24; $rng.GetBytes($bytes); $rng.Dispose()
    $sec=New-Object Security.SecureString; foreach($b in $bytes){ $sec.AppendChar([char](35+($b % 90))) }; foreach($c in [char[]]'Aa1!'){ $sec.AppendChar($c) }; $sec.MakeReadOnly(); $bytes=$null
    New-LocalUser -Name $script:UserName -Password $sec -PasswordNeverExpires -AccountNeverExpires -UserMayNotChangePassword | Out-Null
    try{ Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $script:UserName -ErrorAction Stop }catch{}   # Users (normally automatic)
    $script:Cred=New-Object Management.Automation.PSCredential (".\"+$script:UserName),$sec
    # A folder both accounts can use: the setup files are copied here (the runner's work folder is not the user's to read).
    $script:Share=Join-Path $env:SystemDrive ('yumqa-share-'+[guid]::NewGuid().ToString('N').Substring(0,8)); New-Item -ItemType Directory -Path $script:Share | Out-Null
    [void](Invoke-Native { icacls.exe $script:Share /grant ('{0}:(OI)(CI)M' -f $script:UserName) })
    $adminTemp=(Get-Item -LiteralPath $env:TEMP).FullName
    [IO.File]::WriteAllText((Join-Path $script:Share 'pre.ps1'),@'
param([string]$AdminTemp,[string]$OutFile)
$id=[Security.Principal.WindowsIdentity]::GetCurrent()
$r=[ordered]@{Admin=([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator);Home=$env:USERPROFILE;Temp=$env:TEMP;LocalAppData=$env:LOCALAPPDATA}
try{ [void](Get-ChildItem -LiteralPath $AdminTemp -Force -ErrorAction Stop); $r.ReadsAdminTemp=$true }catch{ $r.ReadsAdminTemp=$false }
$r | ConvertTo-Json | Set-Content -LiteralPath $OutFile -Encoding UTF8
'@,(New-Object Text.UTF8Encoding $true))
    $pre=Join-Path $script:Share 'pre.json'; $ok=$false; $why=''
    try{
        $p=Start-As 'powershell.exe' @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f (Join-Path $script:Share 'pre.ps1')),'-AdminTemp',('"{0}"' -f $adminTemp),'-OutFile',('"{0}"' -f $pre)) $script:Share
        if(-not $p.WaitForExit(120000)){ $why='the check did not finish in 2 minutes' }
        elseif(-not (Test-Path -LiteralPath $pre)){ $why=('the check wrote nothing (exit {0})' -f $p.ExitCode) }
        else{
            $r=Get-Content -LiteralPath $pre -Raw | ConvertFrom-Json; $script:UserHome=[string]$r.Home
            $ok=(-not [bool]$r.Admin -and -not [bool]$r.ReadsAdminTemp -and $script:UserHome -and (Test-Path -LiteralPath $script:UserHome) -and ([string]$r.Temp -notlike "$adminTemp*"))
            $why=('administrator {0}; can read the runner''s Temp {1}; own profile {2}; own Temp {3}' -f [bool]$r.Admin,[bool]$r.ReadsAdminTemp,[bool]($script:UserHome -and (Test-Path -LiteralPath $script:UserHome)),([string]$r.Temp -notlike "$adminTemp*"))
        }
    }catch{ $why=$_.Exception.Message }
    Result 'RTA' $ok ('a normal account for YUMRAM: {0}' -f $why)
    if(-not $ok){ Say 'The normal account is not set up as on a user''s PC, so this run says nothing. Stopping.'; exit 1 }
}

function Get-WindowTitles{ return @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle } | ForEach-Object { '{0}: "{1}"' -f $_.ProcessName,$_.MainWindowTitle }) }
function Stop-In([string]$Dir){ Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$Dir*" -or [string]$_.ExecutablePath -like "$Dir*" } | ForEach-Object { try{ Stop-Process -Id $_.ProcessId -Force }catch{} } }
# ---- the two ways a person gets the new version over a used 5.29.0, with real-time protection on (QA, 24 Dec 2026, CEO D-065 point 7)
#   Inside: 5.29.0 installed and used for 2 minutes, closed, then its OWN update code gets the new version (a stand-in feed with a test key: the
#           files come from this machine, nothing is published), swaps the files and opens YUMRAM again.
#   Over:   5.29.0 installed and open, then the new setup runs over it (/S), closes it and opens the new version.
# Evidence only: a report by Windows Security is a FAIL on record and changes nothing in the build (D-025, D-052). No exclusion, nothing restored.
$old=$builds['RT5']; $new=$builds['RT2']; $t0=Get-Date; $seen=@{}
$dir=Join-Path $script:UserHome 'AppData\Local\Programs\YUMRAM'; $exe=Join-Path $dir 'YUMRAM.exe'; $logFile=Join-Path $dir 'YUMRAM.log'
function Watch-Defender{ foreach($d in @(Get-Detections $t0)){ $k=[string]$d.ThreatID+'|'+[string]$d.InitialDetectionTime; if(-not $seen.ContainsKey($k)){ $seen[$k]=$true; Say ('{0}: DEFENDER DETECTION {1} at {2:HH:mm:ss} on {3}' -f $Way,(Get-ThreatName $d),$d.InitialDetectionTime,((($d.Resources | Select-Object -First 3) -join ',') -replace [regex]::Escape($Out),'<out>')) } } }
function Test-Open{ return [bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" }) }
function Get-InstalledVersion{ try{ return ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim() }catch{ return 'not readable' } }
function Wait-For([scriptblock]$What,[int]$Seconds){ $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt $Seconds){ if(& $What){ return $true }; Start-Sleep 2; Watch-Defender }; return $false }
function Copy-ForAccount([string]$From){ $to=Join-Path $script:Share ([IO.Path]::GetFileName($From)); Copy-Item -LiteralPath $From -Destination $to -Force; if((Get-Sum $to) -ne (Get-Sum $From)){ throw ('the copy of {0} for the normal account differs' -f [IO.Path]::GetFileName($From)) }; return $to }
function Watch-Minutes([int]$Min,[string]$What){
    $end=(Get-Date).AddMinutes($Min); $n=0; $up=0
    while((Get-Date) -lt $end){ Start-Sleep 30; $n++; $o=Test-Open; if($o){ $up++ }; Watch-Defender; if(-not $o -or ($n % 4) -eq 0){ Say ('{0}: {1}, check {2}: YUMRAM open {3}; YUMRAM.exe there {4}; version {5}' -f $Way,$What,$n,$o,(Test-Path -LiteralPath $exe),(Get-InstalledVersion)) } }
    return [pscustomobject]@{Checks=$n;Up=$up}
}
# --- a used 5.29.0
$so=Copy-ForAccount $old.Setup
Say ('{0}: installing the published {1}' -f $Way,$old.Version)
$p=Start-As $so @('/S',"/D=$dir",'/NoLaunch') $script:Share; $done=$p.WaitForExit(180000); Watch-Defender
if(-not $done -or -not (Test-Path -LiteralPath $exe)){ Say ('NO RESULT: 5.29.0 is not installed (finished {0}, YUMRAM.exe there {1}), so there is nothing to update' -f $done,(Test-Path -LiteralPath $exe)); Result 'BASE' $false 'no used 5.29.0 (no result about the update)'; exit 1 }
[IO.File]::WriteAllText((Join-Path $dir 'config.json'),'{"Marker":"keep-me-5293","ElevationMode":"Never","UpdateCheckEnabled":false}')
Say-Definitions $Way 'at the first start of 5.29.0'; [void](Start-As $exe @() $dir)
$w=Watch-Minutes 2 '5.29.0'
Say ('PHASE {0} before: version {1}; open at {2} of {3} checks; YUMRAM.exe there {4}' -f $Way,(Get-InstalledVersion),$w.Up,$w.Checks,(Test-Path -LiteralPath $exe))
if($w.Up -ne $w.Checks -or (Get-InstalledVersion) -ne $old.Version){ Result 'BASE' $false 'the used 5.29.0 did not run (no result about the update)'; exit 1 }
$before=$seen.Count; $tUp=Get-Date; $said=''
Say-Definitions $Way 'right before the update'
if($Way -eq 'Inside'){
    Stop-In $dir; Start-Sleep 5
    $zip=Copy-ForAccount $new.Zip; $sums=Join-Path (Split-Path -Parent $new.Zip) 'SHA256SUMS.txt'; $sumsTo=Copy-ForAccount $sums
    $sig=Join-Path $script:Share 'sig'; New-Item -ItemType Directory -Path $sig -Force | Out-Null
    $kp=New-Object Security.Cryptography.CngKeyCreationParameters; $kp.ExportPolicy=[Security.Cryptography.CngExportPolicies]::AllowPlaintextExport
    $tk=[Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::ECDsaP256,[NullString]::Value,$kp); $pub=[Convert]::ToBase64String($tk.Export([Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob))
    $zn=[IO.Path]::GetFileName($zip); $sha=Get-Sum $zip; $man="YUMRAM update manifest v1`nversion: $($new.Version)`nfile: $zn`nsha256: $sha`n"
    $ec=New-Object Security.Cryptography.ECDsaCng($tk); $ec.HashAlgorithm=[Security.Cryptography.CngAlgorithm]::Sha256
    [IO.File]::WriteAllText((Join-Path $sig "YUMRAM-$($new.Version).manifest"),$man); [IO.File]::WriteAllText((Join-Path $sig "YUMRAM-$($new.Version).manifest.sig"),[Convert]::ToBase64String($ec.SignData([Text.Encoding]::UTF8.GetBytes($man)))); $ec.Dispose(); $tk.Dispose()
    $feed=Join-Path $script:Share 'latest.json'
    [IO.File]::WriteAllText($feed,(@{tag_name="v$($new.Version)";body='QA test';html_url="https://github.com/bmjsoftware/YumRam/releases/tag/v$($new.Version)";assets=@(@{name=$zn;browser_download_url=([uri]$zip).AbsoluteUri;digest="sha256:$sha"},@{name='SHA256SUMS.txt';browser_download_url=([uri]$sumsTo).AbsoluteUri})} | ConvertTo-Json -Depth 4))
    $drv=Join-Path $script:Share 'update.ps1'; $answer=Join-Path $script:Share 'update-answer.json'
    [IO.File]::WriteAllText($drv,@'
param([string]$Installed,[string]$Feed,[string]$SigDir,[string]$TestKey,[string]$Answer)
$ErrorActionPreference='Stop'
try{
    . (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$true
    $script:Yum.Config['UpdateFeedUrl']=([uri]$Feed).AbsoluteUri; $script:Yum.Config['UpdateSignatureBaseUrl']=([uri]$SigDir).AbsoluteUri; $script:Yum['TestUpdateSigningKeys']=@($TestKey)
    $i=Get-YumUpdateInfo; $r=Install-YumUpdate -Info $i; $o=@{Success=[bool]$r.Success;Message=[string]$r.Message;Latest=[string]$i.Latest}
}catch{ $o=@{Success=$false;Message=('error: '+$_.Exception.Message);Latest=''} }
$o | ConvertTo-Json | Set-Content -LiteralPath $Answer -Encoding UTF8
'@,(New-Object Text.UTF8Encoding $true))
    $p=Start-As 'powershell.exe' @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $drv),'-Installed',('"{0}"' -f $dir),'-Feed',('"{0}"' -f $feed),'-SigDir',('"{0}"' -f $sig),'-TestKey',$pub,'-Answer',('"{0}"' -f $answer)) $script:Share
    $done=$p.WaitForExit(240000); Watch-Defender
    $r=$null; if(Test-Path -LiteralPath $answer){ $r=Get-Content -LiteralPath $answer -Raw | ConvertFrom-Json }
    $said=$(if($r){ 'update started {0}: {1}' -f $r.Success,$r.Message }else{ 'the update code gave no answer (finished {0})' -f $done })
} else {
    $sn=Copy-ForAccount $new.Setup; $p=Start-As $sn @('/S',"/D=$dir") $script:Share; $done=$p.WaitForExit(240000); Watch-Defender
    $said=('setup finished {0}, exit {1}' -f $done,$(if($done){ $p.ExitCode }else{ 'none' }))
}
Say ('{0}: {1}' -f $Way,($said -replace [regex]::Escape($script:Share),'<share>'))
$is=Wait-For { (Get-InstalledVersion) -eq $new.Version } 180; $opened=$false; if($is){ $opened=Wait-For { Test-Open } 90 }
$unfinished=@('update-unfinished.txt','config-reset-notice.txt' | Where-Object { Test-Path -LiteralPath (Join-Path $dir $_) })
Say ('PHASE {0} update: version now {1}; opened by itself {2}; YUMRAM.exe there {3}; marks left {4}; Defender detections since the update began {5}' -f $Way,(Get-InstalledVersion),$opened,(Test-Path -LiteralPath $exe),$(if($unfinished.Count){ $unfinished -join ', ' }else{ 'none' }),($seen.Count-$before))
if(-not $opened -and (Test-Path -LiteralPath $exe)){ Say ('{0}: opened by the test instead' -f $Way); try{ [void](Start-As $exe @() $dir) }catch{ Say ('{0}: could not start: {1}' -f $Way,$_.Exception.Message) } }
$w=Watch-Minutes $Minutes 'after the update'
Say ('PHASE {0} {1} minutes: open at {2} of {3} checks; YUMRAM.exe there {4}; Defender detections since the update began {5}' -f $Way,$Minutes,$w.Up,$w.Checks,(Test-Path -LiteralPath $exe),($seen.Count-$before))
$kept=$false; try{ $kept=([IO.File]::ReadAllText((Join-Path $dir 'config.json')) -match 'keep-me-5293') }catch{}
Stop-In $dir; Start-Sleep 5; $second=$false
if(Test-Path -LiteralPath $exe){ Say-Definitions $Way 'at the second start'; try{ [void](Start-As $exe @() $dir); $second=Wait-For { Test-Open } 60; Start-Sleep 60; $second=($second -and (Test-Open)) }catch{ Say ('{0}: second start failed: {1}' -f $Way,$_.Exception.Message) }; Stop-In $dir; Say-Definitions $Way 'after the second start' }
if(Test-Path -LiteralPath $exe){ Say ('{0}: installed YUMRAM.exe SHA-256 {1}' -f $Way,(Get-Sum $exe)) }else{ Say ('{0}: the installed YUMRAM.exe is gone, no checksum' -f $Way) }
Start-Sleep 20; Watch-Defender
$det=@(Get-Detections $t0 | Where-Object { ($_.Resources -join ';') -match '(?i)YUMRAM|yumqa' })
foreach($f in @($det | ForEach-Object { $_.Resources } | ForEach-Object { if([string]$_ -match '^(?:container)?file:_(.+?)(?:->.*)?$'){ $Matches[1] } } | Sort-Object -Unique)){ Say ('{0}: DEFENDER NAMES {1}  SHA-256 {2}' -f $Way,($f -replace [regex]::Escape($Out),'<out>'),(Get-Sum $f)) }
$names=@($det | ForEach-Object { '{0} at {1:HH:mm:ss}' -f (Get-ThreatName $_),$_.InitialDetectionTime })
Result ('SECURITY-'+$Way) ($det.Count -eq 0) ('real-time protection on, ordinary account: Windows Security named {0} file(s) of YUMRAM: {1}' -f $det.Count,$(if($names.Count){ $names -join ' | ' }else{ 'nothing' }))
Result ('UPDATE-'+$Way) ($is -and $opened -and $kept -and $second -and $w.Up -eq $w.Checks -and (Test-Path -LiteralPath $exe)) ('new version in place {0}; opened by itself {1}; open at {2} of {3} checks; settings kept {4}; second start {5}; YUMRAM.exe there {6}' -f $is,$opened,$w.Up,$w.Checks,$kept,$second,(Test-Path -LiteralPath $exe))
if($script:Cred){ try{ Remove-LocalUser -Name $script:UserName -ErrorAction Stop }catch{ Say ('the normal account could not be removed: {0}' -f $_.Exception.Message) }; $script:Cred=$null }
$fail=@($script:Rows | Where-Object { -not $_.Pass }); Say ('SUMMARY: {0} checks, {1} failed: {2}' -f $script:Rows.Count,$fail.Count,(($fail | ForEach-Object Id) -join ', '))
exit $fail.Count
