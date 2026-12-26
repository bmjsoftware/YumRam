#requires -Version 5.1
# YUMRAM QA, 26 Dec 2026 (CEO D-168, line 111): what does a GitHub machine do when Microsoft Defender's protection is
# turned up as in our real-time test and the harmless anti-virus test file is saved a few times? NO YUMRAM file is on
# the machine. GITHUB'S MACHINES ONLY. Protection only goes up; nothing is excluded, switched off or restored.
# Samples are never sent: set, read back, and the run stops unless it reads "2".
#   -Mode testfile : the test file is saved every 30 seconds for -Minutes
#   -Mode control  : nothing is saved; the machine only waits with protection up
param([ValidateSet('testfile','control')][string]$Mode='testfile',[int]$Minutes=12,[string]$Label='',[ValidateSet('all','exclusions','turnup','update','ready','loop')][string]$Stage='all')
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
function Say([string]$t){ Write-Host ('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t) }
function Note([string]$t){ Write-Host ('::notice title=QA protection {0} {1}::{2}' -f $Mode,$Label,($t -replace '%','pct' -replace "[\r\n]+",' ~ ')) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }

try{ Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction Stop }catch{ Say ('setting "never send samples": {0}' -f $_.Exception.Message) }
$consent=$null; try{ $consent=(Get-MpPreference -ErrorAction Stop).SubmitSamplesConsent }catch{}
Say ('Defender on this machine: sample sending reads "{0}" (2 = never send)' -f $consent)
if("$consent" -ne '2'){ Note 'not checked: Windows did not take "never send samples" on this machine'; exit 1 }

function In([string[]]$s){ return ($Stage -eq 'all' -or $s -contains $Stage) }
function Done([string]$t){ if($Stage -ne 'all' -and $Stage -ne 'loop'){ Note ('stage '+$Stage+' done: '+$t); exit 0 } }
$before=Get-MpComputerStatus
Say ('before: real-time {0}, behaviour {1}, definitions {2}' -f $before.RealTimeProtectionEnabled,$before.BehaviorMonitorEnabled,$before.AntivirusSignatureVersion)
if(In 'exclusions'){
$was=Get-MpPreference
foreach($x in @($was.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }
foreach($x in @($was.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
foreach($x in @($was.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }
}
if($Stage -eq 'exclusions'){ $p0=Get-MpPreference; Done ('exclusions left {0}' -f @(@($p0.ExclusionPath)+@($p0.ExclusionExtension)+@($p0.ExclusionProcess) | Where-Object { $_ }).Count) }
if(In 'turnup'){
Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -DisableArchiveScanning $false -DisableBlockAtFirstSeen $false -MAPSReporting Advanced -SubmitSamplesConsent NeverSend -PUAProtection Enabled
}
if($Stage -eq 'turnup'){ Done 'settings written' }
$mp=Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
if(In 'update'){ $u=Invoke-Native { & $mp -SignatureUpdate }; Say ('definitions update: exit {0}; {1}' -f $LASTEXITCODE,($u | Select-Object -Last 1)) }
if($Stage -eq 'update'){ Done ('definitions '+(Get-MpComputerStatus).AntivirusSignatureVersion) }
if(In 'ready'){
$w0=Get-Date; do{ $s=Get-MpComputerStatus; if([bool]$s.RealTimeProtectionEnabled -and [bool]$s.BehaviorMonitorEnabled -and [bool]$s.OnAccessProtectionEnabled){ break }; Start-Sleep -Seconds 3 }while(((Get-Date)-$w0).TotalSeconds -lt 60)
}
$s=Get-MpComputerStatus; $p=Get-MpPreference
$left=@(@($p.ExclusionPath)+@($p.ExclusionExtension)+@($p.ExclusionProcess) | Where-Object { $_ }).Count
$state=('real-time {0}, behaviour {1}, on-access {2}, exclusions left {3}, definitions {4}, sample sending {5}' -f $s.RealTimeProtectionEnabled,$s.BehaviorMonitorEnabled,$s.OnAccessProtectionEnabled,$left,$s.AntivirusSignatureVersion,$p.SubmitSamplesConsent)
Say ('protection up: '+$state)
if(-not ([bool]$s.RealTimeProtectionEnabled -and [bool]$s.OnAccessProtectionEnabled) -or "$($p.SubmitSamplesConsent)" -ne '2'){ Note ('not checked: protection could not be turned up: '+$state); exit 1 }
Note ('START: '+$state+'; samples not sent; not equal to a home PC with Windows'' defaults')
if($Stage -eq 'ready'){ Done $state }

$dir=Join-Path $env:RUNNER_TEMP 'qa-testfile'; [void][IO.Directory]::CreateDirectory($dir)
$a='X5O!P%@AP[4\PZX54(P^)7CC)7}$'; $b='EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*'
$t0=Get-Date; $end=$t0.AddMinutes($Minutes); $next=$t0; $seen=@{}; $saves=0; $caught=0; $other=New-Object System.Collections.Generic.List[string]
while((Get-Date) -lt $end){
    if($Mode -eq 'testfile' -and (Get-Date) -ge $next){
        $saves++; $f=Join-Path $dir ('t{0}.com' -f $saves)
        try{ [IO.File]::WriteAllText($f,$a+$b); Say ('test file {0} saved' -f $saves) }catch{ Say ('test file {0} refused while saving: {1}' -f $saves,$_.Exception.Message) }
        $next=(Get-Date).AddSeconds(30)
    }
    Start-Sleep -Seconds 5
    $ev=@(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';Id=1116,1117;StartTime=$t0.AddSeconds(-2)} -ErrorAction SilentlyContinue)
    foreach($e in $ev){
        if($seen.ContainsKey([string]$e.RecordId)){ continue }; $seen[[string]$e.RecordId]=1
        $m=[string]$e.Message
        $n=([regex]::Match($m,'(?m)^\s*Name:\s*(.+)$')).Groups[1].Value.Trim()
        $pth=([regex]::Match($m,'(?m)^\s*Path:\s*(.+)$')).Groups[1].Value.Trim()
        $leafs=(@($pth -split ';' | ForEach-Object { ($_ -split '[\\/]')[-1] }) -join ',')
        if($leafs -match '^t\d+\.com'){ if($e.Id -eq 1116){ $caught++ } }
        else{ $other.Add(('{0:HH:mm:ss} event {1}: {2} on {3}' -f $e.TimeCreated,$e.Id,$n,$leafs)); Note ('REPORT ON ANOTHER FILE after {0:N0} s: event {1}: {2} on {3}' -f ((Get-Date)-$t0).TotalSeconds,$e.Id,$n,$leafs) }
        Say ('event {0}: {1} on {2}' -f $e.Id,$n,$leafs)
    }
}
$s2=Get-MpComputerStatus
Note ('END after {0} minutes, the machine is still here: test file saved {1} times, reported {2} times; reports on other files {3}: {4}; real-time at the end {5}, definitions {6}' -f $Minutes,$saves,$caught,$other.Count,(($other | Select-Object -First 6) -join ' | '),$s2.RealTimeProtectionEnabled,$s2.AntivirusSignatureVersion)
exit 0
