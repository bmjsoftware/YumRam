# One-off (never merged), 22 Dec 2026, for the design of Q-019: what does looking for games cost in processor time when
# nothing else of YUMRAM's telemetry runs? Runs YUMRAM's own Core\TelemetryWorker.ps1 (the "Aux" worker, which looks for
# games) in a process of its own, without the graphics reading, and compares it with the same worker not looking.
param([Parameter(Mandatory=$true)][string]$Source, [double]$Interval = 0, [int]$Seconds = 300, [string]$Out = '')
$ErrorActionPreference = 'Stop'
if ($Interval -gt 0) {
  # One worker, as YUMRAM starts it, with this interval.
  $raw = [IO.File]::ReadAllText((Join-Path $Source 'Config\default-config.json')) | ConvertFrom-Json
  $config = @{}; foreach ($p in $raw.PSObject.Properties) { $config[$p.Name] = $p.Value }
  $config['GameDetectionIntervalSeconds'] = $Interval
  $cache = [hashtable]::Synchronized(@{ UiWantsGpu = $false })
  $stop = New-Object System.Threading.ManualResetEventSlim($false)
  $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'MTA'; $rs.Open()
  $ps = [powershell]::Create(); $ps.Runspace = $rs
  [void]$ps.AddScript([IO.File]::ReadAllText((Join-Path $Source 'Core\TelemetryWorker.ps1')))
  [void]$ps.AddArgument($cache); [void]$ps.AddArgument($config); [void]$ps.AddArgument($stop); [void]$ps.AddArgument('Aux')
  $run = $ps.BeginInvoke()
  Start-Sleep 30   # the first look reads every program's path once; that is the start, not the lasting cost
  $me = [Diagnostics.Process]::GetCurrentProcess(); $me.Refresh(); $a = $me.TotalProcessorTime.TotalMilliseconds; $first = $a; $w = [Diagnostics.Stopwatch]::StartNew()
  Start-Sleep $Seconds
  $me.Refresh(); $b = $me.TotalProcessorTime.TotalMilliseconds; $ms = $w.Elapsed.TotalMilliseconds
  $line = 'every {0} s: {1:N1} ms of processor time per second = {2:N2} % of one core, {3:N3} % of this PC; {4:N0} MB; start-up {5:N0} ms; still running {6}; programs {7}' -f $Interval, (($b - $a) / ($ms / 1000)), (100 * ($b - $a) / $ms), (100 * ($b - $a) / $ms / [Environment]::ProcessorCount), ($me.WorkingSet64 / 1MB), $first, (-not $run.IsCompleted), @([Diagnostics.Process]::GetProcesses()).Count
  Add-Content -LiteralPath $Out -Value $line
  $stop.Set(); exit 0
}
$file = Join-Path $env:RUNNER_TEMP 'cost.txt'
# 100000 = never looks within the test: the worker's own idle cost.
foreach ($i in 100000, 2, 5, 10) {
  Start-Process -FilePath powershell.exe -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Source', $Source, '-Interval', $i, '-Seconds', $Seconds, '-Out', $file -Wait
}
Get-Content -LiteralPath $file
Get-Content -LiteralPath $file | Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding UTF8
