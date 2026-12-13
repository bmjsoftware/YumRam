#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (group 7 spec, 2b): YUMRAM fits a 1080p screen at 150 % (1280 x 672 work area) and a 1366 x 768 laptop.
# Main window: smallest 900 x 560, first open 1280 x 800 but never more than 90 % of the screen, centred; a size or
# spot that no longer fits is shrunk and moved onto the screen. Every other window: smallest at most 900 x 560.
# The sidebar folds to icons below 1100 px; the Overview's four cards go 2 x 2 below 1000 px; pages scroll.
# Nothing here is shown on screen.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase

# --- the sizes, on the two screens the spec names
$hd150=[pscustomobject]@{Left=0;Top=0;Width=1280;Height=672}
$laptop=[pscustomobject]@{Left=0;Top=0;Width=1366;Height=728}
$b=Get-YumFitWindowBounds -Left ([double]::NaN) -Top ([double]::NaN) -Width 1280 -Height 800 -MinWidth 900 -MinHeight 560 -Area $hd150 -Center
Assert-That ($b.Width -eq 1152 -and $b.Height -eq 604) ('1080p at 150 %: main window 90 % = 1152 x 604 (got {0} x {1}).' -f $b.Width,$b.Height)
Assert-That ($b.Left -eq 64 -and $b.Top -eq 34) ('...centred (got {0},{1}).' -f $b.Left,$b.Top)
Assert-That ($b.MinWidth -eq 900 -and $b.MinHeight -eq 560) 'Smallest size 900 x 560 still fits there.'
$b=Get-YumFitWindowBounds -Left ([double]::NaN) -Top ([double]::NaN) -Width 1280 -Height 800 -MinWidth 900 -MinHeight 560 -Area $laptop -Center
Assert-That ($b.Width -eq 1229 -and $b.Height -eq 655) ('1366 x 768 laptop: 1229 x 655 (got {0} x {1}).' -f $b.Width,$b.Height)
$big=[pscustomobject]@{Left=0;Top=0;Width=2560;Height=1400}
$b=Get-YumFitWindowBounds -Left ([double]::NaN) -Top ([double]::NaN) -Width 1280 -Height 800 -MinWidth 900 -MinHeight 560 -Area $big -Center
Assert-That ($b.Width -eq 1280 -and $b.Height -eq 800) 'A big screen opens at 1280 x 800.'
# A spot or size from a bigger screen: shrunk and moved onto this one.
$b=Get-YumFitWindowBounds -Left 1500 -Top 600 -Width 1600 -Height 1000 -MinWidth 1060 -MinHeight 720 -Area $hd150
Assert-That ($b.Width -eq 1152 -and $b.Height -eq 604 -and $b.Left -ge 0 -and ($b.Left+$b.Width) -le 1280 -and $b.Top -ge 0 -and ($b.Top+$b.Height) -le 672) ('Too big and off screen: shrunk and moved on ({0},{1} {2}x{3}).' -f $b.Left,$b.Top,$b.Width,$b.Height)
Assert-That ($b.MinWidth -le 900 -and $b.MinHeight -le 560) 'A window''s smallest size is lowered to 900 x 560.'
$b=Get-YumFitWindowBounds -Left 100 -Top 50 -Width 700 -Height 500 -MinWidth 520 -MinHeight 400 -Area $hd150
Assert-That ($b.Left -eq 100 -and $b.Top -eq 50 -and $b.Width -eq 700 -and $b.Height -eq 500) 'A window that fits is left alone.'
$b=Get-YumFitWindowBounds -Left -3000 -Top 50 -Width 700 -Height 500 -Area ([pscustomobject]@{Left=-1920;Top=0;Width=1920;Height=1040})
Assert-That ($b.Left -eq -1920) 'Left of a screen on the left: moved onto it.'
$a=Get-YumWindowWorkArea
Assert-That ($a.Width -gt 0 -and $a.Height -gt 0) 'This PC''s work area is read.'
$a2=Get-YumWindowWorkArea -X ($a.Left+10) -Y ($a.Top+10)
Assert-That ($a2.Width -gt 0) 'The work area under a point is read.'

