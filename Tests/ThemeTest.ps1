#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28: themes - every theme defines every colour role, colours map with alpha kept, Lavender keeps the design backgrounds,
# and every XAML file still parses after mapping.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
Add-Type -AssemblyName System.Drawing
foreach($t in Get-YumThemeList){
    $r=Get-YumThemeRoles -Name $t.Name
    foreach($k in $script:YumThemeBase.Keys){ Assert-That ([string]$r[$k] -match '^[0-9A-Fa-f]{6}$') ("{0}: role {1} missing" -f $t.Name,$k) }
}
# 5.28.9 (owner: "classic purple should be lavender"): Lavender (was Classic purple) keeps every design background, line and
# text colour - the design colours stay the source the map keys on - and swaps only the accent family to a soft lavender and
# the button text (dark on the pale accent) - Repair-YumAccentText.
[void](Initialize-YumThemeMap -Name 'Lavender'); $lavKeys=@($script:YumThemeMap.Keys | Sort-Object)
Assert-That (($lavKeys -join ',') -eq '8B3FD9,A855F7,B977FA,C084FC,C4B5FD,CFA8FF,D8B4FE,F3E8FF,FFFFFE' -and $script:YumThemeMap['A855F7'] -eq $script:YumLavenderAccent -and $script:YumThemeMap['FFFFFE'] -eq '110A17') ('Lavender changes only the accent family and the button text (got: {0}).' -f ($lavKeys -join ','))
$lavHsl=[System.Drawing.Color]::FromArgb([Convert]::ToInt32($script:YumLavenderAccent,16) -bor 0xFF000000)
Assert-That ($lavHsl.GetHue() -ge 255 -and $lavHsl.GetHue() -le 280 -and $lavHsl.GetBrightness() -gt 0.72) ('Lavender is a soft, light lavender ({0}).' -f $script:YumLavenderAccent)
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
# 5.28.9: every dark theme has its own light twin again (Lavender light came back; OLED black is gone).
foreach($t in @(Get-YumThemeList | Where-Object { $_.Name -notin 'System','Light' -and -not $_.IsLight })){ Assert-That (@(Get-YumThemeList | Where-Object { $_.Name -eq ($t.Name+'Light') -or ($t.Name -eq 'Dark' -and $_.Name -eq 'Light') }).Count -eq 1) ("{0} has a light twin" -f $t.Name) }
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
# 5.28.9: Classic purple is Lavender, Classic light its light twin, OLED black is merged into Dark.
$merged=[ordered]@{Pink='Bubblegum';Rose='Bubblegum';PinkLight='BubblegumLight';RoseLight='BubblegumLight';Classic='Lavender';ClassicLight='LavenderLight';Oled='Dark';OledLight='Light'}
foreach($gone in $merged.Keys){ Assert-That ($names -notcontains $gone) ('{0} is no longer offered.' -f $gone) }
foreach($keep in 'Bubblegum','BubblegumLight','Lavender','LavenderLight','Light','Ocean','OceanLight','Crimson','CrimsonLight'){ Assert-That ($names -contains $keep) ('{0} stays.' -f $keep) }
Assert-That ((Get-YumThemeRoles -Name 'Ocean').Accent -eq '0891B2' -and (Get-YumThemeRoles -Name 'OceanLight').Accent -eq '0E7490') 'Ocean is cyan, so it does not look like Forest.'
# 5.28.9 (owner: "crimson theme looks little pink"): Crimson is a true deep red (hue 350-12, not rose), on a deep red-brown.
foreach($cn in 'Crimson','CrimsonLight'){ $cr=Get-YumThemeRoles -Name $cn
    foreach($ck in 'Accent','Bg'){ $cc=[System.Drawing.Color]::FromArgb([Convert]::ToInt32([string]$cr[$ck],16) -bor 0xFF000000); $ch=$cc.GetHue(); $lo=$(if($ck -eq 'Accent'){350}else{345}); $hi=$(if($ck -eq 'Accent'){12}else{15})
        Assert-That (($ch -ge $lo -or $ch -le $hi) -and ($ck -ne 'Accent' -or $cc.GetSaturation() -ge 0.6)) ('{0}: {1} {2} is red, not pink (hue {3:N0}, saturation {4:N2}).' -f $cn,$ck,$cr[$ck],$ch,$cc.GetSaturation()) } }
