#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-147, Q-148): Windows bloat calls no app safe to remove, and offers "Start only when needed" only for a service that
# Windows itself starts when something needs it. Reads the services of this PC; changes nothing.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# ---- 1. The words
$page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\WindowsBloat.xaml')); $code=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\WindowsBloatPage.ps1')); $health=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1')); $shell=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
foreach($t in $page,$code,$health,$shell){ Assert-That ($t -notmatch '(?i)safe to remove|Remove \(recommended\)|all safe ones|runs? for nothing|almost nobody needs|marked Remove') ('Still there: {0}' -f $Matches[0]) }
foreach($t in $page,$code){ Assert-That ($t -notmatch '(?i)something of yours may be saved (aren''t|are not) included|neither are apps in which') 'No promise that apps with something of yours are left out.' }
Assert-That ($page -match 'Value="Remove"><Setter TargetName="AdviceText" Property="Text" Value="Your call"/>' -and $code -match 'advice: Your call') 'Every app says "Your call".'
Assert-That ($page -match 'Can be removed together' -and $page -match 'Remove several at once' -and $code -match 'Please only go on if you don''''t use any of them\.' -and $code -match 'if\(-not \(\S+ -Message \(''Remove these') 'The button shows the list and asks first.'
'Words: OK'

# ---- 2. Services: only with a start trigger of Windows, and always "Your call"
$with='';$without=''; $root=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services')
foreach($n in $root.GetSubKeyNames()){
    $k=$null; try{ $k=$root.OpenSubKey($n+'\TriggerInfo') }catch{ continue }
    if($null -eq $k){ if(-not $without){ $without=$n }; continue }
    $a=@($k.GetSubKeyNames() | ForEach-Object { $x=$k.OpenSubKey($_); [int]$x.GetValue('Action',0); $x.Close() }); $k.Close()
    if(-not $with -and $a -contains 1){ $with=$n }
    if($with -and $without){ break }
}
$root.Close()
Assert-That ($with -and $without -and (Test-YumServiceStartsItself -Service $with) -and -not (Test-YumServiceStartsItself -Service $without) -and -not (Test-YumServiceStartsItself -Service 'YUMRAM no such service')) ('A start trigger is seen ({0}), a missing one too ({1}).' -f $with,$without)
$own=[scriptblock]::Create('function Test-YumBloatTweakUndoable { param($Tweak) return $false }'); . $own
function Test-YumServiceStartsItself { param([string]$Service) return $false }
Assert-That (@(Get-YumIdleServiceTweaks -Classes @{Net=1}).Count -eq 0) 'Without a start trigger no service is offered.'
function Test-YumBloatTweakUndoable { param($Tweak) return $true }
$kept=@(Get-YumIdleServiceTweaks -Classes @{Net=1}); Assert-That ($kept.Count -gt 0 -and @($kept | Where-Object { $_.Suggest -ne 'Your call' }).Count -eq 0) ('What YUMRAM changed before stays listed for Undo ({0}), all "Your call".' -f $kept.Count)
Assert-That (@($kept | Where-Object { $_.Why -match '(?i)still starts|by itself' }).Count -eq 0) 'No service text promises that it starts by itself.'
Assert-That ($code -match 'If something stopped working, such as printing, press Undo\.' -and $code -match '-not \(Test-YumServiceStartsItself') 'A service changed by an older version: the page says when to press Undo.'
'Services: OK'
'WindowsBloatWordsTest passed.'
