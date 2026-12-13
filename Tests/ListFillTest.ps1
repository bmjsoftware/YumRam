#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (group 8): Set-YumListFill / Update-YumListFill (UI\Shell.ps1). A list that cannot scroll sideways keeps its
# XAML column widths as the smallest and gives the room a wider list adds to its widest column - never more than fits,
# never less than the XAML width. Lists that scroll sideways or have an auto-width column are left alone.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase

function New-TestList([double[]]$Widths,[string]$Scroll='Disabled'){
    $lv=New-Object System.Windows.Controls.ListView; $gv=New-Object System.Windows.Controls.GridView
    foreach($w in $Widths){ $c=New-Object System.Windows.Controls.GridViewColumn; $c.Header='Col'; $c.Width=$w; $gv.Columns.Add($c) }
    $lv.View=$gv; $lv.BorderThickness='0'
    [System.Windows.Controls.ScrollViewer]::SetHorizontalScrollBarVisibility($lv,$Scroll)
    return $lv
}
function Invoke-TestLayout($El,[double]$W){
    for($k=0;$k -lt 3;$k++){ $El.Measure((New-Object Windows.Size $W,300)); $El.Arrange((New-Object Windows.Rect 0,0,$W,300)); $El.UpdateLayout() }
}

# 1. Wide list: the widest column (the second) takes the extra room; the others keep their widths.
$lv=New-TestList @(60,200,80)
$host1=New-Object System.Windows.Controls.Border; $host1.Child=$lv
Set-YumListFill -Root $host1
Invoke-TestLayout $host1 700
$cols=$lv.View.Columns
Assert-That ($cols[0].Width -eq 60 -and $cols[2].Width -eq 80) 'Only the widest column changes.'
Assert-That ($cols[1].Width -gt 200) ('The widest column grows on a wide list (got {0}).' -f $cols[1].Width)
$sum=$cols[0].Width+$cols[1].Width+$cols[2].Width
Assert-That ($sum -le $lv.ActualWidth-10) ('The columns still fit with room for the scroll bar ({0} in {1}).' -f $sum,$lv.ActualWidth)

# 2. Narrower again: it shrinks back, but never below its XAML width.
Invoke-TestLayout $host1 500
Assert-That ($cols[1].Width -lt 400 -and $cols[1].Width -ge 200) ('It follows the list back down ({0}).' -f $cols[1].Width)
Invoke-TestLayout $host1 250
Assert-That ($cols[1].Width -eq 200) ('Never below the XAML width ({0}).' -f $cols[1].Width)

# 3. Update-YumListFill on its own, and running Set-YumListFill twice hooks the list only once.
Invoke-TestLayout $host1 600
$before=$cols[1].Width; Set-YumListFill -Root $host1; Update-YumListFill -List $lv
Assert-That ($cols[1].Width -eq $before) 'Running it again changes nothing.'
Update-YumListFill -List $null

# 4. Left alone: a list that scrolls sideways, and one with an auto-width column.
$sv=New-TestList @(60,200,80) 'Auto'; $b2=New-Object System.Windows.Controls.Border; $b2.Child=$sv
Set-YumListFill -Root $b2; Invoke-TestLayout $b2 700
Assert-That ($sv.View.Columns[1].Width -eq 200 -and $null -eq $sv.Resources['YumListFill']) 'A list that scrolls sideways keeps its widths.'
$au=New-TestList @(60,[double]::NaN,80); $b3=New-Object System.Windows.Controls.Border; $b3.Child=$au
Set-YumListFill -Root $b3; Invoke-TestLayout $b3 700
Assert-That ($null -eq $au.Resources['YumListFill']) 'A list with an auto-width column is left alone.'

# 5. Every page gets it: Enter-YumPage runs it.
$shell=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
Assert-That ([regex]::Match($shell,'(?s)function Enter-YumPage \{.*?\n\}').Value -match 'Set-YumListFill -Root \$Window') 'Enter-YumPage runs Set-YumListFill.'
Write-Host 'ListFillTest passed.'