# --- applied to windows (not shown)
$wnd=New-Object System.Windows.Window; $wnd.Width=4000; $wnd.Height=3000; $wnd.MinWidth=1100; $wnd.MinHeight=720
Set-YumWindowFit -Window $wnd -Center
Assert-That ($wnd.Width -le [math]::Floor($a.Width*0.9) -and $wnd.Height -le [math]::Floor($a.Height*0.9)) 'Set-YumWindowFit: at most 90 % of the screen.'
Assert-That ($wnd.MinWidth -le 900 -and $wnd.MinHeight -le 560 -and $wnd.WindowStartupLocation -eq 'Manual') 'Set-YumWindowFit: smallest 900 x 560, placed.'
$auto=New-Object System.Windows.Window; $auto.Width=540; $auto.SizeToContent='Height'
Set-YumWindowFit -Window $auto
Assert-That ($auto.MaxHeight -le [math]::Floor($a.Height*0.9) -and $auto.SizeToContent -eq 'Height') 'A window that sizes to its content gets a largest size and keeps sizing.'
$wc=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\WindowChrome.ps1'))
Assert-That ($wc -match 'LoadedEvent[^\r\n]*Set-YumWindowFit -Window \$s') 'Every YUMRAM window is fitted when it loads.'

# --- the XAML
$pending=@('Intelligence.xaml','DiskCleanup.xaml','Uninstaller.xaml')   # 5.28.8: still above 900 x 560 in their own files (owned by another change); fitted when they load
foreach($f in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI\Xaml') -Filter *.xaml -File){
    $m=[regex]::Match([IO.File]::ReadAllText($f.FullName),'<Window\b[^>]*>'); if(-not $m.Success){ continue }
    $mw=[regex]::Match($m.Value,'\sMinWidth="(\d+)"'); $mh=[regex]::Match($m.Value,'\sMinHeight="(\d+)"')
    $ok=(-not $mw.Success -or [int]$mw.Groups[1].Value -le 900) -and (-not $mh.Success -or [int]$mh.Groups[1].Value -le 560)
    if($f.Name -in $pending){ Assert-That (-not $ok) ("{0} is at 900 x 560 now - take it off the pending list in this test." -f $f.Name); continue }
    Assert-That $ok ("{0}: smallest size at most 900 x 560." -f $f.Name)
}
$mx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml'))
Assert-That ($mx -match 'Width="1280" Height="800" MinWidth="900" MinHeight="560"') 'Main window: 1280 x 800, smallest 900 x 560.'
Assert-That ($mx -match '<ScrollViewer x:Name="PageScroll"' -and $mx -match 'x:Name="PageHost"[^>]*MinHeight="520" Height="\{Binding ViewportHeight, ElementName=PageScroll\}"') 'Pages scroll when the window is short.'
Assert-That ($mx -match '<ScrollViewer x:Name="OverviewScroll" Grid.Row="1"' -and $mx -match 'x:Name="OverviewBody" Height="\{Binding ViewportHeight, ElementName=OverviewScroll\}"') 'Overview scrolls under its fixed header.'

# --- sidebar and Overview cards
Assert-That ((Test-YumSidebarShouldFold -Width 1099) -and -not (Test-YumSidebarShouldFold -Width 1100) -and -not (Test-YumSidebarShouldFold -Width 1280)) 'Sidebar: icons only below 1100 px.'
$L=Get-YumOverviewLayout -WindowWidth 999 -BannersHeight 80 -CardsHeight 230
Assert-That ($L.Columns -eq 2 -and $L.Rows -eq 2 -and $L.MinHeight -eq 664) ('Below 1000 px: 2 x 2 cards (got {0}x{1}, {2}).' -f $L.Columns,$L.Rows,$L.MinHeight)
$L=Get-YumOverviewLayout -WindowWidth 1000
Assert-That ($L.Columns -eq 4 -and $L.Rows -eq 1) '1000 px and wider: one row of four.'
[xml]$x=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml')
$main=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
$saved=$script:Yum.Window
try{
    $fake=[pscustomobject]@{ActualWidth=950.0}; $fake | Add-Member -MemberType ScriptMethod -Name FindName -Value { param($n) $main.FindName($n) }
    $script:Yum.Window=$fake
    Update-YumOverviewFit
    $cards=$main.FindName('OverviewCards')
    Assert-That ($cards.Columns -eq 2 -and $cards.Rows -eq 2) 'Update-YumOverviewFit: 2 x 2 at 950 px.'
    Assert-That ($main.FindName('OverviewBody').MinHeight -ge 354) 'The Overview keeps room for its graph.'
    $fake.ActualWidth=1280.0; Update-YumOverviewFit
    Assert-That ($cards.Columns -eq 4 -and $cards.Rows -eq 1) '...and back to four in a row at 1280 px.'
} finally { $script:Yum.Window=$saved; $main.Close() }
$sh=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
Assert-That ($sh -match 'Set-YumWindowFit -Window \$script:Yum\.Window -Center' -and $sh -match 'Test-YumSidebarShouldFold -Width \$s\.ActualWidth') 'The main window uses them.'
'WindowFitTest passed.'
