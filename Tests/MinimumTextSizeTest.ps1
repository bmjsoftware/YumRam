#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (group 7 spec, 2a): 12 px is the smallest text anywhere - graph axes, ring captions, badges and the mini bar
# too. A label that does not fit at 12 px gets shorter words or wraps; the text is never shrunk. This test reads every
# FontSize in UI\Xaml\*.xaml and every FontSize (and graph label -Size) set from UI\*.ps1, here-string XAML included.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
# Still to change in files another change owns (5.28.8): file name and the exact small-text snippet. Take a line off
# as soon as that file is at 12 px - the test fails when a listed snippet is no longer there.
$pending=@(
    @('DiskCleanup.xaml','<Run Text="  &#xE946;" FontSize="11"/>'),
    @('Startup.xaml','<Run Text="  &#xE946;" FontSize="11"/>')
)
$patterns=@(
    'FontSize\s*=\s*"\s*(?<n>\d+(\.\d+)?)\s*"',                       # XAML attribute (files and here-strings)
    'Property\s*=\s*"FontSize"\s+Value\s*=\s*"(?<n>\d+(\.\d+)?)"',     # XAML style setter
    '\.FontSize\s*=\s*(?<n>\d+(\.\d+)?)\b',                            # code: $tb.FontSize=11
    'New-YumGraphText\b[^\r\n]*?-Size\s+(?<n>\d+(\.\d+)?)',            # graph labels
    '\[double\]\$Size\s*=\s*(?<n>\d+(\.\d+)?)'                         # a helper's default size
)
$files=@(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI\Xaml') -Filter *.xaml -File)+@(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI') -Filter *.ps1 -File)
$bad=New-Object System.Collections.Generic.List[string]; $seen=0; $stillPending=@{}
foreach($f in $files){
    $lines=[IO.File]::ReadAllText($f.FullName) -split "`r?`n"
    for($i=0;$i -lt $lines.Count;$i++){
        foreach($pat in $patterns){
            foreach($m in [regex]::Matches($lines[$i],$pat)){
                $seen++
                if([double]$m.Groups['n'].Value -ge 12){ continue }
                $line=$lines[$i]
                $p=@($pending | Where-Object { $_[0] -eq $f.Name -and $line.Contains($_[1]) }) | Select-Object -First 1
                if($null -ne $p){ $stillPending[$f.Name]=$true; continue }
                $bad.Add(('{0}:{1}: {2}' -f $f.Name,($i+1),$m.Value))
            }
        }
    }
}
Assert-That ($seen -gt 200) "Font sizes found ($seen)."
Assert-That ($bad.Count -eq 0) ('Text smaller than 12 px - use 12 and shorter words or wrapping instead: ' + ($bad -join '; '))
$gone=@($pending | Where-Object { -not $stillPending.ContainsKey($_[0]) } | ForEach-Object { $_[0] })
Assert-That ($gone.Count -eq 0) ('These are at 12 px now - take them off the pending list in this test: ' + ($gone -join ', '))
# The places the spec names: ring captions are one word, badges numbers only (99+), the graph axis every second value.
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
foreach($m in [regex]::Matches($mw,"-Words @\(([^)]*)\)")){ foreach($word in ($m.Groups[1].Value -split ',')){ Assert-That ($word.Trim().Trim("'") -match '^\w+$') ("Ring caption '{0}' is one word." -f $word) } }
$hp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1'))
Assert-That ($hp -match "if\(\`$n -gt 99\)\{'99\+'\}else\{\[string\]\`$n\}") 'Badges: numbers only, 99+ above 99.'
Assert-That ($mw -match "if\(\`$pc -ne 50\)\{ \[void\]\`$canvas\.Children\.Add\(\(New-YumGraphText") 'Graph axis: every second value only.'
'MinimumTextSizeTest passed: {0} font sizes, none under 12 px.' -f $seen
