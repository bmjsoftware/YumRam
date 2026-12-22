# One-off (never merged), 22 Dec 2026: what makes GitHub's test machine go silent after YUMRAM starts? Installs and starts the
# published 5.29.0 with one feature switched off at a time (QA's list), and lets recorder.ps1 watch from outside GitHub's
# own programs. Runs with a feature off never count as a pass for the default setup.
param([string]$Mode, [string]$Source, [string]$Protection, [string]$Setup, [string]$Folder, [string]$Context, [int]$CloseAfter = 180, [int]$Seconds = 480)
$ErrorActionPreference = 'Continue'
if ([string]$env:GITHUB_ACTIONS -ne 'true') { throw 'This runs only on a GitHub Actions machine, never on a PC.' }
New-Item -ItemType Directory $Folder -Force | Out-Null
$dir = "$Folder\YUMRAM"
# "user": YUMRAM installed and started by a normal Windows account that is no administrator, watched for 13 minutes and not
# closed (approved by the CEO on 22 Dec). Its own line: never a pass for the default start.
$as = @{}
# "nolist": the same normal account, but the place the virus list comes from can't be reached for the first 22 minutes.
$noList = $Mode -eq 'nolist'; if ($noList) { $Mode = 'user' }
if ($Mode -eq 'user') { $dir = 'C:\yumtest\YUMRAM'; $CloseAfter = 0; $Seconds = $(if ($noList) { 2400 } else { 780 }) }
# The comparison for Q-111: the same length and steps with YUMRAM ('full'), without it ('none') and without its look at the running programs ('nometa').
if ($Mode -in 'none', 'full', 'nometa') { $CloseAfter = 0; $Seconds = 660 }   # the whole 5.29.0 as usual, only Start-YumProcessMetaWarmup skipped: a comparison, never a pass
$hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'; $saved = [IO.File]::ReadAllText($hosts); $blocked = $false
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

