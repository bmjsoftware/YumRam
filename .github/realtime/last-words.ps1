# One-off (never merged). With YUMRAM running, GitHub's test machine goes silent within about a minute; without YUMRAM it does
# not. This installs and starts the published version as usual, and sends out YUMRAM's own log and the state of the
# machine every few seconds, to see the last thing that happened. It changes nothing in YUMRAM.
param([string]$Setup, [string]$Out, [string]$Protection, [string]$Context, [int]$Minutes = 7)
$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
New-Item -ItemType Directory $Out -Force | Out-Null
$url = "https://api.github.com/repos/$env:GITHUB_REPOSITORY/statuses/$env:GITHUB_SHA"
$head = @{ Authorization = "Bearer $env:RELAY_TOKEN"; Accept = 'application/vnd.github+json'; 'User-Agent' = 'realtime-relay' }
$env:RELAY_TOKEN = ''; $env:GH_TOKEN = ''
$queue = New-Object System.Collections.Generic.Queue[object]

function Say([string]$Kind, [string]$Text) {
  $line = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $Text
  Write-Host "$Kind $line"
  Add-Content -LiteralPath "$Out\last-words.txt" -Value "$Kind $line" -Encoding UTF8
  $queue.Enqueue(@{ context = "$Context, $Kind"; line = $line })
}
function Send-Queue {
  while ($queue.Count) {
    $q = $queue.Peek(); $t = $q.line; if ($t.Length -gt 140) { $t = $t.Substring(0, 140) }
    $body = @{ state = 'pending'; context = $q.context; description = $t } | ConvertTo-Json
    try { Invoke-RestMethod -Method Post -Uri $url -Headers $head -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'application/json' -TimeoutSec 8 | Out-Null; [void]$queue.Dequeue() }
    catch { Add-Content -LiteralPath "$Out\last-words.txt" -Value ('not sent at {0:HH:mm:ss}: {1}' -f (Get-Date), $_.Exception.Message); return }
  }
}

if ($Protection -eq 'on') {
  Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples
  foreach ($x in @((Get-MpPreference).ExclusionPath)) { if ($x) { Remove-MpPreference -ExclusionPath $x } }
  Start-Sleep 15
}
Say 'machine' ('protection wanted {0}, real-time is {1}' -f $Protection, (Get-MpComputerStatus).RealTimeProtectionEnabled)

$dir = "$Out\YUMRAM"
$p = Start-Process -FilePath $Setup -ArgumentList '/S', "/D=$dir", '/NoLaunch' -PassThru
if (-not $p.WaitForExit(180000)) { Say 'machine' 'the installer did not finish'; Send-Queue; exit 1 }
Say 'machine' ('installer exit {0}; YUMRAM.exe there {1}' -f $p.ExitCode, (Test-Path "$dir\YUMRAM.exe"))
[IO.File]::WriteAllText("$dir\config.json", '{"ElevationMode":"Never","UpdateCheckEnabled":false}')
Send-Queue
Start-Process -FilePath "$dir\YUMRAM.exe" -WorkingDirectory $dir
Say 'machine' 'YUMRAM.exe started'

$read = 0; $cpu0 = @{}; $end = (Get-Date).AddMinutes($Minutes)
while ((Get-Date) -lt $end) {
  Start-Sleep 4
  $log = @(); try { $fs = New-Object IO.FileStream("$dir\YUMRAM.log", 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs); $log = @($sr.ReadToEnd() -split "`r?`n" | Where-Object { $_ }); $sr.Dispose() } catch { }
  while ($read -lt $log.Count) { Say 'YUMRAM.log' ($log[$read] -replace '^\[\d{4}-\d\d-\d\d (\d\d:\d\d:\d\d)\.\d+\]', '$1'); $read++ }
  $procs = @(Get-Process -ErrorAction SilentlyContinue)
  $busy = @($procs | Where-Object { $_.CPU } | ForEach-Object { $was = [double]$cpu0[$_.Id]; [pscustomobject]@{ N = $_.ProcessName; D = $_.CPU - $was } } | Sort-Object D -Descending | Select-Object -First 2 | ForEach-Object { '{0} {1:N0}s' -f $_.N, $_.D })
  $cpu0 = @{}; foreach ($x in $procs) { if ($x.CPU) { $cpu0[$x.Id] = $x.CPU } }
  $agent = @($procs | Where-Object { $_.ProcessName -like 'Runner.*' -or $_.ProcessName -like 'provjobd*' -or $_.ProcessName -like 'hosted-compute*' } | ForEach-Object { '{0} {1}' -f ($_.ProcessName -replace '\.exe\d+$', ''), $_.PriorityClass })
  $free = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1024)
  Say 'machine' ('free {0} MB; busy: {1}; agent: {2}' -f $free, ($busy -join ', '), ($agent -join ', '))
  Send-Queue
}
Say 'machine' ('finished; YUMRAM running {0}' -f [bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*" }))
Send-Queue
exit 0
