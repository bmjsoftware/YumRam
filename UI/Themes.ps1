# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28 (user: "light and dark mode", "create different themes"): themes. Every window's XAML is read as text
# (Read-YumXamlText) and every colour set from code goes through Get-YumBrush, so a theme is a colour map: each of the
# app's design colours (the original Classic purple values below) is swapped for the theme's value as windows load. Alpha
# prefixes (#1AA855F7) are kept. The theme is chosen in Settings and applies the next time YUMRAM starts.
# 5.28.9: these design colours stay the source the map keys on (the XAML is drawn with them); no theme shows them as they
# are any more - Lavender (was Classic purple) keeps their backgrounds with a soft lavender accent.

# The design colours YUMRAM is drawn with, by role. Every theme gives a value for each role.
$script:YumThemeBase=[ordered]@{
    Bg='110A17'; Bg2='1A1024'; Surface='1B1224'; Surface2='24182F'; Surface3='2A1C3A'; Hover='2E2040'; AccentSoft='2C1A45'; Deep='321B42'
    Line='33244A'; LineStrong='4C3470'; Line3='5B3B7A'
    Accent='A855F7'; AccentHover='B977FA'; AccentPressed='8B3FD9'; AccentLight='C084FC'; AccentLighter='CFA8FF'; Brand='D8B4FE'; Lavender='C4B5FD'; AccentTint='F3E8FF'
    Text='F4EEFB'; Muted='B9A9CB'; Muted2='B8A9C9'; Faint='9787AA'; Faint2='9888AB'
    Success='4ADE80'; Success2='34D399'; SuccessLight='86EFAC'; Warning='FBBF24'; WarningLight='FDE68A'; Danger='F87171'; DangerLight='FCA5A5'
    Info='7DD3FC'; InfoLight='B7E3FF'; Pink='F9A8D4'; PinkStrong='FF9ECD'
    # 5.28.8 (#5): the text on filled accent buttons. Its own design value (one step off white) so the map can swap it
    # without touching every other white; Repair-YumAccentText picks white or the theme's dark Bg.
    OnAccent='FFFFFE'
    # 5.28.8 (Design A1): the edge of a control (switch off, text box, drop-down, check box, button). Repair-YumControlBorder
    # holds it to 3:1 on every background (WCAG 1.4.11); this is Classic's value.
    ControlBorder='796693'
}

function ConvertTo-YumHexShade {
    # Mixes a colour toward white (+) or black (-): -1..1.
    param([string]$Hex,[double]$Amount)
    $h=$Hex.TrimStart('#'); $c=@([Convert]::ToInt32($h.Substring(0,2),16),[Convert]::ToInt32($h.Substring(2,2),16),[Convert]::ToInt32($h.Substring(4,2),16))
    $o=foreach($v in $c){ if($Amount -ge 0){ [int][math]::Round($v+(255-$v)*$Amount) }else{ [int][math]::Round($v*(1+$Amount)) } }
    return ('{0:X2}{1:X2}{2:X2}' -f $o[0],$o[1],$o[2])
}

function New-YumAccentRoles {
    # The accent family from one colour. On a light background the "light" accents become deeper instead.
    param([string]$Accent,[switch]$Light)
    $a=$Accent.TrimStart('#').ToUpperInvariant()
    if($Light){
        return @{Accent=$a;AccentHover=(ConvertTo-YumHexShade $a -0.12);AccentPressed=(ConvertTo-YumHexShade $a -0.25);AccentLight=(ConvertTo-YumHexShade $a -0.1);AccentLighter=(ConvertTo-YumHexShade $a -0.15);Brand=(ConvertTo-YumHexShade $a -0.2);Lavender=(ConvertTo-YumHexShade $a -0.05);AccentTint=(ConvertTo-YumHexShade $a 0.9);AccentSoft=(ConvertTo-YumHexShade $a 0.86)}
    }
    return @{Accent=$a;AccentHover=(ConvertTo-YumHexShade $a 0.18);AccentPressed=(ConvertTo-YumHexShade $a -0.18);AccentLight=(ConvertTo-YumHexShade $a 0.25);AccentLighter=(ConvertTo-YumHexShade $a 0.45);Brand=(ConvertTo-YumHexShade $a 0.55);Lavender=(ConvertTo-YumHexShade $a 0.5);AccentTint=(ConvertTo-YumHexShade $a 0.88)}
}

