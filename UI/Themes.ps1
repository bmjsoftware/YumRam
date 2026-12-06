# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28 (user: "light and dark mode", "create different themes"): themes. Every window's XAML is read as text
# (Read-YumXamlText) and every colour set from code goes through Get-YumBrush, so a theme is a colour map: each of the
# app's design colours (the Classic purple values below) is swapped for the theme's value as windows load. Alpha
# prefixes (#1AA855F7) are kept. The theme is chosen in Settings and applies the next time YUMRAM starts.

# The design colours YUMRAM is drawn with, by role. Every theme gives a value for each role.
$script:YumThemeBase=[ordered]@{
    Bg='110A17'; Bg2='1A1024'; Surface='1B1224'; Surface2='24182F'; Surface3='2A1C3A'; Hover='2E2040'; AccentSoft='2C1A45'; Deep='321B42'
    Line='33244A'; LineStrong='4C3470'; Line3='5B3B7A'
    Accent='A855F7'; AccentHover='B977FA'; AccentPressed='8B3FD9'; AccentLight='C084FC'; AccentLighter='CFA8FF'; Brand='D8B4FE'; Lavender='C4B5FD'; AccentTint='F3E8FF'
    Text='F4EEFB'; Muted='B9A9CB'; Muted2='B8A9C9'; Faint='8D7BA2'; Faint2='8E7DA3'
    Success='4ADE80'; Success2='34D399'; SuccessLight='86EFAC'; Warning='FBBF24'; WarningLight='FDE68A'; Danger='F87171'; DangerLight='FCA5A5'
    Info='7DD3FC'; InfoLight='B7E3FF'; Pink='F9A8D4'; PinkStrong='FF9ECD'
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

function Get-YumThemeList {
    # Name, label, description - in the order Settings shows them.
    @(
        [pscustomobject]@{Name='Dark';Label='Dark';Text='Neutral graphite with a violet accent - calm and easy on the eyes.'}
        [pscustomobject]@{Name='Light';Label='Light';Text='Bright and clean, for daytime and well-lit rooms.'}
        [pscustomobject]@{Name='System';Label='Follow Windows';Text='Light or dark like Windows, with your Windows accent colour.'}
        [pscustomobject]@{Name='Midnight';Label='Midnight';Text='Deep blue with a sky-blue accent.'}
        [pscustomobject]@{Name='Oled';Label='OLED black';Text='True black backgrounds - saves power on OLED screens.'}
        [pscustomobject]@{Name='Forest';Label='Forest';Text='Dark green-grey with an emerald accent.'}
        [pscustomobject]@{Name='Pink';Label='Dark pink';Text='Dark pink with a hot-pink accent.'}
        [pscustomobject]@{Name='Classic';Label='Classic purple';Text='The original YUMRAM look.'}
    )
}

function Get-YumWindowsThemeInfo {
    # Windows' own light/dark choice for apps and its accent colour (DWM AccentColor is ABGR).
    $light=$false; $accent=''
    try{ $light=([int](Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 1) }catch{}
    try{ $v=[uint32]((Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\DWM' -Name AccentColor -ErrorAction Stop).AccentColor -band 0xFFFFFFFF); $accent=('{0:X2}{1:X2}{2:X2}' -f ($v -band 0xFF),(($v -shr 8) -band 0xFF),(($v -shr 16) -band 0xFF)) }catch{}
    return [pscustomobject]@{Light=$light;Accent=$accent}
}

function Get-YumThemeRoles {
    # The full set of role colours for a theme.
    param([string]$Name)
    $dark=@{Success='4ADE80';Success2='34D399';SuccessLight='86EFAC';Warning='FBBF24';WarningLight='FDE68A';Danger='F87171';DangerLight='FCA5A5';Info='7DD3FC';InfoLight='B7E3FF';Pink='F9A8D4';PinkStrong='FF9ECD'}
    $lightStatus=@{Success='15803D';Success2='047857';SuccessLight='16A34A';Warning='B45309';WarningLight='A16207';Danger='DC2626';DangerLight='B91C1C';Info='0369A1';InfoLight='0284C7';Pink='BE185D';PinkStrong='DB2777'}
    $r=$null
    switch($Name){
        'Classic' { return [hashtable]$script:YumThemeBase }
        'Dark'    { $r=@{Bg='111113';Bg2='161618';Surface='1A1A1E';Surface2='222227';Surface3='28282E';Hover='2C2C33';Deep='222228';Line='2E2E35';LineStrong='45454F';Line3='55555F';Text='F2F2F5';Muted='A9A9B4';Muted2='A8A8B3';Faint='7E7E8A';Faint2='80808C'} + $dark + (New-YumAccentRoles '8B5CF6'); $r.AccentSoft='2A2440' }
        'Midnight'{ $r=@{Bg='0B1020';Bg2='0F1528';Surface='121A2E';Surface2='18213A';Surface3='1D2742';Hover='222D4A';Deep='1A2340';Line='26314F';LineStrong='38466E';Line3='46557F';Text='EEF2FB';Muted='A7B2CC';Muted2='A6B1CB';Faint='7B88A6';Faint2='7D8AA8'} + $dark + (New-YumAccentRoles '3B82F6'); $r.AccentSoft='1A2A4A' }
        'Oled'    { $r=@{Bg='000000';Bg2='050505';Surface='0A0A0B';Surface2='121214';Surface3='17171A';Hover='1C1C20';Deep='101012';Line='222226';LineStrong='38383F';Line3='48484F';Text='F5F5F7';Muted='A8A8B0';Muted2='A7A7AF';Faint='7A7A84';Faint2='7C7C86'} + $dark + (New-YumAccentRoles 'A855F7'); $r.AccentSoft='1E1430' }
        'Forest'  { $r=@{Bg='0E1412';Bg2='121A17';Surface='15201C';Surface2='1B2924';Surface3='20302A';Hover='253830';Deep='1A2621';Line='283A33';LineStrong='3B5449';Line3='4A6558';Text='EEF5F1';Muted='A6BDB2';Muted2='A5BCB1';Faint='7A9387';Faint2='7C9589'} + $dark + (New-YumAccentRoles '059669'); $r.AccentSoft='173A2E' }
        'Pink'    { $r=@{Bg='200E13';Bg2='32161F';Surface='321921';Surface2='42222B';Surface3='512734';Hover='5A2D3A';Deep='5C2636';Line='592B39';LineStrong='863E54';Line3='92475D';Text='FBEEF2';Muted='CBA9B3';Muted2='C9A9B3';Faint='B28A97';Faint2='B38C98'} + $dark + (New-YumAccentRoles 'F43F86'); $r.AccentSoft='612436' }
        # 5.27.5 Pink (user: "need pink theme aswell" ... "definitely dark pink theme, just better", "not so dark"): the twin
        # of Classic purple - each Classic colour keeps its lightness and saturation with the hue turned from purple to
        # pink (~330 deg), backgrounds one notch lighter; accent pink-500 EC4899, the twin of Classic's purple-500 A855F7.
        'Light'   { $r=@{Bg='F4F4F7';Bg2='EDEDF2';Surface='FFFFFF';Surface2='F0F0F5';Surface3='E9E9F0';Hover='E6E3F0';Deep='ECE7F7';Line='E0DEE8';LineStrong='C9C5D6';Line3='B4AFC4';Text='1C1A22';Muted='55515F';Muted2='56525F';Faint='77727F';Faint2='78737F'} + $lightStatus + (New-YumAccentRoles '7C3AED' -Light) }
        'System'  { $w=Get-YumWindowsThemeInfo; $base=if($w.Light){'Light'}else{'Dark'}; $r=Get-YumThemeRoles -Name $base
                    if($w.Accent -match '^[0-9A-F]{6}$'){ $acc=New-YumAccentRoles $w.Accent -Light:$w.Light; foreach($k in @($acc.Keys)){ if(-not $w.Light -and $k -eq 'AccentSoft'){ continue }; $r[$k]=$acc[$k] }; if(-not $w.Light){ $r.AccentSoft=(ConvertTo-YumHexShade $w.Accent -0.75) } }
                    return $r }
        default   { return [hashtable]$script:YumThemeBase }
    }
    return $r
}

function Initialize-YumThemeMap {
    # Builds the colour map for the chosen theme once: base RGB -> theme RGB.
    param([string]$Name)
    if(-not $Name){ $Name='Dark'; try{ $n=[string]$script:Yum.Config['Theme']; if($n){ $Name=$n } }catch{} }
    $roles=Get-YumThemeRoles -Name $Name
    $map=@{}
    foreach($k in $script:YumThemeBase.Keys){ $from=[string]$script:YumThemeBase[$k]; $to=[string]$roles[$k]; if($to -and $to -ne $from){ $map[$from]=$to.ToUpperInvariant() } }
    $script:YumThemeName=$Name; $script:YumThemeMap=$map
    $script:YumThemeIsLight=($Name -eq 'Light' -or ($Name -eq 'System' -and [bool](Get-YumWindowsThemeInfo).Light))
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
    $cur=''; try{ $cur=[string]$script:Yum.Config['Theme'] }catch{}; if(-not $cur){ $cur='Dark' }
    foreach($t in Get-YumThemeList){
        $r=Get-YumThemeRoles -Name $t.Name
        [pscustomobject]@{Name=$t.Name;Label=$t.Label;Text=$t.Text;Current=($t.Name -eq $cur)
            SwBg=('#'+$r.Bg);SwSurface=('#'+$r.Surface);SwLine=('#'+$r.LineStrong);SwAccent=('#'+$r.Accent);SwText=('#'+$r.Text);SwMuted=('#'+$r.Muted);SwSuccess=('#'+$r.Success);SwWarning=('#'+$r.Warning)}
    }
}

function Restart-YumApp {
    # 5.28: start a fresh YUMRAM (same rights as now) and close this one - used after a theme change.
    try{
        $scriptPath=Join-Path $script:Yum.Root 'App\YUMRAM.ps1'
        $powershell=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        Stop-YumSingleInstance
        $p=Start-Process -FilePath $powershell -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $scriptPath) -WorkingDirectory $script:Yum.Root -PassThru
        if($null -ne $p){ Write-YumLog 'Restarting YUMRAM (theme change).'; Exit-YumApp; return $true }
    }catch{ try{ Write-YumLogException -Context 'Restart failed' -Exception $_.Exception }catch{} }
    return $false
}
