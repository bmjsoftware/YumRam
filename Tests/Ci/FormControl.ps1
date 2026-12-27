# YUMRAM QA (27 Dec 2026, line 111): the control for the one-step real-time test (Tests\Ci\RealtimeRun5293.ps1 at b65ae3d).
# It does what that test does BEFORE YUMRAM is installed, in the same order and with the same settings, and then only
# waits and watches the way that test watches. No YUMRAM file is ever started here.
#   -Mode files   : the test build is built first, as in the test (its files lie on the disk, nothing of it runs)
#   -Mode nofiles : no build; no YUMRAM file on the machine apart from the source checkout
# The question it answers: does a Windows 11 machine with these protection settings stay for twelve minutes when YUMRAM
# does not run at all? GitHub's machines only. Samples are never sent (set and read back first).
param([Parameter(Mandatory=$true)][string]$App,[Parameter(Mandatory=$true)][string]$Out,[ValidateSet('files','nofiles')][string]$Mode='nofiles',[int]$Minutes=12,[string]$Label='')
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }
New-Item -ItemType Directory -Path $Out | Out-Null
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath (Join-Path $Out 'form-control.txt') -Value $l }
function Note([string]$Title,[string]$Text){ Write-Host ('::notice title=QA form control {0} {1} {2}::{3}' -f $Mode,$Label,$Title,($Text -replace '[\r\n]+',' ')) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
Say ('Machine: {0}; image: {1}; mode: {2}; no YUMRAM file is started in this job' -f [Environment]::OSVersion.VersionString,[string]$env:ImageOS,$Mode)

# Samples are never sent from this machine: set first, read back, and go on only when Windows took it.
try{ Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop }catch{ Say ('setting "never send samples": {0}' -f $_.Exception.Message) }
$consentNow=$null; try{ $consentNow=(Get-MpPreference -ErrorAction Stop).SubmitSamplesConsent }catch{}
Say ('Defender on this machine: sample sending reads "{0}" (2 = never send)' -f $consentNow)
if("$consentNow" -ne '2'){ Say 'Not checked: Windows did not take "never send samples" on this machine. Stopping.'; Note 'not checked' 'Windows did not take never send samples'; exit 1 }
Write-Host '::notice title=Defender on this machine::samples not sent; not equal to a home PC with Windows'' defaults'

# ---- the build first, as in the test (only in mode "files")
if($Mode -eq 'files'){
    $bld=Join-Path $Out 'b-new'
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $App 'Tools\Build-Release.ps1') -OutDir $bld }
    if($LASTEXITCODE){ Say ('Build failed: {0}' -f (($o | Select-Object -Last 5) -join ' | ')); Note 'not run' 'the build failed'; exit 1 }
    $v=([IO.File]::ReadAllText((Join-Path $App 'VERSION'))).Trim(); $setup=Join-Path $bld "YUMRAM-Setup-$v.exe"
    Say ('STEP build: done; setup there {0}; its SHA-256 {1}' -f (Test-Path -LiteralPath $setup),$(try{ (Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant() }catch{ 'not readable' }))
} else { Say 'STEP build: left out in this mode' }

