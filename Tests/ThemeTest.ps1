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
# 5.28.3 (user: "taskbar still shows purple"): Windows' taskbar remembers the icon per app ID, so each accent gets its own
# ID; and the themed icon is recoloured from the icon's real colour, so it matches the accent (Midnight came out indigo).
[void](Initialize-YumThemeMap -Name 'Classic'); Assert-That ((Get-YumAppId) -eq 'YUMRAM.App') 'Classic keeps the plain taskbar ID.'
[void](Initialize-YumThemeMap -Name 'Midnight'); $idMid=Get-YumAppId
[void](Initialize-YumThemeMap -Name 'Forest'); Assert-That ($idMid -eq 'YUMRAM.App.3B82F6' -and (Get-YumAppId) -ne $idMid) ('Each accent has its own taskbar ID ({0}, {1}).' -f $idMid,(Get-YumAppId))
Add-Type -AssemblyName System.Drawing
$icoDir=Join-Path $env:TEMP ('yum-icon-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $icoDir | Out-Null; $oldDir=$script:Yum.ConfigDirectory
try{
    $script:Yum.ConfigDirectory=$icoDir
    foreach($name in 'Midnight','Forest'){
        [void](Initialize-YumThemeMap -Name $name); $acc=(Convert-YumThemeHex '#A855F7').TrimStart('#')
        $f=Get-YumThemedIconFile -Source (Join-Path $repoRoot 'Launcher\YUMRAM.ico'); Assert-That ($f -and [IO.File]::Exists($f)) "$name icon file made"
        $d=New-Object System.Windows.Media.Imaging.IconBitmapDecoder((New-Object Uri($f)),'None','OnLoad'); $fr=@($d.Frames | Where-Object { $_.PixelWidth -eq 32 })[0]
        $b=New-Object System.Windows.Media.Imaging.FormatConvertedBitmap($fr,[System.Windows.Media.PixelFormats]::Bgra32,$null,0); $px=New-Object byte[] (32*32*4); $b.CopyPixels($px,128,0)
        $sr=0;$sg=0;$sb=0;$n=0; for($i=0;$i -lt $px.Length;$i+=4){ if($px[$i+3] -gt 200){ $mx=[Math]::Max($px[$i+2],[Math]::Max($px[$i+1],$px[$i])); $mn=[Math]::Min($px[$i+2],[Math]::Min($px[$i+1],$px[$i])); if($mx-$mn -gt 30){ $sr+=$px[$i+2];$sg+=$px[$i+1];$sb+=$px[$i];$n++ } } }
        $got=[System.Drawing.Color]::FromArgb([int]($sr/$n),[int]($sg/$n),[int]($sb/$n)); $want=[System.Drawing.ColorTranslator]::FromHtml('#'+$acc)
        $dh=[Math]::Abs($got.GetHue()-$want.GetHue()); if($dh -gt 180){ $dh=360-$dh }
        Assert-That ($dh -lt 8) ('{0}: the taskbar icon is the accent colour (hue {1:N0} vs {2:N0}).' -f $name,$got.GetHue(),$want.GetHue())
    }
}finally{ $script:Yum.ConfigDirectory=$oldDir; Remove-Item -LiteralPath $icoDir -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('ThemeTest passed ({0} themes, every XAML file maps cleanly).' -f @(Get-YumThemeList).Count)
