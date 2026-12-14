#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.7 (user: "double check the minimize overlay, some are hard to read ... for every theme"): every theme's text
# colours are readable on every background (WCAG AA), and the mini bar draws its numbers in those colours.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig

Assert-That ([math]::Round((Get-YumContrastRatio 'FFFFFF' '000000'),1) -eq 21) 'Contrast ratio: white on black is 21.'
# 5.28.6 (GitHub #40): faint text is 12 px body text (Health advice, sidebar headings), so it needs 4.5:1 like the rest.
$need=[ordered]@{Text=4.5;Muted=4.5;Muted2=4.5;Brand=4.5;AccentLight=4.5;Faint=4.5;Faint2=4.5;Success=4.5;Warning=4.5;Danger=4.5;Info=4.5}
$backs='Bg','Bg2','Surface','Surface2','Surface3','Hover'
$checked=0
foreach($t in Get-YumThemeList){
    $r=Get-YumThemeRoles -Name $t.Name
    foreach($k in $need.Keys){ foreach($b in $backs){
        $c=Get-YumContrastRatio ([string]$r[$k]) ([string]$r[$b])
        Assert-That ($c -ge ($need[$k]-0.05)) ('{0}: {1} on {2} is {3:N1}:1 (needs {4}).' -f $t.Name,$k,$b,$c,$need[$k]); $checked++
    } }
    # 5.28.8 (Design A1, WCAG 1.4.11): a control's edge stands out 3:1 from every background it sits on.
    foreach($b in 'Bg','Bg2','Surface','Surface2','Surface3'){
        $c=Get-YumContrastRatio ([string]$r['ControlBorder']) ([string]$r[$b])
        Assert-That ($c -ge 3.0) ('{0}: ControlBorder on {1} is {2:N2}:1 (needs 3).' -f $t.Name,$b,$c); $checked++
    }
    # 5.28.8 (QA, theme merge): buttons, toggles, progress bars and the selected marker are the Accent colour on the window
    # and on cards, so it needs 3:1 there (Crimson's BE123C was 2.88:1 on its cards and this test did not catch it).
    # Follow Windows too: its Windows accent is shaded until it stands out (#5).
    foreach($b in 'Bg','Surface'){
        $c=Get-YumContrastRatio ([string]$r['Accent']) ([string]$r[$b])
        Assert-That ($c -ge 2.95) ('{0}: Accent on {1} is {2:N2}:1 (needs 3).' -f $t.Name,$b,$c); $checked++
    }
    # 5.28.8 (Design REVIEW #5): the text on filled buttons reads at rest, on hover and while pressed.
    Assert-That ([string]$r['OnAccent'] -match '^[0-9A-F]{6}$') ('{0}: has an OnAccent colour.' -f $t.Name)
    foreach($b in 'Accent','AccentHover','AccentPressed'){
        $c=Get-YumContrastRatio ([string]$r['OnAccent']) ([string]$r[$b])
        Assert-That ($c -ge 4.45) ('{0}: button text on {1} is {2:N2}:1 (needs 4.5).' -f $t.Name,$b,$c); $checked++
    }
    # Design (#5): hover >= 1.2:1 from rest; pressed >= 1.4:1 from rest and >= 1.2:1 from hover, in every theme.
    $hr=Get-YumContrastRatio ([string]$r['AccentHover']) ([string]$r['Accent']); Assert-That ($hr -ge 1.195) ('{0}: hover is only {1:N2}:1 from the button colour.' -f $t.Name,$hr)
    $pr=Get-YumContrastRatio ([string]$r['AccentPressed']) ([string]$r['Accent']); Assert-That ($pr -ge 1.395) ('{0}: pressed is only {1:N2}:1 from the button colour (needs 1.4).' -f $t.Name,$pr)
    $ph=Get-YumContrastRatio ([string]$r['AccentPressed']) ([string]$r['AccentHover']); Assert-That ($ph -ge 1.195) ('{0}: pressed is only {1:N2}:1 from hover - pressing a hovered button shows no change.' -f $t.Name,$ph)
}
# The button text is its own design colour, so the theme map swaps it alone; the main button and the VPN power button use it.
$themeX=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Theme.xaml'))
Assert-That ($themeX -match '(?s)x:Key="PrimaryButton".{0,300}?Property="Foreground" Value="#FFFFFE"') 'PrimaryButton text uses OnAccent.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml')) -match 'x:Name="BigPower"[^>]*Foreground="#FFFFFE"') 'The VPN power button uses OnAccent.'
# QA (#5): the page set the "Connect" text back to plain white at run time, and the nav count badges were white on the accent.
$sec=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($sec -notmatch 'BigPower\.Foreground=\[System\.Windows\.Media\.Brushes\]::White' -and $sec -match "TryFindResource\('Accent'\); \`$ui\.BigPower\.Foreground=\(Get-YumBrush '#FFFFFE'\)") 'The VPN button keeps OnAccent text when it shows the accent.'
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml'))
foreach($bn in 'BadgeHealth','BadgeSecurity','BadgeUpdates'){ Assert-That ($mw -match ('x:Name="{0}"[^>]*Background="\{{StaticResource Accent\}}"[^>]*>\s*<TextBlock[^>]*Foreground="#FFFFFE"' -f $bn)) ('{0}: the count on the accent uses OnAccent.' -f $bn) }
foreach($xf in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI\Xaml') -Filter *.xaml -File){ Assert-That (-not ([IO.File]::ReadAllText($xf.FullName) -match 'Background="\{StaticResource Accent\}"[^>]*Foreground="(#FFFFFF|White)"')) ('{0}: white text set straight on an accent background.' -f $xf.Name) }
Assert-That (@([regex]::Matches($themeX,'#FFFFFE')).Count -eq 4) 'Theme.xaml uses OnAccent for exactly the main button text and focus border, the tick and the switch thumb.'
# Design (5.28.8): the main button's keyboard-focus border is OnAccent (4.5:1 on the fill by construction), 2 px.
Assert-That ($themeX -match '(?s)x:Key="PrimaryButton".{0,1500}?Property="IsKeyboardFocused" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#FFFFFE"/><Setter TargetName="Bd" Property="BorderThickness" Value="2"/>') 'The main button focus border is OnAccent, 2 px.'
# Design (Windows 11): the tick and the switch thumb sit on the accent fill, so they use OnAccent too.
Assert-That ($themeX -match 'x:Name="Mark"[^>]*Stroke="#FFFFFE"') 'The checkbox tick uses OnAccent.'
Assert-That ($themeX -match '(?s)x:Key="Switch".{0,2500}?TargetName="Thumb" Property="Fill" Value="#FFFFFE"') 'The switch thumb (on) uses OnAccent.'
$setX=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Settings.xaml'))
Assert-That ($setX -match 'TargetName="Thumb" Property="Fill" Value="#FFFFFE"' -and $setX -notmatch 'TargetName="Thumb" Property="Fill" Value="(White|#FFFFFF)"') 'The Settings switch thumb (on) uses OnAccent.'
foreach($n in 'Dark','Lavender','Light'){ [void](Initialize-YumThemeMap -Name $n); Assert-That ((Convert-YumThemeHex '#FFFFFE') -eq ('#'+(Get-YumThemeRoles -Name $n).OnAccent)) ('{0}: the map draws OnAccent.' -f $n) }
[void](Initialize-YumThemeMap -Name 'Dark')
# Follow Windows with a light Windows and a pale accent (the hard case): still readable.
$roles=Repair-YumThemeContrast -Roles ((Get-YumThemeRoleSet -Name 'Light')+@{} )
$roles.Brand='FFB900'; $roles.AccentLight='FFC83D'; $roles=Repair-YumThemeContrast -Roles $roles
Assert-That ((Get-YumContrastRatio $roles.Brand $roles.Surface) -ge 4.45) 'A pale Windows accent is darkened until it reads on white.'
# 5.28.9: Lavender (was Classic purple) keeps the design backgrounds and text; its accent is a soft lavender.
$lv=Get-YumThemeRoles -Name 'Lavender'; Assert-That ($lv.Bg -eq '110A17' -and $lv.Surface -eq '1B1224' -and $lv.Text -eq 'F4EEFB' -and $lv.Accent -eq $script:YumLavenderAccent -and $lv.Accent -ne 'A855F7') 'Lavender keeps the design backgrounds with its own accent.'
# 5.28.9 (owner: "crimson ... looks little pink"): Crimson's own Danger shade, so a red warning still stands out from the red accent.
foreach($cn in 'Crimson','CrimsonLight'){ $cr=Get-YumThemeRoles -Name $cn; Assert-That ($cr.Danger -eq $script:YumToneThemes[$cn].Danger -and $cr.Danger -ne $cr.Accent) ('{0}: Danger is its own shade ({1}, accent {2}).' -f $cn,$cr.Danger,$cr.Accent) }

# The mini bar: values in the theme's text colour, labels muted, see-through fades only the background.
$mb=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MiniBar.ps1'))
Assert-That ($mb -match "\`$top\.Foreground=Get-YumBrush '#F4EEFB'" -and $mb -match "\`$r1\.Foreground=Get-YumBrush '#B9A9CB'") 'Mini bar numbers use the text colour, labels the muted colour.'
Assert-That ($mb -notmatch '#33FFFFFF' -and $mb -notmatch '#F3E8FF') 'No white track or pale tint left on the mini bar.'
Assert-That ($mb -match '\$mb\.Window\.Opacity=1\.0' -and $mb -match 'Color\]::FromArgb') 'See-through fades only the background.'
# A1: the off switch, text box, drop-down, check box and plain button edges use ControlBorder; cards and dividers keep their lines.
Assert-That ($themeX -match '<SolidColorBrush x:Key="ControlBorder" Color="#796693"/>' -and $script:YumThemeBase.ControlBorder -eq '796693') 'ControlBorder is its own role (design value in Theme.xaml).'
$tx=$themeX -replace "
","
"
Assert-That ($tx -match '(?s)<Style TargetType="Button">\s*<Setter Property="Background"[^\n]*\n\s*<Setter Property="Foreground"[^\n]*\n\s*<Setter Property="BorderBrush" Value="\{StaticResource ControlBorder\}"/>') 'Plain buttons: ControlBorder edge.'
Assert-That ($tx -match '(?s)<Style TargetType="TextBox">.{0,400}?Property="BorderBrush" Value="\{StaticResource ControlBorder\}"') 'Text boxes: ControlBorder edge.'
Assert-That ($tx -match '(?s)<Style TargetType="ComboBox">.{0,800}?x:Name="Bd" Background="\{StaticResource Surface2\}" BorderBrush="\{StaticResource ControlBorder\}"') 'Drop-downs: ControlBorder edge.'
Assert-That ($tx -match 'x:Name="Box"[^>]*BorderBrush="\{StaticResource ControlBorder\}"' -and $tx -match 'x:Name="Track"[^>]*BorderBrush="\{StaticResource ControlBorder\}"' -and $setX -match 'x:Name="Track"[^>]*BorderBrush="\{StaticResource ControlBorder\}"') 'Check boxes and both switches (off): ControlBorder edge.'
Assert-That ($tx -match 'x:Key="Card"' -and $tx -notmatch 'x:Key="Card"[^\n]*ControlBorder') 'Cards keep their own line.'
foreach($n in 'Dark','Light','Lavender'){ [void](Initialize-YumThemeMap -Name $n); Assert-That ((Convert-YumThemeHex '#796693') -eq ('#'+(Get-YumThemeRoles -Name $n).ControlBorder)) ('{0}: the map draws ControlBorder in the theme''s colour.' -f $n) }
$faint=Repair-YumControlBorder -Roles ((Get-YumThemeRoleSet -Name 'Light')+@{} ); $faint.LineStrong='F2F2F2'; $faint=Repair-YumControlBorder -Roles $faint
Assert-That (@('Bg','Bg2','Surface','Surface2','Surface3' | Where-Object { (Get-YumContrastRatio $faint.ControlBorder $faint[$_]) -lt 3.0 }).Count -eq 0 -and $faint.LineStrong -eq 'F2F2F2') ('A near-invisible edge is darkened to 3:1 ({0}); the divider line itself is left alone.' -f $faint.ControlBorder)
[void](Initialize-YumThemeMap -Name 'Dark')
# QA on A1: without layout rounding a 1 px edge lands between pixels and blurs over two rows (about 2:1 on screen), so
# every window - XAML files and windows built in code - snaps to whole pixels.
$noRound=@(Get-ChildItem (Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'App') -Recurse -Include *.xaml,*.ps1 -File | ForEach-Object {
    $f=$_; foreach($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName),'(?s)<Window\s[^>]*>')){ if($m.Value -notmatch 'UseLayoutRounding="True"'){ $f.Name } } })
Assert-That ($noRound.Count -eq 0) ('Every window uses layout rounding (missing: {0}).' -f ($noRound -join ', '))
Write-Host ('ThemeContrastTest passed ({0} theme colour pairs).' -f $checked)
