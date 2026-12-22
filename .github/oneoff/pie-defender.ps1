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
    Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -DisableArchiveScanning $false -MAPSReporting Advanced
    try{ Update-MpSignature -ErrorAction Stop }catch{ 'Update-MpSignature: {0}' -f $_.Exception.Message }
    for($n=0;$n -lt 20;$n++){ $s=Get-MpComputerStatus; if($s.RealTimeProtectionEnabled -and ((Get-Date)-$s.AntivirusSignatureLastUpdated).TotalHours -le 48){ break }; Start-Sleep -Seconds 15 }
    'Real-time {0}; definitions {1} ({2:u}); engine {3}' -f $s.RealTimeProtectionEnabled,$s.AntivirusSignatureVersion,$s.AntivirusSignatureLastUpdated.ToUniversalTime(),$s.AMEngineVersion
    if(-not $s.RealTimeProtectionEnabled){ throw 'NOT CHECKED: real-time protection did not come on.' }
    if(((Get-Date)-$s.AntivirusSignatureLastUpdated).TotalHours -gt 48){ throw 'NOT CHECKED: the definitions are older than two days.' }
    $q=Get-MpPreference; if(@(@($q.ExclusionPath)+@($q.ExclusionExtension)+@($q.ExclusionProcess) | Where-Object { $_ }).Count){ throw 'NOT CHECKED: an exclusion is left.' }
    $o=@(& $mp -ValidateMapsConnection | ForEach-Object { [string]$_ }); 'Cloud: exit {0}, {1}' -f $LASTEXITCODE,($o -join ' / '); if($LASTEXITCODE -ne 0){ throw 'NOT CHECKED: Microsoft''s cloud check cannot be reached.' }
    $t=Get-Date; $c=Join-Path $env:RUNNER_TEMP 'control.com'
    try{ Invoke-WebRequest -Uri 'https://secure.eicar.org/eicar.com' -OutFile $c -UseBasicParsing -TimeoutSec 30 }catch{ 'Control download: {0}' -f $_.Exception.Message }
    for($n=0;$n -lt 12 -and -not (Get-Finds $t).Count;$n++){ Start-Sleep -Seconds 5; try{ [void][IO.File]::ReadAllBytes($c) }catch{} }
    if(-not (Get-Finds $t).Count){ throw 'NOT CHECKED: the harmless control file was not found by Defender.' }
    'Control: the harmless test file from eicar.org was found by real-time protection.'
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