function ConvertFrom-YumHsl {
    # Hue 0-360, saturation and lightness 0-100 -> "RRGGBB".
    param([double]$H,[double]$S,[double]$L)
    $s1=[math]::Max(0.0,[math]::Min(1.0,$S/100)); $l1=[math]::Max(0.0,[math]::Min(1.0,$L/100)); $h1=(($H % 360)+360) % 360
    $c=(1-[math]::Abs(2*$l1-1))*$s1; $x=$c*(1-[math]::Abs((($h1/60) % 2)-1)); $m=$l1-$c/2
    $rgb=switch([int][math]::Floor($h1/60)){ 0{@($c,$x,0)} 1{@($x,$c,0)} 2{@(0,$c,$x)} 3{@(0,$x,$c)} 4{@($x,0,$c)} default{@($c,0,$x)} }
    return ('{0:X2}{1:X2}{2:X2}' -f [int][math]::Round(($rgb[0]+$m)*255),[int][math]::Round(($rgb[1]+$m)*255),[int][math]::Round(($rgb[2]+$m)*255))
}

function New-YumToneRoles {
    # 5.27.6 (user: "make light mode for every version of dark mode"): backgrounds, lines and text for a theme from
    # one hue - the same lightness ladder for every dark theme, and its mirror for every light one, so each dark theme
    # has a light twin that reads the same. Lift brightens a dark ladder (Pink: "not so dark").
    param([double]$Hue,[double]$Sat,[switch]$Light,[double]$Lift=0)
    $tone={ param($l,$sm) ConvertFrom-YumHsl $Hue ($Sat*$sm) $l }
    if($Light){
        return @{Bg=(& $tone 96.5 1);Bg2=(& $tone 93.5 1);Surface=(& $tone 99.6 1);Surface2=(& $tone 95.2 1);Surface3=(& $tone 92.2 1);Hover=(& $tone 90 1);Deep=(& $tone 91.5 1)
            Line=(& $tone 87.5 0.8);LineStrong=(& $tone 78 0.6);Line3=(& $tone 70 0.5)
            Text=(& $tone 12 0.5);Muted=(& $tone 34 0.3);Muted2=(& $tone 34.5 0.3);Faint=(& $tone 46 0.22);Faint2=(& $tone 46.5 0.22)}
    }
    return @{Bg=(& $tone (6.5+$Lift) 1);Bg2=(& $tone (8.5+$Lift) 1);Surface=(& $tone (10+$Lift) 1);Surface2=(& $tone (13+$Lift) 1);Surface3=(& $tone (15.5+$Lift) 1);Hover=(& $tone (17.5+$Lift) 1);Deep=(& $tone (14+$Lift) 1)
        Line=(& $tone (18+$Lift) 0.9);LineStrong=(& $tone (27+$Lift) 0.8);Line3=(& $tone (33+$Lift) 0.7)
        Text=(& $tone 95.5 0.6);Muted=(& $tone 73 0.35);Muted2=(& $tone 72.5 0.35);Faint=(& $tone 57 0.28);Faint2=(& $tone 57.5 0.28)}
}

# Generated themes: Name -> hue, background saturation, accent (and Lift for dark ones). Each dark theme's light twin
# is "<Name>Light"; accents of light twins are deeper so white button text stays readable.
$script:YumToneThemes=[ordered]@{
    Bubblegum      =@{Hue=314;Sat=38;Accent='E455AC';Lift=4}
    BubblegumLight  =@{Hue=316;Sat=70;Accent='C9378E';Light=$true}
    MidnightLight   =@{Hue=220;Sat=42;Accent='2563EB';Light=$true}
    ForestLight     =@{Hue=150;Sat=24;Accent='047857';Light=$true}
    # 5.28.8 (Docs/Design/THEMES-2026-12.md): Ocean's teal looked like Forest's emerald, Crimson's red like Sunset's
    # orange (on white the same) - new cyan and crimson accents, same backgrounds.
    Ocean           =@{Hue=188;Sat=34;Accent='0891B2'}
    OceanLight      =@{Hue=182;Sat=38;Accent='0E7490';Light=$true}
    Sunset          =@{Hue=18;Sat=30;Accent='EA580C'}
    SunsetLight     =@{Hue=28;Sat=62;Accent='C2410C';Light=$true}
    # 5.28.9 (owner: "crimson theme looks little pink i wouldnt call it crimson"): a true deep red (E11D48 / 9F1239 were
    # rose) on deep red-brown, not wine. Danger gets its own shade so a warning in red still stands out from the accent.
    Crimson         =@{Hue=5;Sat=22;Accent='CC2936';Danger='FB7F5C';DangerLight='FCA58C'}
    CrimsonLight    =@{Hue=4;Sat=40;Accent='7A1A22';Light=$true;Danger='C70F0F';DangerLight='A70D0D'}
    # 5.28.9 (owner: "classic purple should be lavender and should have white version"): Lavender's light twin - lilac
    # whites with a deep, soft purple accent, so it never looks like Light's violet.
    LavenderLight   =@{Hue=272;Sat=55;Accent='725289';Light=$true}
}
# 5.28.9: Lavender (was Classic purple) keeps the design backgrounds and lines; only its accent moves to a soft lavender.
$script:YumLavenderAccent='C8A8F0'

