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
foreach($n in 'build','round1','wait','round2','verdict','publish','held-back'){ Assert-That ($jobs.ContainsKey($n)) ('The job "{0}" is there.' -f $n) }
Assert-That ($y -match '(?m)^permissions:\n  contents: read' -and [regex]::Matches($y,'contents: write').Count -eq 1 -and $jobs['publish'].Contains('contents: write')) 'Only the job that publishes may write.'
Assert-That (@($jobs.Keys | Where-Object { $jobs[$_] -match 'gh release (upload|create)' }) -join ',' -eq 'publish') 'Nothing is uploaded anywhere else.'
Assert-That ($jobs['publish'] -match 'needs: \[ build, round1, round2, verdict \]' -and $jobs['publish'] -notmatch 'always\(\)|failure\(\)|continue-on-error: true\n +run: \|\n +if \(\(Get-FileHash') 'Publishing waits for both rounds and the verdict and never runs after a red one.'
Assert-That ($jobs['publish'].IndexOf('Not the files that were checked') -gt 0 -and $jobs['publish'].IndexOf('Not the files that were checked') -lt $jobs['publish'].IndexOf('gh release upload')) 'What is published is every file that was checked, byte for byte.'
Assert-That ($jobs['round1'] -match 'needs: build\n' -and $jobs['wait'] -match 'needs: round1\n' -and $jobs['round2'] -match 'needs: \[ build, wait \]') 'The rounds come one after the other.'
Assert-That ([int]([regex]::Match($jobs['wait'],'sleep (\d+)').Groups[1].Value) -ge 10800) 'At least three hours lie between them.'
foreach($n in 'round1','round2'){
    $rows=@([regex]::Matches($jobs[$n],'\{ os: (windows-\d+), account: (\w+), nr: \d+ \}') | ForEach-Object { $_.Groups[1].Value+' '+$_.Groups[2].Value })
    Assert-That ($rows.Count -eq 6 -and @($rows | Where-Object { $_ -like 'windows-2022*' }).Count -eq 3 -and @($rows | Select-Object -Unique).Count -eq 4) ('{0}: six machines, both Windows Servers, both kinds of account.' -f $n)
    Assert-That ($jobs[$n].Contains('-try${{ github.run_attempt }}') -and $jobs[$n].Contains('-JobName "round '+$n.Substring(5)+' (')) ('{0}: every try keeps its own result, under the name of its job.' -f $n)
    Assert-That ($jobs[$n].Contains('ThreatListCheck.ps1') -and $jobs[$n] -notmatch 'continue-on-error') ('{0}: one red machine stops it.' -f $n)
}
Assert-That ($jobs['held-back'] -match "always\(\)" -and $jobs['held-back'] -match "needs\.publish\.result != 'success'" -and $jobs['held-back'] -match '-ge 3') 'A list that is held back is said, and after 3 days the CEO decides.'
Assert-That ($jobs['verdict'] -match 'needs: \[ build, round1, round2 \]' -and $jobs['verdict'].Contains('ThreatListVerdict.ps1') -and $jobs['verdict'].Contains('filter=all') -and $jobs['verdict'] -notmatch 'continue-on-error|always\(\)') 'The verdict reads every try.'
# The check itself: Defender on, nothing left out, and "nothing reported" only counts when Defender is awake.
$s=[IO.File]::ReadAllText((Join-Path $repoRoot 'Tests\Ci\ThreatListCheck.ps1'))
Assert-That ($s -notmatch 'Add-MpPreference|-ExclusionPath\s+\$(?!x\b)|-DisableRealtimeMonitoring \$true|-Force\b.*Preference') 'No exclusion, Defender stays on.'
Assert-That ($s -match 'eicar\.com' -and $s -match "Stop-Check 2 'Defender did not report the harmless test file") 'A Defender that is asleep gives no result.'
Assert-That ($s.IndexOf("Stop-Check 0 (") -gt $s.IndexOf('Start-MpScan') -and [regex]::Matches($s,'Stop-Check 0').Count -eq 1) 'Clean is said once, at the very end.'
Assert-That ($s -match 'if\(-not \$fetched\)\{[^\n]*Stop-Check 2') 'Without the newest definitions there is no result.'
Assert-That ($s -match "Stop-Check 1 'YUMRAM did not load the extensions file'" -and $s.Contains('$files[''extensions.txt'']=')) 'The extensions file is checked like the files in the zip.'
Assert-That ($s -match 'Stop-Check 3 \(''Defender reported something without a clear file') 'A report without a clear file holds the list.'

