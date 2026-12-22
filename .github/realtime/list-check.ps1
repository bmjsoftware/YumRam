# One-off (never merged), 22 Dec 2026, Q-016: does Defender react to YUMRAM's virus list by itself? No YUMRAM is installed.
# Real-time protection and the cloud check are on and confirmed. The zip is unpacked and loaded with the published 5.29.0's
# own code (Core\ClamAv.ps1, Install-YumThreatDbZip), several times, and then Defender scans the unpacked files.
# Nothing is changed in the list, and it is not cut into pieces.
param([Parameter(Mandatory=$true)][string]$Zip, [Parameter(Mandatory=$true)][string]$Source, [Parameter(Mandatory=$true)][string]$Out, [int]$Times = 4)
$ErrorActionPreference = 'Continue'
if ([string]$env:GITHUB_ACTIONS -ne 'true') { throw 'This runs only on a GitHub Actions machine, never on a PC.' }
New-Item -ItemType Directory $Out -Force | Out-Null
$file = Join-Path $Out 'list-check.txt'
function Say([string]$t) { $l = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $t; Write-Host $l; Add-Content -LiteralPath $file -Value $l -Encoding UTF8 }

$script:Since = Get-Date; $script:LastEvent = 0; $script:Alerts = 0
function Show-Defender([string]$When) {
  Start-Sleep 5
  $new = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; StartTime = $script:Since } -ErrorAction SilentlyContinue |
    Where-Object { $_.RecordId -gt $script:LastEvent -and $_.Id -in 1006, 1007, 1008, 1015, 1116, 1117, 1118, 1119 } | Sort-Object RecordId)
  if (-not $new.Count) { Say ('{0}: Defender reported nothing' -f $When); return }
  foreach ($e in $new) {
    $script:LastEvent = $e.RecordId; $script:Alerts++
    Say ('{0}: DEFENDER event {1} at {2:HH:mm:ss}' -f $When, $e.Id, $e.TimeCreated)
    # Everything Defender itself writes about it: is a rule or a part of the file named?
    try { foreach ($d in ([xml]$e.ToXml()).Event.EventData.Data) { if ([string]$d.'#text') { Say ('    {0} = {1}' -f $d.Name, $d.'#text') } } } catch { Say ('    ' + $e.Message) }
  }
}

$os = [Environment]::OSVersion.VersionString
Say ('machine: {0}, image {1}' -f $os, $env:ImageOS)
Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples
foreach ($x in @((Get-MpPreference).ExclusionPath)) { if ($x) { Remove-MpPreference -ExclusionPath $x } }
Start-Sleep 20
$mp = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
$cloud = (& $mp -ValidateMapsConnection 2>&1 | Out-String).Trim() -replace '\s+', ' '
$st = Get-MpComputerStatus
Say ('real-time {0}, behavior {1}, on access {2}; definitions {3}; exclusions left {4}' -f $st.RealTimeProtectionEnabled, $st.BehaviorMonitorEnabled, $st.OnAccessProtectionEnabled, $st.AntivirusSignatureVersion, @((Get-MpPreference).ExclusionPath | Where-Object { $_ }).Count)
Say ('cloud: {0}' -f $cloud)
if (-not $st.RealTimeProtectionEnabled -or $cloud -notmatch 'success') { Say 'NO RESULT: protection or the cloud check is not on here'; exit 3 }

Say ('list: {0} bytes, SHA-256 {1}' -f (Get-Item -LiteralPath $Zip).Length, (Get-FileHash -LiteralPath $Zip -Algorithm SHA256).Hash.ToLowerInvariant())

# YUMRAM's own code from the published version, with its data in a throw-away folder.
. (Join-Path $Source 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging = $false
$data = Join-Path $Out 'data'; New-Item -ItemType Directory $data -Force | Out-Null
$script:Yum.ConfigDirectory = $data; $script:Yum.ConfigFile = Join-Path $data 'config.json'
Show-Defender 'before the list'

for ($i = 1; $i -le $Times; $i++) {
  try { $m = Install-YumThreatDbZip -Zip $Zip; Say ('try {0}: installed by YUMRAM''s own code, version {1}, {2} rule files' -f $i, $m.Version, $m.RuleFiles) }
  catch { Say ('try {0}: NOT INSTALLED: {1}' -f $i, $_.Exception.Message) }
  Show-Defender ('try {0}' -f $i)
}

# A plain unpack and a scan of the folder on request.
$plain = Join-Path $Out 'plain'
try { Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $plain); Say ('plain unpack: {0} files' -f @(Get-ChildItem -LiteralPath $plain -File).Count) } catch { Say ('plain unpack: {0}' -f $_.Exception.Message) }
Show-Defender 'plain unpack'
foreach ($f in @(Get-ChildItem -LiteralPath $plain -Filter '*yaraforge*' -ErrorAction SilentlyContinue)) {
  try { Say ('rules file: {0}, {1} bytes, SHA-256 {2}' -f $f.Name, $f.Length, (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()) } catch { Say ('rules file {0}: {1}' -f $f.Name, $_.Exception.Message) }
}
$scan = (& $mp -Scan -ScanType 3 -File $plain -DisableRemediation 2>&1 | Out-String).Trim() -replace '\s+', ' '
Say ('folder scan: exit {0}: {1}' -f $LASTEXITCODE, $scan)
Show-Defender 'folder scan'
Say ('files in the installed list now: {0}' -f @(Get-ChildItem -LiteralPath (Join-Path $data 'threat-db') -File -ErrorAction SilentlyContinue).Count)
Say ('SUMMARY: {0} Defender alerts' -f $script:Alerts)
exit 0
