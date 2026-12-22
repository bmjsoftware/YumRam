# One-off (never merged), 22 Dec 2026. Runs as its own scheduled task on GitHub's test machine, apart from GitHub's own
# programs, so it keeps writing when they stop. It only watches; the one thing it does is close YUMRAM after -CloseAfter
# seconds (the CEO's question: does the machine come back when YUMRAM is closed?).
# Everything goes to recorder.txt on the machine every 2 seconds. A short line goes out with the commit every 20 seconds,
# plus Defender's alerts and YUMRAM's lines about its checks. Few lines on purpose: GitHub limits them per hour.
param([Parameter(Mandatory=$true)][string]$Folder)
$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$c = Get-Content -LiteralPath "$Folder\recorder.json" -Raw | ConvertFrom-Json
Remove-Item -LiteralPath "$Folder\recorder.json" -Force   # it holds the run's own short-lived access
$head = @{ Authorization = "Bearer $($c.Token)"; Accept = 'application/vnd.github+json'; 'User-Agent' = 'realtime-relay' }
$dir = $c.Install; $file = "$Folder\recorder.txt"
$queue = New-Object System.Collections.Generic.Queue[string]
function Note([string]$t, [bool]$Send) {
  $l = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $t
  Add-Content -LiteralPath $file -Value $l -Encoding UTF8
  if ($Send) { $queue.Enqueue($l) }
}
function Send-Queue {
  while ($queue.Count) {
    $t = $queue.Peek(); if ($t.Length -gt 140) { $t = $t.Substring(0, 140) }
    $body = @{ state = 'pending'; context = $c.Context; description = $t } | ConvertTo-Json
    try { Invoke-RestMethod -Method Post -Uri $c.Url -Headers $head -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'application/json' -TimeoutSec 8 | Out-Null; [void]$queue.Dequeue() }
    catch { Add-Content -LiteralPath $file -Value ('[{0:HH:mm:ss}] NOT SENT: {1}' -f (Get-Date), $_.Exception.Message); return }
  }
}
function Show-Program([string]$Name, $Procs) {
  # How many run, their priority, and whether every thread of one is suspended.
  $m = @($Procs | Where-Object { $_.ProcessName -like $Name }); if (-not $m.Count) { return 'GONE' }
  return (@($m | ForEach-Object {
    $pr = '?'; try { $pr = [string]$_.PriorityClass } catch { }
    $sus = $false; try { $th = @($_.Threads); $sus = $th.Count -gt 0 -and -not @($th | Where-Object { -not ($_.ThreadState -eq 'Wait' -and $_.WaitReason -eq 'Suspended') }).Count } catch { }
    $pr + $(if ($sus) { '/SUSPENDED' } else { '' })
  }) -join '+')
}

