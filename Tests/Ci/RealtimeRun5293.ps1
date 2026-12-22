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
#   RT3 5.29.1 and RT4 5.29.2 (tag builds = the published files): the same run, reported by date, never a lasting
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
foreach($pair in @(@('RT3','v5.29.1'),@('RT4','v5.29.2'))){ $wt=Join-Path $Out ('src-'+$pair[1]); $o=Invoke-Native { git -C $Repo worktree add --detach $wt $pair[1] }; if($LASTEXITCODE){ throw ('worktree {0}: {1}' -f $pair[1],($o -join ' ')) }; $builds[$pair[0]]=Invoke-Build $wt (Join-Path $Out ('b-'+$pair[1])) }
foreach($k in $builds.Keys){ $b=$builds[$k]; Say ('{0}: {1} setup SHA-256 {2}' -f $k,$b.Version,(Get-FileHash -LiteralPath $b.Setup).Hash.ToLowerInvariant()) }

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
Result 'RT1' ($hit.Count -gt 0 -and $gone) ('test file caught by real-time protection {0}, removed from disk {1}' -f ($hit.Count -gt 0),$gone)
if(-not ($hit.Count -gt 0)){ Say 'Real-time protection did not act on the test file, so the runs below would prove nothing. Stopping.'; exit 1 }

# ---- RT2..RT4: install, run, watch
function Test-Run([string]$Id,$Build,[switch]$Dated){
    $dir=Join-Path $Out ("i-$Id"); $t0=Get-Date
    $p=Start-Process -FilePath $Build.Setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -Wait -PassThru
    [IO.File]::WriteAllText((Join-Path $dir 'config.json'),'{"ElevationMode":"Never","UpdateCheckEnabled":false}')
    $exe=Join-Path $dir 'YUMRAM.exe'; $alive=0; $checks=0; $started=$false
    if(Test-Path -LiteralPath $exe){
        try{ Start-Process -FilePath $exe -WorkingDirectory $dir | Out-Null; $started=$true }catch{ Say ('{0}: YUMRAM.exe could not start: {1}' -f $Id,$_.Exception.Message) }
        $end=(Get-Date).AddMinutes($Minutes)
        while((Get-Date) -lt $end){ Start-Sleep 30; $checks++; if(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" }){ $alive++ } }
        Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$dir*" } | ForEach-Object { try{ Stop-Process -Id $_.ProcessId -Force }catch{} }
        Start-Sleep 5
        if(Test-Path -LiteralPath $exe){ try{ Start-Process -FilePath $exe -WorkingDirectory $dir | Out-Null; Start-Sleep 60 }catch{}; Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$dir*" } | ForEach-Object { try{ Stop-Process -Id $_.ProcessId -Force }catch{} } }
    }
    Start-Sleep 20
    $det=@(Get-Detections $t0 | Where-Object { ($_.Resources -join ';') -match [regex]::Escape($dir) -or ($_.Resources -join ';') -match '(?i)YUMRAM' })
    $names=@($det | ForEach-Object { '{0} at {1:HH:mm:ss} on {2}' -f (Get-ThreatName $_),$_.InitialDetectionTime,((($_.Resources | Select-Object -First 2) -join ',') -replace [regex]::Escape($Out),'<out>') })
    $exeLeft=Test-Path -LiteralPath $exe
    $pass=($p.ExitCode -eq 0 -and $started -and $det.Count -eq 0 -and $exeLeft -and $checks -gt 0 -and $alive -eq $checks)
    Result $Id $pass ('{0}: setup exit {1}; started {2}; running at {3} of {4} checks over {5} min; YUMRAM.exe still there {6}; Defender detections {7}: {8}' -f $Build.Version,$p.ExitCode,$started,$alive,$checks,$Minutes,$exeLeft,$det.Count,($names -join ' | ')) -Dated:$Dated
}
Test-Run 'RT2' $builds['RT2']
Test-Run 'RT3' $builds['RT3'] -Dated
Test-Run 'RT4' $builds['RT4'] -Dated

foreach($t in 'v5.29.1','v5.29.2'){ try{ [void](Invoke-Native { git -C $Repo worktree remove --force (Join-Path $Out "src-$t") }) }catch{} }
$fail=@($script:Rows | Where-Object { -not $_.Dated -and -not $_.Pass })
Say ('SUMMARY: {0} checks, {1} failed: {2}. Dated rows (5.29.1, 5.29.2) are information for this date only.' -f @($script:Rows | Where-Object { -not $_.Dated }).Count,$fail.Count,(($fail | ForEach-Object Id) -join ', '))
$script:Rows | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Out 'realtime-run.json') -Encoding UTF8
if($env:GITHUB_STEP_SUMMARY){ Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding UTF8 -Value (@('### Real-time protection run','','```')+@(Get-Content -LiteralPath (Join-Path $Out 'realtime-run.txt'))+@('```')) }
exit $fail.Count
