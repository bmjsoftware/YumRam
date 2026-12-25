#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-064): a check that failed or was not made never counts as "fine".
#  1. Every such line of the real report carries the mark (failed check, WinGet, Windows Update, drives).
#  2. The simple view names them on a line of their own and counts only real answers as fine.
#  3. The page's headline, the counts and the Overview say "not checked", never "All good".
#  4. No app list from Windows is not "No Windows bloat left", and not "0 apps" on the page.
# The app list is a made-up one; nothing is installed, removed or shown on screen.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$tmp=Join-Path $env:TEMP ('yum-hnc-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $oldFile=$script:Yum.ConfigFile
$script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=(Join-Path $tmp 'config.json')
try{
    # ---- 1. The mark: every line of the source that says "not checked" or "not known" has it
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1'))
    $ast=[Management.Automation.Language.Parser]::ParseInput($src,[ref]$null,[ref]$null)
    $calls=@($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'New-YumHealthItem' },$true))
    $open=@($calls | Where-Object { $_.Extent.Text -match 'not checked|not known' })
    Assert-That ($open.Count -ge 7) ('Lines without an answer in the report: {0}' -f $open.Count)
    foreach($c in $open){ Assert-That ($c.Extent.Text -match '-NotMade') ('This line has no mark: {0}' -f $c.Extent.Text) }
    $good=New-YumHealthItem 'Security' 'Fine one' 'Good' 'x'; $good2=New-YumHealthItem 'Disk' 'Fine two' 'Good' 'x'; $warn=New-YumHealthItem 'Disk' 'Junk' 'Warning' 'x' 'y' 'DiskCleanup'
    $no1=New-YumHealthItem 'Updates' 'Program updates not checked' 'Info' 'x' '' 'Updates' -NotMade; $no2=New-YumHealthItem 'YUMRAM' 'Threat check: not checked' 'Info' 'x' -NotMade
    Assert-That (-not $good.NotMade -and $no1.NotMade -and (Get-YumHealthNotMade -Items @($good,$no1,$no2,$null)).Count -eq 2 -and (Get-YumHealthNotMade -Items @()).Count -eq 0) 'The mark is counted.'
    # A check that fails while the report runs is on the list with the mark.
    $loop=[regex]::Match($src,'catch\{ \$items\.Add\(\((New-YumHealthItem [^\r\n]+?-NotMade)\)\) \}').Groups[1].Value
    Assert-That ([bool]$loop) 'The report catches a failed check.'
    $c=@{Step='Threat check'}; try{ throw 'made up' }catch{ $row=& ([scriptblock]::Create($loop)) }
    'Mark: OK'

    # ---- 2. The simple view
    $s=@(Select-YumSimpleRows -Rows @($good,$no1,$good2,$no2))
    Assert-That ($s.Count -eq 2 -and $s[0].Name -eq '2 checks gave no answer' -and $s[0].State -eq 'Info' -and $s[0].Text -eq 'Program updates, Threat check.') ('No answer: a line of its own ({0} / {1}).' -f $s[0].Name,$s[0].Text)
    Assert-That ($s[1].Name -eq '2 other checks are fine') ('Only real answers are fine: {0}' -f $s[1].Name)
    $s=@(Select-YumSimpleRows -Rows @($no1)); Assert-That ($s.Count -eq 1 -and $s[0].Name -eq '1 check gave no answer') 'Nothing answered: nothing is fine.'
    $s=@(Select-YumSimpleRows -Rows @($good,$good2)); Assert-That ($s.Count -eq 1 -and $s[0].Name -eq 'All 2 checks are fine') 'All answered: as before.'
    $s=@(Select-YumSimpleRows -Rows @($warn,$no1,$good)); Assert-That ($s.Count -eq 3 -and $s[0].Name -eq 'Junk') 'What needs you comes first.'
    $dns=New-YumSecurityRow -NotMade 'Network' 'DNS speed: could not test' 'Info' 'x'; $sec=New-YumSecurityRow 'Protection' 'Firewall' 'Good' 'On'
    $s=@(Select-YumSimpleRows -Rows @($dns,$sec)); Assert-That ($s.Count -eq 2 -and $s[0].Text -match 'DNS speed' -and $s[1].Name -eq '1 other checks are fine') 'The Security page the same.'
    foreach($p in @('Core\Security.ps1','could not check which extensions'),@('Core\Dns.ps1','DNS speed: could not test')){ foreach($l in ([IO.File]::ReadAllLines((Join-Path $repoRoot $p[0])) | Where-Object { $_ -match 'New-YumSecurityRow' -and $_ -match $p[1] })){ Assert-That ($l -match '-NotMade') ('No mark: {0}' -f $p[1]) } }
    'Simple view: OK'

    # ---- 3. The page and the Overview
    [xml]$hx=Read-YumXamlText -Path (Join-Path $repoRoot 'UI\Xaml\Health.xaml')
    $hw=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $hx))
    $ui=@{}; foreach($m in [regex]::Matches([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Health.xaml')),'x:Name="(\w+)"')){ $n=$m.Groups[1].Value; $o=$hw.FindName($n); if($null -ne $o){ $ui[$n]=$o } }
    $show={ param([object[]]$Items) $sc=Get-YumHealthScore -Items $Items; $st=@{Window=$hw;Ui=$ui;Report=[pscustomobject]@{Items=$Items;Score=$sc.Score;Label=$sc.Label;Bad=$sc.Bad;Warning=$sc.Warning;Checked=(Get-Date)};Busy=$false;SpeedRows=@()}; Update-YumHealthView -State $st; $st }
    $st=& $show @($good,$no1); Assert-That ($ui.Status.Text -eq 'Nothing wrong found' -and $ui.Counts.Text -match '1 good' -and $ui.Counts.Text -match '1 not checked') ('Headline: {0}; counts: {1}' -f $ui.Status.Text,$ui.Counts.Text)
    Assert-That ((Get-YumHealthToastText -Report $st.Report) -eq 'Health score 100 - Excellent (1 not checked)') 'The message at the end says it too.'
    Save-YumHealthLast -Report $st.Report; Assert-That ([int](Get-YumHealthLast).NotMade -eq 1) 'Remembered for the next start.'
    $link=New-Object Windows.Controls.Button; $oldLink=$script:Yum.Ui; $script:Yum.Ui=@{HealthLink=$link}; $script:Yum['LastHealthLink']=[datetime]::MinValue
    try{ Update-YumHealthLink; Assert-That ([string]$link.Content -match '1 not checked') ('Overview: {0}' -f $link.Content) }finally{ $script:Yum.Ui=$oldLink }
    $st=& $show @($good,$good2); Assert-That ($ui.Status.Text -eq 'All good' -and $ui.Counts.Text -notmatch 'not checked') 'Everything answered and fine: All good.'
    $st=& $show @($warn,$no1); Assert-That ($ui.Status.Text -eq '1 thing worth a look') 'A find still leads.'
    'Page: OK'

    # ---- 4. Windows bloat, with a made-up answer from Windows
    $script:Pk=@(); $script:PkFails=$false
    function Get-AppxPackage { param($ErrorAction) if($script:PkFails){ throw 'made up' }; return $script:Pk }
    function Get-YumWindowsBloatTweakRows { param($Tweaks) return @($script:Tw) }
    $script:Tw=@()
    $block=@($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.CommandElements.Count -ge 3 -and $n.CommandElements[1].Extent.Text -eq "'Windows bloat'" -and $n.CommandElements[2] -is [Management.Automation.Language.ScriptBlockExpressionAst] },$true))[0].CommandElements[2].ScriptBlock.GetScriptBlock()
    $store=[pscustomobject]@{Name='Microsoft.WindowsStore';PackageFullName='S_1';PackageFamilyName='S_x';Version='1';Publisher='CN=Microsoft';IsFramework=$false;NonRemovable=$false}
    $script:Pk=@($store); $b=@(& $block); Assert-That ($b.Count -eq 1 -and $b[0].Name -eq 'No Windows bloat left' -and (Get-YumWindowsBloatList).Read -and @(Get-YumWindowsBloatApps).Count -eq 0) 'A list without such apps: none left.'
    $script:Pk=@($store,[pscustomobject]@{Name='Clipchamp.Clipchamp';PackageFullName='C_1';PackageFamilyName='..\made up';Version='1';Publisher='CN=Microsoft';IsFramework=$false;NonRemovable=$false}); $b=@(& $block); Assert-That (@(Get-YumWindowsBloatApps)[0].Suggest -eq 'Your call' -and $b.Count -eq 1 -and $b[0].Name -eq '1 preinstalled app, 0 ad settings on') ('One that is "Your call" still counts as there: {0}' -f $b[0].Name)
    $script:PkFails=$true; $b=@(& $block); Assert-That ($b.Count -eq 1 -and $b[0].NotMade -and $b[0].Name -eq 'Preinstalled apps not checked') 'The list failed: not checked.'
    $script:PkFails=$false; $script:Pk=@(); $b=@(& $block); Assert-That ($b.Count -eq 1 -and $b[0].NotMade) 'An empty list: not checked either.'
    $script:Tw=@([pscustomobject]@{Name='Ads in Start';Suggest='Recommended';State='On';Scope='User'}); $b=@(& $block)
    Assert-That ($b.Count -eq 2 -and $b[0].NotMade -and $b[1].Name -eq '1 ad setting on') ('Settings still count, without "0 preinstalled apps": {0}' -f $b[1].Name)
    $ui2=@{}; foreach($n in 'SumApps','SumSuggest','SumSettings','SumRemoved'){ $ui2[$n]=New-Object Windows.Controls.TextBlock }; $ui2.History=New-Object Windows.Controls.ListBox
    Update-YumBloatSummary -State @{Ui=$ui2;Apps=@();Settings=@();AppsUnread=$true}; Assert-That ($ui2.SumApps.Text -eq '?' -and $ui2.SumSuggest.Text -eq '?') 'The page shows no 0 for a list it could not read.'
    Update-YumBloatSummary -State @{Ui=$ui2;Apps=@();Settings=@()}; Assert-That ($ui2.SumApps.Text -eq '0') 'A real 0 stays 0.'
    $bp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\WindowsBloatPage.ps1')); Assert-That ($bp -match "\['AppsUnread'\]\)\{'Windows gave YUMRAM no list" -and $bp -match '\$l=Get-YumWindowsBloatList') 'And says so.'
    'Windows bloat: OK'
}finally{ $script:Yum.ConfigDirectory=$oldDir; $script:Yum.ConfigFile=$oldFile; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'HealthNotCheckedTest passed: a check without an answer never counts as fine.'
