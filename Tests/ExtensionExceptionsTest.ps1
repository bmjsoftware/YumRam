#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 22 Dec 2026: Pie Adblock is left out of the extension list, today's and every later one, and nothing else is. Offline.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$pie='jpkfgepcmmchgfbjblnodjhldacghenp'; $select=Join-Path $repoRoot 'Tools\Select-ExtensionIds.ps1'
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yumext-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
try{
    $utf8=New-Object Text.UTF8Encoding $false; $abc='abcdefghijklmnop'
    $made=@(0..599 | ForEach-Object { ($abc[$_ % 16]).ToString()+($abc[[int][math]::Floor($_/16) % 16]).ToString()+($abc[[int][math]::Floor($_/256)]).ToString()+('a'*29) })
    $csv=Join-Path $tmp 'list.csv'; [IO.File]::WriteAllText($csv,("id,name`n"+(($made+$pie+$made[3]) -join ",x`n")+",x`n"),$utf8)

    # --- the exceptions as they ship: exactly one, and the builder uses them
    $out=@(& $select -Csv $csv)
    Assert-That ($out.Count -eq 600 -and $out -cnotcontains $pie -and @(Compare-Object $out @($made | Sort-Object -Unique)).Count -eq 0) ('Only Pie is left out; every other ID stays, once ({0}).' -f $out.Count)
    $lines=@([IO.File]::ReadAllLines((Join-Path $repoRoot 'Tools\extension-exceptions.txt')) | Where-Object { $_ -and -not $_.StartsWith('#') })
    Assert-That ($lines.Count -eq 1 -and $lines[0] -ceq $pie) 'One exception, no more. A new one needs its own decision.'
    $build=[IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Build-ThreatDb.ps1'))
    Assert-That ($build -match 'Select-ExtensionIds\.ps1' -and $build -notmatch '\\b\[a-p\]\{32\}\\b') 'The daily build takes its IDs from there, not past it.'

    # --- broken input: nothing is published
    $bad=Join-Path $tmp 'bad.txt'; [IO.File]::WriteAllText($bad,"# x`nPie Adblock`n",$utf8)
    $threw=$false; try{ [void]@(& $select -Csv $csv -Exceptions $bad) }catch{ $threw=$true }; Assert-That $threw 'An exception that is not an ID stops the list.'
    $threw=$false; try{ [void]@(& $select -Csv $csv -Exceptions (Join-Path $tmp 'nothing.txt')) }catch{ $threw=$true }; Assert-That $threw 'Without the exceptions there is no list.'
    $few=Join-Path $tmp 'few.csv'; [IO.File]::WriteAllText($few,($made[0..20] -join "`n"),$utf8)
    $threw=$false; try{ [void]@(& $select -Csv $few) }catch{ $threw=$true }; Assert-That $threw 'A source that is nearly empty is not published.'

    # --- the copy that ships with YUMRAM (used until the first daily list arrives)
    $ship=@([IO.File]::ReadAllLines((Join-Path $repoRoot 'Core\Rules\malicious-extensions.txt')) | Where-Object { $_ -and -not $_.StartsWith('#') })
    Assert-That ($ship -cnotcontains $pie -and $ship.Count -gt 5000 -and @($ship | Where-Object { $_ -cnotmatch '^[a-p]{32}$' }).Count -eq 0) ('The shipped copy is without it too ({0} IDs).' -f $ship.Count)
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'ExtensionExceptionsTest passed: Pie Adblock is left out, everything else stays on the list.'
