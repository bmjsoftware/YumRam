# One-off (never merged). Runs inside QA's Tests/Ci/RealtimeRun5293.ps1 in place of its case RT2: the same machine, the same
# protection and the same waiting, but YUMRAM is never installed or started. Whatever is detected here is not from YUMRAM.
Say 'CONTROL: YUMRAM is not installed and not started on this machine; watching for 7 minutes'
$t0 = (Get-Date).AddSeconds(-5); $seen = @{}
$end = (Get-Date).AddMinutes(7); $n = 0
while ((Get-Date) -lt $end) {
  Start-Sleep 30; $n++
  if ($n -eq 3) {
    foreach ($p in @(Get-Process -Name 'provjobd*' -ErrorAction SilentlyContinue)) {
      Say ('CONTROL: now reading {0} once' -f (Split-Path $p.Path -Leaf))
      try { Say ('CONTROL: read, SHA-256 {0}' -f (Get-FileHash -LiteralPath $p.Path -Algorithm SHA256).Hash) } catch { Say ('CONTROL: could not be read: {0}' -f $_.Exception.Message) }
    }
  }
  foreach ($d in @(Get-Detections $t0)) {
    $k = [string]$d.ThreatID + '|' + [string]$d.InitialDetectionTime
    if (-not $seen.ContainsKey($k)) {
      $seen[$k] = $true
      Say ('CONTROL: DETECTION {0} at {1:HH:mm:ss} on {2}' -f (Get-ThreatName $d), $d.InitialDetectionTime, (Split-Path ([string]@($d.Resources)[0]) -Leaf))
      Say ('CONTROL: found in process {0}' -f $d.ProcessName)
    }
  }
  Say ('CONTROL: check {0}: provjobd processes running {1}' -f $n, @(Get-Process -Name 'provjobd*' -ErrorAction SilentlyContinue).Count)
}
Say ('CONTROL: finished, {0} detections' -f $seen.Count)