# ---- protection up, the test's own lines
$was=Get-MpPreference
foreach($x in @($was.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }
foreach($x in @($was.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
foreach($x in @($was.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }
Say ('STEP exclusions: the machine came with {0} folder, {1} file-kind and {2} program exclusion(s); all removed' -f @($was.ExclusionPath | Where-Object { $_ }).Count,@($was.ExclusionExtension | Where-Object { $_ }).Count,@($was.ExclusionProcess | Where-Object { $_ }).Count)
Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -DisableArchiveScanning $false -DisableBlockAtFirstSeen $false -MAPSReporting Advanced -SubmitSamplesConsent NeverSend -PUAProtection Enabled
$mp=Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
$u=Invoke-Native { & $mp -SignatureUpdate }; if($LASTEXITCODE){ $u=Invoke-Native { & $mp -SignatureUpdate -MMPC } }
Start-Sleep -Seconds 10
$w0=Get-Date; do{ $s=Get-MpComputerStatus; if([bool]$s.RealTimeProtectionEnabled -and [bool]$s.BehaviorMonitorEnabled -and [bool]$s.OnAccessProtectionEnabled){ break }; Start-Sleep -Seconds 3 }while(((Get-Date)-$w0).TotalSeconds -lt 60)
$s=Get-MpComputerStatus; $p=Get-MpPreference; $left=@(@($p.ExclusionPath)+@($p.ExclusionExtension)+@($p.ExclusionProcess) | Where-Object { $_ })
$maps=Invoke-Native { & $mp -ValidateMapsConnection }; $cloud=($LASTEXITCODE -eq 0)
Say ('STEP protection: real-time {0}, behavior {1}, on-access {2}, cloud reachable {3}, exclusions left {4}, definitions {5}; sample sending {6}' -f $s.RealTimeProtectionEnabled,$s.BehaviorMonitorEnabled,$s.OnAccessProtectionEnabled,$cloud,$left.Count,$s.AntivirusSignatureVersion,$p.SubmitSamplesConsent)
if("$($p.SubmitSamplesConsent)" -ne '2'){ Say 'Sample sending no longer reads 2. Stopping.'; Note 'not checked' 'sample sending no longer reads 2'; exit 1 }

function Get-Detections([datetime]$Since){ return @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $Since.AddSeconds(-2) }) }
function Get-ThreatName($d){ try{ return [string](Get-MpThreat -ThreatID $d.ThreatID -ErrorAction Stop).ThreatName }catch{ return ('ThreatID '+$d.ThreatID) } }

# ---- the harmless anti-virus test file, the test's own lines
$t0=Get-Date; $ctl=Join-Path $Out 'control'; New-Item -ItemType Directory -Path $ctl | Out-Null
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
$eicarFile=Join-Path $ctl 'eicar.com'; $how=''
try{ $wr=Invoke-WebRequest -Uri 'https://secure.eicar.org/eicar.com' -OutFile $eicarFile -UseBasicParsing -PassThru -TimeoutSec 30; $how=('downloaded (HTTP {0})' -f [int]$wr.StatusCode) }catch{ $how=('download failed ({0})' -f $_.Exception.Message) }
Say ('STEP test file: {0}; on disk now {1}' -f $how,(Test-Path -LiteralPath $eicarFile))
function Get-EicarEvents([datetime]$Since){ return @(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';Id=1116,1117;StartTime=$Since.AddSeconds(-2)} -ErrorAction SilentlyContinue | Where-Object { $_.Message -match '(?i)eicar' }) }
$sw=[Diagnostics.Stopwatch]::StartNew(); $hit=@(); $ev=@(); $read=$false
while($sw.Elapsed.TotalSeconds -lt 120 -and -not ($hit.Count -or $ev.Count)){
    Start-Sleep 2
    $hit=@(Get-Detections $t0 | Where-Object { ($_.Resources -join ';') -match 'eicar' }); $ev=@(Get-EicarEvents $t0)
    if(-not $read -and $sw.Elapsed.TotalSeconds -ge 20 -and -not ($hit.Count -or $ev.Count)){ $read=$true; try{ [void][IO.File]::ReadAllBytes($eicarFile); Say 'STEP test file: no report after 20 s; the file was opened once' }catch{ Say ('STEP test file: opening the file was refused ({0})' -f $_.Exception.Message) } }
}
$caught=($hit.Count -gt 0 -or $ev.Count -gt 0)
Say ('STEP test file: caught by real-time protection {0} after {1:N0} s' -f $caught,$sw.Elapsed.TotalSeconds)
Note 'before the wait' ('protection up, test file caught {0}; the wait of {1} minutes starts; no YUMRAM runs' -f $caught,$Minutes)

# ---- the wait, watched the way the test watches (every 30 s: the program list by name, Defender's reports)
$seen=@{}; $checks=0; $end=(Get-Date).AddMinutes($Minutes); $tw=Get-Date
while((Get-Date) -lt $end){
    Start-Sleep 30; $checks++
    $up=[bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like '*YUMRAM.ps1*' })
    foreach($d in @(Get-Detections $t0)){ $k=[string]$d.ThreatID+'|'+[string]$d.InitialDetectionTime; if(-not $seen.ContainsKey($k)){ $seen[$k]=$true; Say ('DEFENDER REPORT {0} at {1:HH:mm:ss} on {2}' -f (Get-ThreatName $d),$d.InitialDetectionTime,((($d.Resources | Select-Object -First 3) -join ',') -replace [regex]::Escape($Out),'<out>')) } }
    if(($checks % 2) -eq 0){ Say ('MINUTE {0}: the machine is here; a YUMRAM running: {1}; Defender reports so far {2}' -f [int]($checks/2),$up,$seen.Count) }
}
$names=@(); foreach($d in @(Get-Detections $t0)){ $names+=(Get-ThreatName $d) }
$other=@($names | Where-Object { $_ -notmatch '(?i)eicar' })
Say ('END: the machine stayed for {0:N0} s of waiting; Defender reports {1} ({2}); other than the test file {3}' -f ((Get-Date)-$tw).TotalSeconds,$names.Count,(($names | Sort-Object -Unique) -join ' | '),$other.Count)
Note 'end' ('stayed {0} minutes without YUMRAM; test file caught {1}; Defender reports other than the test file: {2} ({3})' -f $Minutes,$caught,$other.Count,(($other | Sort-Object -Unique) -join ' | '))
exit 0
