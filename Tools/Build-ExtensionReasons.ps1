#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
  5.29.3 (Q-013): why each browser extension is on the outside list, as "<extension id> <reason>", one per line.
  A file of its own on purpose: YUMRAM 5.29.2 and older refuse the whole ID list (yumram-extensions.txt) when a line
  holds anything but an ID, so the reasons must never go in there. Older versions never look at this file.
  -Csv: the source's malicious_extensions_detailed.csv. A reason YUMRAM has no words for becomes "unknown-reason:" in the
  output on screen and is left out of the file; the program then says that it doesn't have the reason.
  -Exceptions: the IDs YUMRAM leaves out of the ID list (extension-exceptions.txt) get no reason here either.
#>
param([Parameter(Mandatory=$true)][string]$Csv,[Parameter(Mandatory=$true)][string]$Out,[string]$Stamp=(Get-Date).ToUniversalTime().ToString('yyyyMMdd'),[string]$Exceptions=(Join-Path $PSScriptRoot 'extension-exceptions.txt'))
$ErrorActionPreference='Stop'
$codes=@{'Malware'='malware';'Spyware'='spyware';'Search Hijacking'='search-hijacking';'Adware'='adware';'Bundling Unwanted Software'='bundled'
    'Potentially Unwanted Software'='unwanted';'Critical Vulnerability'='vulnerable';'Policy Violation'='policy'
    'In store but Suspicious'='suspicious';'In store but not whitelisted'='not-approved';'Removal reason Unknown'='unknown'}
$rows=@(Import-Csv -LiteralPath $Csv -Encoding UTF8)
if(-not $rows.Count -or $null -eq $rows[0].PSObject.Properties['extension_id'] -or $null -eq $rows[0].PSObject.Properties['reason']){ throw 'The list has no "extension_id" and "reason" columns - not published.' }
$map=New-Object 'System.Collections.Generic.SortedDictionary[string,string]' ([StringComparer]::Ordinal)
$count=@{}; $odd=@{}; $leave=@([IO.File]::ReadAllLines($Exceptions) | ForEach-Object { $_.Trim() } | Where-Object { $_ -cmatch '^[a-p]{32}$' })
foreach($r in $rows){
    $id=([string]$r.extension_id).Trim(); if($id -cnotmatch '^[a-p]{32}$' -or $leave -ccontains $id){ continue }
    $why=([string]$r.reason).Trim(); $code=$codes[$why]
    if(-not $code){ $odd[$why]=[int]$odd[$why]+1; continue }
    $map[$id]=$code; $count[$code]=[int]$count[$code]+1
}
if($map.Count -lt 500){ throw ('Only {0} reasons - the list looks broken, not published.' -f $map.Count) }
$lines=New-Object System.Collections.Generic.List[string]
$lines.Add(('# Why each browser extension is on the list: "<extension id> <reason>". Built {0}.' -f $Stamp))
$lines.Add('# Extension IOC data from malext.io (malicious_extension_sentry), licensed under CC BY 4.0: https://creativecommons.org/licenses/by/4.0/')
$lines.Add('# Modified from https://github.com/toborrm9/malicious_extension_sentry - ID and reason only, the reasons shortened to one word.')
foreach($k in $map.Keys){ $lines.Add(('{0} {1}' -f $k,$map[$k])) }
[IO.File]::WriteAllText($Out,(($lines.ToArray() -join "`n")+"`n"),(New-Object Text.UTF8Encoding $false))
'Extension reasons: {0:N0} ({1})' -f $map.Count,((@($count.Keys | Sort-Object { -$count[$_] }) | ForEach-Object { '{0} {1}' -f $_,$count[$_] }) -join ', ')
foreach($k in $odd.Keys){ 'unknown-reason: "{0}" on {1} extensions - add words for it to Core\Security.ps1 and this script' -f $k,$odd[$k] }
