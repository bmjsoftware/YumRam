#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.8: Settings - plain-word errors, nothing saved when one box is wrong, Reset defaults = default-config.json,
# and leaving with changes that were not applied asks first.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}

Assert-That ((Get-YumSettingLabel -Key 'SafePressurePercent') -like 'Advanced:*Safe*') 'Errors name the box, not the config key.'
Assert-That ((Get-YumSettingLabel -Key 'Unknown') -eq 'Unknown') 'An unknown key is shown as it is.'

[xml]$x=Read-YumXamlText -Path (Join-Path $root 'UI\Xaml\Settings.xaml'); $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
$ui=@{}; foreach($n in 'MinimumAvailable','AutoDetectGames','Mode','Validation'){ $ui[$n]=$w.FindName($n) }
$ui.MinimumAvailable.Text='4.0'; $ui.Mode.SelectedIndex=1
$a=Get-YumSettingsSnapshot -Ui $ui
$ui.MinimumAvailable.Text='5.0'; $b=Get-YumSettingsSnapshot -Ui $ui
$ui.MinimumAvailable.Text='4.0'; $ui.AutoDetectGames.IsChecked=-not [bool]$ui.AutoDetectGames.IsChecked; $c=Get-YumSettingsSnapshot -Ui $ui
Assert-That ($a -ne $b -and $a -ne $c) 'A changed box or tick is noticed.'
$ui.AutoDetectGames.IsChecked=-not [bool]$ui.AutoDetectGames.IsChecked
Assert-That ((Get-YumSettingsSnapshot -Ui $ui) -eq $a) 'Putting it back counts as unchanged.'
$w.Close()

$d=[IO.File]::ReadAllText((Join-Path $root 'UI\Dialogs.ps1'))
$body=$d.Substring($d.IndexOf('function Show-YumSettings')); $body=$body.Substring(0,$body.IndexOf('function Get-YumDonateGoalText'))
$apply=$body.Substring($body.IndexOf('$ui.Apply.Add_Click'))
Assert-That ($apply.IndexOf('$vals.SafePressurePercent -lt') -lt $apply.IndexOf('foreach($k in $vals.Keys){Update-YumConfigValue')) 'Every box is checked before anything is saved.'
Assert-That ($body -match 'Add_Closing' -and $body -match 'did not press Apply') 'Leaving with changes asks first.'
Assert-That ($body -notmatch "Get-YumBrush '#") 'Messages use the theme colours.'
$j=Get-Content (Join-Path $root 'Config\default-config.json') -Raw | ConvertFrom-Json
Assert-That ((-not [bool]$j.AutoCloseOptionalApps) -and $d -match 'EnableOptionalBackground\.IsChecked=\(\[bool\]\$d\[''EnableOptionalBackgroundCleanup''\] -and \[bool\]\$d\[''AutoCloseOptionalApps''\]\)') 'Reset defaults leaves closing background apps off, like a new install.'
Assert-That ((-not [bool]$j.GameStandbyGuard) -and $script:YumSettingsSwitches -contains 'GameStandbyGuard') 'Reset defaults turns the anti-stutter option off, like a new install.'
Write-Host 'SettingsTest passed.'
