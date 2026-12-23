#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-038): Settings > Reset puts back exactly the values YUMRAM comes with (Config\default-config.json). Before, it
# switched "Look up unknown programs online" on. The boxes are stand-ins here; no window is opened and nothing is saved.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$def=[IO.File]::ReadAllText((Join-Path $repo 'Config\default-config.json')) | ConvertFrom-Json
$dlg=[IO.File]::ReadAllText((Join-Path $repo 'UI\Dialogs.ps1')); $xaml=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Settings.xaml'))
$new={ param([bool]$Wrong)
    $u=@{}
    foreach($k in $script:YumSettingsBoxes.Keys){ $u[$k]=[pscustomobject]@{Text='999'} }
    foreach($k in @($script:YumSettingsSwitches)+@('EnableOptionalBackground','EnableOptionalServices')){ $u[$k]=[pscustomobject]@{IsChecked=$Wrong} }
    foreach($k in 'GlobalHotkey','CpuSystemPercent','CpuProcessPercent','CpuExclusions'){ $u[$k]=[pscustomobject]@{Text='x'} }
    $u.Mode=[pscustomobject]@{SelectedIndex=-1;Items=@('Safe','Balanced','Aggressive' | ForEach-Object { [pscustomobject]@{Tag=$_} })}
    $u.CpuCareLevel=[pscustomobject]@{SelectedIndex=-1;Items=@('Gentle','Balanced','Strong' | ForEach-Object { [pscustomobject]@{Tag=$_} })}
    $u.GamePriority=[pscustomobject]@{SelectedIndex=3}; $u.GamePowerPlanBattery=[pscustomobject]@{SelectedIndex=2}; $u.Validation=[pscustomobject]@{Text='';Foreground=$null}
    $u }

foreach($wrong in $true,$false){
    $u=& $new $wrong; Set-YumSettingsDefaults -Ui $u
    Assert-That (-not $u.EnableOnlineResearch.IsChecked) 'Reset never turns "Look up unknown programs online" on.'
    Assert-That (-not $u.CommunityShareResults.IsChecked) 'Reset never turns sharing on.'
    foreach($k in $script:YumSettingsSwitches){ Assert-That ($null -ne $def.PSObject.Properties[$k] -and [bool]$u[$k].IsChecked -eq [bool]$def.$k) ('{0}: {1}, YUMRAM comes with {2}' -f $k,$u[$k].IsChecked,$def.$k) }
    foreach($k in $script:YumSettingsBoxes.Keys){ $n=$script:YumSettingsBoxes[$k]; Assert-That ($null -ne $def.PSObject.Properties[$n] -and [double]::Parse($u[$k].Text,[Globalization.CultureInfo]::InvariantCulture) -eq [double]$def.$n) ('{0}: {1}, YUMRAM comes with {2}' -f $k,$u[$k].Text,$def.$n) }
    Assert-That ([string]$u.Mode.Items[$u.Mode.SelectedIndex].Tag -eq [string]$def.Mode -and [string]$u.CpuCareLevel.Items[$u.CpuCareLevel.SelectedIndex].Tag -eq [string]$def.CpuCareLevel) 'Mode and CPU care level.'
    Assert-That ($u.GamePriority.SelectedIndex -eq 0 -and [string]$def.GamePriority -eq 'KeepExisting' -and $u.GamePowerPlanBattery.SelectedIndex -eq 0) 'The game''s priority and power plan are left alone.'
    Assert-That (-not $u.EnableOptionalBackground.IsChecked -and -not $u.EnableOptionalServices.IsChecked) 'No program or service is closed by itself.'
    Assert-That ($u.GlobalHotkey.Text -eq [string]$def.GlobalHotkey -and $u.CpuSystemPercent.Text -eq [string]$def.CpuBalanceSystemPercent -and $u.CpuProcessPercent.Text -eq [string]$def.CpuBalanceProcessPercent -and $u.CpuExclusions.Text -eq '' -and $u.Validation.Text -match 'Press Apply') 'The other boxes.'
}
# A later change of a default reaches Reset by itself.
$d=New-YumConfigFromDefaults; $d['ShowTrayIcon']=$false; $d['ScannerMaxItems']=55; $u=& $new $true; Set-YumSettingsDefaults -Ui $u -Defaults $d
Assert-That (-not $u.ShowTrayIcon.IsChecked -and $u.ScannerMaxItems.Text -eq '55') 'The values come from the defaults, not from a second list.'

# Every switch in the Settings window is either put back by Reset, or on this list with its reason.
$other=@{EnableOptionalBackground='two settings together';EnableOptionalServices='another name';StartWithWindows='Reset says it is not changed'}
$boxes=@([regex]::Matches($xaml,'<CheckBox\b[^>]*?x:Name="(\w+)"') | ForEach-Object { $_.Groups[1].Value }); Assert-That ($boxes.Count -ge 20) ('Switches found: {0}' -f $boxes.Count)
$missing=@($boxes | Where-Object { $_ -notin $script:YumSettingsSwitches -and -not $other.ContainsKey($_) }); Assert-That (-not $missing.Count) ('Not put back by Reset: {0}' -f ($missing -join ', '))
Assert-That ($dlg -match '\$loadDefaults=\{param\(\$u\) Set-YumSettingsDefaults -Ui \$u \}' -and $dlg -match '\$State\.LoadDefaults \$u') 'The Reset button uses it.'
'SettingsResetTest passed: Reset puts back what YUMRAM comes with, and never turns online look-ups or sharing on.'
