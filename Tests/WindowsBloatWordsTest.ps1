#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-147, Q-148): Windows bloat calls no app safe to remove, and offers "Start only when needed" only for a service that
# Windows itself starts when something needs it. Reads the services of this PC; changes nothing.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# ---- 1. The words
$page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\WindowsBloat.xaml')); $code=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\WindowsBloatPage.ps1')); $health=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1')); $shell=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
foreach($t in $page,$code,$health,$shell){ Assert-That ($t -notmatch '(?i)safe to remove|Remove \(recommended\)|all safe ones|runs? for nothing|almost nobody needs|marked Remove') ('Still there: {0}' -f $Matches[0]) }
Assert-That ($page -match 'Anything saved inside an app is deleted with it\.' -and $code -match 'Anything saved inside them is deleted too, such as game progress or settings\.') 'The button and its question both say what is lost.'
foreach($t in $page,$code){ Assert-That ($t -notmatch '(?i)something of yours may be saved (aren''t|are not) included|neither are apps in which') 'No promise that apps with something of yours are left out.' }
Assert-That ($page -match 'Value="Remove"><Setter TargetName="AdviceText" Property="Text" Value="Your call"/>' -and $code -match 'advice: Your call') 'Every app says "Your call".'
Assert-That ($page -match 'Can be removed together' -and $page -match 'Remove several at once' -and $code -match 'Please only go on if you don''''t use any of them\.' -and $code -match 'if\(-not \(\S+ -Message \(''Remove these') 'The button shows the list and asks first.'
'Words: OK'

# ---- 2. Services: only with a start trigger of Windows, and always "Your call"
$with='';$without=''; $root=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services')
foreach($n in $root.GetSubKeyNames()){
    $k=$null; try{ $k=$root.OpenSubKey($n+'\TriggerInfo') }catch{ continue }
    if($null -eq $k){ if(-not $without){ $without=$n }; continue }
    $a=@($k.GetSubKeyNames() | ForEach-Object { $x=$k.OpenSubKey($_); [int]$x.GetValue('Action',0); $x.Close() }); $k.Close()
    if(-not $with -and $a -contains 1){ $with=$n }
    if($with -and $without){ break }
}
$root.Close()
Assert-That ($with -and $without -and (Test-YumServiceStartsItself -Service $with) -and -not (Test-YumServiceStartsItself -Service $without) -and -not (Test-YumServiceStartsItself -Service 'YUMRAM no such service')) ('A start trigger is seen ({0}), a missing one too ({1}).' -f $with,$without)
$own=[scriptblock]::Create('function Test-YumBloatTweakUndoable { param($Tweak) return $false }'); . $own
function Test-YumServiceStartsItself { param([string]$Service) return $false }
Assert-That (@(Get-YumIdleServiceTweaks -Classes @{Net=1}).Count -eq 0) 'Without a start trigger no service is offered.'
function Test-YumServiceStartsItself { param([string]$Service) return $true }
Assert-That (@(Get-YumIdleServiceTweaks -Classes @{Net=1} | Where-Object { $_.Id -eq 'SvcRemoteRegistry' }).Count -eq 0) 'Remote Registry is never offered.'

# What YUMRAM changed before: every one stays listed, also with the hardware present and without a list of devices
function Test-YumBloatTweakUndoable { param($Tweak) return $true }
$all=@{Bluetooth=1;Modem=1;SmartCardReader=1;Biometric=1;Sensor=1}
$here=@('Spooler','Fax','bthserv','SCardSvr','ScDeviceEnum','WbioSrvc','SensrSvc','lfsvc','WMPNetworkSvc','RemoteRegistry','MapsBroker' | Where-Object { Test-Path -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\'+$_) })
$kept=@(Get-YumIdleServiceTweaks -Classes $all)
Assert-That ($kept.Count -eq $here.Count -and @($kept | Where-Object { $_.Suggest -ne 'Your call' -or $_.Name -match 'no (Bluetooth|card reader|fax modem|fingerprint|sensors)' }).Count -eq 0) ('All {0} stay listed for Undo, and none says that hardware is missing which is there ({1}).' -f $here.Count,$kept.Count)
Assert-That (@($kept | Where-Object { $_.Why -match '(?i)still starts|by itself|safer off' }).Count -eq 0) 'No service text promises that it starts by itself.'

# The same without a start rule of Windows: "Press Undo", but only for one that really is set to start only when needed
function Test-YumServiceStartsItself { param([string]$Service) return $false }
$start=@{}; foreach($s in $here){ $start[$s]=[int](Get-ItemProperty -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\'+$s)).Start }
$n=0
foreach($x in @(Get-YumIdleServiceTweaks -Classes $all)){
    $s=([string]$x.Id).Substring(3)
    if($start[$s] -ne 3){ Assert-That ($x.Suggest -eq 'Your call' -and -not $x['Stuck']) ('{0} is not set that way: no "Press Undo".' -f $s); continue }
    $n++; Assert-That ($x.Suggest -eq 'Press Undo' -and $x['Stuck'] -and $x.Name -notmatch ' - ' -and $x.Why -match 'An earlier version of YUMRAM set' -and $x.Why -match 'Press "Undo", then restart the PC\.' -and (($s -eq 'Spooler') -eq ($x.Why -match 'printing, saving as PDF and adding a printer may not work'))) ('{0}: the line that says what is wrong and what to press.' -f $s)
}
Assert-That ($n -gt 0) 'At least one service was looked at that way.'
Assert-That ($code -match '\$stuck=\[bool\]\$it\.Tweak\[' -and $code -match '-not \(Test-YumServiceStartsItself') 'The page: Undo for such a service, and no "Start only when needed" button that works.'

# ---- 2b. Reading the printers fails while the print service is stopped: its line must not disappear then (D-051, 4)
& { function Get-CimInstance { throw 'the print service is stopped' }
    function Test-YumServiceStartsItself { param([string]$Service) return $false }
    function Test-YumBloatTweakUndoable { param($Tweak) return ([string]$Tweak.Id -eq 'SvcSpooler') }
    if($here -contains 'Spooler'){ $x=@(Get-YumIdleServiceTweaks -Classes $all); Assert-That ($x.Count -eq 1 -and $x[0].Id -eq 'SvcSpooler') 'The print service''s line with Undo stays while the service is stopped.' }
}

# ---- 2c. The Health check: "Printing may not work", with the way to the page
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'Core\HealthCheck.ps1'),[ref]$null,[ref]$null)
$cmd=@($ast.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.CommandElements.Count -eq 3 -and [string]$n.CommandElements[1].Extent.Text -eq '''Idle services and programs'''},$true))[0]
$step=[scriptblock]::Create($cmd.CommandElements[2].ScriptBlock.EndBlock.Extent.Text)
& { function Get-YumPresentDeviceClasses { return @{Net=1} }; function Get-YumIdleProcesses { }
    function Get-YumIdleServiceTweaks { param($Classes) }
    function Test-YumServiceStartsItself { param([string]$Service) return ($Service -ne 'Spooler') }
    function Get-YumWindowsBloatTweakRows { param($Tweaks) return $script:MadeRows }
    $row={ param($Id,$Suggest,$State) [pscustomobject]@{Name=$Id;Suggest=$Suggest;State=$State;Tweak=@{Id=$Id}} }
    $script:MadeRows=@(& $row 'SvcSpooler' 'Press Undo' 'Off'); $h=@(& $step)
    Assert-That ($h.Count -eq 1 -and $h[0].Name -eq 'Printing may not work' -and $h[0].State -eq 'Warning' -and $h[0].Page -eq 'WindowsBloat' -and $h[0].Advice -match 'click "Print Spooler", press "Undo" and restart the PC') 'One yellow line, with the button to the page.'
    $script:MadeRows=@(& $row 'SvcFax' 'Press Undo' 'Off'); $h=@(& $step); Assert-That ($h.Count -eq 0) 'Another service: nothing about printing, and not "No idle extras found" either.'
    $script:MadeRows=@(& $row 'SvcSpooler' 'Your call' 'On'); $h=@(& $step); Assert-That ($h.Count -eq 1 -and $h[0].Name -eq 'No idle extras found') 'It starts with Windows again: no warning, and it isn''t counted as "could start only when needed".'
    $script:MadeRows=@(& $row 'SvcbthServ' 'Your call' 'On'); $h=@(& $step); Assert-That ($h.Count -eq 1 -and $h[0].Name -eq '1 Windows service could start only when needed') 'One service.'
    $script:MadeRows=@((& $row 'SvcbthServ' 'Your call' 'On'),(& $row 'Svclfsvc' 'Your call' 'On')); $h=@(& $step); Assert-That ($h[0].Name -eq '2 Windows services could start only when needed') 'Two services.'
}
'Health check: OK'

# ---- 3. The page itself, with a made-up row of each kind
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$ui=@{}; foreach($n in 'ExplainTitle','ExplainSub','ExplainWhy','ExplainEffect','ExplainUndo'){ $ui[$n]=New-Object Windows.Controls.TextBlock }; $ui.ExplainBody=New-Object Windows.Controls.StackPanel
foreach($n in 'GetBack','Act','Undo'){ $ui[$n]=New-Object Windows.Controls.Button }; $ui.ForNewUsers=New-Object Windows.Controls.CheckBox; $ui.History=New-Object Windows.Controls.ListBox; $ui.Apps=New-Object Windows.Controls.ListBox; $ui.Settings=New-Object Windows.Controls.ListBox
function Test-YumIsElevated { return $true }
$show={ param($Id,$State,$Stuck,$Undoable,$Itself) $script:Itself=$Itself; $tw=@{Id=$Id}; if($Stuck){ $tw.Stuck=$true }
    [void]$ui.Settings.Items.Clear(); [void]$ui.Settings.Items.Add([pscustomobject]@{Kind='Setting';Tweak=$tw;Name='Made up';Why='w';Suggest=$(if($Stuck){'Press Undo'}else{'Your call'});When='Next restart';Scope='Machine';State=$State;Undoable=$Undoable}); $ui.Settings.SelectedIndex=0
    Update-YumBloatExplanation -State @{Ui=$ui;Focus='Settings';Busy=$false} }
function Test-YumServiceStartsItself { param([string]$Service) return [bool]$script:Itself }
& $show 'SvcSpooler' 'Off' $true $true $false
Assert-That ($ui.ExplainEffect.Text -eq 'Press "Undo", then restart the PC.' -and $ui.ExplainSub.Text -match 'set to start only when needed.*advice: Press Undo' -and $ui.Undo.Visibility -eq 'Visible' -and $ui.Undo.IsEnabled -and $ui.Act.Visibility -eq 'Collapsed') 'A service that nothing starts any more: Undo can be pressed, and the page says so.'
& $show 'SvcbthServ' 'On' $false $false $true
Assert-That ($ui.ExplainEffect.Text -eq 'It no longer starts together with Windows. It stays on this PC, and Windows has its own rule for starting it when it''s needed. Takes effect: Next restart.' -and $ui.Act.IsEnabled -and $ui.Undo.Visibility -eq 'Collapsed') 'A service with a start rule can be set, and the page says what happens.'
& $show 'SvcbthServ' 'Off' $false $true $true
Assert-That ($ui.ExplainEffect.Text -eq 'It already starts only when needed. Windows has its own rule for that. Takes effect: Next restart.') 'Already set.'
& $show 'SvcFax' 'On' $false $true $false
Assert-That (-not $ui.Act.IsEnabled) 'Without a start rule the button does nothing.'
& $show 'StartSuggestions' 'On' $false $false $false
Assert-That ($ui.Act.IsEnabled -and $ui.ExplainEffect.Text -match '^Windows stops showing it') 'An ordinary setting is as before.'
'Services: OK'
'WindowsBloatWordsTest passed.'
