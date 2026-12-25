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
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out,[int]$Minutes=10,[string]$Files='',[ValidateSet('Admin','Standard','UserLike')][string]$Account='Admin',[ValidateSet('','RT2')][string]$Only='')
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
$Repo=(Resolve-Path -LiteralPath $Repo).Path
if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }
New-Item -ItemType Directory -Path $Out | Out-Null
$script:Rows=New-Object System.Collections.Generic.List[object]
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath (Join-Path $Out 'realtime-run.txt') -Value $l }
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

# Samples are never sent from this machine: set first, read back, and go on only when Windows took it.
function Test-NeverSend($Value){ return ("$Value" -eq '2') }
try{ Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop }catch{ Say ('setting "never send samples": {0}' -f $_.Exception.Message) }
$consentNow=$null; try{ $consentNow=(Get-MpPreference -ErrorAction Stop).SubmitSamplesConsent }catch{}
Say ('Defender on this machine: sample sending reads "{0}" (2 = never send)' -f $consentNow)
if(-not (Test-NeverSend $consentNow)){ Say 'Not checked: Windows did not take "never send samples" on this machine, so no file of ours is handled here. Stopping.'; exit 1 }
Write-Host '::notice title=Defender on this machine::samples not sent; not equal to a home PC with Windows'' defaults'   # said with every result of this check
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
else{ $builds['RT3']=Get-Published 'v5.29.1'; $builds['RT4']=Get-Published 'v5.29.2'; $builds['RT5']=Get-Published 'v5.29.0' }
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
Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -DisableArchiveScanning $false -DisableBlockAtFirstSeen $false -MAPSReporting Advanced -SubmitSamplesConsent NeverSend -PUAProtection Enabled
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
# ---- RT2..RT5: install, run, watch. Every step says what it does (run #2 hung for over an hour without a word), the
# installer gets 3 minutes, and a new Defender detection is logged the moment it appears.
function Test-Run([string]$Id,$Build,[switch]$Dated){
    $dir=Join-Path $Out ("i-$Id"); $t0=Get-Date; $seen=@{}; $setup=$Build.Setup
    $setupArgs=@('/S',"/D=$dir",'/NoLaunch')
    if($script:Cred){
        # The normal account's own %LOCALAPPDATA%\Programs (where the setup installs by default, one folder per version here).
        $dir=Join-Path $script:UserHome ("AppData\Local\Programs\YUMRAM-$Id"); $setupArgs=@('/S',"/D=$dir",'/NoLaunch')
        $setup=Join-Path $script:Share ([IO.Path]::GetFileName($Build.Setup)); Copy-Item -LiteralPath $Build.Setup -Destination $setup -Force
        if((Get-FileHash -LiteralPath $setup).Hash -ne (Get-FileHash -LiteralPath $Build.Setup).Hash){ throw ('{0}: the setup copy for the normal account differs' -f $Id) }
    }
    if($Account -eq 'UserLike'){
        # (b) the setup's own default folder (no /D), as a double-click puts it: %LOCALAPPDATA%\Programs\YUMRAM. One version at
        # a time there, so an earlier row's copy is closed and removed first.
        $dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $setupArgs=@('/S','/NoLaunch')
        if(Test-Path -LiteralPath $dir){ Stop-In $dir; Start-Sleep 3; Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
        # (a) saved in Downloads with the internet mark a browser writes (zone 3 = Internet, the release download address).
        $dl=Join-Path $env:USERPROFILE 'Downloads'; New-Item -ItemType Directory -Path $dl -Force | Out-Null
        $setup=Join-Path $dl ([IO.Path]::GetFileName($Build.Setup)); Copy-Item -LiteralPath $Build.Setup -Destination $setup -Force
        if((Get-FileHash -LiteralPath $setup).Hash -ne (Get-FileHash -LiteralPath $Build.Setup).Hash){ throw ('{0}: the setup copy in Downloads differs' -f $Id) }
        $url=('https://github.com/bmjsoftware/YumRam/releases/download/v{0}/{1}' -f $Build.Version,[IO.Path]::GetFileName($Build.Setup))
        Set-Content -LiteralPath $setup -Stream 'Zone.Identifier' -Value @('[ZoneTransfer]','ZoneId=3','ReferrerUrl=https://github.com/bmjsoftware/YumRam/releases',"HostUrl=$url") -Encoding Ascii
        $zone=(Get-Content -LiteralPath $setup -Stream 'Zone.Identifier' -ErrorAction SilentlyContinue) -join ' '
        if($zone -notmatch 'ZoneId=3'){ throw ('{0}: the internet mark could not be put on the setup ({1})' -f $Id,$zone) }
        Say ('{0}: setup in Downloads with the internet mark: {1}' -f $Id,$zone)
        Say ('{0}: started directly, not through the Windows shell, so Windows'' question for a downloaded file is not shown (not tested)' -f $Id)
    }
    $watch={ foreach($d in @(Get-Detections $t0)){ $k=[string]$d.ThreatID+'|'+[string]$d.InitialDetectionTime; if(-not $seen.ContainsKey($k)){ $seen[$k]=$true; Say ('{0}: DEFENDER DETECTION {1} at {2:HH:mm:ss} on {3}' -f $Id,(Get-ThreatName $d),$d.InitialDetectionTime,((($d.Resources | Select-Object -First 3) -join ',') -replace [regex]::Escape($Out),'<out>')) } } }
    Say ('{0}: installing {1} (setup /S, 3 minutes at most)' -f $Id,$Build.Version)
    $p=Start-As $setup $setupArgs (Split-Path -Parent $setup)
    $done=$p.WaitForExit(180000); & $watch
    $code=$(if($done){ $p.ExitCode }else{ 'none' }); if($done -and $null -eq $code){ $code='unknown (not readable)' }
    if(-not $done){ Say ('{0}: the installer did not finish in 3 minutes; windows on screen: {1}' -f $Id,((Get-WindowTitles) -join ' | ')); try{ Stop-Process -Id $p.Id -Force }catch{} }
    else{ Say ('{0}: installer finished, exit {1}' -f $Id,$code) }
    $exe=Join-Path $dir 'YUMRAM.exe'; $alive=0; $checks=0; $started=$false
    # CEO 22 Dec: three phases, each on its own line the moment it is seen. A machine lost later leaves the later phases
    # unwritten: those go on the "Not tested" list, never into a pass.
    $yumDet={ @(Get-Detections $t0 | Where-Object { ($_.Resources -join ';') -match [regex]::Escape($dir) -or ($_.Resources -join ';') -match '(?i)YUMRAM' }).Count }
    Say ('PHASE {0} setup: {1} exit {2}; YUMRAM.exe there {3}; Defender detections on YUMRAM so far {4}' -f $Id,$Build.Version,$code,(Test-Path -LiteralPath $exe),(& $yumDet))
    if($Account -eq 'UserLike' -and (Test-Path -LiteralPath $exe)){ $z=(Get-Content -LiteralPath $exe -Stream 'Zone.Identifier' -ErrorAction SilentlyContinue) -join ' '; Say ('{0}: YUMRAM.exe carries the internet mark: {1}' -f $Id,$(if($z){$z}else{'no'})) }
    if(Test-Path -LiteralPath $dir){ [IO.File]::WriteAllText((Join-Path $dir 'config.json'),'{"ElevationMode":"Never","UpdateCheckEnabled":false}') }
    if(Test-Path -LiteralPath $exe){
        $tYum=Get-Date; $beat='not read (machine lost before the first minute)'
        Say-Definitions $Id 'at the first start'; try{ [void](Start-As $exe @() $dir); $started=$true; Say ('{0}: YUMRAM.exe started{1}; watching for {2} minutes' -f $Id,$(switch($Account){'Standard'{' as the normal account'}'UserLike'{' with administrator rights (as after Yes to the Windows question)'}default{''}}),$Minutes) }catch{ Say ('{0}: YUMRAM.exe could not start: {1}' -f $Id,$_.Exception.Message) }
        $end=(Get-Date).AddMinutes($Minutes)
        while((Get-Date) -lt $end){ Start-Sleep 30; $checks++; $up=[bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" }); if($up){ $alive++ }; & $watch
            if(($checks % 4) -eq 0 -or -not $up){ Say ('{0}: check {1}: YUMRAM running {2}; YUMRAM.exe there {3}' -f $Id,$checks,$up,(Test-Path -LiteralPath $exe)) }
            if($checks -eq 2){ $beat=Test-WindowBeat (Join-Path $dir 'YUMRAM.log') $tYum; Say ('WINDOW {0}: timer alive after the start (Q-021): {1}' -f $Id,$beat); Say ('PHASE {0} first minute: running at {1} of 2 checks; YUMRAM.exe there {2}; Defender detections on YUMRAM {3}' -f $Id,$alive,(Test-Path -LiteralPath $exe),(& $yumDet)) } }
        if($Minutes -ge 10 -and $started){ $w10=[Diagnostics.Stopwatch]::StartNew(); do{ $beat=Test-WindowBeat (Join-Path $dir 'YUMRAM.log') $tYum -TenMinutes; if($beat -like 'False (own heartbeat: first-minute line, but no 10-minute line)'){ Start-Sleep 10 }else{ break } }while($w10.Elapsed.TotalSeconds -lt 120);   # test fault 19 (22 Dec): YUMRAM counts its 10 minutes from its own watch
           Say ('WINDOW {0}: timer alive at the end, 10-minute heartbeat asked (Q-021): {1}' -f $Id,$beat) }
        Say ('PHASE {0} {1} minutes: running at {2} of {3} checks; YUMRAM.exe there {4}; Defender detections on YUMRAM {5}' -f $Id,$Minutes,$alive,$checks,(Test-Path -LiteralPath $exe),(& $yumDet))
        Stop-In $dir; Start-Sleep 5
        if(Test-Path -LiteralPath $exe){ Say-Definitions $Id 'at the second start'; Say ('{0}: second start, 60 s' -f $Id); try{ [void](Start-As $exe @() $dir); Start-Sleep 60 }catch{ Say ('{0}: second start failed: {1}' -f $Id,$_.Exception.Message) }; Stop-In $dir; Say-Definitions $Id 'after the second start' }
        # the installed file's checksum comes last: reading a file makes Defender look at it. A report that comes from this reading still counts below.
        if(Test-Path -LiteralPath $exe){ Say ('{0}: reading the installed YUMRAM.exe now' -f $Id); Say ('{0}: installed YUMRAM.exe SHA-256 {1}' -f $Id,(Get-Sum $exe)) }else{ Say ('{0}: the installed YUMRAM.exe is gone, no checksum' -f $Id) }
    } else { Say ('{0}: no YUMRAM.exe after the installer' -f $Id) }
    Start-Sleep 20; & $watch
    $det=@(Get-Detections $t0 | Where-Object { ($_.Resources -join ';') -match [regex]::Escape($dir) -or ($_.Resources -join ';') -match '(?i)YUMRAM' })
    $names=@($det | ForEach-Object { '{0} at {1:HH:mm:ss} on {2}' -f (Get-ThreatName $_),$_.InitialDetectionTime,((($_.Resources | Select-Object -First 2) -join ',') -replace [regex]::Escape($Out),'<out>') })
    $exeLeft=Test-Path -LiteralPath $exe
    foreach($f in @($det | ForEach-Object { $_.Resources } | ForEach-Object { if([string]$_ -match '^(?:container)?file:_(.+?)(?:->.*)?$'){ $Matches[1] } } | Sort-Object -Unique)){ Say ('{0}: DEFENDER NAMES {1}  SHA-256 {2}' -f $Id,($f -replace [regex]::Escape($Out),'<out>'),(Get-Sum $f)) }
    if($started){ Result ('W'+$Id.Substring(2)) ([string]$beat -like 'True*') ('{0}: window timer alive after the start (Q-021, information next to {1}; judged apart from Defender): {2}' -f $Build.Version,$Id,$beat) -Dated:$Dated }
    $pass=($done -and $code -eq 0 -and $started -and $det.Count -eq 0 -and $exeLeft -and $checks -gt 0 -and $alive -eq $checks)
    Result $Id $pass ('{0}: setup exit {1}; started {2}; running at {3} of {4} checks over {5} min; YUMRAM.exe still there {6}; Defender detections {7}: {8}' -f $Build.Version,$code,$started,$alive,$checks,$Minutes,$exeLeft,$det.Count,($names -join ' | ')) -Dated:$Dated
}
Test-Run 'RT2' $builds['RT2']
if($Only -ne 'RT2'){
    Test-Run 'RT3' $builds['RT3'] -Dated
    Test-Run 'RT4' $builds['RT4'] -Dated
    Test-Run 'RT5' $builds['RT5'] -Dated
}
if($script:Cred){ try{ Remove-LocalUser -Name $script:UserName -ErrorAction Stop }catch{ Say ('the normal account could not be removed: {0}' -f $_.Exception.Message) }; $script:Cred=$null }
$fail=@($script:Rows | Where-Object { -not $_.Dated -and -not $_.Pass })
Say ('SUMMARY: {0} checks, {1} failed: {2}. Dated rows (published 5.29.1, 5.29.2, 5.29.0) are information for this date only.' -f @($script:Rows | Where-Object { -not $_.Dated }).Count,$fail.Count,(($fail | ForEach-Object Id) -join ', '))
$script:Rows | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Out 'realtime-run.json') -Encoding UTF8
# A published version that Defender reports doesn't turn this run red (dated rows), so it was missed once (22 Dec 19:59, found the
# next morning). Now it stands at the top of the summary and as a warning on the run (QA, 23 Dec).
$blocked=@($script:Rows | Where-Object { $_.Dated -and [string]$_.Detail -match 'Defender detections [1-9]' } | ForEach-Object { '{0} {1}' -f $_.Id,$_.Detail })
$top=@(); if($blocked.Count){ $top=@('## DEFENDER REPORTED A PUBLISHED VERSION: tell QA and the CEO right away','')+@($blocked | ForEach-Object { '- '+$_ })+@(''); foreach($b in $blocked){ Say ('PUBLISHED VERSION REPORTED: {0}' -f $b); Write-Host ('::warning title=Defender reported a published version::{0}' -f $b) } }
if($env:GITHUB_STEP_SUMMARY){ Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding UTF8 -Value ($top+@('### Real-time protection run','','```')+@(Get-Content -LiteralPath (Join-Path $Out 'realtime-run.txt'))+@('```')) }
exit $fail.Count
