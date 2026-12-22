# One-off (never merged), 22 Dec 2026, QA's question on Q-019: what does YUMRAM cost while nothing happens, the published
# 5.29.0 against the joined 5.29.3 build? Both on the same machine, one after the other, each as its own copy of the code,
# started like YUMRAM.exe starts it, with the same settings. 4 minutes to settle, then 10 minutes measured.
# Counted: YUMRAM's own process and every process it started, looked at every 2 seconds.
param([Parameter(Mandatory=$true)][string]$Old, [Parameter(Mandatory=$true)][string]$New, [Parameter(Mandatory=$true)][ValidateSet('old-first','new-first')][string]$Order, [int]$Settle = 240, [int]$Seconds = 600)
$ErrorActionPreference = 'Stop'
if ([string]$env:GITHUB_ACTIONS -ne 'true') { throw 'This runs only on a GitHub Actions machine, never on a PC.' }
function Say([string]$t) { Write-Host ('[{0:HH:mm:ss}] {1}' -f (Get-Date), $t) }
function Get-Tree([int]$Root) {
  $all = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId -ErrorAction SilentlyContinue)
  $ids = New-Object 'System.Collections.Generic.HashSet[int]'; [void]$ids.Add($Root)
  do { $n = $ids.Count; foreach ($p in $all) { if ($ids.Contains([int]$p.ParentProcessId)) { [void]$ids.Add([int]$p.ProcessId) } } } while ($ids.Count -gt $n)
  return @($ids)
}
$rows = @()
$list = @(@('5.29.0', $Old), @('5.29.3 joined', $New)); if ($Order -eq 'new-first') { [array]::Reverse($list) }
foreach ($v in $list) {
  $name = $v[0]; $dir = Join-Path $env:RUNNER_TEMP ('idle-' + ($name -replace '\W', ''))
  Copy-Item -LiteralPath $v[1] -Destination $dir -Recurse; Remove-Item -LiteralPath (Join-Path $dir '.git') -Recurse -Force -ErrorAction SilentlyContinue
  [IO.File]::WriteAllText((Join-Path $dir 'config.json'), '{"ElevationMode":"Never","UpdateCheckEnabled":false}')
  $p = Start-Process -FilePath powershell.exe -ArgumentList '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ('"' + (Join-Path $dir 'App\YUMRAM.ps1') + '"') -WorkingDirectory $dir -WindowStyle Hidden -PassThru
  Say ('{0} started, PID {1}' -f $name, $p.Id)
  Start-Sleep $Settle
  $first = @{}; $last = @{}; $mem = New-Object System.Collections.Generic.List[double]; $w = [Diagnostics.Stopwatch]::StartNew(); $start = Get-Date
  while ($w.Elapsed.TotalSeconds -lt $Seconds) {
    $sum = 0.0
    foreach ($id in (Get-Tree $p.Id)) {
      try {
        $q = [Diagnostics.Process]::GetProcessById($id); $k = '{0}|{1}|{2}' -f $id, $q.StartTime.Ticks, $q.ProcessName; $t = $q.TotalProcessorTime.TotalMilliseconds
        if (-not $first.ContainsKey($k)) { $first[$k] = $(if ($q.StartTime -gt $start) { 0.0 } else { $t }) }
        $last[$k] = $t; $sum += $q.PrivateMemorySize64 / 1MB; $q.Dispose()
      } catch { }
    }
    $mem.Add($sum); Start-Sleep 2
  }
  $secs = $w.Elapsed.TotalSeconds; $cpu = 0.0; foreach ($k in $last.Keys) { $cpu += $last[$k] - $first[$k] }
  $alive = -not $p.HasExited
  $log = Join-Path $dir 'YUMRAM.log'; $err = 0; if (Test-Path -LiteralPath $log) { $err = @(Get-Content -LiteralPath $log | Where-Object { $_ -match '(?i)\berror\b|failed' }).Count }
  $rows += ('{0}: {1:N1} ms of processor time per second = {2:N2} % of one core, {3:N3} % of this PC; memory {4:N0} MB on average, {5:N0} at most; {6:N0} s measured; still running {7}; processes seen {8}; log lines with an error {9}' -f $name, ($cpu / $secs), ($cpu / $secs / 10), ($cpu / $secs / 10 / [Environment]::ProcessorCount), ($mem | Measure-Object -Average).Average, ($mem | Measure-Object -Maximum).Maximum, $secs, $alive, $last.Count, $err)
  Say $rows[-1]
  foreach ($k in @($last.Keys | Sort-Object { $first[$_] - $last[$_] } | Select-Object -First 6)) { Say ('   {0}: {1:N0} ms' -f ($k -split '\|')[2], ($last[$k] - $first[$k])) }
  foreach ($id in (Get-Tree $p.Id)) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
  Start-Sleep 20
}
Say ('RESULT ({0}, {1} processors)' -f $Order, [Environment]::ProcessorCount); $rows | ForEach-Object { Say $_ }
exit 0
