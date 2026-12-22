# One-off: which one problem does the scanner name when it has only YUMRAM's own rules?
param([Parameter(Mandatory=$true)][string]$Source)
if ([string]$env:GITHUB_ACTIONS -ne 'true') { throw 'This runs only on a GitHub Actions machine, never on a PC.' }
. (Join-Path $Source 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging = $false
$e = Initialize-YumScanEngine -Force
Write-Host ('rules {0}, skipped {1}, files {2}' -f $e.RuleCount, $e.Report.Skipped, $e.Report.Files)
$e.Report.Problems | ForEach-Object { Write-Host ('problem: {0}' -f $_) }
