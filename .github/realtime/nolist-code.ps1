# One-off (never merged), 22 Dec 2026, CEO's question: what does a new install do, and say, when the virus list can't be
# downloaded at all? Runs the published 5.29.0's own code with its data in an empty folder. Two cases: the download place
# can't be reached (hosts file of this throw-away machine), and the list has been taken offline (a release that isn't there).
# The published list is not touched.
param([Parameter(Mandatory=$true)][string]$Source, [Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference = 'Continue'
if ([string]$env:GITHUB_ACTIONS -ne 'true') { throw 'This runs only on a GitHub Actions machine, never on a PC.' }
New-Item -ItemType Directory $Out -Force | Out-Null
$file = Join-Path $Out 'nolist-code.txt'; $script:Failed = 0
function Say([string]$t) { $l = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $t; Write-Host $l; Add-Content -LiteralPath $file -Value $l -Encoding UTF8 }
function Result([string]$id, [bool]$ok, [string]$t) { if (-not $ok) { $script:Failed++ }; Say ('{0} {1}: {2}' -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $id, $t) }

. (Join-Path $Source 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging = $false
$data = Join-Path $Out 'data'; New-Item -ItemType Directory $data -Force | Out-Null
$script:Yum.ConfigDirectory = $data; $script:Yum.ConfigFile = Join-Path $data 'config.json'
Say ('machine: {0}; list folder: {1}' -f $env:ImageOS, (Get-YumThreatDbFolder))
Result 'L0' ($null -eq (Get-YumThreatDbInfo)) 'no list is installed at the start'

# L1: the place can't be reached.
$hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'; $saved = [IO.File]::ReadAllText($hosts)
try {
  Add-Content -LiteralPath $hosts -Value "`r`n0.0.0.0 github.com`r`n0.0.0.0 api.github.com`r`n0.0.0.0 release-assets.githubusercontent.com`r`n0.0.0.0 objects.githubusercontent.com" -Encoding ASCII
  & ipconfig.exe /flushdns | Out-Null
  $r = Update-YumThreatDb
  Result 'L1' (-not $r.Success -and $null -eq (Get-YumThreatDbInfo)) ('can''t be reached: success {0}; it says: "{1}"' -f $r.Success, $r.Message)
} finally { [IO.File]::WriteAllText($hosts, $saved, [Text.Encoding]::ASCII); & ipconfig.exe /flushdns | Out-Null }

# L2: the list has been taken offline: the server answers, but the release isn't there.
$real = $script:YumThreatDbApi
$script:YumThreatDbApi = $real -replace '/threat-db$', '/threat-db-not-there'
Say ('asked for: {0}' -f $script:YumThreatDbApi)
$r = Update-YumThreatDb
Result 'L2' ($script:YumThreatDbApi -ne $real -and -not $r.Success -and $null -eq (Get-YumThreatDbInfo)) ('taken offline: success {0}; it says: "{1}"' -f $r.Success, $r.Message)
$script:YumThreatDbApi = $real

# L3: what the user reads, and what the scanner still has.
Say ('Security page line: "YUMRAM virus scanner - not fully protected yet. {0} Press Try now."' -f (Get-YumThreatDbMissingNote))
Say ('added to every scan result: " Not a full check: {0}"' -f (Get-YumThreatDbMissingNote))
Result 'L3' ([bool](Get-YumThreatDbMissingNote)) 'YUMRAM says that the list is missing'
$e = Initialize-YumScanEngine -Force
Say ('scanner without the list: {0} rules, {1} fingerprints, {2} problems' -f $e.RuleCount, $e.HashCount, @($e.Report.Problems).Count)
$folder = Join-Path $Out 'scan-me'; New-Item -ItemType Directory $folder -Force | Out-Null; Set-Content -LiteralPath (Join-Path $folder 'note.txt') -Value 'just a note'
$shared = [hashtable]::Synchronized(@{ Files = 0; Current = ''; Phase = ''; Cancel = $false; Kind = 'Folder'; Found = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList)) })
try { $s = Invoke-YumOwnScan -Targets @($folder) -Shared $shared; Result 'L4' ([bool]$s.Success) ('a scan runs without the list: success {0}, {1} file(s), {2} found, message "{3}"' -f $s.Success, $s.Files, @($s.Found).Count, $s.Message) }
catch { Result 'L4' $false ('the scan stopped: {0}' -f $_.Exception.Message) }
$left = @(Get-ChildItem -LiteralPath $env:TEMP -Filter 'yum-tdb-*' -ErrorAction SilentlyContinue).Count
Result 'L5' ($left -eq 0) ('unpacking folders left in Temp: {0}' -f $left)

# L6: when it can be reached again, the list arrives.
$r = Update-YumThreatDb; $i = Get-YumThreatDbInfo
Result 'L6' ([bool]$r.Success -and $null -ne $i -and -not (Get-YumThreatDbMissingNote)) ('reachable again: success {0}; "{1}"' -f $r.Success, $r.Message)
Say ('SUMMARY: {0} failed' -f $script:Failed)
exit $(if ($script:Failed) { 1 } else { 0 })
