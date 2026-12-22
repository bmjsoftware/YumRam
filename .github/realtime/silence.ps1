# One-off (never merged), 22 Dec 2026: what makes GitHub's test machine go silent after YUMRAM starts? Installs and starts the
# published 5.29.0 with one feature switched off at a time (QA's list), and lets recorder.ps1 watch from outside GitHub's
# own programs. Runs with a feature off never count as a pass for the default setup.
param([string]$Mode, [string]$Protection, [string]$Setup, [string]$Folder, [string]$Context, [int]$CloseAfter = 180, [int]$Seconds = 480)
$ErrorActionPreference = 'Continue'
if ([string]$env:GITHUB_ACTIONS -ne 'true') { throw 'This runs only on a GitHub Actions machine, never on a PC.' }
New-Item -ItemType Directory $Folder -Force | Out-Null
$dir = "$Folder\YUMRAM"
function Say([string]$t) { Write-Host ('[{0:HH:mm:ss}] {1}' -f (Get-Date), $t) }

if ($Protection -eq 'on') {
  Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples
  foreach ($x in @((Get-MpPreference).ExclusionPath)) { if ($x) { Remove-MpPreference -ExclusionPath $x } }
  Start-Sleep 20
}
$cloud = (& (Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe') -ValidateMapsConnection 2>&1 | Out-String).Trim() -replace '\s+', ' '
Say ('protection wanted {0}; real-time {1}; cloud: {2}' -f $Protection, (Get-MpComputerStatus).RealTimeProtectionEnabled, $cloud)
foreach ($f in @(Get-ChildItem -Path "$env:TEMP\provjobd*", "$env:SystemRoot\Temp\provjobd*" -ErrorAction SilentlyContinue)) { Say ('before YUMRAM: {0}, {1} bytes, made {2:HH:mm:ss}' -f $f.FullName, $f.Length, $f.CreationTime) }
$all = @(Get-CimInstance Win32_Process); $by = @{}; foreach ($p in $all) { $by[[int]$p.ProcessId] = $p }
$chain = @(); $at = $PID; for ($i = 0; $i -lt 12 -and $by.ContainsKey([int]$at); $i++) { $chain += ('{0} ({1})' -f $by[[int]$at].Name, $at); $at = $by[[int]$at].ParentProcessId }
Say ('this test was started by: {0}' -f ($chain -join ' < '))

# The recorder runs as a scheduled task of the system account: not a child of GitHub's programs.
$cfg = [ordered]@{ Token = $env:RELAY_TOKEN; Url = "https://api.github.com/repos/$env:GITHUB_REPOSITORY/statuses/$env:GITHUB_SHA"; Context = $Context; Install = $dir; CloseAfter = $CloseAfter; Seconds = $Seconds }
[IO.File]::WriteAllText("$Folder\recorder.json", ($cfg | ConvertTo-Json)); $env:RELAY_TOKEN = ''; $env:GH_TOKEN = ''
Copy-Item -LiteralPath "$PSScriptRoot\recorder.ps1" -Destination "$Folder\recorder.ps1"
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -File "{0}\recorder.ps1" -Folder "{0}"' -f $Folder)
Register-ScheduledTask -TaskName 'realtime-recorder' -Action $action -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
Start-ScheduledTask -TaskName 'realtime-recorder'
$w = 0; while (-not (Test-Path "$Folder\recorder.txt") -and $w -lt 30) { Start-Sleep 1; $w++ }
Say ('recorder writing: {0}' -f (Test-Path "$Folder\recorder.txt"))

if ($Mode -notlike 'none*') {
  $p = Start-Process -FilePath $Setup -ArgumentList '/S', "/D=$dir", '/NoLaunch' -PassThru
  if (-not $p.WaitForExit(180000)) { Say 'the installer did not finish'; exit 1 }
  Say ('installer exit {0}; YUMRAM.exe there {1}' -f $p.ExitCode, (Test-Path "$dir\YUMRAM.exe"))
  $set = [ordered]@{ ElevationMode = 'Never'; UpdateCheckEnabled = $false }
  switch ($Mode) {
    'cpu'    { $set.CpuBalanceEnabled = $false }
    'ransom' { $set.RansomGuard = $false }
    'files'  { $set.GuardFiles = $false }
    'guard'  { $set.GuardEnabled = $false }
    'four'   { $set.CpuBalanceEnabled = $false; $set.RansomGuard = $false; $set.GuardFiles = $false; $set.GuardEnabled = $false }
  }
  [IO.File]::WriteAllText("$dir\config.json", ($set | ConvertTo-Json))
  Say ('settings: {0}' -f (($set.Keys | ForEach-Object { '{0}={1}' -f $_, $set[$_] }) -join ', '))
  Start-Process -FilePath "$dir\YUMRAM.exe" -WorkingDirectory $dir
  Set-Content -LiteralPath "$Folder\yumram-started.txt" -Value (Get-Date -Format o)
  Say 'YUMRAM.exe started'
}
$end = (Get-Date).AddSeconds($Seconds); $n = 0
while ((Get-Date) -lt $end) {
  Set-Content -LiteralPath "$Folder\beat.txt" -Value (Get-Date -Format o)
  if ($n % 10 -eq 0) { Say 'still here' }
  # The two machines without YUMRAM. "none-quick": Defender's own quick scan, as Windows does it by itself. "none-read":
  # each program that runs outside the Windows folder is read the way YUMRAM's check does (checksum and signature), twice.
  if ($Mode -eq 'none-quick' -and $n -eq 10) { Say 'starting Defender''s own quick scan'; Start-Process -FilePath (Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe') -ArgumentList '-Scan', '-ScanType', '1' -WindowStyle Hidden }
  if ($Mode -eq 'none-read' -and $n -in 10, 18) {
    $files = @(Get-Process -ErrorAction SilentlyContinue | ForEach-Object { try { $_.MainModule.FileName } catch { } } | Where-Object { $_ -and $_ -notlike "$env:SystemRoot\*" } | Sort-Object -Unique)
    foreach ($f in $files) { try { [void](Get-FileHash -LiteralPath $f -Algorithm SHA256 -ErrorAction Stop); [void](Get-AuthenticodeSignature -LiteralPath $f -ErrorAction Stop) } catch { Say ('could not read {0}: {1}' -f (Split-Path $f -Leaf), $_.Exception.Message) } }
    Say ('read {0} running programs once' -f $files.Count)
  }
  $n++; Start-Sleep 3
}
Start-Sleep 15
Say 'finished; the recorder''s file:'
Get-Content -LiteralPath "$Folder\recorder.txt" | ForEach-Object { Write-Host $_ }
exit 0