if ($Mode -like 'part-*') {
  # One piece of 5.29.0's own code by itself, no window and no installation (part.ps1).
  New-Item -ItemType Directory $dir -Force | Out-Null
  Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'part.ps1'), '-Source', $Source, '-Folder', $dir, '-Part', ($Mode -replace '^part-', '') -WindowStyle Hidden
  Set-Content -LiteralPath "$Folder\yumram-started.txt" -Value (Get-Date -Format o)
  Say 'the piece started'
}
elseif ($Mode -notlike 'none*') {
  if ($Mode -eq 'user') {
    # An account that exists only on this throw-away machine; its password is made here and never shown.
    $word = ConvertTo-SecureString ([guid]::NewGuid().ToString('N') + 'aA1!') -AsPlainText -Force
    New-LocalUser -Name 'yumtest' -Password $word -ErrorAction Stop | Out-Null
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member 'yumtest' -ErrorAction SilentlyContinue   # Users, not Administrators
    New-Item -ItemType Directory 'C:\yumtest' -Force | Out-Null
    & icacls.exe 'C:\yumtest' /grant 'yumtest:(OI)(CI)F' | Out-Null
    Copy-Item -LiteralPath $Setup -Destination 'C:\yumtest\setup.exe'; $Setup = 'C:\yumtest\setup.exe'
    $as = @{ Credential = (New-Object Management.Automation.PSCredential("$env:COMPUTERNAME\yumtest", $word)); WorkingDirectory = 'C:\yumtest' }
    $admins = @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*\yumtest' }).Count
    Say ('normal account made; administrator: {0}' -f ($admins -gt 0))
  }
  $p = Start-Process -FilePath $Setup -ArgumentList '/S', "/D=$dir", '/NoLaunch' -PassThru @as
  if (-not $p) { Say 'the installer did not start'; exit 1 }
  if (-not $p.WaitForExit(180000)) { Say 'the installer did not finish'; exit 1 }
  Say ('installer exit {0}; YUMRAM.exe there {1}' -f $p.ExitCode, (Test-Path "$dir\YUMRAM.exe"))
  $set = [ordered]@{ ElevationMode = 'Never'; UpdateCheckEnabled = $false }
  if ($Mode -eq 'nometa') {
    $d = "$dir\UI\Dialogs.ps1"; $t = [IO.File]::ReadAllText($d); $n = $t.Replace('function Start-YumProcessMetaWarmup {', "function Start-YumProcessMetaWarmup {`r`n    return")
    if ($n.Length -eq $t.Length) { Say 'the function was not found'; exit 1 }
    [IO.File]::WriteAllText($d, $n, (New-Object Text.UTF8Encoding $true)); Say 'changed on this machine only: Start-YumProcessMetaWarmup does nothing'
  }
  switch ($Mode) {
    'cpu'    { $set.CpuBalanceEnabled = $false }
    'ransom' { $set.RansomGuard = $false }
    'files'  { $set.GuardFiles = $false }
    'guard'  { $set.GuardEnabled = $false }
    'four'   { $set.CpuBalanceEnabled = $false; $set.RansomGuard = $false; $set.GuardFiles = $false; $set.GuardEnabled = $false }
  }
  [IO.File]::WriteAllText("$dir\config.json", ($set | ConvertTo-Json))
  Say ('settings: {0}' -f (($set.Keys | ForEach-Object { '{0}={1}' -f $_, $set[$_] }) -join ', '))
  if ($noList) {
    # Only this throw-away machine: YUMRAM can ask what is published (api.github.com), but not download it.
    Add-Content -LiteralPath $hosts -Value "`r`n0.0.0.0 github.com`r`n0.0.0.0 release-assets.githubusercontent.com`r`n0.0.0.0 objects.githubusercontent.com" -Encoding ASCII
    & ipconfig.exe /flushdns | Out-Null; $blocked = $true; Say 'the list can not be downloaded from now on'
  }
  $as['WorkingDirectory'] = $dir
  Start-Process -FilePath "$dir\YUMRAM.exe" @as
  Set-Content -LiteralPath "$Folder\yumram-started.txt" -Value (Get-Date -Format o)
  Say 'YUMRAM.exe started'
  if ($Mode -eq 'user') {
    Start-Sleep 8
    foreach ($q in @(Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $PID -and ([string]$_.CommandLine -like '*yumtest*') })) { Say ('running: {0} ({1}) as {2}' -f $q.Name, $q.ProcessId, (Invoke-CimMethod -InputObject $q -MethodName GetOwner).User) }
  }
}
$end = (Get-Date).AddSeconds($Seconds); $n = 0
while ((Get-Date) -lt $end) {
  Set-Content -LiteralPath "$Folder\beat.txt" -Value (Get-Date -Format o)
  if ($n % 10 -eq 0) { Say 'still here' }
  if ($blocked -and (($end - (Get-Date)).TotalSeconds -lt 1080)) { [IO.File]::WriteAllText($hosts, $saved, [Text.Encoding]::ASCII); & ipconfig.exe /flushdns | Out-Null; $blocked = $false; Say 'the list can be downloaded again' }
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
if ($noList) { $t = 'C:\Users\yumtest\AppData\Local\Temp'; Say ('unpacking folders left in Temp: {0}; list files installed: {1}' -f @(Get-ChildItem -LiteralPath $t -Filter 'yum-tdb-*' -Force -ErrorAction SilentlyContinue).Count, @(Get-ChildItem -LiteralPath "$dir\threat-db" -File -ErrorAction SilentlyContinue).Count) }
if ($Mode -eq 'user') { New-Item -ItemType Directory "$Folder\YUMRAM" -Force | Out-Null; Copy-Item -LiteralPath "$dir\YUMRAM.log" -Destination "$Folder\YUMRAM\YUMRAM.log" -ErrorAction SilentlyContinue }
Say 'finished; the recorder''s file:'
Get-Content -LiteralPath "$Folder\recorder.txt" | ForEach-Object { Write-Host $_ }
exit 0
