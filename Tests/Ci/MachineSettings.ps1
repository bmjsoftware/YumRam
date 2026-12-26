#requires -Version 5.1
# QA, 25 Dec 2026: which protection settings does a fresh GitHub machine have? READING ONLY: nothing is set, started, downloaded or sent.
# For the rows "Windows' defaults" of the go or no-go page: can any machine we get show SmartScreen's question or Smart App Control?
# GITHUB'S MACHINES ONLY. It stops at once anywhere else.
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
function Read-Value([string]$Key,[string]$Name){ try{ $v=(Get-ItemProperty -LiteralPath $Key -Name $Name -ErrorAction Stop).$Name; if($null -eq $v){ return 'empty' }; return [string]$v }catch{ return 'not there' } }
$os=Get-CimInstance Win32_OperatingSystem
$ed=Read-Value 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'EditionID'
$lines=New-Object Collections.Generic.List[string]
$lines.Add(('Machine: {0} build {1}, edition {2}, {3}' -f $os.Caption,$os.BuildNumber,$ed,$env:PROCESSOR_ARCHITECTURE))
$sac=Read-Value 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' 'VerifiedAndReputablePolicyState'
$lines.Add(('Smart App Control state value: {0} (0 = off, 1 = on, 2 = evaluation; "not there" = this Windows has none)' -f $sac))
$lines.Add(('SmartScreen for apps and files, Explorer value SmartScreenEnabled: {0}; policy EnableSmartScreen: {1}; policy ShellSmartScreenLevel: {2}' -f (Read-Value 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer' 'SmartScreenEnabled'),(Read-Value 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableSmartScreen'),(Read-Value 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'ShellSmartScreenLevel')))
try{ $p=Get-MpPreference -ErrorAction Stop; $s=Get-MpComputerStatus -ErrorAction Stop
    $lines.Add(('Defender as the machine comes: real-time protection on {0}; cloud protection (MAPSReporting) {1}; sample sending (SubmitSamplesConsent) {2}; unwanted-app protection (PUAProtection) {3}; tamper protection {4}; definitions {5}' -f $s.RealTimeProtectionEnabled,$p.MAPSReporting,$p.SubmitSamplesConsent,$p.PUAProtection,$s.IsTamperProtected,$s.AntivirusSignatureVersion))
}catch{ $lines.Add('Defender: not readable: '+$_.Exception.Message) }
$lines.Add(('Administrator question (UAC): EnableLUA {0}, ConsentPromptBehaviorAdmin {1}; this account is administrator: {2}' -f (Read-Value 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA'),(Read-Value 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'ConsentPromptBehaviorAdmin'),([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)))
$lines.Add(('A browser on the machine: Edge {0}, Chrome {1}' -f (Test-Path "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"),(Test-Path "$env:ProgramFiles\Google\Chrome\Application\chrome.exe")))
foreach($l in $lines){ Write-Host $l }
Write-Host ('::notice title=QA machine settings::{0}' -f (($lines -join ' | ') -replace '[\r\n]',' '))
