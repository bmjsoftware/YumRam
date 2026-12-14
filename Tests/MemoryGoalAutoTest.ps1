#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (G1, CEO): the memory goal is set from the installed RAM and the mode (Safe 3/8, Balanced 1/2, Aggressive 5/8,
# rounded down to 0.5 GB, at least 1 GB) until the person sets one. Only temporary folders are used - never a real config.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot  # not $root: Bootstrap sets $script:Root
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# 1. The CEO's table.
$table=@(@(2,1,1,1),@(4,1.5,2,2.5),@(6,2,3,3.5),@(8,3,4,5),@(12,4.5,6,7.5),@(16,6,8,10),@(24,9,12,15),@(32,12,16,20),@(48,18,24,30),@(64,24,32,40),@(128,48,64,80))
foreach($r in $table){
    $got=@('Safe','Balanced','Aggressive' | ForEach-Object { Get-YumAutoMemoryGoalGB -InstalledGB $r[0] -Mode $_ })
    Assert-That ($got[0] -eq $r[1] -and $got[1] -eq $r[2] -and $got[2] -eq $r[3]) ('{0} GB: {1} (expected {2}/{3}/{4})' -f $r[0],($got -join '/'),$r[1],$r[2],$r[3])
}
Assert-That ((Get-YumAutoMemoryGoalGB -InstalledGB 0 -Mode 'Balanced') -eq 0) 'Unknown RAM: no automatic goal.'
Assert-That ((Get-YumAutoMemoryGoalGB -InstalledGB 15.9 -Mode 'Balanced') -eq 7.5) 'Rounded down to 0.5 GB.'

