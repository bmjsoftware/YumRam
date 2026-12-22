# One-off (never merged). With YUMRAM running, GitHub's test machine goes silent within about a minute; without YUMRAM it does
# not. This installs and starts the published version as usual, and sends out YUMRAM's own log and the state of the
# machine every few seconds, to see the last thing that happened. It changes nothing in YUMRAM.
param([string]$Mode = "yumram", [string]$Setup, [string]$Out, [string]$Protection, [string]$Context, [int]$Minutes = 7)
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
if ($Mode -eq 'yumram') {
  $p = Start-Process -FilePath $Setup -ArgumentList '/S', "/D=$dir", '/NoLaunch' -PassThru
  if (-not $p.WaitForExit(180000)) { Say 'machine' 'the installer did not finish'; Send-Queue; exit 1 }
  Say 'machine' ('installer exit {0}; YUMRAM.exe there {1}' -f $p.ExitCode, (Test-Path "$dir\YUMRAM.exe"))
  [IO.File]::WriteAllText("$dir\config.json", '{"ElevationMode":"Never","UpdateCheckEnabled":false}')
  Send-Queue
  Start-Process -FilePath "$dir\YUMRAM.exe" -WorkingDirectory $dir
  Say 'machine' 'YUMRAM.exe started'
} else { Say 'machine' 'YUMRAM is NOT on this machine; its public virus list will be unpacked once' }

$since = Get-Date; $lastEvent = 0; $n = 0
$read = 0; $cpu0 = @{}; $end = (Get-Date).AddMinutes($Minutes)
while ((Get-Date) -lt $end) {
  Start-Sleep 1; $n++
  if ($Mode -eq 'list' -and $n -eq 5) {
    # What YUMRAM does with its list (Core\ClamAv.ps1): fetch the zip, unpack it into Temp, read the files.
    try {
      $x = "$env:TEMP\list-only"; New-Item -ItemType Directory $x -Force | Out-Null
      Invoke-WebRequest 'https://github.com/bmjsoftware/YumRam/releases/download/threat-db/yumram-threat-db.zip' -OutFile "$x\db.zip" -UseBasicParsing
      Say 'list' 'fetched'
      Add-Type -AssemblyName System.IO.Compression.FileSystem
      [IO.Compression.ZipFile]::ExtractToDirectory("$x\db.zip", "$x\x")
      $all = @(Get-ChildItem "$x\x" -File); Say 'list' ('unpacked, {0} files' -f $all.Count)
      $bad = @(); foreach ($f in $all) { try { [void][IO.File]::ReadAllBytes($f.FullName) } catch { $bad += $f.Name } }
      Say 'list' ('read; not readable: {0} {1}' -f $bad.Count, (($bad | Select-Object -First 3) -join ', '))
    } catch { Say 'list' ('stopped: {0}' -f $_.Exception.Message) }
  }
  $log = @(); try { $fs = New-Object IO.FileStream("$dir\YUMRAM.log", 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs); $log = @($sr.ReadToEnd() -split "`r?`n" | Where-Object { $_ }); $sr.Dispose() } catch { }
  while ($read -lt $log.Count) { Say 'YUMRAM.log' ($log[$read] -replace '^\[\d{4}-\d\d-\d\d (\d\d:\d\d:\d\d)\.\d+\]', '$1'); $read++ }
  # What Defender says it found and did.
  foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; StartTime = $since } -ErrorAction SilentlyContinue | Where-Object { $_.RecordId -gt $lastEvent } | Sort-Object RecordId)) {
    $lastEvent = $e.RecordId; $v = @{}
    try { foreach ($d in ([xml]$e.ToXml()).Event.EventData.Data) { $v[[string]$d.Name] = [string]$d.'#text' } } catch { }
    Say 'defender' ('{0:HH:mm:ss} id {1} {2} | {3} | {4} | by {5} {6}' -f $e.TimeCreated, $e.Id, $v['Threat Name'], $v['Action Name'], (([string]$v['Path']) -split '\\' | Select-Object -Last 1), (([string]$v['Process Name']) -split '\\' | Select-Object -Last 1), $v['Error Description'])
  }
  $procs = @(Get-Process -ErrorAction SilentlyContinue)
  $busy = @($procs | Where-Object { $_.CPU } | ForEach-Object { $was = [double]$cpu0[$_.Id]; [pscustomobject]@{ N = $_.ProcessName; D = $_.CPU - $was } } | Sort-Object D -Descending | Select-Object -First 2 | ForEach-Object { '{0} {1:N0}s' -f $_.N, $_.D })
  $cpu0 = @{}; foreach ($x1 in $procs) { if ($x1.CPU) { $cpu0[$x1.Id] = $x1.CPU } }
  Say 'machine' ('provjobd {0}, runner {1}, agent {2}, all {3}; busy: {4}' -f @($procs | Where-Object { $_.ProcessName -like 'provjobd*' }).Count, @($procs | Where-Object { $_.ProcessName -like 'Runner.*' }).Count, @($procs | Where-Object { $_.ProcessName -like 'hosted-compute*' }).Count, $procs.Count, ($busy -join ', '))
  Send-Queue
}
Say 'machine' ('finished; YUMRAM running {0}' -f [bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir\App*" }))
Send-Queue
exit 0
