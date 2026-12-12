#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.7 (GitHub #49): the Disk cleanup header's buttons need about 820 px. At narrow widths the title was cut to
# "Disk clea" and the intro wrapped one word per line (header over 1,700 px with the side menu pinned). Now the
# buttons move to their own row under the title when they would leave it less than 380 px, and wrap there.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
[xml]$x=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml')
$w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
$hg=$w.FindName('HeaderGrid'); $hb=$w.FindName('HeaderButtons'); $ht=$w.FindName('HeaderText')
Assert-That ($null -ne $hg -and $null -ne $hb -and $null -ne $ht) 'The header has its grid, text and button row.'
Assert-That ($hb -is [Windows.Controls.WrapPanel]) 'The buttons wrap when even their own row is too narrow.'
Set-YumHeaderReflow -Grid $hg -Buttons $hb
$c=$w.Content; $w.Content=$null
$b=New-Object Windows.Controls.Border; $b.Child=$c
[Windows.Documents.TextElement]::SetFontFamily($b,$w.FontFamily); [Windows.Documents.TextElement]::SetFontSize($b,14)
$seen=@{}
foreach($W in 840,992,1050,1300,1600,1000){
    for($k=0;$k -lt 3;$k++){ $b.Measure((New-Object Windows.Size $W,700)); $b.Arrange((New-Object Windows.Rect 0,0,$W,700)); $b.UpdateLayout() }
    $row=[Windows.Controls.Grid]::GetRow($hb)
    Assert-That ($ht.ActualWidth -ge 300) ('At {0} px the title and intro get {1:0} px (at least 300).' -f $W,$ht.ActualWidth)
    Assert-That ($hg.ActualHeight -le 200) ('At {0} px the header is {1:0} px tall (at most 200).' -f $W,$hg.ActualHeight)
    $seen[$row]=$true
}
Assert-That ($seen.ContainsKey(0) -and $seen.ContainsKey(1)) 'Wide windows keep the buttons beside the title; narrow ones put them underneath - and they move back.'
Assert-That ([Windows.Controls.Grid]::GetRow($hb) -eq 1) 'After going wide and narrow again, the buttons are under the title again.'
$pg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1'))
Assert-That ($pg -match "Set-YumHeaderReflow -Grid \`$window\.FindName\('HeaderGrid'\) -Buttons \`$window\.FindName\('HeaderButtons'\)") 'The page turns it on.'
'HeaderReflowTest passed.'
