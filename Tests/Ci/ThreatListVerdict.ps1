#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-045: may this list be published? Reads what every machine wrote down, of every try ("Re-run failed jobs" adds tries, it
# removes none), and GitHub's own list of the jobs. Ends with 0 = yes, 1 = no. It says yes only when all of this is true:
#   - no machine ever wrote down a report, a list that didn't load, or a report nobody could place. That is final for a list:
#     a clean second try doesn't undo it. Only "no result" may be tried again.
#   - every machine whose check ended red has its written result (a missing one could have been a report)
#   - 12 different machines, 6 in each round, ended clean, all with exactly the files that are to be published.
param([Parameter(Mandatory=$true)][string]$Results,[Parameter(Mandatory=$true)][string]$Jobs,[Parameter(Mandatory=$true)][string]$Files,[int]$PerRound=6)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$no=New-Object Collections.Generic.List[string]
$all=@(Get-ChildItem -LiteralPath $Results -Recurse -File -Filter result.json -ErrorAction SilentlyContinue | ForEach-Object { [IO.File]::ReadAllText($_.FullName) | ConvertFrom-Json })
$step='The published YUMRAM loads the new list, Defender on'
$list=@([IO.File]::ReadAllLines($Jobs) | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { [string]$_.name -match '^round [12] \(' })
Write-Host ('{0} written results, {1} jobs in all tries' -f $all.Count,$list.Count)
if(-not $list.Count){ $no.Add('GitHub''s list of the jobs is empty') }
foreach($r in $all){
    Write-Host ('  {0}, try {1}: {2} {3}' -f $r.Name,$r.Attempt,$r.Code,$r.Text)
    if([int]$r.Code -notin 0,2){ $no.Add(('{0}, try {1}: {2}. Final for this list, a later try does not undo it' -f $r.Name,$r.Attempt,$r.Text)) }
    if([string]$r.Files -cne $Files){ $no.Add(('{0}, try {1} checked other files' -f $r.Name,$r.Attempt)) }
}
foreach($j in $list){
    $s=@($j.steps | Where-Object { [string]$_.name -eq $step }); if(-not $s.Count -or [string]$s[0].conclusion -ne 'failure'){ continue }
    if(-not @($all | Where-Object { [string]$_.Name -ceq [string]$j.name -and [int]$_.Attempt -eq [int]$j.run_attempt }).Count){ $no.Add(('{0}, try {1} ended red and its written result is missing: read its log' -f $j.name,$j.run_attempt)) }
}
# A machine that was lost wrote nothing down. It counts for nothing, and it is named, so nobody has to look for it (QA).
$lost=@(foreach($j in $list){
    if(@($all | Where-Object { [string]$_.Name -ceq [string]$j.name -and [int]$_.Attempt -eq [int]$j.run_attempt }).Count){ continue }
    '{0}, try {1}' -f $j.name,$j.run_attempt; Write-Host ('  {0}, try {1}: no written result (the job ended with {2})' -f $j.name,$j.run_attempt,$j.conclusion)
})
foreach($n in 1,2){
    $clean=@($all | Where-Object { [int]$_.Code -eq 0 -and [string]$_.Name -like "round $n (*" } | ForEach-Object { [string]$_.Name } | Sort-Object -Unique)
    if($clean.Count -ne $PerRound){ $no.Add(('round {0}: {1} of {2} machines ended clean' -f $n,$clean.Count,$PerRound)) }
}
$text=$(if($no.Count){ 'VERDICT: NOT PUBLISHED. '+($no -join '; ') }else{ 'VERDICT: {0} of {0} machines clean, no report in any try' -f ($PerRound*2) })
if($lost.Count){ $text+='. Without a written result: '+($lost -join '; ') }
Write-Host $text; if($env:GITHUB_STEP_SUMMARY){ Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding UTF8 -Value $text }
if($no.Count){ exit 1 }; exit 0