function Get-YumThemeList {
    # Name, label, description - in the order Settings shows them.
    # 5.27.6: every dark theme sits next to its light twin; more pinks and four new colours.
    $l=@(
        ,@('System','Follow Windows','Light or dark like Windows, with your Windows accent colour.')
        ,@('Dark','Dark','Neutral graphite with a violet accent - calm and easy on the eyes.')
        ,@('Light','Light','Bright and clean, for daytime and well-lit rooms.')
        ,@('Bubblegum','Bubblegum','Bright magenta-pink, playful and vivid.')
        ,@('BubblegumLight','Bubblegum light','Candy pink with a magenta accent.')
        ,@('Lavender','Lavender','Soft lavender on deep purple.')
        ,@('LavenderLight','Lavender light','Lilac whites with a deep lavender accent.')
        ,@('Midnight','Midnight','Deep blue with a sky-blue accent.')
        ,@('MidnightLight','Midnight light','Cool sky-blue whites with a blue accent.')
        ,@('Ocean','Ocean','Deep teal with a cyan accent.')
        ,@('OceanLight','Ocean light','Sea-glass whites with a deep cyan accent.')
        ,@('Forest','Forest','Dark green-grey with an emerald accent.')
        ,@('ForestLight','Forest light','Fresh mint whites with an emerald accent.')
        ,@('Sunset','Sunset','Warm ember browns with an orange accent.')
        ,@('SunsetLight','Sunset light','Peach whites with a burnt-orange accent.')
        ,@('Crimson','Crimson','Deep red-brown with a true red accent.')
        ,@('CrimsonLight','Crimson light','Warm whites with a deep red accent.')
    )
    foreach($t in $l){ [pscustomobject]@{Name=$t[0];Label=$t[1];Text=$t[2];IsLight=($t[0] -eq 'Light' -or $t[0] -like '*Light')} }
}

