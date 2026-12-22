#requires -Version 5.1
# One-off: Defender as on a home PC (GitHub's machines have it switched off and exclude whole drives). GitHub machines only.
#  On:    exclusions out, real-time on, newest definitions, Microsoft's cloud reachable, and a control file is really found.
#  Check: the file is written again, scanned, and Defender's own log must hold nothing about it.
param([Parameter(Mandatory=$true)][ValidateSet('On','Check')][string]$Step,[string]$File='')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'Only for GitHub''s machines.' }
$mp=@(Get-ChildItem "$env:ProgramData\Microsoft\Windows Defender\Platform\*\MpCmdRun.exe" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | ForEach-Object { $_.FullName })+@() | Select-Object -Last 1
if(-not $mp){ $mp=Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe' }
function Get-Finds([datetime]$Since){ @(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';Id=1116,1117;StartTime=$Since} -ErrorAction SilentlyContinue) }
function Invoke-Scan([string]$Path){ $o=@(& $mp -Scan -ScanType 3 -File $Path -DisableRemediation | ForEach-Object { [string]$_ }); [pscustomobject]@{Code=$LASTEXITCODE;Text=(($o | Where-Object { $_.Trim() }) -join ' / ')} }
if($Step -eq 'On'){
    $p=Get-MpPreference
    foreach($x in @($p.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }
    foreach($x in @($p.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
    foreach($x in @($p.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }
    # The same settings and order as RealtimeRun5293.ps1 (RT0/RT1). Run 51121707793: this step was weaker (it did not wait for
    # on-access protection and gave up after a minute), and the control file was not found on windows-2025.
    Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -DisableArchiveScanning $false -DisableBlockAtFirstSeen $false -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples -PUAProtection Enabled
    $u=@(& $mp -SignatureUpdate | ForEach-Object { [string]$_ }); if($LASTEXITCODE){ $u=@(& $mp -SignatureUpdate -MMPC | ForEach-Object { [string]$_ }) }
    'Definitions update: exit {0}' -f $LASTEXITCODE
    Start-Sleep -Seconds 10
    for($n=0;$n -lt 40;$n++){ $s=Get-MpComputerStatus; if($s.RealTimeProtectionEnabled -and $s.OnAccessProtectionEnabled -and $s.BehaviorMonitorEnabled -and ((Get-Date)-$s.AntivirusSignatureLastUpdated).TotalHours -le 48){ break }; Start-Sleep -Seconds 5 }
    'Real-time {0}, on-access {1}, behavior {2}; definitions {3} ({4:u}); engine {5}' -f $s.RealTimeProtectionEnabled,$s.OnAccessProtectionEnabled,$s.BehaviorMonitorEnabled,$s.AntivirusSignatureVersion,$s.AntivirusSignatureLastUpdated.ToUniversalTime(),$s.AMEngineVersion
    if(-not ($s.RealTimeProtectionEnabled -and $s.OnAccessProtectionEnabled -and $s.BehaviorMonitorEnabled)){ throw 'NOT CHECKED: protection did not come on.' }
    if(((Get-Date)-$s.AntivirusSignatureLastUpdated).TotalHours -gt 48){ throw 'NOT CHECKED: the definitions are older than two days.' }
    $q=Get-MpPreference; if(@(@($q.ExclusionPath)+@($q.ExclusionExtension)+@($q.ExclusionProcess) | Where-Object { $_ }).Count){ throw 'NOT CHECKED: an exclusion is left.' }
    for($n=0;$n -lt 10;$n++){ $o=@(& $mp -ValidateMapsConnection | ForEach-Object { [string]$_ }); $code=$LASTEXITCODE; if($code -eq 0){ break }; Start-Sleep -Seconds 20 }
    'Cloud: exit {0}' -f $code; if($code -ne 0){ throw 'NOT CHECKED: Microsoft''s cloud check cannot be reached.' }
    # Control 1: real-time protection catches the harmless test file by itself (at most one read by us, after 20 s).
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    $t=(Get-Date).AddSeconds(-2); $c=Join-Path $env:RUNNER_TEMP 'eicar.com'; $sw=[Diagnostics.Stopwatch]::StartNew()
    try{ $wr=Invoke-WebRequest -Uri 'https://secure.eicar.org/eicar.com' -OutFile $c -UseBasicParsing -PassThru -TimeoutSec 30; 'Control download: HTTP {0}, on disk {1}' -f [int]$wr.StatusCode,(Test-Path -LiteralPath $c) }catch{ 'Control download: {0}' -f $_.Exception.Message }
    $read=$false; $hit=@()
    while($sw.Elapsed.TotalSeconds -lt 120 -and -not $hit.Count){
        Start-Sleep -Seconds 2; $hit=@(Get-Finds $t | Where-Object { $_.Message -match '(?i)eicar' })
        if(-not $read -and $sw.Elapsed.TotalSeconds -ge 20 -and -not $hit.Count){ $read=$true; try{ [void][IO.File]::ReadAllBytes($c); 'No report after 20 s; the file was opened once.' }catch{ 'Opening the file was refused: {0}' -f $_.Exception.Message } }
    }
    if(-not $hit.Count){ throw 'NOT CHECKED: real-time protection did not catch the harmless control file.' }
    'Control 1: caught by real-time protection after {0:N0} s (opened once: {1}).' -f $sw.Elapsed.TotalSeconds,$read
    # Control 2: the same scan the list gets finds the test file in a zip.
    $z=Join-Path $env:RUNNER_TEMP 'eicar_com.zip'; Invoke-WebRequest -Uri 'https://secure.eicar.org/eicar_com.zip' -OutFile $z -UseBasicParsing -TimeoutSec 30
    $r=Invoke-Scan $z; 'Control 2: scan exit {0}: {1}' -f $r.Code,$r.Text; if($r.Code -ne 2 -or $r.Text -notmatch '(?i)eicar'){ throw 'NOT CHECKED: the scan did not find the harmless control file.' }
    (Get-Date).ToString('o') | Set-Content -LiteralPath (Join-Path $env:RUNNER_TEMP 'defender-on.txt') -Encoding ASCII
    exit 0
}
$File=(Resolve-Path -LiteralPath $File).Path
$since=[datetime]::Parse((Get-Content -LiteralPath (Join-Path $env:RUNNER_TEMP 'defender-on.txt') -TotalCount 1)); $copy=Join-Path $env:RUNNER_TEMP 'copy-of-the-list.txt'
[IO.File]::WriteAllBytes($copy,[IO.File]::ReadAllBytes($File)); Start-Sleep -Seconds 20; [void][IO.File]::ReadAllBytes($copy)
foreach($f in $File,$copy){ $r=Invoke-Scan $f; 'Scan {0}: exit {1}: {2}' -f (Split-Path -Leaf $f),$r.Code,$r.Text; if($r.Code -ne 0){ throw 'Defender reported something, or the scan did not run.' } }
$e=@(Get-Finds $since | Where-Object { $_.Message -match 'extensions\.txt|copy-of-the-list' }); $all=@(Get-Finds $since)
'Defender''s log since it was switched on: {0} finds, {1} about the list' -f $all.Count,$e.Count; $all | ForEach-Object { 'find: '+(($_.Message -replace '\s+',' ')) }
if($e.Count){ throw 'Defender objected to the list.' }
if(-not (Get-MpComputerStatus).RealTimeProtectionEnabled){ throw 'NOT CHECKED: real-time protection went off.' }
'PASS: Defender on, newest definitions, nothing found in the list.'
