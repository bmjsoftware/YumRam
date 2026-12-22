#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
  The browser extension IDs for the daily list: every ID in the source's file, sorted, each once, without the ones in
  extension-exceptions.txt. Throws when the source or the exceptions look broken, so nothing is published then.
#>
param([Parameter(Mandatory=$true)][string]$Csv,[string]$Exceptions=(Join-Path $PSScriptRoot 'extension-exceptions.txt'))
$ErrorActionPreference='Stop'
$leave=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
foreach($l in [IO.File]::ReadAllLines($Exceptions)){
    $t=$l.Trim(); if(-not $t -or $t.StartsWith('#')){ continue }
    if($t -cnotmatch '^[a-p]{32}$'){ throw ('extension-exceptions.txt holds a line that is not an ID: {0}' -f $t) }
    [void]$leave.Add($t)
}
$ids=@([regex]::Matches([IO.File]::ReadAllText($Csv),'\b[a-p]{32}\b') | ForEach-Object { $_.Value } | Sort-Object -Unique)
if($ids.Count -lt 500){ throw ('only {0} ids - the list looks broken, not published' -f $ids.Count) }
$ids | Where-Object { -not $leave.Contains($_) }
