#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-045: a rebuilt virus list reaches nobody before 12 machines in two rounds have tried it (threat-db.yml, Ci\ThreatListCheck.ps1).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$y=[IO.File]::ReadAllText((Join-Path $repoRoot '.github\workflows\threat-db.yml')).Replace("`r`n","`n")
# The jobs, by name: everything between two lines with exactly two spaces before a name.
$jobs=@{}; $part=$y.Substring($y.IndexOf("`njobs:`n")+7)
foreach($m in [regex]::Matches($part,'(?ms)^  ([a-z0-9-]+):\n(.*?)(?=^  [a-z0-9-]+:\n|\z)')){ $jobs[$m.Groups[1].Value]=$m.Groups[2].Value }
foreach($n in 'build','round1','wait','round2','publish','held-back'){ Assert-That ($jobs.ContainsKey($n)) ('The job "{0}" is there.' -f $n) }
Assert-That ($y -match '(?m)^permissions:\n  contents: read' -and [regex]::Matches($y,'contents: write').Count -eq 1 -and $jobs['publish'].Contains('contents: write')) 'Only the job that publishes may write.'
Assert-That (@($jobs.Keys | Where-Object { $jobs[$_] -match 'gh release (upload|create)' }) -join ',' -eq 'publish') 'Nothing is uploaded anywhere else.'
Assert-That ($jobs['publish'] -match 'needs: \[ build, round1, round2 \]' -and $jobs['publish'] -notmatch 'always\(\)|failure\(\)|continue-on-error: true\n +run: \|\n +if \(\(Get-FileHash') 'Publishing waits for both rounds and never runs after a red one.'
Assert-That ($jobs['publish'].IndexOf('Not the list that was checked') -gt 0 -and $jobs['publish'].IndexOf('Not the list that was checked') -lt $jobs['publish'].IndexOf('gh release upload')) 'What is published is the very list that was checked.'
Assert-That ($jobs['round1'] -match 'needs: build\n' -and $jobs['wait'] -match 'needs: round1\n' -and $jobs['round2'] -match 'needs: \[ build, wait \]') 'The rounds come one after the other.'
Assert-That ([int]([regex]::Match($jobs['wait'],'sleep (\d+)').Groups[1].Value) -ge 10800) 'At least three hours lie between them.'
foreach($n in 'round1','round2'){
    $rows=@([regex]::Matches($jobs[$n],'\{ os: (windows-\d+), account: (\w+), nr: \d+ \}') | ForEach-Object { $_.Groups[1].Value+' '+$_.Groups[2].Value })
    Assert-That ($rows.Count -eq 6 -and @($rows | Where-Object { $_ -like 'windows-2022*' }).Count -eq 3 -and @($rows | Select-Object -Unique).Count -eq 4) ('{0}: six machines, both Windows Servers, both kinds of account.' -f $n)
    Assert-That ($jobs[$n].Contains('ThreatListCheck.ps1') -and $jobs[$n] -notmatch 'continue-on-error') ('{0}: one red machine stops it.' -f $n)
}
Assert-That ($jobs['held-back'] -match "always\(\)" -and $jobs['held-back'] -match "needs\.publish\.result != 'success'" -and $jobs['held-back'] -match '-ge 3') 'A list that is held back is said, and after 3 days the CEO decides.'
# The check itself: Defender on, nothing left out, and "nothing reported" only counts when Defender is awake.
$s=[IO.File]::ReadAllText((Join-Path $repoRoot 'Tests\Ci\ThreatListCheck.ps1'))
Assert-That ($s -notmatch 'Add-MpPreference|-ExclusionPath\s+\$(?!x\b)|-DisableRealtimeMonitoring \$true|-Force\b.*Preference') 'No exclusion, Defender stays on.'
Assert-That ($s -match 'eicar\.com' -and $s -match "Stop-Check 2 'Defender did not report the harmless test file") 'A Defender that is asleep gives no result.'
Assert-That ($s.IndexOf("Stop-Check 0 (") -gt $s.IndexOf('Start-MpScan') -and [regex]::Matches($s,'Stop-Check 0').Count -eq 1) 'Clean is said once, at the very end.'
'ThreatListGateTest passed.'
