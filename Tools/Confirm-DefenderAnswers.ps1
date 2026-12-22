#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
.SYNOPSIS
  Did Microsoft Defender say "clean" about every single file? (.github/workflows/defender-daily.yml)
.DESCRIPTION
  Reads what Tools\Test-DefenderScan.ps1 -Known printed and decides:
    exit 0  Clean        every file has exactly one answer, and it is "Clean"
    exit 1  Flagged      at least one file was found; the message names it
    exit 2  Not checked  anything else: the scan stopped, or a file has no answer, two answers or an unclear one
  It scans nothing itself.
  -Log <file>       the printed lines
  -ExitCode <n>     the scan's own exit code
  -FileNames <file> the names of the files that were to be scanned, one per line, written down before the scan
  -Expected <n>     how many files there must be
#>
param([Parameter(Mandatory=$true)][string]$Log,[Parameter(Mandatory=$true)][int]$ExitCode,[Parameter(Mandatory=$true)][string]$FileNames,[Parameter(Mandatory=$true)][int]$Expected)
$ErrorActionPreference='Stop'
$names=@([IO.File]::ReadAllLines((Resolve-Path -LiteralPath $FileNames).Path) | Where-Object { $_.Trim() })
$answers=@(foreach($line in [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $Log).Path)){
    if($line -notmatch '^Known file '){ continue }
    if($line -match '^Known file (.+) \(SHA-256 [0-9a-f]{64}\): (\w+)\s*(.*)$'){ [pscustomobject]@{Name=$Matches[1];State=$Matches[2];Threat=$Matches[3].Trim()} }
    else{ [pscustomobject]@{Name=$line;State='Unreadable';Threat=''} }
})

# A finding always counts, whatever else went wrong.
$found=@($answers | Where-Object { $_.State -eq 'Found' })
if($found.Count){
    foreach($f in $found){ '::error title=Flagged by Microsoft Defender::{0}: {1}' -f $f.Name,$f.Threat }
    exit 1
}
$why=New-Object System.Collections.Generic.List[string]
if($ExitCode -ne 0){ $why.Add("the scan stopped with exit code $ExitCode") }
if($Expected -lt 1 -or $names.Count -ne $Expected){ $why.Add("$($names.Count) files instead of $Expected") }
foreach($n in $names){
    $mine=@($answers | Where-Object { $_.Name -eq $n })
    if($mine.Count -ne 1){ $why.Add("$n has $($mine.Count) answers") }
    elseif($mine[0].State -ne 'Clean' -or $mine[0].Threat){ $why.Add("$n`: $($mine[0].State) $($mine[0].Threat)".Trim()) }
}
foreach($a in $answers){ if($names -notcontains $a.Name){ $why.Add("an answer about something else: $($a.Name)") } }
if($why.Count){ '::error title=Not checked::This is not a finding. {0}' -f ($why -join '; '); exit 2 }
"Nothing found in all $($names.Count) files."
exit 0
