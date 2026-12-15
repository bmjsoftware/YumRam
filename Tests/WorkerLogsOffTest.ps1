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
# Nothing else sends logs out: Logpush, traces, or a Tail Worker - as a table ([[tail_consumers]]) or, wrangler's
# documented form, a top-level key (tail_consumers = [{service = "..."}]; also streaming_tail_consumers).
function Get-LogExportProblem($Tables){
    foreach($t in @($Tables.Keys)){
        if($t -match '^(tail_consumers|streaming_tail_consumers|logpush|observability\.traces)$'){ return ('[{0}]' -f $t) }
        foreach($k in 'tail_consumers','streaming_tail_consumers'){ if($Tables[$t].ContainsKey($k)){ return ('{0} in [{1}]' -f $k,$t) } }
        if($Tables[$t].ContainsKey('logpush') -and $Tables[$t]['logpush'] -ne 'false'){ return ('logpush in [{0}]' -f $t) }
    }
    return ''
}
$p=Get-LogExportProblem $tables; Assert-That ($p -eq '') ('Nothing else sends logs out: '+$p)
# Self-check (QA, 2026-12-15): each of these must be caught.
$bad=@(
    @{''=@{tail_consumers='[{service = "yumram-tail"}]'}},
    @{''=@{streaming_tail_consumers='[{service = "yumram-tail"}]'}},
    @{'tail_consumers'=@{service='"yumram-tail"'}},
    @{''=@{logpush='true'}},
    @{'observability.traces'=@{enabled='true'}}
)
foreach($b in $bad){ Assert-That ((Get-LogExportProblem $b) -ne '') ('Self-check: a log export is caught ({0}).' -f (($b.Keys | % { "[$_] "+(@($b[$_].Keys) -join ',') }) -join '; ')) }
Assert-That ((Get-TomlValue 'kv_namespaces' 'binding') -eq '"RESULTS"') 'The KV store is bound as RESULTS (the Worker''s name for it).'
Assert-That ((Get-TomlValue 'triggers' 'crons') -eq '["15 0 * * *"]') 'The daily job runs at 00:15 UTC, as COMMUNITY.md says.'
$cd=Get-TomlValue '' 'compatibility_date'
Assert-That ($cd -eq '"2026-12-12"') 'compatibility_date is the one production runs (2026-12-12, read in the dashboard by the CEO).'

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
    Assert-That ($sd.Contains('A correction (December 15, 2026, UTC):') -and $sd.Contains('We switched them off on December 15, 2026 at 00:33 UTC. Entries already kept are deleted automatically') ) 'SHARED-DATA.md carries the correction until 2026-12-23.'
}
'WorkerLogsOffTest passed: logs and invocation logs pinned off, the Worker logs nothing, and the read-back and privacy rules are written down.'