function Get-YumWindowsThemeInfo {
    # Windows' own light/dark choice for apps and its accent colour (DWM AccentColor is ABGR).
    $light=$false; $accent=''
    try{ $light=([int](Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 1) }catch{}
    try{ $v=[uint32]((Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\DWM' -Name AccentColor -ErrorAction Stop).AccentColor -band 0xFFFFFFFF); $accent=('{0:X2}{1:X2}{2:X2}' -f ($v -band 0xFF),(($v -shr 8) -band 0xFF),(($v -shr 16) -band 0xFF)) }catch{}
    return [pscustomobject]@{Light=$light;Accent=$accent}
}

function Get-YumHexLuminance {
    # WCAG relative luminance of "RRGGBB".
    param([string]$Hex)
    $h=$Hex.TrimStart('#'); $c=foreach($i in 0,2,4){ $v=[Convert]::ToInt32($h.Substring($i,2),16)/255.0; if($v -le 0.03928){ $v/12.92 }else{ [math]::Pow(($v+0.055)/1.055,2.4) } }
    return 0.2126*$c[0]+0.7152*$c[1]+0.0722*$c[2]
}

function Get-YumContrastRatio {
    param([string]$A,[string]$B)
    $x=Get-YumHexLuminance $A; $y=Get-YumHexLuminance $B
    return ([math]::Max($x,$y)+0.05)/([math]::Min($x,$y)+0.05)
}

function Repair-YumThemeContrast {
    # 5.27.7 (user: "some are hard to read ... for every theme"): every colour used for text is readable on every
    # background it sits on - WCAG AA, 4.5:1 for text. A colour that falls short (a Windows accent on a light
    # background, a pale tint) is moved toward black on light themes or white on dark ones until it passes.
    # 5.28.6 (GitHub #40): faint text was allowed 3:1, but it is 12 px body text (Health advice, sidebar headings), so it
    # needs 4.5:1 too. It moves in small steps so it stays a little quieter than the muted text.
    param([hashtable]$Roles)
    if($null -eq $Roles -or -not $Roles['Bg2']){ return $Roles }
    $light=((Get-YumHexLuminance $Roles.Bg2) -gt 0.4)
    $backs=@('Bg','Bg2','Surface','Surface2','Surface3','Hover') | Where-Object { $Roles[$_] }
    $need=[ordered]@{Text=4.5;Muted=4.5;Muted2=4.5;Brand=4.5;AccentLight=4.5;AccentLighter=4.5;Lavender=4.5;Faint=4.5;Faint2=4.5;Success=4.5;Warning=4.5;Danger=4.5;Info=4.5}
    foreach($k in $need.Keys){
        $c=[string]$Roles[$k]; if(-not $c){ continue }
        $step=if($k -like 'Faint*'){0.04}else{0.12}
        for($i=0;$i -lt 40;$i++){
            $worst=@($backs | ForEach-Object { Get-YumContrastRatio $c ([string]$Roles[$_]) } | Measure-Object -Minimum).Minimum
            if($worst -ge $need[$k]){ break }
            $c=ConvertTo-YumHexShade $c $(if($light){-$step}else{$step})
        }
        $Roles[$k]=$c
    }
    return (Repair-YumAccentText -Roles $Roles)
}

function Repair-YumAccentText {
    # 5.28.8 (Design REVIEW #5): the button text (OnAccent) must reach 4.5:1 on Accent, AccentHover and AccentPressed.
    # - Light themes: white text; an accent too pale for it is darkened in small steps (hue kept).
    # - Dark themes where white already reads on the accent: white, and hover/pressed become darker shades (not lighter).
    # - Other dark themes: the theme's dark Bg as text; any accent shade too dark for it is lightened in small steps, and
    #   pressed becomes a slightly lighter shade so it still differs from the accent.
    param([hashtable]$Roles)
    if($null -eq $Roles -or -not $Roles['Accent'] -or -not $Roles['Bg']){ return $Roles }
    $light=((Get-YumHexLuminance ([string]$Roles.Bg)) -gt 0.4)
    $keys=@('Accent','AccentHover','AccentPressed') | Where-Object { $Roles[$_] }
    $fit={ param([string]$text,[string]$c,[double]$dir) for($i=0;$i -lt 60 -and (Get-YumContrastRatio $text $c) -lt 4.5;$i++){ $c=ConvertTo-YumHexShade $c $dir }; return $c.ToUpperInvariant() }
    $a=[string]$Roles.Accent
    if($light){
        $Roles.OnAccent='FFFFFF'
        foreach($k in $keys){ $Roles[$k]=& $fit 'FFFFFF' ([string]$Roles[$k]) -0.04 }
    }
    elseif((Get-YumContrastRatio 'FFFFFF' $a) -ge 4.5){
        $Roles.OnAccent='FFFFFF'
        if($Roles['AccentHover'] -and (Get-YumContrastRatio 'FFFFFF' ([string]$Roles.AccentHover)) -lt 4.5){ $Roles.AccentHover=& $fit 'FFFFFF' (ConvertTo-YumHexShade $a -0.10) -0.04 }
        if($Roles['AccentPressed']){ $Roles.AccentPressed=& $fit 'FFFFFF' ([string]$Roles.AccentPressed) -0.04 }
    }
    else{
        $bg=([string]$Roles.Bg).ToUpperInvariant(); $Roles.OnAccent=$bg
        $Roles.Accent=& $fit $bg $a 0.04
        if($Roles['AccentHover']){ $Roles.AccentHover=& $fit $bg ([string]$Roles.AccentHover) 0.04 }
        # Design (#5 check): pressed is one step past hover in the same (lighter) direction, so pressing a hovered button
        # never looks like it un-hovers; the fit loop stays as the safety net.
        if($Roles['AccentPressed']){ $Roles.AccentPressed=& $fit $bg (ConvertTo-YumHexShade ([string]$Roles.Accent) 0.36) 0.04 }
    }
    # Hover and pressed must look different (QA, Design, #5): hover at least 1.2:1 from the button at rest; pressed at
    # least 1.4:1 from rest AND 1.2:1 from hover, so pressing a hovered button always shows a change. Each steps away
    # from the accent the way that makes the text easier to read (lighter under dark text, darker under white), and the
    # other way only if that runs out (a black Windows accent cannot get darker); the text always stays at 4.5:1.
    $on=[string]$Roles.OnAccent; $acc=[string]$Roles.Accent; $first=if($on -eq 'FFFFFF'){-0.04}else{0.04}
    $find={ param([string]$start,[scriptblock]$ok)
        foreach($dir in $first,(-$first)){
            $c=$(if($dir -eq $first){$start}else{$acc})
            for($i=0;$i -lt 40;$i++){ if((& $ok $c) -and (Get-YumContrastRatio $on $c) -ge 4.5){ return $c.ToUpperInvariant() }; $c=ConvertTo-YumHexShade $c $dir }
        }
        return $null }
    if($Roles['AccentHover'] -and (Get-YumContrastRatio ([string]$Roles.AccentHover) $acc) -lt 1.2){
        $h=& $find $acc { param($c) (Get-YumContrastRatio $c $acc) -ge 1.2 }; if($h){ $Roles.AccentHover=$h } }
    if($Roles['AccentPressed']){
        $hv=$(if($Roles['AccentHover']){[string]$Roles.AccentHover}else{$acc})
        $p=& $find ([string]$Roles.AccentPressed) { param($c) (Get-YumContrastRatio $c $acc) -ge 1.4 -and (Get-YumContrastRatio $c $hv) -ge 1.2 }
        if($p){ $Roles.AccentPressed=$p } }
    return $Roles
}

function Repair-YumControlBorder {
    # 5.28.8 (Design A1, WCAG 1.4.11): a control's edge must stand out 3:1 from every background it sits on. It starts
    # from the theme's LineStrong and moves toward white (dark themes) or black (light themes) until it does.
    param([hashtable]$Roles)
    if($null -eq $Roles -or -not $Roles['Bg2'] -or -not $Roles['LineStrong']){ return $Roles }
    $light=((Get-YumHexLuminance $Roles.Bg2) -gt 0.4)
    $backs=@('Bg','Bg2','Surface','Surface2','Surface3') | Where-Object { $Roles[$_] }
    $c=[string]$Roles.LineStrong
    for($i=0;$i -lt 60;$i++){
        $worst=@($backs | ForEach-Object { Get-YumContrastRatio $c ([string]$Roles[$_]) } | Measure-Object -Minimum).Minimum
        if($worst -ge 3.0){ break }
        $c=ConvertTo-YumHexShade $c $(if($light){-0.04}else{0.04})
    }
    $Roles.ControlBorder=$c
    return $Roles
}

function Get-YumThemeRoles {
    # The full set of role colours for a theme, every text colour readable (Repair-YumThemeContrast) and every control
    # edge visible (Repair-YumControlBorder).
    param([string]$Name)
    try{ $Name=Resolve-YumThemeName $Name }catch{}   # 5.28.8: a merged-away theme draws as its closest match
    $r=Get-YumThemeRoleSet -Name $Name
    return (Repair-YumControlBorder -Roles (Repair-YumThemeContrast -Roles ([hashtable]$r).Clone()))
}

function Get-YumThemeRoleSet {
    # The role colours as each theme defines them.
    param([string]$Name)
    $dark=@{Success='4ADE80';Success2='34D399';SuccessLight='86EFAC';Warning='FBBF24';WarningLight='FDE68A';Danger='F87171';DangerLight='FCA5A5';Info='7DD3FC';InfoLight='B7E3FF';Pink='F9A8D4';PinkStrong='FF9ECD'}
    $lightStatus=@{Success='15803D';Success2='047857';SuccessLight='16A34A';Warning='B45309';WarningLight='A16207';Danger='DC2626';DangerLight='B91C1C';Info='0369A1';InfoLight='0284C7';Pink='BE185D';PinkStrong='DB2777'}
    $r=$null
    switch($Name){
        # 5.28.9: Lavender (was Classic purple) - the design colours with a soft lavender accent family.
        'Lavender'{ $r=([hashtable]$script:YumThemeBase).Clone(); $acc=New-YumAccentRoles $script:YumLavenderAccent; foreach($k in @($acc.Keys)){ $r[$k]=$acc[$k] } }
        'Dark'    { $r=@{Bg='111113';Bg2='161618';Surface='1A1A1E';Surface2='222227';Surface3='28282E';Hover='2C2C33';Deep='222228';Line='2E2E35';LineStrong='45454F';Line3='55555F';Text='F2F2F5';Muted='A9A9B4';Muted2='A8A8B3';Faint='7E7E8A';Faint2='80808C'} + $dark + (New-YumAccentRoles '8B5CF6'); $r.AccentSoft='2A2440' }
        'Midnight'{ $r=@{Bg='0B1020';Bg2='0F1528';Surface='121A2E';Surface2='18213A';Surface3='1D2742';Hover='222D4A';Deep='1A2340';Line='26314F';LineStrong='38466E';Line3='46557F';Text='EEF2FB';Muted='A7B2CC';Muted2='A6B1CB';Faint='7B88A6';Faint2='7D8AA8'} + $dark + (New-YumAccentRoles '3B82F6'); $r.AccentSoft='1A2A4A' }
        'Forest'  { $r=@{Bg='0E1412';Bg2='121A17';Surface='15201C';Surface2='1B2924';Surface3='20302A';Hover='253830';Deep='1A2621';Line='283A33';LineStrong='3B5449';Line3='4A6558';Text='EEF5F1';Muted='A6BDB2';Muted2='A5BCB1';Faint='7A9387';Faint2='7C9589'} + $dark + (New-YumAccentRoles '059669'); $r.AccentSoft='173A2E' }
        'Light'   { $r=@{Bg='F4F4F7';Bg2='EDEDF2';Surface='FFFFFF';Surface2='F0F0F5';Surface3='E9E9F0';Hover='E6E3F0';Deep='ECE7F7';Line='E0DEE8';LineStrong='C9C5D6';Line3='B4AFC4';Text='1C1A22';Muted='55515F';Muted2='56525F';Faint='77727F';Faint2='78737F'} + $lightStatus + (New-YumAccentRoles '7C3AED' -Light) }
        'System'  { $w=Get-YumWindowsThemeInfo; $base=if($w.Light){'Light'}else{'Dark'}; $r=Get-YumThemeRoles -Name $base
                    # 5.28.8: a Windows accent too close to the window (a bright orange on a light Windows was 2.12:1) is
                    # shaded until buttons and switches stand out (3:1 on Bg and cards) - and, on light, until white text
                    # reads on it - before the hover and pressed shades are made from it.
                    if($w.Accent -match '^[0-9A-F]{6}$'){ $wa=[string]$w.Accent
                        for($i=0;$i -lt 60;$i++){ $lo=[math]::Min((Get-YumContrastRatio $wa ([string]$r.Bg)),(Get-YumContrastRatio $wa ([string]$r.Surface))); if($lo -ge 3 -and (-not $w.Light -or (Get-YumContrastRatio 'FFFFFF' $wa) -ge 4.5)){ break }; $wa=ConvertTo-YumHexShade $wa $(if($w.Light){-0.04}else{0.04}) }
                        $acc=New-YumAccentRoles $wa -Light:$w.Light; foreach($k in @($acc.Keys)){ if(-not $w.Light -and $k -eq 'AccentSoft'){ continue }; $r[$k]=$acc[$k] }; if(-not $w.Light){ $r.AccentSoft=(ConvertTo-YumHexShade $w.Accent -0.75) } }
                    return $r }
        default   {
            if(-not $script:YumToneThemes.Contains($Name)){ return [hashtable]$script:YumThemeBase }
            $g=$script:YumToneThemes[$Name]; $isL=[bool]$g['Light']; $lift=0; if($g.ContainsKey('Lift')){ $lift=[double]$g.Lift }
            $r=(New-YumToneRoles -Hue $g.Hue -Sat $g.Sat -Light:$isL -Lift $lift) + $(if($isL){$lightStatus}else{$dark}) + (New-YumAccentRoles $g.Accent -Light:$isL)
            if(-not $isL){ $r.AccentSoft=(ConvertTo-YumHexShade $g.Accent -0.72) }
            foreach($k in 'Danger','DangerLight'){ if($g.ContainsKey($k)){ $r[$k]=[string]$g[$k] } }   # 5.28.9: Crimson's own red
        }
    }
    return $r
}

function Initialize-YumThemeMap {
    # Builds the colour map for the chosen theme once: base RGB -> theme RGB.
    param([string]$Name)
    if(-not $Name){ $Name='Dark'; try{ $n=[string]$script:Yum.Config['Theme']; if($n){ $Name=$n } }catch{} }
    try{ $Name=Resolve-YumThemeName $Name }catch{}   # 5.28.8: so "is it light" and the name are the Bubblegum twin's
    $roles=Get-YumThemeRoles -Name $Name
    $map=@{}
    foreach($k in $script:YumThemeBase.Keys){ $from=[string]$script:YumThemeBase[$k]; $to=[string]$roles[$k]; if($to -and $to -ne $from){ $map[$from]=$to.ToUpperInvariant() } }
    $script:YumThemeName=$Name; $script:YumThemeMap=$map
    $script:YumThemeIsLight=(($Name -eq 'Light' -or $Name -like '*Light') -or ($Name -eq 'System' -and [bool](Get-YumWindowsThemeInfo).Light))
    return $map
}
$script:YumThemeMap=$null; $script:YumThemeName=''; $script:YumThemeIsLight=$false

function Convert-YumThemeHex {
    # "#A855F7" or "#1AA855F7" -> the theme's colour (alpha kept). Anything else is returned unchanged.
    param([string]$Hex)
    if($null -eq $script:YumThemeMap){ try{ [void](Initialize-YumThemeMap) }catch{ return $Hex } }
    if($script:YumThemeMap.Count -eq 0 -or $Hex -notmatch '^#([0-9A-Fa-f]{2})?([0-9A-Fa-f]{6})$'){ return $Hex }
    $rgb=$Matches[2].ToUpperInvariant(); $alpha=$Matches[1]
    if($script:YumThemeMap.ContainsKey($rgb)){ return '#'+$alpha+$script:YumThemeMap[$rgb] }
    return $Hex
}

function Convert-YumThemeText {
    # Swaps every design colour in a XAML text for the theme's.
    param([string]$Text)
    if($null -eq $script:YumThemeMap){ try{ [void](Initialize-YumThemeMap) }catch{ return $Text } }
    if($script:YumThemeMap.Count -eq 0){ return $Text }
    return [regex]::Replace($Text,'#([0-9A-Fa-f]{2})?([0-9A-Fa-f]{6})\b',{ param($m) $rgb=$m.Groups[2].Value.ToUpperInvariant(); if($script:YumThemeMap.ContainsKey($rgb)){ '#'+$m.Groups[1].Value+$script:YumThemeMap[$rgb] }else{ $m.Value } })
}

function Get-YumThemeCards {
    # For Settings > Appearance: each theme with four real swatches (background, card, accent, text).
    # Current = the saved theme (picked when the page opens). 5.28.9 (T1, CEO): IsRunning = the theme showing now
    # (-Running, default the saved one) and its badge text; Row / Column / Span place the cards in two columns:
    # Follow Windows alone, then Dark | Light, then each dark theme next to its light twin; themes without a twin share
    # the last rows. The list comes in that order (so the arrow keys follow it).
    param([string]$Running='')
    $cur=''; try{ $cur=Resolve-YumThemeName ([string]$script:Yum.Config['Theme']) }catch{}; if(-not $cur){ $cur='Dark' }
    if(-not $Running){ $Running=$cur }
    $all=@(Get-YumThemeList); $by=@{}; foreach($t in $all){ $by[[string]$t.Name]=$t }
    $rows=New-Object System.Collections.Generic.List[object]; $alone=New-Object System.Collections.Generic.List[string]; $used=@{}
    if($by.ContainsKey('System')){ $rows.Add(@('System')); $used['System']=$true }
    foreach($t in $all){
        $n=[string]$t.Name; if($used.ContainsKey($n) -or $t.IsLight){ continue }
        $twin=$(if($n -eq 'Dark'){'Light'}else{$n+'Light'})
        if($by.ContainsKey($twin)){ $rows.Add(@($n,$twin)); $used[$n]=$true; $used[$twin]=$true }
    }
    foreach($t in $all){ if(-not $used.ContainsKey([string]$t.Name)){ $alone.Add([string]$t.Name) } }
    for($i=0;$i -lt $alone.Count;$i+=2){ $rows.Add(@($alone[$i..([math]::Min($i+1,$alone.Count-1))])) }
    for($ri=0;$ri -lt $rows.Count;$ri++){
        $row=@($rows[$ri])
        for($ci=0;$ci -lt $row.Count;$ci++){
            $t=$by[[string]$row[$ci]]; $r=Get-YumThemeRoles -Name $t.Name; $run=([string]$t.Name -eq $Running)
            [pscustomobject]@{Name=$t.Name;Label=$t.Label;Text=$t.Text;Current=($t.Name -eq $cur);IsRunning=$run;Badge=$(if($run){[string][char]0x2713+' In use'}else{[string][char]0x2713+' Selected'})
                Row=$ri;Column=$ci;Span=$(if($row.Count -eq 1){2}else{1})
                SwBg=('#'+$r.Bg);SwSurface=('#'+$r.Surface);SwLine=('#'+$r.LineStrong);SwAccent=('#'+$r.Accent);SwText=('#'+$r.Text);SwMuted=('#'+$r.Muted);SwSuccess=('#'+$r.Success);SwWarning=('#'+$r.Warning)}
        }
    }
}

function Get-YumThemeCardMove {
    # 5.28.9 (T1 addendum, CEO): the card an arrow key goes to, from the cards' Row / Column (Get-YumThemeCards).
    # Left / Right: the card before / after in the list (row by row); Up / Down: the row above / below, same column, or
    # that row's last card (Follow Windows sits alone on the first row); Home / End: first / last. Pure (tests use it).
    param($Cards,[string]$From,[string]$Key)
    $all=@($Cards | Where-Object { $null -ne $_ }); if(-not $all.Count){ return '' }
    $i=-1; for($j=0;$j -lt $all.Count;$j++){ if([string]$all[$j].Name -eq $From){ $i=$j; break } }
    if($i -lt 0){ return [string]$all[0].Name }
    $cur=$all[$i]
    switch($Key){
        'Home' { return [string]$all[0].Name }
        'End' { return [string]$all[$all.Count-1].Name }
        'Left' { return [string]$all[[math]::Max(0,$i-1)].Name }
        'Right' { return [string]$all[[math]::Min($all.Count-1,$i+1)].Name }
        { $_ -eq 'Up' -or $_ -eq 'Down' } {
            $row=[int]$cur.Row+$(if($Key -eq 'Down'){1}else{-1})
            $inRow=@($all | Where-Object { [int]$_.Row -eq $row } | Sort-Object { [int]$_.Column })
            if(-not $inRow.Count){ return [string]$cur.Name }
            $hit=@($inRow | Where-Object { [int]$_.Column -eq [int]$cur.Column })
            if($hit.Count){ return [string]$hit[0].Name }
            return [string]$inRow[$inRow.Count-1].Name
        }
    }
    return [string]$cur.Name
}

function Show-YumThemeCardInView {
    # 5.28.9 (T1 addendum, CEO): the picked card is scrolled into view (on open, on a pick, on an arrow key). -Focus also
    # moves the keyboard focus to it.
    param($List,[switch]$Focus)
    if($null -eq $List -or $null -eq $List.SelectedItem){ return $false }
    $c=$List.ItemContainerGenerator.ContainerFromItem($List.SelectedItem); if($null -eq $c){ return $false }
    $c.BringIntoView(); if($Focus){ [void]$c.Focus() }
    return $true
}

function Move-YumThemeCardSelection {
    # 5.28.9 (T1 addendum, CEO): Settings > Appearance - an arrow key (Home / End) picks the card in that direction and
    # brings it into view. $true when the key was used.
    param($List,[string]$Key)
    $cards=@($List.ItemsSource); if(-not $cards.Count){ return $false }
    $from=''; if($null -ne $List.SelectedItem){ $from=[string]$List.SelectedItem.Name }
    $to=Get-YumThemeCardMove -Cards $cards -From $from -Key $Key
    $it=@($cards | Where-Object { [string]$_.Name -eq $to } | Select-Object -First 1); if(-not $it.Count){ return $false }
    if(-not [object]::ReferenceEquals($List.SelectedItem,$it[0])){ $List.SelectedItem=$it[0] }
    [void](Show-YumThemeCardInView -List $List -Focus)
    return $true
}

function Get-YumThemeNoteState {
    # 5.28.9 (T1, CEO): what the Theme box says. Note = the line under the cards; Bar = the note at the top of the box
    # (with Restart now) while the saved theme is not the one showing. Selected = the picked card, Saved = the config's
    # theme, Running = the theme showing now ("In use" always means this one). Pure (tests use it).
    param([string]$Selected,[string]$Saved,[string]$Running,$Cards)
    if(-not $Saved){ $Saved='Dark' }; if(-not $Running){ $Running=$Saved }
    $lbl={ param([string]$n) $c=@($Cards | Where-Object { $null -ne $_ -and [string]$_.Name -eq $n } | Select-Object -First 1); if($c.Count){ [string]$c[0].Label }else{ $n } }
    $bar=$(if($Saved -ne $Running){ '{0} is saved - it shows after YUMRAM restarts.' -f (& $lbl $Saved) }else{ '' })
    if($Selected -and $Selected -ne $Saved){
        $note=$(if($Selected -eq $Running){ 'In use: {0}. Press Apply to keep it.' -f (& $lbl $Running) }else{ '{0} - press Apply to use it.' -f (& $lbl $Selected) })
    } elseif($Saved -ne $Running){ $note=('Saved: {0} (shows after a restart). Showing now: {1}.' -f (& $lbl $Saved),(& $lbl $Running)) }
    else{ $note=('In use: {0}.' -f (& $lbl $Running)) }
    return [pscustomobject]@{Note=$note;Bar=$bar}
}

function Request-YumThemeRestart {
    # 5.28.7: after Apply with a new theme. Windows' WPF styles are fixed when a window is built, so a new theme
    # shows after a restart (a few seconds; YUMRAM opens on the same page). The user chooses.
    param([string]$Label)
    # 5.28.9 (T1, CEO): the question's own words.
    $r=Show-YumConfirmOption -Title 'YUMRAM - Theme' -Heading 'Theme saved. Restart YUMRAM now to use it?' -Message ('{0} is saved. A restart shows it - it takes a few seconds and nothing else changes. Later: YUMRAM uses it the next time it starts.' -f $Label) -OkText 'Restart now' -CancelText 'Later'
    if($r.Ok){ [void](Restart-YumApp) }
    return [bool]$r.Ok
}

function Restart-YumApp {
    # 5.28: start a fresh YUMRAM (same rights as now) and close this one - used after a theme change.
    # 5.29.3 (QA): this copy lets go of the ransomware guard before the new one starts. Otherwise the new one could find
    # it still taken and wait 10 minutes. If the new one does not start, this copy takes everything back and goes on.
    param([string]$Why='theme change')
    if(-not (Confirm-YumExitWhileWiping)){ return $false }   # 5.29.3 (Q-080)
    try{
        $scriptPath=Join-Path $script:Yum.Root 'App\YUMRAM.ps1'
        $powershell=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        Stop-YumSingleInstance
        Stop-YumRansomGuard
        $p=Start-Process -FilePath $powershell -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $scriptPath) -WorkingDirectory $script:Yum.Root -PassThru
        if($null -ne $p){ Write-YumLog ('Restarting YUMRAM ({0}).' -f $Why); Exit-YumApp; return $true }
    }catch{ try{ Write-YumLogException -Context 'Restart failed' -Exception $_.Exception }catch{} }
    try{ Resume-YumSingleInstance }catch{}
    try{ if(Test-YumRansomGuardOn){ [void](Start-YumRansomGuard) } }catch{ try{ Write-YumLogException -Context 'Ransomware guard did not start again' -Exception $_.Exception }catch{} }
    return $false
}
