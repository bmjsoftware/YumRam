#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# CEO, 2026-12-15: Cloudflare's request logs for the results server can hold a sender's IP address, which
# Docs/SHARED-DATA.md says we never keep. Server/wrangler.toml keeps logs AND invocation logs off, the Worker writes no
# logs of its own, and Docs/COMMUNITY.md says to read the setting back after every deploy and that turning logging on
# is a privacy change. This test reads the files only; it contacts nothing.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tomlPath=Join-Path $repoRoot 'Server\wrangler.toml'
Assert-That (Test-Path -LiteralPath $tomlPath) 'Server/wrangler.toml exists.'
# A small TOML reader for this file's shape: [table] / [[array table]] headers and key = value lines.
$tables=@{}; $cur=''
foreach($raw in [IO.File]::ReadAllLines($tomlPath)){
    $line=($raw -replace '\s+#.*$','').Trim(); if(-not $line -or $line.StartsWith('#')){ continue }
    if($line -match '^\[\[?([A-Za-z0-9_.]+)\]?\]$'){ $cur=$Matches[1]; if(-not $tables.ContainsKey($cur)){ $tables[$cur]=@{} }; continue }
    Assert-That ($line -match '^([A-Za-z0-9_]+)\s*=\s*(.+)$') ('Unreadable line in wrangler.toml: '+$raw)
    if(-not $tables.ContainsKey($cur)){ $tables[$cur]=@{} }
    Assert-That (-not $tables[$cur].ContainsKey($Matches[1])) ('{0} is set twice in [{1}].' -f $Matches[1],$cur)
    $tables[$cur][$Matches[1]]=$Matches[2].Trim()
}
function Get-TomlValue([string]$Table,[string]$Key){ if($tables.ContainsKey($Table) -and $tables[$Table].ContainsKey($Key)){ return [string]$tables[$Table][$Key] }; return $null }
Assert-That ((Get-TomlValue '' 'name') -eq '"yumram-results"') 'The config is for the yumram-results Worker.'
Assert-That ((Get-TomlValue '' 'main') -eq '"community-worker.js"' -and (Test-Path (Join-Path $repoRoot 'Server\community-worker.js'))) 'It deploys Server/community-worker.js.'
Assert-That ((Get-TomlValue 'observability' 'enabled') -eq 'false') 'Observability is off ([observability] enabled = false).'
Assert-That ((Get-TomlValue 'observability.logs' 'enabled') -eq 'false') 'Logs are off ([observability.logs] enabled = false).'
Assert-That ((Get-TomlValue 'observability.logs' 'invocation_logs') -eq 'false') 'Invocation logs are off, so switching Logs on cannot bring them back by itself.'
$sampling=Get-TomlValue 'observability' 'head_sampling_rate'; Assert-That ($null -eq $sampling -or $sampling -eq '0') 'No sampling rate that would log anything.'
foreach($t in @($tables.Keys)){ Assert-That ($t -notmatch '^(tail_consumers|logpush|observability\.traces)$' -and -not ($t -eq '' -and $tables[$t].ContainsKey('logpush'))) ('Nothing else sends logs out: [{0}].' -f $t) }
Assert-That ((Get-TomlValue '' 'logpush') -ne 'true') 'Logpush is not on.'
Assert-That ((Get-TomlValue 'kv_namespaces' 'binding') -eq '"RESULTS"') 'The KV store is bound as RESULTS (the Worker''s name for it).'
Assert-That ((Get-TomlValue 'triggers' 'crons') -eq '["15 0 * * *"]') 'The daily job runs at 00:15 UTC, as COMMUNITY.md says.'
$cd=Get-TomlValue '' 'compatibility_date'
Assert-That ($null -ne $cd -and ($cd -eq '"COPY-FROM-DASHBOARD"' -or $cd -match '^"\d{4}-\d{2}-\d{2}"$')) 'compatibility_date is the real one or the placeholder that makes wrangler refuse.'

# The Worker itself writes no logs (they would land in the same place).
$js=[IO.File]::ReadAllText((Join-Path $repoRoot 'Server\community-worker.js'))
Assert-That ($js -notmatch '\bconsole\.(log|info|warn|error|debug|trace)\s*\(') 'community-worker.js writes nothing to the console.'
Assert-That (@([regex]::Matches($js,'cf-connecting-ip')).Count -eq 1 -and $js -match 'await sha256\(\(req\.headers\.get\("cf-connecting-ip"\)') 'The address is read once, only to be hashed with the day''s salt.'

# The rules are written down where the deploy steps are.
$cm=[IO.File]::ReadAllText((Join-Path $repoRoot 'Docs\COMMUNITY.md'),[Text.Encoding]::UTF8)
Assert-That ($cm -match '\*\*After any deploy\*\*' -and $cm -match 'read it back: Logs off') 'COMMUNITY.md: read the setting back after any deploy.'
Assert-That ($cm -match 'Turning Worker logging back on is a privacy change' -and $cm -match "CEO's OK") 'COMMUNITY.md: turning logging on is a privacy change that needs the privacy page and the CEO''s OK.'
Assert-That ($cm -notmatch 'Leave Workers logging off\.') 'The old one-line note is replaced by the Logging rules.'
$sd=[IO.File]::ReadAllText((Join-Path $repoRoot 'Docs\SHARED-DATA.md'),[Text.Encoding]::UTF8)
if([datetime]::UtcNow -lt [datetime]'2026-12-23'){
    Assert-That ($sd.Contains('We switched them off on December 15, 2026 at 00:33 UTC. Entries already kept are deleted automatically') ) 'SHARED-DATA.md carries the correction until 2026-12-23.'
}
'WorkerLogsOffTest passed: logs and invocation logs pinned off, the Worker logs nothing, and the read-back and privacy rules are written down.'
