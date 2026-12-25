#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 42): two texts in Settings. The CPU care hint says from which total CPU use YUMRAM steps in, as the code
# does it; and after Apply, a refused or failed administrator choice is never followed by "saved and applied".
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
if(-not (Get-Command Get-YumSettingsSavedText -ErrorAction SilentlyContinue)){ . (Join-Path $repoRoot 'UI\Dialogs.ps1') }
if(-not (Get-Command Get-YumCpuBusyAt -ErrorAction SilentlyContinue)){ . (Join-Path $repoRoot 'Core\CpuBalance.ps1') }
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# 1. from which total CPU use CPU care steps in
Assert-That ((Get-YumCpuBusyAt -SystemPercent 70 -Gaming $true) -eq 50) 'With 70 in the box and a game in front: at 50.'
Assert-That ((Get-YumCpuBusyAt -SystemPercent 40 -Gaming $true) -eq 40) 'With 40 in the box and a game in front: at 40.'
Assert-That ((Get-YumCpuBusyAt -SystemPercent 50 -Gaming $true) -eq 50 -and (Get-YumCpuBusyAt -SystemPercent 100 -Gaming $true) -eq 50) 'A game in front: never later than 50.'
Assert-That ((Get-YumCpuBusyAt -SystemPercent 70 -Gaming $false) -eq 70 -and (Get-YumCpuBusyAt -SystemPercent 40 -Gaming $false) -eq 40 -and (Get-YumCpuBusyAt -SystemPercent 100 -Gaming $false) -eq 100) 'No game in front: the number in the box.'
$cb=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\CpuBalance.ps1'))
Assert-That ($cb.Contains('$busyAt=Get-YumCpuBusyAt -SystemPercent ([double]$cfg.SystemPercent) -Gaming ([bool]$gamingNow)')) 'CPU care takes its threshold from there.'
$sx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Settings.xaml'))
Assert-That ($sx.Contains('Text="Total CPU use from which YUMRAM steps in. Default 70. While a game is in front, it steps in at 50 at the latest."')) 'Settings says the same.'
Assert-That ($sx -notmatch 'Below this nothing is changed') 'The old hint, which was not true in front of a game, is gone.'
Assert-That ($cb.Contains('SystemPercent=[double](& $get ''CpuBalanceSystemPercent'' 70)')) 'The default named in the hint is the default in the code.'

# 2. after Apply
$ok=Get-YumSettingsSavedText -ThemeWaits $false -Restarted $false -AdminChoiceFailed $false
Assert-That ($ok.Text -ceq 'Settings saved and applied.' -and -not $ok.Warning) 'Everything saved: as before, in green.'
$okR=Get-YumSettingsSavedText -ThemeWaits $false -Restarted $true -AdminChoiceFailed $false
Assert-That ($okR.Text -ceq 'Settings saved and applied. Monitoring restarted with the new sampling intervals.' -and -not $okR.Warning) 'With new sampling times: as before.'
$okT=Get-YumSettingsSavedText -ThemeWaits $true -Restarted $true -AdminChoiceFailed $false
Assert-That ($okT.Text -ceq 'Settings saved. The new theme shows after a restart. Monitoring restarted with the new sampling intervals.' -and -not $okT.Warning) 'With a new theme: as before.'
foreach($t in $false,$true){ foreach($r in $false,$true){
    $bad=Get-YumSettingsSavedText -ThemeWaits $t -Restarted $r -AdminChoiceFailed $true
    Assert-That ($bad.Text.StartsWith('Saved, except the administrator choice. The reason is next to it.') -and [bool]$bad.Warning) ('A refused or failed administrator choice is said, as a warning. Got: {0}' -f $bad.Text)
    Assert-That ($bad.Text -notmatch 'saved and applied|Settings saved') ('Then nothing says "saved and applied". Got: {0}' -f $bad.Text)
} }
Assert-That ((Get-YumSettingsSavedText -ThemeWaits $false -Restarted $false -AdminChoiceFailed $true).Text -ceq 'Saved, except the administrator choice. The reason is next to it.') 'The sentence alone when nothing else is to say.'
$dl=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
Assert-That ($dl.Contains('if(-not $r.Success){ $adminChoiceFailed=$true;') -and $dl.Contains('-AdminChoiceFailed ([bool]$adminChoiceFailed)') -and $dl.Contains("TryFindResource(`$(if(`$saved42.Warning){'Warning'}else{'Success'}))")) 'Apply remembers the failed choice and colours the message by it.'
Assert-That ($dl.IndexOf('$adminChoiceFailed=$false') -gt 0 -and $dl.IndexOf('$adminChoiceFailed=$false') -lt $dl.IndexOf('$adminChoiceFailed=$true')) 'It starts as "not failed" on every Apply.'

Write-Host 'SettingsSavedWordsTest: PASS'
