#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-100): "Report a problem" shows the report first. GitHub's page, whose address holds the details, opens only after a
# click, with the text as the person left it. The window is built but not shown; no browser is started.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
foreach($f in 'UI\Common.ps1','UI\MainWindow.ps1','UI\Dialogs.ps1'){ $p=Join-Path $repo $f; if([IO.File]::Exists($p)){ . $p } }
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
if($null -eq [Windows.Application]::Current){ [void](New-Object Windows.Application) }
[xml]$theme=Read-YumXamlText -Path (Join-Path $repo 'UI\Xaml\Theme.xaml')
$res=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $theme)); [Windows.Application]::Current.Resources.MergedDictionaries.Add($res)
$d=[pscustomobject]@{Version='9.9.9';Admin='Never';Pc="Windows 11`nMy CPU";Log="line one`nline two`nline three"}

# 1. The window shows everything that would go, and says when it goes.
$c=New-YumReportCheckWindow -Details $d
Assert-That ($c.Pc.Text -eq "Windows 11`r`nMy CPU" -and $c.Log.Text -match 'line one' -and $c.Log.Text -match 'line three' -and $c.Window.FindName('About').Text -match '9\.9\.9' -and $c.Window.FindName('About').Text -match 'Never') 'Everything in the report is shown.'
Assert-That (-not $c.Pc.IsReadOnly -and -not $c.Log.IsReadOnly) 'It can be changed.'
$x=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\ReportCheck.xaml'))
Assert-That ($x -match 'GitHub receives the text below as soon as its page opens' -and $x -match 'only after you press Create') 'It says when GitHub gets it and when it is public.'
Assert-That (-not $c.Go -and -not $c.Window.FindName('Open').IsDefault -and $c.Window.FindName('Cancel').IsCancel) 'Nothing goes by itself: Enter does not send, Esc closes.'
$c.Log.Text="line one"; $c.Window.FindName('Open').RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
$r=Get-YumReportCheckResult -Context $c -Details $d
Assert-That ($c.Go -and $r.Log -eq 'line one' -and $r.Pc -eq "Windows 11`nMy CPU" -and $r.Version -eq '9.9.9') 'The button takes the text as it is now.'
$script:Yum['ReportCheckOpen']=New-Object psobject; Assert-That ($null -eq (Show-YumReportCheck -Details $d)) 'A second click while it is open: no second window.'; $script:Yum['ReportCheckOpen']=$null

# 2. The whole way, with a made-up answer from the window.
$script:Opened=@(); $script:Copied=@(); $script:Answer=$null
function Get-YumReportDetails { param([int]$LogLines=30) $d }
function Start-Process { param($FilePath,$ArgumentList) $script:Opened+=[string]$FilePath }
function Set-Clipboard { param($Value) $script:Copied+=[string]$Value }
function Show-YumToast { param($Text,$Kind,$Seconds) }
function Show-YumReportCheck { param($Details) $script:Answer }
Assert-That (-not (Open-YumReportProblem) -and -not $script:Opened.Count -and -not $script:Copied.Count) 'Closed: no page is opened and nothing is copied.'
$script:Answer=$r; Assert-That ([bool](Open-YumReportProblem)) 'Confirmed: it opens.'
Assert-That ($script:Opened.Count -eq 1 -and $script:Opened[0] -match 'log=line%20one(&|$)' -and $script:Opened[0] -notmatch 'two|three') ('Only what was left in: {0}' -f $script:Opened[0])
Assert-That ($script:Copied.Count -eq 1 -and $script:Copied[0] -match 'line one' -and $script:Copied[0] -notmatch 'line two') 'The copy is the same text.'
function Show-YumReportCheck { param($Details) throw 'no window' }
$script:Opened=@(); [void](Open-YumReportProblem)
Assert-That ($script:Opened.Count -eq 1 -and $script:Opened[0] -match '/issues/new/choose$') 'The window cannot be shown: the empty form, without any details.'

# 3. The texts no longer say that nothing is sent before Create.
foreach($f in 'Core\Report.ps1','UI\Tray.ps1','UI\Xaml\About.xaml'){ $t=[IO.File]::ReadAllText((Join-Path $repo $f)); Assert-That ($t -notmatch '(?i)nothing is (sent|posted) until you press Create') ('{0}: no such claim.' -f $f) }
'ReportCheckTest passed: shown first, sent only after the click, as the person left it.'