$start = Get-Date; $since = $start.AddSeconds(-5); $lastEvent = 0; $read = 0; $closed = $false; $n = 0; $lastSent = [datetime]::MinValue; $lastState = ''; $rules = 0
$script:Alert = $null; $lastEnd = 0; $lastSys = 0; $lastLog = ''; $looks = @(); $lastLook = [datetime]::MinValue; $netOld = $null; $netAt = Get-Date
auditpol /set /subcategory:"{0CCE922C-69AE-11D9-BED3-505054503030}" /success:enable | Out-Null   # this throw-away machine notes each program that ends
Note ('recorder on its own (PID {0}); {1}' -f $PID, $c.Context) $true
Send-Queue
while (((Get-Date) - $start).TotalSeconds -lt [int]$c.Seconds) {
  # For 60 s after Defender's first alert it looks about once a second and sends every look.
  $fast = $script:Alert -and ((Get-Date) - $script:Alert).TotalSeconds -lt 60
  if ($fast) { Start-Sleep -Milliseconds 300 } else { Start-Sleep 2 }; $n++
  # Which of GitHub's programs ended, with what code, and does Windows restart?
  foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4689; StartTime = $since } -MaxEvents 400 -ErrorAction SilentlyContinue | Where-Object { $_.RecordId -gt $lastEnd } | Sort-Object RecordId)) {
    $lastEnd = $e.RecordId; $x = [string]$e.Properties[6].Value
    if ($x -match 'provjobd|hosted-compute|Runner\.|WindowsAzure|WaAppAgent|MsMpEng') { Note ('ENDED {0:HH:mm:ss.f} {1}, code {2}' -f $e.TimeCreated, (Split-Path $x -Leaf), $e.Properties[4].Value) $true }
  }
  foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1074, 6006, 41, 7031, 7034; StartTime = $since } -ErrorAction SilentlyContinue | Where-Object { $_.RecordId -gt $lastSys } | Sort-Object RecordId)) {
    $lastSys = $e.RecordId; Note ('WINDOWS {0:HH:mm:ss} {1}: {2}' -f $e.TimeCreated, $e.Id, ($e.Message -replace '\s+', ' ')) $true
  }
  if ($fast) { Send-Queue }
  # Processor load, and what went over the network since the last look.
  $cpu = '?'; try { $cpu = [string](Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction Stop).PercentProcessorTime } catch { }
  $net = [double]0; foreach ($i in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) { try { $s = $i.GetIPStatistics(); $net += $s.BytesReceived + $s.BytesSent } catch { } }
  $kb = 0; $now = Get-Date; if ($null -ne $netOld) { $kb = [int](($net - $netOld) / 1024 / [math]::Max(0.5, ($now - $netAt).TotalSeconds)) }; $netOld = $net; $netAt = $now
  $procs = @(Get-Process -ErrorAction SilentlyContinue)
  $beat = -1; try { $beat = [int]((Get-Date) - (Get-Item -LiteralPath "$Folder\beat.txt" -ErrorAction Stop).LastWriteTime).TotalSeconds } catch { }
  $yum = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='YUMRAM.exe'" -ErrorAction SilentlyContinue | Where-Object { [string]$_.CommandLine -like "*$dir*" -or [string]$_.ExecutablePath -like "$dir*" })
  $state = 'YUMRAM {0}, provjobd {1}, agent {2}, worker {3}, listener {4}, test step {5}' -f $yum.Count, (Show-Program 'provjobd*' $procs), (Show-Program 'hosted-compute*' $procs), (Show-Program 'Runner.Worker' $procs), (Show-Program 'Runner.Listener' $procs), $(if ($beat -lt 0) { 'not started' } elseif ($beat -gt 12) { "SILENT for $beat s" } else { 'alive' })
  $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
  $mem = [int]($os.FreePhysicalMemory / 1024)
  $changed = ($state -replace '\d+ s$', '') -ne ($lastState -replace '\d+ s$', '')
  # On the machine: every look. Outside it: every change at once, else one short line every 45 s (every 5 s after an alert)
  # with the looks of that time, 15 s apart: free MB/processor %/network KB per second, and YUMRAM's last log line.
  if (((Get-Date) - $lastLook).TotalSeconds -ge $(if ($fast) { 5 } else { 15 })) { $lastLook = Get-Date; $looks += ('{0}/{1}/{2}' -f $mem, $cpu, $kb) }
  $due = ((Get-Date) - $lastSent).TotalSeconds -ge $(if ($fast) { 5 } else { 45 })
  Note ('{0}; free memory {1} MB, processor {2} %, network {3} KB/s, {4} programs' -f $state, $mem, $cpu, $kb, $procs.Count) $changed
  if (-not $changed -and $due) { $queue.Enqueue(('[{0:HH:mm:ss}] same; {1}; {2}' -f (Get-Date), ($looks -join ' '), $lastLog)) }
  if ($changed -or $due) { $lastSent = Get-Date; $looks = @() }
  $lastState = $state

  foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; StartTime = $since } -ErrorAction SilentlyContinue | Where-Object { $_.RecordId -gt $lastEvent } | Sort-Object RecordId)) {
    $lastEvent = $e.RecordId; $v = @{}
    try { foreach ($d in ([xml]$e.ToXml()).Event.EventData.Data) { $v[[string]$d.Name] = [string]$d.'#text' } } catch { }
    $leaf = ([string]$v['Path']) -split '\\' | Select-Object -Last 1
    Note ('DEFENDER {0:HH:mm:ss} {1} {2} {3} {4} by {5}' -f $e.TimeCreated, $e.Id, $v['Threat Name'], $v['Action Name'], $leaf, (([string]$v['Process Name']) -split '\\' | Select-Object -Last 1)) ($e.Id -in 1006, 1007, 1008, 1116, 1117, 1118, 1119, 5001)
    if ($e.Id -eq 1116 -and -not $script:Alert) { $script:Alert = Get-Date }
    if ($e.Id -in 1116, 1117, 1118, 1119) { Note ('  why: source {0}, type {1}, origin {2}, user {3}, action {4} {5}' -f $v['Source Name'], $v['Type Name'], $v['Origin Name'], (([string]$v['Detection User']) -split '\\' | Select-Object -Last 1), $v['Additional Actions String'], $v['Error Description']) $true }
    if ($e.Id -in 1116, 1117, 1118, 1119) { foreach ($k in $v.Keys) { Add-Content -LiteralPath $file -Value ('      {0} = {1}' -f $k, $v[$k]) } }
  }

  $log = @(); try { $fs = New-Object IO.FileStream("$dir\YUMRAM.log", 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs); $log = @($sr.ReadToEnd() -split "`r?`n" | Where-Object { $_ }); $sr.Dispose() } catch { }
  while ($read -lt $log.Count) {
    $t = $log[$read] -replace '^\[\d{4}-\d\d-\d\d (\d\d:\d\d:\d\d)\.\d+\]', '$1'; $read++; $lastLog = $t
    Note ('LOG ' + $t) ($fast -or $t -match '(?i)threat database|guard|scan|provjob|priority|paus|suspend|balance|stopped|trim|network|firewall|proxy|dns' -and $t -notmatch 'Startup phase|Bootstrap')
  }

  if (-not $closed -and [int]$c.CloseAfter -gt 0 -and (Test-Path -LiteralPath "$Folder\yumram-started.txt") -and ((Get-Date) - (Get-Item -LiteralPath "$Folder\yumram-started.txt").LastWriteTime).TotalSeconds -ge [int]$c.CloseAfter) {
    foreach ($y in $yum) { Stop-Process -Id $y.ProcessId -Force -ErrorAction SilentlyContinue }
    $closed = $true; Note ('*** closed YUMRAM ({0} processes) ***' -f $yum.Count) $true
  }
  Send-Queue
}
Note 'recorder finished' $true
Send-Queue
