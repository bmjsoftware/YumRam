# One-off (never merged), 22 Dec 2026, for the deciding test. When GitHub's own programs stop, the job's log stops too.
# This runs as its own scheduled task and sends the main lines of QA's result file out with the commit, so they can still
# be read. It only reads: QA's text file and Defender's event list. It changes nothing on the machine.
param([Parameter(Mandatory=$true)][string]$Folder)
$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$c = Get-Content -LiteralPath "$Folder\lines-out.json" -Raw | ConvertFrom-Json
Remove-Item -LiteralPath "$Folder\lines-out.json" -Force   # it holds the run's own short-lived access
$head = @{ Authorization = "Bearer $($c.Token)"; Accept = 'application/vnd.github+json'; 'User-Agent' = 'realtime-relay' }
$queue = New-Object System.Collections.Generic.Queue[string]
$read = 0; $lastEvent = 0; $start = Get-Date
Set-Content -LiteralPath "$Folder\ready.txt" -Value 'ready'
while (((Get-Date) - $start).TotalMinutes -lt [int]$c.Minutes) {
  Start-Sleep 2
  $lines = @(); if (Test-Path -LiteralPath $c.File) { $lines = @(Get-Content -LiteralPath $c.File -ErrorAction SilentlyContinue) }
  while ($read -lt $lines.Count) {
    $t = [string]$lines[$read]; $read++
    if ($t -match '\] (PASS|FAIL|DATED|PHASE|SUMMARY)|DEFENDER DETECTION|setup SHA-256|could not|not set up|Stopping') { $queue.Enqueue($t) }
  }
  # Defender's own list as well: found (1116), acted (1117-1119), protection off or on (5001, 5000), restarted (5017), updated (2014).
  foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 1006, 1007, 1008, 1116, 1117, 1118, 1119, 2014, 5000, 5001, 5017; StartTime = $start } -ErrorAction SilentlyContinue | Where-Object { $_.RecordId -gt $lastEvent } | Sort-Object RecordId)) {
    $lastEvent = $e.RecordId; $v = @{}
    try { foreach ($d in ([xml]$e.ToXml()).Event.EventData.Data) { $v[[string]$d.Name] = [string]$d.'#text' } } catch { }
    $path = [string]$v['Path']; if ($path.Length -gt 60) { $path = '...' + $path.Substring($path.Length - 57) }
    $queue.Enqueue(('[{0:HH:mm:ss}] EVENT {1} {2} {3} {4}' -f $e.TimeCreated, $e.Id, $v['Threat Name'], $v['Action Name'], $path))
  }
  while ($queue.Count) {
    $t = $queue.Peek(); if ($t.Length -gt 140) { $t = $t.Substring(0, 140) }
    $body = @{ state = 'pending'; context = $c.Context; description = $t } | ConvertTo-Json
    try { Invoke-RestMethod -Method Post -Uri $c.Url -Headers $head -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'application/json' -TimeoutSec 8 | Out-Null; [void]$queue.Dequeue() }
    catch { break }   # again in 2 seconds
  }
}