function New-TestRoot {
    $d=Join-Path $env:TEMP ('yum-memgoal-'+[guid]::NewGuid().ToString('N').Substring(0,8))
    [void][IO.Directory]::CreateDirectory((Join-Path $d 'Config'))
    Copy-Item (Join-Path $repoRoot 'Config\default-config.json') (Join-Path $d 'Config\default-config.json')
    Copy-Item (Join-Path $repoRoot 'VERSION') (Join-Path $d 'VERSION')
    return $d
}
function Start-TestYum([string]$Root,[double]$RamGB){ $script:Root=$Root; $script:YumInstalledRamGB=$RamGB; Initialize-YumConfig; $script:Yum.Config.Logging=$false; $script:Yum.Root=$repoRoot }   # the config lives in the test folder, the program files are the repo's
function Read-Saved([string]$Root){ return (Get-Content -LiteralPath (Join-Path $Root 'config.json') -Raw | ConvertFrom-Json) }
function Write-UserConfig([string]$Root,[scriptblock]$Edit){
    $u=Get-Content (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json
    & $Edit $u
    $u | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $Root 'config.json') -Encoding UTF8
}
$roots=New-Object System.Collections.Generic.List[string]
try{
    # 2. First run on 8 / 16 / 32 GB: automatic, Balanced = half, saved with the marker.
    foreach($gb in 8,16,32){
        $d=New-TestRoot; $roots.Add($d); Start-TestYum $d $gb
        Assert-That ([bool]$script:Yum.Config.MemoryGoalAuto -and [double]$script:Yum.Config.MinimumAvailableGB -eq ($gb/2) -and [double]$script:Yum.Config.CleanupTargetAvailableGB -eq ($gb/2)) ("First run on $gb GB: goal $($script:Yum.Config.MinimumAvailableGB).")
        $s=Read-Saved $d; Assert-That ([bool]$s.MemoryGoalAuto -and [double]$s.MinimumAvailableGB -eq ($gb/2)) "First run on $gb GB: saved automatic."
    }
    # 3. Still automatic: the goal follows more RAM and the mode.
    $d=$roots[1]; Start-TestYum $d 32
    Assert-That ([double]$script:Yum.Config.MinimumAvailableGB -eq 16) 'More RAM: the automatic goal follows.'
    Assert-That ((Update-YumAutoMemoryGoal -Mode 'Aggressive') -and [double]$script:Yum.Config.MinimumAvailableGB -eq 20) 'Mode switch: the automatic goal follows.'
    Update-YumConfigValue -Name Mode -Value 'Safe'; Start-TestYum $d 16
    Assert-That ([double]$script:Yum.Config.MinimumAvailableGB -eq 6) 'Safe on 16 GB after a restart: 6.'

    # 4. A goal the person set is kept - more RAM, another mode and a restart change nothing.
    Update-YumConfigValue -Name MemoryGoalAuto -Value $false; Update-YumConfigValue -Name MinimumAvailableGB -Value 8.5
    Start-TestYum $d 64
    Assert-That (-not [bool]$script:Yum.Config.MemoryGoalAuto -and [double]$script:Yum.Config.MinimumAvailableGB -eq 8.5) 'A goal set by the person is kept.'
    Assert-That (-not (Update-YumAutoMemoryGoal -Mode 'Aggressive') -and [double]$script:Yum.Config.MinimumAvailableGB -eq 8.5) 'A mode switch does not move it.'

    # 5. Update from 5.28.8 (no marker yet): a saved goal stays (the owner's 10 GB stays 10); no saved goal = automatic.
    $d=New-TestRoot; $roots.Add($d); Write-UserConfig $d { param($u) $u.MinimumAvailableGB=10 }
    Start-TestYum $d 16
    Assert-That (-not [bool]$script:Yum.Config.MemoryGoalAuto -and [double]$script:Yum.Config.MinimumAvailableGB -eq 10 -and -not [bool](Read-Saved $d).MemoryGoalAuto) 'Update: a saved 10 GB stays 10 and is not automatic.'
    # U1 (CEO upgrade rule): a saved goal EXACTLY at a goal YUMRAM ever shipped as its default counts as untouched, once.
    Assert-That ((@($script:YumShippedDefaultGoalsGB) -join ',') -eq '4' -and [double]((Get-Content -Raw (Join-Path $repoRoot 'Config\default-config.json') | ConvertFrom-Json).MinimumAvailableGB) -in @($script:YumShippedDefaultGoalsGB)) 'The shipped defaults list: 4.0 GB (the only default goal 5.2.x - 5.28.8 shipped), and today''s default is on it.'
    $d=New-TestRoot; $roots.Add($d); Write-UserConfig $d { param($u) $u.MinimumAvailableGB=4.0 }
    Start-TestYum $d 16
    Assert-That ([bool]$script:Yum.Config.MemoryGoalAuto -and [double]$script:Yum.Config.MinimumAvailableGB -eq 8 -and [bool](Read-Saved $d).MemoryGoalAuto) 'U1: update with the old default 4.0 saved: automatic once, 8 GB on 16 GB.'
    # U3: no second migration - the person then sets 4.0 themselves: it stays theirs after a restart.
    Update-YumConfigValue -Name MemoryGoalAuto -Value $false; Update-YumConfigValue -Name MinimumAvailableGB -Value 4.0
    Start-TestYum $d 16
    Assert-That (-not [bool]$script:Yum.Config.MemoryGoalAuto -and [double]$script:Yum.Config.MinimumAvailableGB -eq 4) 'U3: a 4.0 the person set after the update stays 4.0 (no second migration).'
    # U2 / U4: only exact values; 4 and 4.0 are the same; 4.5, 3.9, 4.01, a typed "4" stay the person's.
    foreach($case in @(@(4,$true,'4 (whole number)'),@(4.5,$false,'4.5'),@(3.9,$false,'3.9'),@(4.01,$false,'4.01'),@('4',$false,'"4" (text)'),@(10,$false,'10'))){
        $d=New-TestRoot; $roots.Add($d); $gv=$case[0]; Write-UserConfig $d { param($u) $u.MinimumAvailableGB=$gv }.GetNewClosure()
        Start-TestYum $d 16
        $want=[bool]$case[1]; $wantGoal=$(if($want){8}else{[double]$case[0]})
        Assert-That ([bool]$script:Yum.Config.MemoryGoalAuto -eq $want -and [double]$script:Yum.Config.MinimumAvailableGB -eq $wantGoal) ('U2/U4: saved {0} -> automatic {1}, goal {2} (got {3}, {4}).' -f $case[2],$want,$wantGoal,[bool]$script:Yum.Config.MemoryGoalAuto,$script:Yum.Config.MinimumAvailableGB)
    }
    # The rule on its own (Get-YumMemoryGoalAutoOnLoad).
    Assert-That ((Get-YumMemoryGoalAutoOnLoad -HasSavedGoal $false -HasSavedAuto $false) -and (Get-YumMemoryGoalAutoOnLoad -HasSavedGoal $true -SavedGoal ([decimal]4) -HasSavedAuto $false) -and -not (Get-YumMemoryGoalAutoOnLoad -HasSavedGoal $true -SavedGoal 4.0 -HasSavedAuto $true -SavedAuto 'true') -and -not (Get-YumMemoryGoalAutoOnLoad -HasSavedGoal $true -SavedGoal $null -HasSavedAuto $false)) 'Get-YumMemoryGoalAutoOnLoad: nothing saved or the old default -> automatic; a text marker or a missing value -> the person''s.'
    # M1: the saved marker is automatic ONLY as a real JSON true.
    foreach($case in @(@($true,$true,'true'),@($false,$false,'false'),@('true',$false,'"true"'),@('false',$false,'"false"'),@(1,$false,'1'),@(0,$false,'0'),@($null,$false,'null'))){
        $d=New-TestRoot; $roots.Add($d); $mv=$case[0]
        Write-UserConfig $d { param($u) $u.MinimumAvailableGB=10; $u | Add-Member NoteProperty MemoryGoalAuto $mv -Force }.GetNewClosure()
        Start-TestYum $d 16
        $want=[bool]$case[1]
        Assert-That ([bool]$script:Yum.Config.MemoryGoalAuto -eq $want -and ($script:Yum.Config.MemoryGoalAuto -is [bool]) -and [double]$script:Yum.Config.MinimumAvailableGB -eq $(if($want){8}else{10})) ('M1: MemoryGoalAuto {0} -> automatic {1} (got {2}).' -f $case[2],$want,$script:Yum.Config.MemoryGoalAuto)
    }
    $d=New-TestRoot; $roots.Add($d); Write-UserConfig $d { param($u) $u.PSObject.Properties.Remove('MinimumAvailableGB') }
    Start-TestYum $d 16
    Assert-That ([bool]$script:Yum.Config.MemoryGoalAuto -and [double]$script:Yum.Config.MinimumAvailableGB -eq 8) 'Update: never set (no goal saved) becomes automatic.'
    $d=New-TestRoot; $roots.Add($d); Write-UserConfig $d { param($u) $u.MinimumAvailableGB='abc' }
    Start-TestYum $d 16
    Assert-That (-not [bool]$script:Yum.Config.MemoryGoalAuto -and [double]$script:Yum.Config.MinimumAvailableGB -eq 4) 'Update: a broken saved goal goes back to the default and is not made automatic.'
    # Windows cannot say how much RAM there is: the goal stays as it is.
    $d=New-TestRoot; $roots.Add($d); Start-TestYum $d 0
    Assert-That ([bool]$script:Yum.Config.MemoryGoalAuto -and [double]$script:Yum.Config.MinimumAvailableGB -eq 4) 'RAM unknown: the default stays, still automatic.'
    Assert-That ((Get-YumAutoMemoryGoalNote) -eq '') 'RAM unknown: no "Set for your PC" line.'
    $script:YumInstalledRamGB=16
    Assert-That ((Get-YumAutoMemoryGoalNote) -eq 'Set for your 16 GB PC. You can change it any time.') 'The Settings line names the installed RAM.'

    # 6. Settings > Memory, the real page (offscreen) - first run on 16 GB.
    $d=New-TestRoot; $roots.Add($d); Start-TestYum $d 16
    Add-Type -AssemblyName PresentationFramework
    $script:logged=New-Object System.Collections.ArrayList; $script:win=$null; $script:resetAll=$true
    function Enter-YumPage { param($Key,$Window,[switch]$Persistent) $script:win=$Window; return $true }
    function Show-YumConfirmOption { param($Title,$Heading,$Message,$Option,$OptionNote,$Checked,$OkText,$CancelText,[switch]$Warning) return [pscustomobject]@{Ok=$true;Checked=(-not $script:resetAll)} }
    function Show-YumMessage { param($Message,$Title,$Buttons,$Icon) [void]$script:logged.Add('MESSAGE: '+$Message); return 'OK' }
    function Write-YumLogException { param($Context,$Exception) [void]$script:logged.Add(('{0}: {1}' -f $Context,$Exception.Message)) }
    function Apply-YumUiConfig {}
    function Register-YumGlobalHotkey {}
    function Show-YumToast { param($Text,$Kind,$Seconds) }
    function Set-YumElevationChoice { param($Mode,$StartWithWindows) [pscustomobject]@{Success=$true;Message=''} }
    function Get-YumElevatedTask { 'stub' }
    function Initialize-YumTray {}
    function Remove-YumTray {}
    function Start-YumMonitoring {}
    function Stop-YumMonitoring {}
    function Get-YumInstalledRamInfo { [pscustomobject]@{TotalGB=16.0;AvailableGB=9.0} }
    $click=New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)
    $null=Show-YumSettings; Assert-That ($null -ne $script:win) ('Settings window built ({0}).' -f ($script:logged -join ' | '))
    $w=$script:win; $box=$w.FindName('MinimumAvailable'); $note=$w.FindName('MemoryGoalAutoNote'); $mode=$w.FindName('Mode'); $ap=$w.FindName('Apply'); $val=$w.FindName('Validation')
    function Select-Mode([string]$Tag){ foreach($it in $mode.Items){ if([string]$it.Tag -eq $Tag){ $mode.SelectedItem=$it } } }
    Assert-That ($box.Text -eq '8' -and [string]$note.Visibility -eq 'Visible' -and $note.Text -eq 'Set for your 16 GB PC. You can change it any time.') ('Automatic: 8 GB and the line under it ({0}).' -f $note.Text)
    # Mode switch moves the automatic goal (YUMRAM fills the box - it stays automatic).
    Select-Mode 'Aggressive'
    Assert-That ($box.Text -eq '10' -and [string]$note.Visibility -eq 'Visible') ('Aggressive: the box shows 10 ({0}).' -f $box.Text)
    $ap.RaiseEvent($click)
    $s=Read-Saved $d; Assert-That ($script:logged.Count -eq 0 -and [bool]$s.MemoryGoalAuto -and [double]$s.MinimumAvailableGB -eq 10 -and [string]$s.Mode -eq 'Aggressive') ('Apply keeps it automatic at 10 ({0}; {1}).' -f $val.Text,($script:logged -join ' | '))
    # Apply for a tick box keeps it automatic.
    $tb=$w.FindName('AutoDetectGames'); $tb.IsChecked=-not [bool]$tb.IsChecked; $ap.RaiseEvent($click)
    Assert-That ([bool](Read-Saved $d).MemoryGoalAuto) 'Apply for a tick box keeps the goal automatic.'
    # The person types 8.5 then 8 again: from now on it is theirs (even back at a value YUMRAM would pick).
    $box.Text='8.5'; Assert-That ([string]$note.Visibility -eq 'Collapsed') 'Typing hides the automatic line.'
    $box.Text='8'; Select-Mode 'Balanced'
    Assert-That ($box.Text -eq '8') 'A mode switch no longer moves a goal the person typed.'
    $ap.RaiseEvent($click); $s=Read-Saved $d
    Assert-That (-not [bool]$s.MemoryGoalAuto -and [double]$s.MinimumAvailableGB -eq 8) '8 -> 8.5 -> 8 is the person''s goal (not automatic).'
    Start-TestYum $d 32
    Assert-That ([double]$script:Yum.Config.MinimumAvailableGB -eq 8 -and -not [bool]$script:Yum.Config.MemoryGoalAuto) 'Kept after a restart with more RAM.'
    # Reset (every page) makes it automatic again.
    $script:YumInstalledRamGB=16; $script:logged.Clear(); $null=Show-YumSettings; $w=$script:win; $box=$w.FindName('MinimumAvailable'); $note=$w.FindName('MemoryGoalAutoNote'); $mode=$w.FindName('Mode'); $ap=$w.FindName('Apply')
    Assert-That ($box.Text -eq '8' -and [string]$note.Visibility -eq 'Collapsed') 'Reopened: the person''s 8 GB, no automatic line.'
    $w.FindName('Reset').RaiseEvent($click)
    Assert-That ($box.Text -eq '8' -and [string]$note.Visibility -eq 'Visible') ('Reset: automatic again ({0}).' -f $box.Text)
    $ap.RaiseEvent($click); $s=Read-Saved $d
    Assert-That ([bool]$s.MemoryGoalAuto -and [double]$s.MinimumAvailableGB -eq 8 -and $script:logged.Count -eq 0) ('Reset + Apply saves it automatic ({0}).' -f ($script:logged -join ' | '))
    # Reset of another page only keeps the person's goal as it was.
    Update-YumConfigValue -Name MemoryGoalAuto -Value $false; Update-YumConfigValue -Name MinimumAvailableGB -Value 5
    $null=Show-YumSettings; $w=$script:win; $box=$w.FindName('MinimumAvailable'); $note=$w.FindName('MemoryGoalAutoNote')
    $sh=$script:Yum['SettingsState'].Shell; foreach($t in $sh.Pages.Items){ if([string]$t.Header -eq 'Advanced'){ $sh.Pages.SelectedItem=$t } }
    $script:resetAll=$false; $w.FindName('Reset').RaiseEvent($click); $script:resetAll=$true
    Assert-That ($box.Text -eq '5' -and [string]$note.Visibility -eq 'Collapsed' -and -not [bool]$script:Yum['SettingsState'].GoalAuto) 'Reset of the Advanced page leaves the person''s goal alone.'

    # The two helpers on their own: YUMRAM filling the box keeps it automatic; the line follows the state.
    $st=$script:Yum['SettingsState']; $st.GoalAuto=$true; Set-YumSettingsGoalText -State $st -GB 6.5; Update-YumSettingsGoalNote -State $st
    Assert-That ($box.Text -eq '6.5' -and [bool]$st.GoalAuto -and [string]$note.Visibility -eq 'Visible') 'Set-YumSettingsGoalText fills the box without making it the person''s.'
    $st.GoalAuto=$false; Update-YumSettingsGoalNote -State $st; Assert-That ([string]$note.Visibility -eq 'Collapsed') 'Update-YumSettingsGoalNote hides the line for a goal the person set.'

    # 7. The Overview: the line under the goal while it is automatic ("GB to keep free" otherwise).
    $keepUi=$script:Yum.Ui; $script:Yum.Ui=@{TargetBox=(New-Object System.Windows.Controls.TextBox);TargetGoalHint=(New-Object System.Windows.Controls.TextBlock)}
    try{
        $script:YumInstalledRamGB=16; Update-YumConfigValue -Name MemoryGoalAuto -Value $true; Update-YumTargetGoalHint
        Assert-That ($script:Yum.Ui.TargetGoalHint.Text -eq 'Set for your 16 GB PC. You can change it any time.') ('Overview, automatic: {0}' -f $script:Yum.Ui.TargetGoalHint.Text)
        Update-YumConfigValue -Name MemoryGoalAuto -Value $false; Update-YumTargetGoalHint
        Assert-That ($script:Yum.Ui.TargetGoalHint.Text -eq 'GB to keep free') 'Overview, the person''s goal: "GB to keep free".'
    }finally{ $script:Yum.Ui=$keepUi }
    $mx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml')); $mw0=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
    Assert-That ($mx.Contains('x:Name="TargetGoalHint"') -and $mw0.Contains("'TargetBox','TargetGoalHint',") -and $mw0.Contains('Update-YumTargetGoalHint')) 'The Overview line is wired into the window.'
    # The Overview box: saving a goal there is the person's goal.
    Update-YumConfigValue -Name MemoryGoalAuto -Value $true; [void](Update-YumAutoMemoryGoal)
    function Update-YumTargetUi {}
    function Set-YumFooter { param($Text,[switch]$Routine) }
    $keepUi=$script:Yum.Ui; $script:Yum.Ui=@{TargetBox=(New-Object System.Windows.Controls.TextBox)}; $script:Yum.ReachableEstimate=$null
    try{ $script:Yum.Ui.TargetBox.Text='7'; Invoke-YumApplyTarget }finally{ $script:Yum.Ui=$keepUi }
    $s=Read-Saved $d; Assert-That (-not [bool]$s.MemoryGoalAuto -and [double]$s.MinimumAvailableGB -eq 7) 'A goal saved from the Overview box is the person''s.'
    $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
    Assert-That ($mw -match 'Update-YumConfigValue -Name Mode -Value \$mode[\s\S]{0,200}Update-YumAutoMemoryGoal -Mode \$mode') 'The Overview mode list moves an automatic goal too.'
} finally {
    foreach($d in $roots){ Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }
}
'MemoryGoalAutoTest passed.'
