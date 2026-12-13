#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (group 7 spec, 3): the page people knew as "Intelligence" is "What's on my PC". Its two jobs read differently
# and only the second says "online": Identify programs (on this PC, offline) and Look up unknown programs online. The word
# "Intelligence" is nowhere a person can see it; code names (the page's function, config keys, file names) stay.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

Assert-That ((Get-YumPageTitle -Key 'Intelligence') -eq "What's on my PC") 'Window title and page name: What''s on my PC.'
Assert-That ((Get-YumHealthPageName -Key 'Intelligence') -eq "What's on my PC") 'Health check buttons name it the same.'

# Every text a person sees in the XAML: Text, Content, ToolTip, Header, Title and the screen-reader name.
$pending=@()
foreach($f in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI\Xaml') -Filter *.xaml -File){
    $x=[regex]::Replace([IO.File]::ReadAllText($f.FullName),'(?s)<!--.*?-->','')
    $hits=@([regex]::Matches($x,'\b(Text|Content|ToolTip|Header|Title|AutomationProperties\.Name)="([^"]*)"') | Where-Object { $_.Groups[2].Value -match '(?i)intelligen' } | ForEach-Object { $_.Value })
    if($f.Name -in $pending){ Assert-That ($hits.Count -gt 0) ("{0} no longer says Intelligence - take it off the pending list in this test." -f $f.Name); continue }
    Assert-That ($hits.Count -eq 0) ("{0} shows ""Intelligence"": {1}" -f $f.Name,($hits -join '; '))
}
$mx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml'))
Assert-That ($mx -match '<TextBlock Text="What''s on my PC" Style="\{StaticResource NavLabel\}"/>' -and $mx -match 'AutomationProperties.Name="What''s on my PC"') 'Sidebar: What''s on my PC (screen readers too).'
Assert-That ($mx -match 'x:Name="IntelRun" Content="Identify my programs"') 'First-run banner: Identify my programs.'
$sx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Settings.xaml'))
Assert-That ($sx -match 'Content="Let YUMRAM identify the programs on this PC' -and $sx -match 'x:Name="EnableOnlineResearch" Content="Look up unknown programs online"') 'Settings: identify on this PC; look up online.'
$sh=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
# The empty list names the page's button as it is today ("Run scan", UI\Xaml\Intelligence.xaml): it becomes
# "Press Identify programs." in UI\Shell.ps1 together with that button (EmptyListTextTest checks the two match).
Assert-That ($sh -match "IntelligenceResults=@\('Nothing identified yet'") 'The empty list says nothing is identified yet.'
Assert-That ($sh -match "Identifying programs…" -and $sh -match "Looking up online") 'The sidebar line says which job is running; only the second says online.'
# Messages from code people can read.
$files=@('UI\MainWindow.ps1','UI\Shell.ps1','UI\HealthPage.ps1','UI\Tray.ps1','UI\MiniBar.ps1','Core\HealthCheck.ps1','Core\ProcessGuide.ps1','Core\Security.ps1')
foreach($rel in $files){
    $lines=[IO.File]::ReadAllText((Join-Path $repoRoot $rel)) -split "`r?`n"
    for($i=0;$i -lt $lines.Count;$i++){
        $l=$lines[$i]; if($l.Trim().StartsWith('#')){ continue }
        $l=[regex]::Replace($l,'Write-YumLog\w*[^;]*|-Context\s+''[^'']*''|''Core\\Intelligence\.ps1''','')
        foreach($m in [regex]::Matches($l,"'[^']*'|""[^""]*""")){ $s=$m.Value.Trim([char]39,[char]34)
            if($s -match '\s' -and $s -match '(?i)\bintelligen'){ throw ("FAIL: {0}:{1} shows ""Intelligence"": {2}" -f $rel,($i+1),$s) } }
    }
}
$ex=Get-YumProcessExplanation -Name 'zzunknownthing.exe' -Kind 'Unknown' -Record ([pscustomobject]@{ResearchReason='no match;x'})
$exText=(@($ex.PSObject.Properties | ForEach-Object { [string]$_.Value }) -join ' ')
Assert-That ($exText -match "Open What's on my PC and press Identify programs\." -and $exText -notmatch 'Intelligence' -and $exText -match 'Notes: no match') ('An unknown process points to the page by its new name (got: {0}).' -f $exText)
# The two lists show "Not looked up yet" but still mean "Review Queue" (the code's name): read through Get-YumComboItemKey.
$dl=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1')); . ([scriptblock]::Create([regex]::Match($dl,'(?ms)^function Get-YumComboItemKey \{.*?^\}').Value))
Add-Type -AssemblyName PresentationFramework
$ci=New-Object System.Windows.Controls.ComboBoxItem; $ci.Content='Not looked up yet'; $ci.Tag='Review Queue'; $cj=New-Object System.Windows.Controls.ComboBoxItem; $cj.Content='Games'
Assert-That ((Get-YumComboItemKey $ci) -eq 'Review Queue' -and (Get-YumComboItemKey $cj) -eq 'Games' -and (Get-YumComboItemKey $null) -eq '') 'A list entry is read by its Tag (code name), else its text.'
$ix=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Intelligence.xaml'))
Assert-That (([regex]::Matches($ix,'<ComboBoxItem Content="Not looked up yet" Tag="Review Queue"/>')).Count -eq 2 -and $dl -notmatch 'Filter\.SelectedItem\.Content|ManualCategory\.SelectedItem\.Content') 'Both lists say Not looked up yet and the code reads their Tag.'
'WhatsOnMyPcNamesTest passed.'