# The verdict, with made-up results: the real script, nothing published, nothing sent.
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-verdict-'+[guid]::NewGuid().ToString('N')); $verdict=Join-Path $repoRoot 'Tests\Ci\ThreatListVerdict.ps1'
$names=@(foreach($r in 1,2){ foreach($m in 'windows-2022, admin 1','windows-2022, normal 1','windows-2022, normal 2','windows-2025, admin 1','windows-2025, admin 2','windows-2025, normal 1'){ "round $r ($m)" } })
function Get-Verdict([object[]]$Tries,[string]$Same='a=1;b=2'){
    # Each try: Name, Attempt, Code (-1 = the machine was lost, -2 = ended red and its result is missing), Files.
    $dir=Join-Path $tmp ([guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($dir); $jobs=@(); $i=0
    foreach($x in $Tries){
        $i++; $end=$(if($x.Code -eq 0){'success'}elseif($x.Code -eq -1){$null}else{'failure'})
        $jobs+=(@{name=$x.Name;run_attempt=$x.Attempt;conclusion=$(if($end){$end}else{'failure'});steps=@(@{name='The published YUMRAM loads the new list, Defender on';conclusion=$end})} | ConvertTo-Json -Depth 4 -Compress)
        if($x.Code -ge 0){ $d=Join-Path $dir "$i"; [void][IO.Directory]::CreateDirectory($d); [IO.File]::WriteAllText((Join-Path $d 'result.json'),(@{Name=$x.Name;Attempt=$x.Attempt;Code=$x.Code;Text="made up $($x.Code)";Files=$x.Files} | ConvertTo-Json)) }
    }
    $jf=Join-Path $dir 'jobs.txt'; [IO.File]::WriteAllLines($jf,[string[]]$jobs); $keep=$env:GITHUB_STEP_SUMMARY; $env:GITHUB_STEP_SUMMARY=''
    try{ $o=@(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $verdict -Results $dir -Jobs $jf -Files $Same); return [pscustomobject]@{Yes=($LASTEXITCODE -eq 0);Text=[string]$o[-1]} }finally{ $env:GITHUB_STEP_SUMMARY=$keep }
}
function New-Try([string]$Name,[int]$Attempt,[int]$Code,[string]$Files='a=1;b=2'){ [pscustomobject]@{Name=$Name;Attempt=$Attempt;Code=$Code;Files=$Files} }
try{
    $clean=@($names | ForEach-Object { New-Try $_ 1 0 }); $rest=@($clean | Select-Object -Skip 1); $first=$names[0]
    $v=Get-Verdict $clean; Assert-That ($v.Yes -and $v.Text -notmatch 'Without a written result') ('Twelve clean machines: yes. {0}' -f $v.Text)
    $v=Get-Verdict (@(New-Try $first 1 1; New-Try $first 2 0)+$rest); Assert-That (-not $v.Yes -and $v.Text -match 'Final for this list') ('Reported once, clean on the second try: still not published. {0}' -f $v.Text)
    $v=Get-Verdict (@(New-Try $first 1 3; New-Try $first 2 0)+$rest); Assert-That (-not $v.Yes -and $v.Text -match 'Final for this list') ('A report nobody could place, clean on the second try: not published. {0}' -f $v.Text)
    $v=Get-Verdict (@(New-Try $first 1 2; New-Try $first 2 0)+$rest); Assert-That $v.Yes ('No result, clean on the second try: yes. {0}' -f $v.Text)
    $v=Get-Verdict (@(New-Try $first 1 -1; New-Try $first 2 0)+$rest); Assert-That ($v.Yes -and $v.Text.EndsWith('Without a written result: '+$first+', try 1')) ('A lost machine, clean on the second try: yes, and the lost try is named. {0}' -f $v.Text)
    $v=Get-Verdict (@(New-Try $first 1 -2; New-Try $first 2 0)+$rest); Assert-That (-not $v.Yes -and $v.Text -match 'written result is missing') ('A red machine whose result got lost could have been a report: not published. {0}' -f $v.Text)
    $v=Get-Verdict $rest; Assert-That (-not $v.Yes -and $v.Text -match '5 of 6') ('Eleven machines are not twelve. {0}' -f $v.Text)
    $v=Get-Verdict (@(New-Try $names[1] 2 0)+$rest); Assert-That (-not $v.Yes -and $v.Text -match '5 of 6') ('The same machine twice does not count for another. {0}' -f $v.Text)
    $v=Get-Verdict (@(New-Try $first 1 0 'a=1;b=9')+$rest); Assert-That (-not $v.Yes -and $v.Text -match 'other files') ('One machine had other files: not published. {0}' -f $v.Text)
    $v=Get-Verdict @(); Assert-That (-not $v.Yes) 'Nothing written down: not published.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'ThreatListGateTest passed.'
