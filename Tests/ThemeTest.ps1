#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28: themes - every theme defines every colour role, colours map with alpha kept, Classic changes nothing,
# and every XAML file still parses after mapping.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
foreach($t in Get-YumThemeList){
    $r=Get-YumThemeRoles -Name $t.Name
    foreach($k in $script:YumThemeBase.Keys){ Assert-That ([string]$r[$k] -match '^[0-9A-Fa-f]{6}$') ("{0}: role {1} missing" -f $t.Name,$k) }
}
[void](Initialize-YumThemeMap -Name 'Classic'); Assert-That ($script:YumThemeMap.Count -eq 0) 'Classic purple changes nothing.'
[void](Initialize-YumThemeMap -Name 'Light')
Assert-That ((Convert-YumThemeHex '#110A17') -eq '#F4F4F7' -and (Convert-YumThemeHex '#1AA855F7') -like '#1A*' -and (Convert-YumThemeHex '#1AA855F7') -ne '#1AA855F7' -and (Convert-YumThemeHex '#FFFFFF') -eq '#FFFFFF') 'Colours map, alpha is kept, white text on buttons stays white.'
Assert-That ([bool]$script:YumThemeIsLight) 'Light is light.'
foreach($t in Get-YumThemeList){ [void](Initialize-YumThemeMap -Name $t.Name); if($t.Name -ne 'System'){ Assert-That ([bool]$script:YumThemeIsLight -eq [bool]$t.IsLight) ("{0}: light flag" -f $t.Name) } }
foreach($t in @(Get-YumThemeList | Where-Object { $_.Name -ne 'System' -and $_.Name -ne 'Light' -and -not $_.IsLight })){ Assert-That (@(Get-YumThemeList | Where-Object { $_.Name -eq ($t.Name+'Light') -or ($t.Name -eq 'Dark' -and $_.Name -eq 'Light') }).Count -eq 1) ("{0} has a light twin" -f $t.Name) }
foreach($name in @(Get-YumThemeList | ForEach-Object { $_.Name })){
    [void](Initialize-YumThemeMap -Name $name)
    foreach($f in Get-ChildItem (Join-Path $repoRoot 'UI\Xaml') -Filter *.xaml){ $x=Convert-YumThemeText ([IO.File]::ReadAllText($f.FullName)); try{ [xml]$null=$x }catch{ throw ("{0} breaks in {1}: {2}" -f $f.Name,$name,$_.Exception.Message) } }
}
Assert-That (@(Get-YumThemeCards).Count -eq @(Get-YumThemeList).Count) 'Settings shows a card for every theme.'
# 5.27.9: a copy of YUMRAM recolours only its own shortcuts (another copy on another theme used to undo them).
Assert-That (Test-YumOwnShortcutTarget -Target (Join-Path $script:Yum.Root 'YUMRAM.exe')) 'This copy''s own shortcut is recoloured.'
Assert-That (-not (Test-YumOwnShortcutTarget -Target (Join-Path $env:LOCALAPPDATA 'Some\Other\YUMRAM\YUMRAM.exe'))) 'Another copy''s shortcut is left alone.'
Assert-That (-not (Test-YumOwnShortcutTarget -Target '')) 'A shortcut without a target is left alone.'
Write-Host ('ThemeTest passed ({0} themes, every XAML file maps cleanly).' -f @(Get-YumThemeList).Count)
