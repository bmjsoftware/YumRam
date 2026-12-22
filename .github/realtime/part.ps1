# One-off (never merged), 22 Dec 2026, CEO's question: what does YUMRAM open or read from running programs in its first
# 25 seconds? Runs one piece of the published 5.29.0's own code, unchanged, without its window or anything else.
#   load:     only loads the code (the comparison)
#   open:     asks each running program for its file name, as the checks do; reads no file
#   identity: what the background worker does 1 second after the start (Core\Controller.ps1): the largest programs, their
#             file name, version and signature, and then the memory estimate
param([Parameter(Mandatory=$true)][string]$Source, [Parameter(Mandatory=$true)][string]$Folder, [Parameter(Mandatory=$true)][ValidateSet('load','open','identity')][string]$Part)
$ErrorActionPreference = 'Continue'
if ([string]$env:GITHUB_ACTIONS -ne 'true') { throw 'This runs only on a GitHub Actions machine, never on a PC.' }
$log = Join-Path $Folder 'YUMRAM.log'   # the recorder reads this file
function Say([string]$t) { Add-Content -LiteralPath $log -Value ('[{0:yyyy-MM-dd HH:mm:ss.fff}] scan part: {1}' -f (Get-Date), $t) -Encoding UTF8 }
Say ('{0}: start' -f $Part)
. (Join-Path $Source 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging = $false
Say 'code loaded'
Start-Sleep 30
if ($Part -eq 'open') {
  $n = 0; foreach ($p in [Diagnostics.Process]::GetProcesses()) { try { if ($p.MainModule.FileName) { $n++ } } catch { } finally { $p.Dispose() } }
  Say ('opened {0} running programs, read no file' -f $n)
}
if ($Part -eq 'identity') {
  $big = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.WorkingSet64 -ge 128MB } | Sort-Object WorkingSet64 -Descending | ForEach-Object { '{0} {1:N0}' -f $_.ProcessName, ($_.WorkingSet64 / 1MB) })
  Say ('provjobd {1:N0} MB; 128 MB and more: {0}' -f ($big -join ', '), ((Get-Process -Name 'provjobd*' -ErrorAction SilentlyContinue | Measure-Object WorkingSet64 -Maximum).Maximum / 1MB))
  try { $c = @(Get-YumFastReclaimCandidates -TopN 16); Say ('first look done, {0} left over' -f $c.Count) } catch { Say ('first look failed: {0}' -f $_.Exception.Message) }
  Say ('provjobd read {0}; files read: {1}' -f [bool]@($script:Yum.IntelligenceIdentityCache.Values | Where-Object { $_.Path -like '*provjobd*' }).Count, (@($script:Yum.IntelligenceIdentityCache.Values | ForEach-Object { '{0} ({1})' -f (Split-Path $_.Path -Leaf), $_.Signature }) -join ', '))
  Start-Sleep 60
  try { [void](Get-YumReachableEstimate); Say 'memory estimate done' } catch { Say ('memory estimate failed: {0}' -f $_.Exception.Message) }
  Say ('provjobd read {0}; files read: {1}' -f [bool]@($script:Yum.IntelligenceIdentityCache.Values | Where-Object { $_.Path -like '*provjobd*' }).Count, (@($script:Yum.IntelligenceIdentityCache.Values | ForEach-Object { '{0} ({1})' -f (Split-Path $_.Path -Leaf), $_.Signature }) -join ', '))
}
Say 'part done, staying open'
Start-Sleep 1200
