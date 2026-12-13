#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (GitHub #59): Tools\Compare-ScanEngines.ps1 is the proof that a faster engine finds exactly what the old one
# finds, so it must really see a difference. An "old" engine is made from today's source with two planted changes - a
# made-up find on .ini files and "partly checked" on .part files - and compared with today's engine on a small folder:
# the tool has to name both files and exit 1. The same engine on both sides has to give exit 0. Harmless files only.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tool=Join-Path $repoRoot 'Tools\Compare-ScanEngines.ps1'
$work=Join-Path $env:TEMP ('yum-compare-test-'+[guid]::NewGuid().ToString('N'))
$dir=Join-Path $work 'files'; $db=Join-Path $work 'db'
[void][IO.Directory]::CreateDirectory($dir); [void][IO.Directory]::CreateDirectory($db); [void][IO.Directory]::CreateDirectory((Join-Path $dir 'sub'))
try{
    [IO.File]::WriteAllText((Join-Path $dir 'a.ini'),"[x]`r`nkey=value`r`n")
    [IO.File]::WriteAllText((Join-Path $dir 'b.part'),'just some words')
    [IO.File]::WriteAllText((Join-Path $dir 'sub\c.txt'),'nothing to see here')
    [IO.File]::WriteAllBytes((Join-Path $dir 'empty.bin'),[byte[]]@())
    # The tool stops (exit 3) when the database folder has no rule files, so the test brings a small one. It checks that
    # before it reads the old engine from git: GitHub's test machine has only the latest commit (a missing one is given here).
    $noDb=& powershell -NoProfile -ExecutionPolicy Bypass -File $tool -Folder $dir -BaseCommit 0000000 -ThreatDb $db -State (Join-Path $work 'st0') -Threads 1 2>&1 | Out-String
    Assert-That ($LASTEXITCODE -eq 3 -and $noDb -match 'No threat-database rule files') ('An empty database folder stops the comparison: exit {0}, {1}' -f $LASTEXITCODE,$noDb.Trim())
    [IO.File]::WriteAllText((Join-Path $db 'yumram_test.yar'),"rule Yum_Compare_Test { strings: `$a = `"yum-compare-test-marker-7f3e`" condition: `$a }`r`n")
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\ScanEngine.cs'))
    $anchor='h256 = null; fileId = null; size = 0; changed = false;'
    Assert-That ($src.Contains($anchor)) 'The planted change has its place in ScanFileCore.'
    $plant=$anchor+' if (path.EndsWith(".ini")) { var x = new ScanHit(); x.Path = path; x.Threat = "Planted"; x.Layer = "rule"; hits.Add(x); } if (path.EndsWith(".part")) tCut = true;'
    $old=Join-Path $work 'OldEngine.cs'
    [IO.File]::WriteAllText($old,$src.Replace($anchor,$plant),(New-Object Text.UTF8Encoding($true)))

    $out=& powershell -NoProfile -ExecutionPolicy Bypass -File $tool -Folder $dir -BaseSource $old -ThreatDb $db -State (Join-Path $work 'st1') -Threads 2 2>&1 | Out-String
    $code=$LASTEXITCODE
    Assert-That ($code -eq 1) ("A planted difference gives exit 1 (got $code): $out")
    Assert-That ($out -match 'DIFFERENCE: .*a\.ini' -and $out -match 'DIFFERENCE: .*b\.part') "Both changed files are named: $out"
    Assert-That ($out -notmatch 'DIFFERENCE: .*c\.txt') 'A file both engines agree on is not named.'
    Assert-That ($out -match '\| \*\*Different\*\* \| \*\*2\*\* \|' -and $out -match '\| Identical results \| 1 \|' -and $out -match 'size 1') "The summary counts 2 different, 1 identical, 1 skipped: $out"
    Assert-That ($out -match 'Planted') 'The summary shows the find that differs.'

    # Resuming: the same command again compares nothing new and gives the same verdict.
    $out2=& powershell -NoProfile -ExecutionPolicy Bypass -File $tool -Folder $dir -BaseSource $old -ThreatDb $db -State (Join-Path $work 'st1') -Threads 2 2>&1 | Out-String
    Assert-That ($LASTEXITCODE -eq 1 -and $out2 -match '4 already compared') "A second run resumes (nothing left to compare): $out2"

    $same=Join-Path $work 'SameEngine.cs'; [IO.File]::WriteAllText($same,$src,(New-Object Text.UTF8Encoding($true)))
    $out3=& powershell -NoProfile -ExecutionPolicy Bypass -File $tool -Folder $dir -BaseSource $same -ThreatDb $db -State (Join-Path $work 'st2') -Threads 2 2>&1 | Out-String
    Assert-That ($LASTEXITCODE -eq 0 -and $out3 -match 'IDENTICAL') "The same engine on both sides gives exit 0: $out3"

    # Tools\New-RuleCorpus.ps1 makes files a scanner flags: it refuses a folder a Full scan checks, before it writes anything.
    $inScope=Join-Path $env:USERPROFILE ('yum-corpus-test-'+[guid]::NewGuid().ToString('N'))
    # Its error text comes on stderr, which 'Stop' would turn into a stop here; the line breaks (even inside a word) are taken out before matching.
    $ErrorActionPreference='Continue'
    $refuse=(& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'Tools\New-RuleCorpus.ps1') -Out $inScope -Files 1 2>&1 | Out-String) -replace '\s+',''
    $ErrorActionPreference='Stop'
    Assert-That ($LASTEXITCODE -ne 0 -and $refuse -match 'whichaFullscanchecks' -and -not [IO.Directory]::Exists($inScope)) "A corpus in the user folder is refused: $refuse"
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\New-RuleCorpus.ps1')) -match "Out='C:\\YUMRAM-testdata\\rule-corpus'") 'The corpus goes to C:\YUMRAM-testdata by default.'
} finally { try{ [IO.Directory]::Delete($work,$true) }catch{} }
'CompareScanEnginesTest passed.'
