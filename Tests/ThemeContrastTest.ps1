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
$need=[ordered]@{Text=4.5;Muted=4.5;Muted2=4.5;Brand=4.5;AccentLight=4.5;Faint=4.5;Faint2=4.5;Success=3.0;Warning=3.0;Danger=3.0;Info=3.0}
$backs='Bg','Bg2','Surface','Surface2','Surface3','Hover'
$checked=0
foreach($t in Get-YumThemeList){
    $r=Get-YumThemeRoles -Name $t.Name
    foreach($k in $need.Keys){ foreach($b in $backs){
        $c=Get-YumContrastRatio ([string]$r[$k]) ([string]$r[$b])
        Assert-That ($c -ge ($need[$k]-0.05)) ('{0}: {1} on {2} is {3:N1}:1 (needs {4}).' -f $t.Name,$k,$b,$c,$need[$k]); $checked++
    } }
    # 5.28.8 (QA, theme merge): buttons, toggles, progress bars and the selected marker are the Accent colour on the window
    # and on cards, so it needs 3:1 there (Crimson's BE123C was 2.88:1 on its cards and this test did not catch it).
    # Follow Windows uses the user's own Windows accent; #5 (OnAccent) is where that one gets adjusted.
    foreach($b in @(@('Bg','Surface') | Where-Object { $t.Name -ne 'System' })){
        $c=Get-YumContrastRatio ([string]$r['Accent']) ([string]$r[$b])
        Assert-That ($c -ge 2.95) ('{0}: Accent on {1} is {2:N2}:1 (needs 3).' -f $t.Name,$b,$c); $checked++
    }
}
# Follow Windows with a light Windows and a pale accent (the hard case): still readable.
$roles=Repair-YumThemeContrast -Roles ((Get-YumThemeRoleSet -Name 'Light')+@{} )
$roles.Brand='FFB900'; $roles.AccentLight='FFC83D'; $roles=Repair-YumThemeContrast -Roles $roles
Assert-That ((Get-YumContrastRatio $roles.Brand $roles.Surface) -ge 4.45) 'A pale Windows accent is darkened until it reads on white.'
Assert-That (((Get-YumThemeRoles -Name 'Classic').Brand) -eq 'D8B4FE') 'Classic keeps its original colours.'

# The mini bar: values in the theme's text colour, labels muted, see-through fades only the background.
$mb=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MiniBar.ps1'))
Assert-That ($mb -match "\`$top\.Foreground=Get-YumBrush '#F4EEFB'" -and $mb -match "\`$r1\.Foreground=Get-YumBrush '#B9A9CB'") 'Mini bar numbers use the text colour, labels the muted colour.'
Assert-That ($mb -notmatch '#33FFFFFF' -and $mb -notmatch '#F3E8FF') 'No white track or pale tint left on the mini bar.'
Assert-That ($mb -match '\$mb\.Window\.Opacity=1\.0' -and $mb -match 'Color\]::FromArgb') 'See-through fades only the background.'
Write-Host ('ThemeContrastTest passed ({0} theme colour pairs).' -f $checked)
