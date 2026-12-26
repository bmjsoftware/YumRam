#requires -Version 5.1
# YUMRAM QA, 26 Dec 2026 (CEO D-168): what the machine reads before the real-time test, and the test's own result lines
# afterwards, as notices that can be read without the log. GITHUB'S MACHINES ONLY. Reading only.
param([ValidateSet('before','after')][string]$When='before',[string]$Out='',[string]$Label='')
$ErrorActionPreference='Continue'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
function Clean([string]$t){ return ($t -replace 'C:\\Users\\[^\\\s"]+','<profile>' -replace '\S+@\S+','[address]' -replace '%','pct' -replace "[\r\n]+",' ~ ') }
function Note([string]$Title,[string]$t){ Write-Host ('::notice title=QA realtime {0} {1}::{2}' -f $Label,$Title,(Clean $t)) }
$os='?'; try{ $o=Get-CimInstance Win32_OperatingSystem; $os=('{0}, build {1}, {2}' -f $o.Caption,$o.BuildNumber,$o.OSArchitecture) }catch{}
$line='Defender not readable'
try{
    $s=Get-MpComputerStatus; $p=Get-MpPreference
    $ex=@(@($p.ExclusionPath)+@($p.ExclusionExtension)+@($p.ExclusionProcess) | Where-Object { $_ }).Count
    $line=('real-time {0}, behaviour {1}, on-access {2}, tamper protection {3}, cloud setting {4}, sample sending {5}, exclusions {6}, definitions {7}' -f $s.RealTimeProtectionEnabled,$s.BehaviorMonitorEnabled,$s.OnAccessProtectionEnabled,$s.IsTamperProtected,$p.MAPSReporting,$p.SubmitSamplesConsent,$ex,$s.AntivirusSignatureVersion)
}catch{ $line=('Defender not readable: {0}' -f $_.Exception.Message) }
if($When -eq 'before'){ Note 'machine before' ($os+'; '+$line); exit 0 }

# after: the machine is still here, or this step would not run
$det=@(); try{ $det=@(Get-MpThreatDetection -ErrorAction Stop) }catch{}
$names=@($det | ForEach-Object { $n='ThreatID '+$_.ThreatID; try{ $n=[string](Get-MpThreat -ThreatID $_.ThreatID -ErrorAction Stop).ThreatName }catch{}; $leaf=(@($_.Resources | Select-Object -First 2 | ForEach-Object { ([string]$_ -split '[\\/]')[-1] }) -join ','); '{0} at {1:HH:mm:ss} on {2}' -f $n,$_.InitialDetectionTime,$leaf })
Note 'machine after' ($line+('; Defender reports in its history {0}: {1}' -f $det.Count,(($names | Select-Object -First 8) -join ' | ')))
$f=Join-Path $Out 'realtime-run.txt'
if(-not $Out -or -not (Test-Path -LiteralPath $f)){ Note 'result lines' 'the test left no result file'; exit 0 }
$keep=@(Get-Content -LiteralPath $f | Where-Object { $_ -match 'sample sending|RT0|RTA|RT1|PASS |FAIL |DATED |PHASE |WINDOW |DEFENDER NAMES|SUMMARY|Stopping|second start|did not finish' })
$part=1; $buf=''
foreach($l in $keep){ if(($buf.Length+$l.Length) -gt 2800){ Note ('result lines '+$part) $buf; $part++; $buf='' }; $buf+=$l+"`n" }
if($buf){ Note ('result lines '+$part) $buf }
exit 0
