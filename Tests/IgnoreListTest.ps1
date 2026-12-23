#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# CEO, 22 Dec 2026: on 28 Nov three files YUMRAM had written while it ran got into the public code. git leaves out what is in
# .gitignore, so every file and folder YUMRAM writes next to itself has to be on that list. The names come from the lists the
# uninstaller uses (Launcher\YumramLauncher.cs); UninstallListTest keeps those complete.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
if(-not (Get-Command git -ErrorAction SilentlyContinue) -or -not (Test-Path -LiteralPath (Join-Path $repo '.git'))){ 'IgnoreListTest: not a git folder here, skipped.'; return }
$cs=[IO.File]::ReadAllText((Join-Path $repo 'Launcher\YumramLauncher.cs'))
$read={ param($Name) $m=[regex]::Match($cs,'static readonly string\[\] '+$Name+'\s*=\s*\{(.*?)\};','Singleline'); Assert-That $m.Success "The list $Name is found."; @([regex]::Matches($m.Groups[1].Value,'"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }) }
# Part of the program itself, not written while it runs.
$program=@('VERSION','README.md','CHANGELOG.md','LICENSE','App','Config','Core','UI','Launcher','Tools')
$names=@(@(& $read 'OwnFiles')+@(& $read 'OwnFilePatterns' | ForEach-Object { $_.Replace('*','x') })+@(& $read 'OwnDirs' | Where-Object { $program -notcontains $_ } | ForEach-Object { $_+'/a.json' }) | Where-Object { $program -notcontains $_ })
Assert-That ($names.Count -gt 80) ('Names found: {0}' -f $names.Count)
$left=@(foreach($n in $names){ $null=& git -C $repo check-ignore -q --no-index -- $n; if($LASTEXITCODE -ne 0){ $n } })
Assert-That (-not $left.Count) ('YUMRAM writes these, and git would take them into the public code. Add them to .gitignore: {0}' -f ($left -join ', '))
$public=@(& git -C $repo ls-files -ci --exclude-standard)
Assert-That (-not $public.Count) ('These are public although .gitignore leaves them out: {0}' -f ($public -join ', '))
$global:LASTEXITCODE=0
'IgnoreListTest passed: {0} files and folders YUMRAM writes stay out of the public code.' -f $names.Count