foreach($pair in @(@($merged.Keys | ForEach-Object { ,@($_,$merged[$_]) }) + @(,@('pinklight','BubblegumLight')) + @(,@('Ocean','Ocean')))){
    $to=Resolve-YumThemeName $pair[0]
    Assert-That ($to -eq $pair[1] -and $names -contains $to) ('A saved "{0}" becomes "{1}", a theme that exists (got "{2}").' -f $pair[0],$pair[1],$to)
    [void](Initialize-YumThemeMap -Name $pair[0]); Assert-That ($script:YumThemeName -eq $pair[1] -and [bool]$script:YumThemeIsLight -eq ($pair[1] -like '*Light')) ('{0} draws as {1}.' -f $pair[0],$pair[1])
    $a=Get-YumThemeRoles -Name $pair[0]; $b=Get-YumThemeRoles -Name $pair[1]; Assert-That ($a.Bg -eq $b.Bg -and $a.Accent -eq $b.Accent) ('{0} has {1}''s colours.' -f $pair[0],$pair[1])
}
$cfgSrc=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Config.ps1'))
Assert-That ($cfgSrc -match "if\(\`$script:Yum\.Config\.Contains\('Theme'\)\)\{ \`$tn=\[string\]\`$script:Yum\.Config\['Theme'\]; \`$tr=Resolve-YumThemeName \`$tn") 'A saved retired theme is rewritten when the settings load.'
# 5.28.8 (QA, CEO group 6): a name YUMRAM never had becomes Follow Windows, not Classic's dark colours with nothing ticked.
Assert-That ((Resolve-YumThemeName 'Nonsense') -eq 'System' -and (Resolve-YumThemeName 'midnightlight') -eq 'MidnightLight' -and (Resolve-YumThemeName ' Oled ') -eq 'Dark' -and (Resolve-YumThemeName 'lavender') -eq 'Lavender' -and [string]::IsNullOrEmpty((Resolve-YumThemeName ''))) 'Unknown name -> System; known names keep their spelling; empty stays empty.'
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
# 5.28.9: no theme keeps the plain ID now - Lavender has its own accent, ID and icon; the brand icon stays inside YUMRAM.exe.
foreach($n in @(Get-YumThemeList | Where-Object { $_.Name -ne 'System' } | ForEach-Object { $_.Name })){ [void](Initialize-YumThemeMap -Name $n); Assert-That ((Get-YumAppId) -like 'YUMRAM.App.*') ('{0} has its own taskbar ID ({1}).' -f $n,(Get-YumAppId)) }
[void](Initialize-YumThemeMap -Name 'Lavender'); Assert-That ((Get-YumAppId) -eq ('YUMRAM.App.'+$script:YumLavenderAccent)) 'Lavender''s taskbar ID is its new accent.'
[void](Initialize-YumThemeMap -Name 'Midnight'); $idMid=Get-YumAppId
[void](Initialize-YumThemeMap -Name 'Forest'); Assert-That ($idMid -eq 'YUMRAM.App.3B82F6' -and (Get-YumAppId) -ne $idMid) ('Each accent has its own taskbar ID ({0}, {1}).' -f $idMid,(Get-YumAppId))
Add-Type -AssemblyName System.Drawing
$icoDir=Join-Path $env:TEMP ('yum-icon-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $icoDir | Out-Null; $oldDir=$script:Yum.ConfigDirectory
try{
    $script:Yum.ConfigDirectory=$icoDir
    foreach($name in 'Midnight','Forest','Lavender','LavenderLight','Crimson','CrimsonLight','Dark'){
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
# 5.28.9 (CEO, QA): Classic purple -> Lavender, OLED black -> Dark and the Crimson recolour change the theme's accent, and
# the taskbar identity and shortcut icon come from the accent. A pin, Start menu entry and desktop shortcut made on the old
# build must move to the new identity and icon on the first start after the upgrade (no second taskbar button, no old
# colour). Real path: the old config.json is loaded by Initialize-YumConfig, then the shortcuts are updated - all in temp
# folders (never the real taskbar, Start menu or desktop).
$up=Join-Path $env:TEMP ('yum-upgrade-'+[guid]::NewGuid().ToString('N')); $oldDataRoot=Get-Variable -Name DataRoot -Scope Script -ValueOnly -ErrorAction SilentlyContinue
$upSh=New-Object -ComObject WScript.Shell
try{
    $olds=[ordered]@{
        Classic=@{Id='YUMRAM.App';Icon='exe';Want='Lavender'}
        Oled=@{Id='YUMRAM.App';Icon='exe';Want='Dark'}
        Crimson=@{Id='YUMRAM.App.E11D48';Icon='icon-v2-E11D48.ico';Want='Crimson'}
    }
    foreach($old in $olds.Keys){
        $o=$olds[$old]; $box=Join-Path $up $old; $data=Join-Path $box 'data'; $inst=Join-Path $box 'inst'
        $pins=Join-Path $box 'User Pinned\TaskBar'; $menu=Join-Path $box 'Start Menu\Programs\YUMRAM'; $desk=Join-Path $box 'Desktop'
        foreach($d in $data,$inst,$pins,$menu,$desk){ [void][IO.Directory]::CreateDirectory($d) }
        $exe=Join-Path $inst 'YUMRAM.exe'; [IO.File]::WriteAllBytes($exe,[byte[]]@(0))
        # The old build's saved theme and its shortcuts: old accent's ID, old icon.
        [IO.File]::WriteAllText((Join-Path $data 'config.json'),('{{"Theme":"{0}"}}' -f $old))
        $oldIcon=$(if($o.Icon -eq 'exe'){ $exe+',0' }else{ $f0=Join-Path $data $o.Icon; Copy-Item -LiteralPath (Join-Path $repoRoot 'Launcher\YUMRAM.ico') -Destination $f0; $f0+',0' })
        $lnks=@((Join-Path $pins 'YUMRAM.lnk'),(Join-Path $menu 'YUMRAM.lnk'),(Join-Path $desk 'YUMRAM.lnk'))
        foreach($l in $lnks){ $s=$upSh.CreateShortcut($l); $s.TargetPath=$exe; $s.WorkingDirectory=$inst; $s.IconLocation=$oldIcon; $s.Save(); [void][Runtime.InteropServices.Marshal]::ReleaseComObject($s)
            Assert-That ([YumWindowChrome]::SetShortcutAppId($l,$o.Id) -and [YumWindowChrome]::GetShortcutAppId($l) -eq $o.Id) ('{0}: the old build''s shortcut is set up ({1}).' -f $old,$l) }
        # The upgrade: the new build loads the old settings, builds its theme, then moves the shortcuts.
        $script:DataRoot=$data; Initialize-YumConfig; $script:Yum['InstallRoot']=$inst; $script:YumThemeMap=$null
        Assert-That ([string]$script:Yum.Config['Theme'] -eq $o.Want) ('A saved "{0}" loads as {1} (got {2}).' -f $old,$o.Want,$script:Yum.Config['Theme'])
        Update-YumShortcutIcons -Roots @($pins,(Join-Path $box 'Start Menu\Programs'),$desk)
        $id=Get-YumAppId; $acc=(Convert-YumThemeHex '#A855F7').TrimStart('#'); $icon=Join-Path $data ('icon-v2-{0}.ico' -f $acc)
        Assert-That ($script:YumThemeName -eq $o.Want -and $id -eq ('YUMRAM.App.'+$acc) -and $id -ne $o.Id) ('{0}: the new identity is {1}''s ({2}).' -f $old,$o.Want,$id)
        Assert-That ([IO.File]::Exists($icon)) ('{0}: {1}''s icon is made ({2}).' -f $old,$o.Want,$icon)
        foreach($l in $lnks){
            $s=$upSh.CreateShortcut($l); $il=[string]$s.IconLocation; [void][Runtime.InteropServices.Marshal]::ReleaseComObject($s)
            Assert-That ($il -ieq ($icon+',0')) ('{0}: {1} shows the new icon (got {2}).' -f $old,$l,$il)
            Assert-That ([string][YumWindowChrome]::GetShortcutAppId($l) -ceq $id) ('{0}: {1} is on the new taskbar identity (got {2}).' -f $old,$l,[YumWindowChrome]::GetShortcutAppId($l))
        }
    }
}finally{
    [void][Runtime.InteropServices.Marshal]::ReleaseComObject($upSh)
    if($null -ne $oldDataRoot){ $script:DataRoot=$oldDataRoot }else{ Remove-Variable -Name DataRoot -Scope Script -ErrorAction SilentlyContinue }
    Initialize-YumConfig; $script:YumThemeMap=$null
    Remove-Item -LiteralPath $up -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ('ThemeTest passed ({0} themes, every XAML file maps cleanly).' -f @(Get-YumThemeList).Count)
