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
# 5.28.8 (#5): Classic purple keeps every design colour except the button text (dark on the purple, which white failed at
# 3.96:1) and the pressed shade (lighter, so the dark text still reads) - Repair-YumAccentText.
[void](Initialize-YumThemeMap -Name 'Classic'); Assert-That ((@($script:YumThemeMap.Keys | Sort-Object) -join ',') -eq '8B3FD9,FFFFFE' -and $script:YumThemeMap['FFFFFE'] -eq '110A17') ('Classic purple changes only the button text and pressed shade (got: {0}).' -f (@($script:YumThemeMap.Keys | Sort-Object) -join ','))
$ra=Repair-YumAccentText -Roles @{Bg='F4F4F7';Accent='FF8C00';AccentHover='E07B00';AccentPressed='BF6900'}
Assert-That ($ra.OnAccent -eq 'FFFFFF' -and (Get-YumContrastRatio 'FFFFFF' $ra.Accent) -ge 4.5) 'Light theme with a pale accent: white text, the accent darkened until it reads.'
$ra=Repair-YumAccentText -Roles @{Bg='15100D';Accent='E11D48';AccentHover='E64669';AccentPressed='B8183B'}
Assert-That ($ra.OnAccent -eq 'FFFFFF' -and $ra.Accent -eq 'E11D48' -and (Get-YumContrastRatio 'FFFFFF' $ra.AccentHover) -ge 4.5) 'Dark theme where white reads on the accent: white text, the accent kept, hover made darker.'
$ra=Repair-YumAccentText -Roles @{Bg='111113';Accent='8B5CF6';AccentHover='A079F8';AccentPressed='724BCA'}
Assert-That ($ra.OnAccent -eq '111113' -and (Get-YumContrastRatio '111113' $ra.AccentPressed) -ge 4.5 -and $ra.AccentPressed -ne $ra.Accent) 'Dark theme where white fails: dark text, every shade light enough for it.'
[void](Initialize-YumThemeMap -Name 'Light')
Assert-That ((Convert-YumThemeHex '#110A17') -eq '#F4F4F7' -and (Convert-YumThemeHex '#1AA855F7') -like '#1A*' -and (Convert-YumThemeHex '#1AA855F7') -ne '#1AA855F7' -and (Convert-YumThemeHex '#FFFFFF') -eq '#FFFFFF') 'Colours map, alpha is kept, white text on buttons stays white.'
Assert-That ([bool]$script:YumThemeIsLight) 'Light is light.'
foreach($t in Get-YumThemeList){ [void](Initialize-YumThemeMap -Name $t.Name); if($t.Name -ne 'System'){ Assert-That ([bool]$script:YumThemeIsLight -eq [bool]$t.IsLight) ("{0}: light flag" -f $t.Name) } }
# 5.28.8 (Docs/Design/THEMES-2026-12.md): Classic light and Paper white looked like Light, so Classic purple and OLED black
# share Light as their light side.
foreach($t in @(Get-YumThemeList | Where-Object { $_.Name -notin 'System','Light','Classic','Oled' -and -not $_.IsLight })){ Assert-That (@(Get-YumThemeList | Where-Object { $_.Name -eq ($t.Name+'Light') -or ($t.Name -eq 'Dark' -and $_.Name -eq 'Light') }).Count -eq 1) ("{0} has a light twin" -f $t.Name) }
foreach($name in @(Get-YumThemeList | ForEach-Object { $_.Name })){
    [void](Initialize-YumThemeMap -Name $name)
    foreach($f in Get-ChildItem (Join-Path $repoRoot 'UI\Xaml') -Filter *.xaml){ $x=Convert-YumThemeText ([IO.File]::ReadAllText($f.FullName)); try{ [xml]$null=$x }catch{ throw ("{0} breaks in {1}: {2}" -f $f.Name,$name,$_.Exception.Message) } }
}
Assert-That (@(Get-YumThemeCards).Count -eq @(Get-YumThemeList).Count) 'Settings shows a card for every theme.'
# 5.28.8 (owner: "we only need thebubblg gum dark and light ... i dont ant duplicates"; Docs/Design/THEMES-2026-12.md):
# look-alikes merged, 17 themes left. A saved old name becomes its closest remaining theme (never Classic's dark colours
# by accident, never an error), at start-up and wherever a theme is drawn.
$names=@(Get-YumThemeList | ForEach-Object { $_.Name })
Assert-That ($names.Count -eq 17) ('Settings offers 17 themes (got {0}).' -f $names.Count)
$merged=[ordered]@{Pink='Bubblegum';Rose='Bubblegum';PinkLight='BubblegumLight';RoseLight='BubblegumLight';Lavender='Classic';LavenderLight='Light';ClassicLight='Light';OledLight='Light'}
foreach($gone in $merged.Keys){ Assert-That ($names -notcontains $gone) ('{0} is no longer offered.' -f $gone) }
foreach($keep in 'Bubblegum','BubblegumLight','Classic','Oled','Light','Ocean','OceanLight','Crimson','CrimsonLight'){ Assert-That ($names -contains $keep) ('{0} stays.' -f $keep) }
Assert-That ((Get-YumThemeRoles -Name 'Ocean').Accent -eq '0891B2' -and (Get-YumThemeRoles -Name 'OceanLight').Accent -eq '0E7490' -and (Get-YumThemeRoles -Name 'Crimson').Accent -eq 'E11D48' -and (Get-YumThemeRoles -Name 'CrimsonLight').Accent -eq '9F1239') 'Ocean is cyan and Crimson crimson, so neither looks like Forest or Sunset.'
foreach($pair in @(@($merged.Keys | ForEach-Object { ,@($_,$merged[$_]) }) + @(,@('pinklight','BubblegumLight')) + @(,@('Ocean','Ocean')))){
    $to=Resolve-YumThemeName $pair[0]
    Assert-That ($to -eq $pair[1] -and $names -contains $to) ('A saved "{0}" becomes "{1}", a theme that exists (got "{2}").' -f $pair[0],$pair[1],$to)
    [void](Initialize-YumThemeMap -Name $pair[0]); Assert-That ($script:YumThemeName -eq $pair[1] -and [bool]$script:YumThemeIsLight -eq ($pair[1] -like '*Light')) ('{0} draws as {1}.' -f $pair[0],$pair[1])
    $a=Get-YumThemeRoles -Name $pair[0]; $b=Get-YumThemeRoles -Name $pair[1]; Assert-That ($a.Bg -eq $b.Bg -and $a.Accent -eq $b.Accent) ('{0} has {1}''s colours.' -f $pair[0],$pair[1])
}
$cfgSrc=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Config.ps1'))
Assert-That ($cfgSrc -match "if\(\`$script:Yum\.Config\.Contains\('Theme'\)\)\{ \`$tn=\[string\]\`$script:Yum\.Config\['Theme'\]; \`$tr=Resolve-YumThemeName \`$tn") 'A saved retired theme is rewritten when the settings load.'
# 5.28.8 (QA, CEO group 6): a name YUMRAM never had becomes Follow Windows, not Classic's dark colours with nothing ticked.
Assert-That ((Resolve-YumThemeName 'Nonsense') -eq 'System' -and (Resolve-YumThemeName 'midnightlight') -eq 'MidnightLight' -and (Resolve-YumThemeName ' Oled ') -eq 'Oled' -and [string]::IsNullOrEmpty((Resolve-YumThemeName ''))) 'Unknown name -> System; known names keep their spelling; empty stays empty.'
Assert-That ((@($script:YumThemeNames) -join ',') -eq ($names -join ',')) ('Config''s theme names match the Settings list (Config: {0}; Settings: {1}).' -f (@($script:YumThemeNames) -join ','),($names -join ','))
$oldTheme=$script:Yum.Config['Theme']
try{ $script:Yum.Config['Theme']='RoseLight'; Assert-That (@(Get-YumThemeCards | Where-Object { $_.Current }).Name -eq 'BubblegumLight') 'Settings marks Bubblegum light as current for an old Rose light.' }
finally{ $script:Yum.Config['Theme']=$oldTheme }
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
