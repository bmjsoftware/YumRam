#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (lines 61 and 66): the copies search says what it left out when it found nothing, and after moving copies to the
# Recycle Bin it doesn't call any space "freed". Files are made in TEMP only; nothing is moved or deleted by YUMRAM here.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$none='No copies found. Not included: files under 1 MB, OneDrive files, program and game folders, other people''s files and files YUMRAM couldn''t read.'

# 1. the words
Assert-That ((Get-YumDupNoneText -Stopped $false) -ceq $none) ('Nothing found: the sentence names what was left out. Got: {0}' -f (Get-YumDupNoneText -Stopped $false))
Assert-That ((Get-YumDupNoneText -Stopped $true) -ceq 'No copies found before you stopped.') 'Stopped by the person: said as that, not as a finished search.'
Assert-That ((Get-YumDupMovedText -Removed 2 -Failed 0) -ceq 'Moved 2 to the Recycle Bin. They still take up space until you empty it.') ('After moving: {0}' -f (Get-YumDupMovedText -Removed 2 -Failed 0))
Assert-That ((Get-YumDupMovedText -Removed 1 -Failed 3) -ceq 'Moved 1 to the Recycle Bin. They still take up space until you empty it. Not moved: 3 (see below).') ('With failures: {0}' -f (Get-YumDupMovedText -Removed 1 -Failed 3))
Assert-That ((Get-YumDupMovedText -Removed 0 -Failed 2) -ceq 'Moved 0 to the Recycle Bin. They still take up space until you empty it. Not moved: 2 (see below).') 'Nothing could be moved: the number is 0 and the failures are named.'
foreach($t in (Get-YumDupMovedText -Removed 5 -Failed 0),(Get-YumDupMovedText -Removed 5 -Failed 1)){ Assert-That ($t -notmatch '(?i)freed') ('After moving, no text says "freed". Got: {0}' -f $t) }

# 2. the heading of a group
$tmp=Join-Path $env:TEMP ('yum-dupwords-'+[guid]::NewGuid().ToString('N').Substring(0,8))
[void][IO.Directory]::CreateDirectory("$tmp\a"); [void][IO.Directory]::CreateDirectory("$tmp\b"); [void][IO.Directory]::CreateDirectory("$tmp\locked")
$held=@()
try{
    $bytes=New-Object byte[] (2MB); (New-Object Random 7).NextBytes($bytes)
    [IO.File]::WriteAllBytes("$tmp\a\clip.bin",$bytes); [IO.File]::WriteAllBytes("$tmp\b\clip copy.bin",$bytes)
    $g=@(Find-YumDuplicateFiles -Path "$tmp\a","$tmp\b")
    Assert-That ($g.Count -eq 1) ('Two equal files are one group. Got {0}.' -f $g.Count)
    $rows=@(ConvertTo-YumDuplicateRows -Groups $g)
    Assert-That ([string]$rows[0].GroupName -match '^2 copies of .+\s+-\s+2 MB each\s+-\s+2 MB in extra copies$') ('Group heading: {0}' -f $rows[0].GroupName)
    Assert-That ([string]$rows[0].GroupName -notmatch '(?i)freed') 'The heading doesn''t say "freed".'
    Assert-That ((Test-Path -LiteralPath "$tmp\a\clip.bin") -and (Test-Path -LiteralPath "$tmp\b\clip copy.bin")) 'Searching removed nothing.'

    # 3. QA's case: two equal files that can't be read, and nothing else - no group, and the sentence for "none" is the honest one
    $other=New-Object byte[] (2MB); (New-Object Random 9).NextBytes($other)
    [IO.File]::WriteAllBytes("$tmp\locked\one.bin",$other); [IO.File]::WriteAllBytes("$tmp\locked\two.bin",$other)
    foreach($f in 'one.bin','two.bin'){ $held+=[IO.File]::Open("$tmp\locked\$f",[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None) }
    $lg=@(Find-YumDuplicateFiles -Path "$tmp\locked")
    Assert-That ($lg.Count -eq 0) ('Files that can''t be read give no group, and no error. Got {0}.' -f $lg.Count)
    Assert-That ((Get-YumDupNoneText -Stopped $false) -match 'files YUMRAM couldn''t read') 'Then the window''s sentence says such files were not included.'
}finally{
    foreach($h in $held){ try{ $h.Dispose() }catch{} }
    try{ [IO.Directory]::Delete($tmp,$true) }catch{}
}

# 4. the window uses these words and no others
$page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1'))
Assert-That ($page.Contains('$st.Ui.Summary.Text=$first+(Get-YumDupNoneText -Stopped ([bool]$stopped))') -and $page.Contains('$st.Ui.Summary.Text=(Get-YumDupMovedText -Removed ([int]$res.Removed) -Failed ([int]$failed.Count))')) 'The window takes both sentences from the tested functions.'
Assert-That ($page -notmatch 'can be freed|No duplicate files - every file|\{0\} freed''' -and $page.Contains('{3} in extra copies')) 'The old words are gone from the window.'

Write-Host 'DuplicateWordsTest: PASS'
