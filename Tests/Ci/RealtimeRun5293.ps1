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
#   RT3 5.29.1, RT4 5.29.2 and RT5 5.29.0 (the PUBLISHED installers, checked against SHA256SUMS.txt): the same run, reported by date, never a lasting
#       pass line (Microsoft's verdict on them can change).
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out,[int]$Minutes=10)
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
$Repo=(Resolve-Path -LiteralPath $Repo).Path
if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }
New-Item -ItemType Directory -Path $Out | Out-Null
$script:Rows=New-Object System.Collections.Generic.List[object]
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath (Join-Path $Out 'realtime-run.txt') -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail,[switch]$Dated){ $script:Rows.Add([pscustomobject]@{Id=$Id;Pass=$Pass;Dated=[bool]$Dated;Detail=$Detail}); Say ('{0} {1}: {2}' -f $(if($Dated){'DATED'}elseif($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
Say ('Machine: {0}; image: {1}' -f [Environment]::OSVersion.VersionString,[string]$env:ImageOS)

# ---- builds first (before protection goes up), so the build itself is not what is being judged
function Invoke-Build([string]$Src,[string]$Dir){ $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Src 'Tools\Build-Release.ps1') -OutDir $Dir }; if($LASTEXITCODE){ throw ('Build failed in {0}: {1}' -f $Src,(($o | Select-Object -Last 5) -join ' | ')) }; $v=([IO.File]::ReadAllText((Join-Path $Src 'VERSION'))).Trim(); return [pscustomobject]@{Version=$v;Setup=(Join-Path $Dir "YUMRAM-Setup-$v.exe");Zip=(Join-Path $Dir "YUMRAM-$v.zip")} }
$builds=[ordered]@{}
$builds['RT2']=Invoke-Build $Repo (Join-Path $Out 'b-new')
# Run #2 (2026-12-22): a tag build on windows-2022 was NOT byte-equal to the published file (built on another image).
# The dated reference runs must use what users download: the published installer, checked against the published
# SHA256SUMS.txt. 5.29.0 included (it is the version people are pointed to now).
function Get-Published([string]$Tag){
    $v=$Tag.TrimStart('v'); $d=Join-Path $Out ('pub-'+$v); New-Item -ItemType Directory -Path $d -Force | Out-Null
    $o=Invoke-Native { gh release download $Tag --repo $env:GITHUB_REPOSITORY --dir $d --clobber --pattern ("YUMRAM-Setup-$v.exe") --pattern 'SHA256SUMS.txt' }
    if($LASTEXITCODE){ throw ('download {0}: {1}' -f $Tag,($o -join ' ')) }
    $s=Join-Path $d "YUMRAM-Setup-$v.exe"; $h=(Get-FileHash -LiteralPath $s -Algorithm SHA256).Hash.ToLowerInvariant()
    if(-not (@(Get-Content -LiteralPath (Join-Path $d 'SHA256SUMS.txt')) -contains ("$h  YUMRAM-Setup-$v.exe"))){ throw ('{0}: the downloaded installer ({1}) is not the one in its SHA256SUMS.txt' -f $Tag,$h) }
    return [pscustomobject]@{Version=$v;Setup=$s;Zip=''}
}
$builds['RT3']=Get-Published 'v5.29.1'; $builds['RT4']=Get-Published 'v5.29.2'; $builds['RT5']=Get-Published 'v5.29.0'
foreach($k in $builds.Keys){ $b=$builds[$k]; Say ('{0}: {1} setup SHA-256 {2}{3}' -f $k,$b.Version,(Get-FileHash -LiteralPath $b.Setup).Hash.ToLowerInvariant(),$(if($k -eq 'RT2'){' (candidate, built here)'}else{' (published, matches its SHA256SUMS.txt)'})) }

# ---- RT0: protection up, as on a user's PC
$was=Get-MpPreference
foreach($x in @($was.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }
foreach($x in @($was.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
foreach($x in @($was.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }
Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -DisableArchiveScanning $false -DisableBlockAtFirstSeen $false -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples -PUAProtection Enabled
$mp=Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
$u=Invoke-Native { & $mp -SignatureUpdate }; if($LASTEXITCODE){ $u=Invoke-Native { & $mp -SignatureUpdate -MMPC } }
Start-Sleep -Seconds 10
$s=Get-MpComputerStatus; $p=Get-MpPreference; $left=@(@($p.ExclusionPath)+@($p.ExclusionExtension)+@($p.ExclusionProcess) | Where-Object { $_ })
$maps=Invoke-Native { & $mp -ValidateMapsConnection }; $cloud=($LASTEXITCODE -eq 0)
$rt0=([bool]$s.RealTimeProtectionEnabled -and [bool]$s.BehaviorMonitorEnabled -and [bool]$s.OnAccessProtectionEnabled -and $left.Count -eq 0 -and $cloud -and ((Get-Date)-$s.AntivirusSignatureLastUpdated).TotalHours -le 48)
Result 'RT0' $rt0 ('real-time {0}, behavior {1}, on-access {2}, IOAV {3}, cloud reachable {4}, exclusions left {5}, definitions {6} ({7})' -f $s.RealTimeProtectionEnabled,$s.BehaviorMonitorEnabled,$s.OnAccessProtectionEnabled,$s.IoavProtectionEnabled,$cloud,$left.Count,$s.AntivirusSignatureVersion,$s.AntivirusSignatureLastUpdated)
if(-not $rt0){ Say 'Protection could not be brought to a user PC''s level here, so this run says nothing. Stopping.'; exit 1 }

function Get-Detections([datetime]$Since){ return @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $Since.AddSeconds(-2) }) }
function Get-ThreatName($d){ try{ return [string](Get-MpThreat -ThreatID $d.ThreatID -ErrorAction Stop).ThreatName }catch{ return ('ThreatID '+$d.ThreatID) } }

# ---- RT1: does real-time protection act here at all?
$t0=Get-Date; $ctl=Join-Path $Out 'control'; New-Item -ItemType Directory -Path $ctl | Out-Null
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
try{ Invoke-WebRequest -Uri 'https://secure.eicar.org/eicar.com' -OutFile (Join-Path $ctl 'eicar.com') -UseBasicParsing }catch{}
$sw=[Diagnostics.Stopwatch]::StartNew(); $hit=@(); while($sw.Elapsed.TotalSeconds -lt 60 -and -not $hit.Count){ Start-Sleep 2; $hit=@(Get-Detections $t0 | Where-Object { ($_.Resources -join ';') -match 'eicar' }) }
$gone=-not (Test-Path -LiteralPath (Join-Path $ctl 'eicar.com'))
# Run #2: the test file was caught but still on disk after 60 s on windows-2022. Caught is what counts here.
Result 'RT1' ($hit.Count -gt 0) ('test file caught by real-time protection {0} ({1}); removed from disk {2} (information)' -f ($hit.Count -gt 0),$(if($hit.Count){ Get-ThreatName $hit[0] }else{'-'}),$gone)
if(-not ($hit.Count -gt 0)){ Say 'Real-time protection did not act on the test file, so the runs below would prove nothing. Stopping.'; exit 1 }

function Get-WindowTitles{ return @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle } | ForEach-Object { '{0}: "{1}"' -f $_.ProcessName,$_.MainWindowTitle }) }
function Stop-In([string]$Dir){ Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$Dir*" -or [string]$_.ExecutablePath -like "$Dir*" } | ForEach-Object { try{ Stop-Process -Id $_.ProcessId -Force }catch{} } }
# ---- RT2..RT5: install, run, watch. Every step says what it does (run #2 hung for over an hour without a word), the
# installer gets 3 minutes, and a new Defender detection is logged the moment it appears.
function Test-Run([string]$Id,$Build,[switch]$Dated){
    $dir=Join-Path $Out ("i-$Id"); $t0=Get-Date; $seen=@{}
    $watch={ foreach($d in @(Get-Detections $t0)){ $k=[string]$d.ThreatID+'|'+[string]$d.InitialDetectionTime; if(-not $seen.ContainsKey($k)){ $seen[$k]=$true; Say ('{0}: DEFENDER DETECTION {1} at {2:HH:mm:ss} on {3}' -f $Id,(Get-ThreatName $d),$d.InitialDetectionTime,((($d.Resources | Select-Object -First 3) -join ',') -replace [regex]::Escape($Out),'<out>')) } } }
    Say ('{0}: installing {1} (setup /S, 3 minutes at most)' -f $Id,$Build.Version)
    $p=Start-Process -FilePath $Build.Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru
    $done=$p.WaitForExit(180000); & $watch
    $code=$(if($done){ $p.ExitCode }else{ 'none' })
    if(-not $done){ Say ('{0}: the installer did not finish in 3 minutes; windows on screen: {1}' -f $Id,((Get-WindowTitles) -join ' | ')); try{ Stop-Process -Id $p.Id -Force }catch{} }
    else{ Say ('{0}: installer finished, exit {1}' -f $Id,$code) }
    $exe=Join-Path $dir 'YUMRAM.exe'; $alive=0; $checks=0; $started=$false
    if(Test-Path -LiteralPath $dir){ [IO.File]::WriteAllText((Join-Path $dir 'config.json'),'{"ElevationMode":"Never","UpdateCheckEnabled":false}') }
    if(Test-Path -LiteralPath $exe){
        try{ Start-Process -FilePath $exe -WorkingDirectory $dir | Out-Null; $started=$true; Say ('{0}: YUMRAM.exe started; watching for {1} minutes' -f $Id,$Minutes) }catch{ Say ('{0}: YUMRAM.exe could not start: {1}' -f $Id,$_.Exception.Message) }
        $end=(Get-Date).AddMinutes($Minutes)
        while((Get-Date) -lt $end){ Start-Sleep 30; $checks++; $up=[bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" }); if($up){ $alive++ }; & $watch
            if(($checks % 4) -eq 0 -or -not $up){ Say ('{0}: check {1}: YUMRAM running {2}; YUMRAM.exe there {3}' -f $Id,$checks,$up,(Test-Path -LiteralPath $exe)) } }
        Stop-In $dir; Start-Sleep 5
        if(Test-Path -LiteralPath $exe){ Say ('{0}: second start, 60 s' -f $Id); try{ Start-Process -FilePath $exe -WorkingDirectory $dir | Out-Null; Start-Sleep 60 }catch{ Say ('{0}: second start failed: {1}' -f $Id,$_.Exception.Message) }; Stop-In $dir }
    } else { Say ('{0}: no YUMRAM.exe after the installer' -f $Id) }
    Start-Sleep 20; & $watch
    $det=@(Get-Detections $t0 | Where-Object { ($_.Resources -join ';') -match [regex]::Escape($dir) -or ($_.Resources -join ';') -match '(?i)YUMRAM' })
    $names=@($det | ForEach-Object { '{0} at {1:HH:mm:ss} on {2}' -f (Get-ThreatName $_),$_.InitialDetectionTime,((($_.Resources | Select-Object -First 2) -join ',') -replace [regex]::Escape($Out),'<out>') })
    $exeLeft=Test-Path -LiteralPath $exe
    $pass=($done -and $code -eq 0 -and $started -and $det.Count -eq 0 -and $exeLeft -and $checks -gt 0 -and $alive -eq $checks)
    Result $Id $pass ('{0}: setup exit {1}; started {2}; running at {3} of {4} checks over {5} min; YUMRAM.exe still there {6}; Defender detections {7}: {8}' -f $Build.Version,$code,$started,$alive,$checks,$Minutes,$exeLeft,$det.Count,($names -join ' | ')) -Dated:$Dated
}
Test-Run 'RT2' $builds['RT2']
Test-Run 'RT3' $builds['RT3'] -Dated
Test-Run 'RT4' $builds['RT4'] -Dated
Test-Run 'RT5' $builds['RT5'] -Dated
$fail=@($script:Rows | Where-Object { -not $_.Dated -and -not $_.Pass })
Say ('SUMMARY: {0} checks, {1} failed: {2}. Dated rows (published 5.29.1, 5.29.2, 5.29.0) are information for this date only.' -f @($script:Rows | Where-Object { -not $_.Dated }).Count,$fail.Count,(($fail | ForEach-Object Id) -join ', '))
$script:Rows | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Out 'realtime-run.json') -Encoding UTF8
if($env:GITHUB_STEP_SUMMARY){ Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding UTF8 -Value (@('### Real-time protection run','','```')+@(Get-Content -LiteralPath (Join-Path $Out 'realtime-run.txt'))+@('```')) }
exit $fail.Count
