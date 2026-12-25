#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 187): removing a Store app says that Windows deletes what is saved inside, and Enter alone doesn't remove it.
# The window is built here, not shown.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$store=[pscustomobject]@{Kind='Store';Name='Example Notes';Advice='Your call';Why='x'}; $program=[pscustomobject]@{Kind='Program';Name='Example Tool';Advice='Your call';Why='x'}
$deletes='Windows deletes everything that is saved inside this app together with it, such as notes, projects or game progress that isn''t saved online. You can install the app again if the Microsoft Store still offers it, but without what was saved in it.'

$q=Get-YumUninstallQuestion -Program $store; $w=New-YumConfirmOptionWindow @q
$ok=$w.FindName('Ok'); $no=$w.FindName('Cancel')
Assert-That ($w.Title -ceq 'Remove the Store app "Example Notes"?' -and $w.FindName('Heading').Text -ceq $w.Title) ('The title is the question: {0}' -f $w.Title)
Assert-That ($w.FindName('Message').Text -ceq $deletes) 'It says that what is saved inside is deleted.'
Assert-That ($no.IsDefault -and $no.IsCancel -and -not $ok.IsDefault -and [string]$no.Content -ceq 'Cancel' -and [string]$ok.Content -ceq 'Remove') 'Enter and Esc mean Cancel.'
Assert-That ([object]::ReferenceEquals($ok.Style,$no.Style)) '"Remove" is not the coloured button.'
Assert-That ([Windows.Automation.AutomationProperties]::GetHelpText($no) -ceq $deletes) 'A screen reader says the warning with "Cancel".'
Assert-That ($w.FindName('OptionNote').Text -notmatch 'listed for you to decide' -and $w.FindName('OptionBox').Visibility -eq 'Visible') 'The tick box doesn''t promise that saved things are listed.'
$w.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.FrameworkElement]::LoadedEvent)))
Assert-That ([object]::ReferenceEquals([Windows.Input.FocusManager]::GetFocusedElement($w),$no)) 'The keyboard starts on Cancel once the window is there.'
$store.Advice='Careful'; $store.Why='Part of Windows.'; Assert-That ((Get-YumUninstallQuestion -Program $store).Message -ceq ($deletes+"`n`nCareful: Part of Windows.")) 'A careful app keeps its warning.'

$q=Get-YumUninstallQuestion -Program $program; $w=New-YumConfirmOptionWindow @q
Assert-That ($w.Title -ceq 'YUMRAM - Uninstall' -and $w.FindName('Ok').IsDefault -and $w.FindName('Message').Text -match '^Its own uninstaller opens now' -and $w.FindName('OptionNote').Text -match 'listed for you to decide\.$') 'A desktop program is asked about as before.'
foreach($f in 'Core\Uninstaller.ps1','UI\UninstallerPage.ps1','UI\Xaml\MainWindow.xaml'){ $t=[IO.File]::ReadAllText((Join-Path $repoRoot $f)); foreach($bad in 'get it back from the Microsoft Store','from the Store','so nothing is lost for good'){ Assert-That (-not $t.Contains($bad)) ('{0} still says "{1}".' -f $f,$bad) } }
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Uninstaller.ps1')).Contains('A Microsoft Store app. Removing it works like "Uninstall" in Settings > Apps: what is saved inside it is deleted too.')) 'The app''s text on the page says it, too.'
# 5.29.3 (line 187): a Store app YUMRAM has no description for gets no promise that it can be got back.
$plain=Get-YumProgramDescription -Program ([pscustomobject]@{Name='Zq Unknown Thing 7781';Publisher='Zq Works';Kind='Store'})
Assert-That ($plain -eq 'A Microsoft Store app from Zq Works.') ('A Store app without a description: {0}' -f $plain)
$bare=Get-YumProgramDescription -Program ([pscustomobject]@{Name='Zq Unknown Thing 7781';Publisher='';Kind='Store'})
Assert-That ($bare -eq 'A Microsoft Store app.') ('A Store app without a publisher: {0}' -f $bare)
Write-Host 'StoreAppQuestionTest passed.'
