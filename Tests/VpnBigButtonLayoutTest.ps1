#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (QA A1, CEO 2026-12-13): the VPN page's Simple view has one round button (136 px). Its label read
# "te VPN and recon" when it said "Update VPN and reconnect". Every label the page can set is laid out the way YUMRAM
# does it (Vpn.xaml with the real theme, then Set-YumVpnBigPowerFit), offscreen, and each letter must stay inside the
# circle with room to spare, at 12 px or more. Screen readers get a name that says "the VPN" once.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml
$checks=0; function Pass { $script:checks++ }

# Every label the page gives the button: the strings assigned to BigPowerText.Text in UI\SecurityPage.ps1.
$tokens=$null;$errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'UI\SecurityPage.ps1'),[ref]$tokens,[ref]$errors)
$labels=New-Object System.Collections.Generic.List[string]
foreach($a in $ast.FindAll({param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -match 'BigPowerText\.Text$'},$true)){
    foreach($s in $a.Right.FindAll({param($x) $x -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $x.StringConstantType -ne 'BareWord'},$true)){ if(-not $labels.Contains($s.Value)){ $labels.Add($s.Value) } }
}
Assert-That ($labels.Contains('Update VPN and reconnect') -and $labels.Contains('Connect') -and $labels.Contains('Disconnect') -and $labels.Contains('Remove the block') -and $labels.Contains('Reconnect')) ('The labels were found in the page code: {0}' -f ($labels -join ', ')); Pass

[xml]$x=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\Vpn.xaml')
$win=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
$btn=$win.FindName('BigPower'); $tb=$win.FindName('BigPowerText'); $icon=$win.FindName('BigPowerIcon')
Assert-That ($null -ne $btn -and $null -ne $tb -and $null -ne $icon) 'The big button, its label and its icon are in Vpn.xaml.'; Pass
Assert-That ([string]$tb.TextWrapping -eq 'Wrap' -and [string]$tb.TextAlignment -eq 'Center' -and $tb.MaxWidth -lt $btn.Width) 'The label wraps, centred, narrower than the circle - for any label.'; Pass
$ui=@{BigPower=$btn;BigPowerText=$tb;BigPowerIcon=$icon}
([System.Windows.Controls.Panel]$btn.Parent).Children.Remove($btn); $grid=New-Object System.Windows.Controls.Grid; [void]$grid.Children.Add($btn)

$room=4.0   # px between the farthest letter and the circle's edge
foreach($label in $labels){
    $tb.Text=$label; Set-YumVpnBigPowerFit -Ui $ui
    $grid.Measure((New-Object System.Windows.Size(400,400))); $grid.Arrange((New-Object System.Windows.Rect(0,0,400,400))); $grid.UpdateLayout()
    $o=$tb.TranslatePoint((New-Object System.Windows.Point(0,0)),$btn); $cx=$btn.ActualWidth/2; $cy=$btn.ActualHeight/2; $r=[math]::Min($cx,$cy)
    $tf=New-Object System.Windows.Media.Typeface($tb.FontFamily,$tb.FontStyle,$tb.FontWeight,$tb.FontStretch)
    $ft=New-Object System.Windows.Media.FormattedText($label,[Globalization.CultureInfo]::CurrentUICulture,[System.Windows.FlowDirection]::LeftToRight,$tf,$tb.FontSize,[System.Windows.Media.Brushes]::Black,1.0)
    $ft.MaxTextWidth=[math]::Max(1,$tb.ActualWidth); $ft.TextAlignment=$tb.TextAlignment
    $g=$ft.BuildGeometry((New-Object System.Windows.Point($o.X,$o.Y))).GetFlattenedPathGeometry()
    $far=0.0; foreach($fig in $g.Figures){ foreach($seg in $fig.Segments){ foreach($p in @($seg.Points)){ $d=[math]::Sqrt(($p.X-$cx)*($p.X-$cx)+($p.Y-$cy)*($p.Y-$cy)); if($d -gt $far){ $far=$d } } } }
    Assert-That ($far -le $r-$room) ('"{0}": its farthest letter is {1:N1} px from the centre of a {2:N0} px circle (at most {3:N0}).' -f $label,$far,(2*$r),($r-$room)); Pass
    Assert-That ($tb.FontSize -ge 12) ('"{0}": {1} px text (12 px is the smallest YUMRAM uses).' -f $label,$tb.FontSize); Pass
    Assert-That ($tb.ActualHeight -le 2.6*$tb.FontSize*1.33) ('"{0}": at most two lines.' -f $label); Pass
}
$tb.Text='Update VPN and reconnect'; Set-YumVpnBigPowerFit -Ui $ui
Assert-That ($tb.FontSize -eq 15 -and $icon.FontSize -eq 30) 'The two-line label gets 15 px text and a smaller icon.'; Pass
$tb.Text='Connect'; Set-YumVpnBigPowerFit -Ui $ui
Assert-That ($tb.FontSize -eq 17 -and $icon.FontSize -eq 38) 'A short label keeps 17 px and the full icon.'; Pass

Assert-That ((Get-YumVpnBigPowerName -Text 'Update VPN and reconnect') -eq 'Update the VPN and reconnect') 'Screen readers: "Update the VPN and reconnect".'; Pass
Assert-That ((Get-YumVpnBigPowerName -Text 'Remove the block') -eq 'Remove the internet block') 'Screen readers: not "Remove the block the VPN".'; Pass
Assert-That ((Get-YumVpnBigPowerName -Text 'Connect') -eq 'Connect the VPN' -and (Get-YumVpnBigPowerName -Text ('Connecting'+[char]0x2026)) -eq 'Connecting the VPN' -and (Get-YumVpnBigPowerName -Text 'Disconnect') -eq 'Disconnect the VPN') 'Screen readers: "Connect the VPN", "Connecting the VPN", "Disconnect the VPN".'; Pass

Write-Output ('VpnBigButtonLayoutTest passed ({0} checks, {1} labels).' -f $checks,$labels.Count)
