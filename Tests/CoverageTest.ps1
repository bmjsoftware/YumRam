#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (user 2026-12-12: "there should be a test for everything"): every function in App, Core and UI is named by at
# least one test, except those still waiting in Tests\coverage-baseline.txt. That list may only shrink:
#   - new code without a test fails here (add a test, never a baseline line);
#   - a function that got a test (or was removed) must come off the list, so the count never hides progress.
# Also: one name, one function. Two files defining the same function name made the later one win silently (5.28.8: the
# Steam library reader and the battery check).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$where=@{}; $dupes=@()
foreach($f in @(Get-ChildItem (Join-Path $repoRoot 'App'),(Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'UI') -Filter *.ps1 -File)){
    foreach($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName),'(?m)^function\s+([\w-]+)')){
        $nm=$m.Groups[1].Value; $rel=$f.FullName.Substring($repoRoot.Length+1)
        if($where.ContainsKey($nm)){ $dupes+=('{0} ({1} and {2})' -f $nm,$where[$nm],$rel) }else{ $where[$nm]=$rel }
    }
}
Assert-That ($where.Count -gt 1000) "Functions found ($($where.Count))."
Assert-That ($dupes.Count -eq 0) ('The same function name is defined twice (the later file silently wins): ' + ($dupes -join '; '))
$tests=(@(Get-ChildItem -LiteralPath $PSScriptRoot -Filter *.ps1 -File | Where-Object { $_.Name -ne 'CoverageTest.ps1' }) | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
# A name counts as tested when a test uses it. A place where a test only defines it ("function X { }" or "function:X",
# a stand-in for the real one) is not a use of the real function, so those places are taken off the count
# (QA, 2026-12-19: a replaced function came off the waiting list although nothing ran it).
# Known limit: this counts text. A test that defines a stand-in and names it once more anywhere, even in a comment,
# still counts as testing it.
$byCase=[StringComparer]::OrdinalIgnoreCase
$uses=New-Object 'System.Collections.Generic.Dictionary[string,int]' $byCase; $standIns=New-Object 'System.Collections.Generic.Dictionary[string,int]' $byCase
foreach($m in [regex]::Matches($tests,'[A-Za-z]+-[A-Za-z][\w-]*')){ if($uses.ContainsKey($m.Value)){ $uses[$m.Value]++ }else{ $uses[$m.Value]=1 } }
foreach($m in [regex]::Matches($tests,'(?i)\bfunction(?:\s+|:\\?)(?:(?:global|script|private):)?([A-Za-z]+-[A-Za-z][\w-]*)')){ $nm=$m.Groups[1].Value; if($standIns.ContainsKey($nm)){ $standIns[$nm]++ }else{ $standIns[$nm]=1 } }
$named=New-Object 'System.Collections.Generic.HashSet[string]' $byCase
foreach($nm in @($uses.Keys)){ $made=0; if($standIns.ContainsKey($nm)){ $made=$standIns[$nm] }; if($uses[$nm] -gt $made){ [void]$named.Add($nm) } }
$untested=@($where.Keys | Where-Object { -not $named.Contains($_) } | Sort-Object)
$basePath=Join-Path $PSScriptRoot 'coverage-baseline.txt'
$base=@([IO.File]::ReadAllLines($basePath) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
$baseSet=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase); foreach($b in $base){ [void]$baseSet.Add($b) }
$new=@($untested | Where-Object { -not $baseSet.Contains($_) } | ForEach-Object { '{0} ({1})' -f $_,$where[$_] })
Assert-That ($new.Count -eq 0) ('New code without a test - add a test that uses it: ' + ($new -join ', '))
$done=@($base | Where-Object { -not $where.ContainsKey($_) -or $named.Contains($_) })
Assert-That ($done.Count -eq 0) ('These now have a test or are gone - take them off Tests\coverage-baseline.txt: ' + ($done -join ', '))
$pct=[math]::Round(100*($where.Count-$untested.Count)/$where.Count)
"CoverageTest passed: $($where.Count) functions, $($where.Count-$untested.Count) with a test ($pct%), $($untested.Count) still waiting (the list only shrinks)."