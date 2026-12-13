#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (CEO: "fix what is visibly slow, or close with numbers"): the window-responsiveness probe (Core\Diagnostics.ps1)
# notices when the window's thread is busy and writes one plain line to YUMRAM.log. Here a test dispatcher is held for
# 700 ms (what a slow timer or click does) and the probe must report it; an idle stretch must report nothing.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$script:Yum=@{CurrentPage='Security';Config=@{Logging=$false}}
$script:logged=New-Object Collections.ArrayList
function Write-YumLog([string]$Message){ [void]$script:logged.Add($Message) }
$src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Diagnostics.ps1'))
foreach($fn in 'Start-YumUiLagProbe','Write-YumUiLagSummary'){
    $m=[regex]::Match($src,'(?ms)^function '+$fn+' \{.*?^\}')
    Assert-That $m.Success "Diagnostics.ps1 defines $fn."
    . ([scriptblock]::Create($m.Value))
}
function Invoke-TestPump([int]$Ms){
    # Runs this thread's dispatcher for $Ms milliseconds (the probe's timer ticks in it).
    $frame=New-Object System.Windows.Threading.DispatcherFrame
    $stop=New-Object System.Windows.Threading.DispatcherTimer
    $stop.Interval=[TimeSpan]::FromMilliseconds($Ms)
    $stop.Add_Tick({ $stop.Stop(); $frame.Continue=$false }.GetNewClosure())
    $stop.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$timer=Start-YumUiLagProbe -IntervalMs 100 -ReportSeconds 3600
try{
    Invoke-TestPump 800
    $idle=Write-YumUiLagSummary -Probe $script:Yum['UiLagProbe']
    Assert-That ($idle.Checks -ge 4) ("The probe ticks while the window is idle ({0} checks in 0.8 s)." -f $idle.Checks)
    Assert-That ($idle.Over250 -eq 0 -and $script:logged.Count -eq 0) ("An idle window logs nothing (worst {0} ms)." -f $idle.WorstMs)

    # The window's thread is busy for 700 ms (a slow page timer), then free again.
    [void][System.Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke([Action]{ Start-Sleep -Milliseconds 700 },[System.Windows.Threading.DispatcherPriority]::Normal)
    Invoke-TestPump 600
    $busy=Write-YumUiLagSummary -Probe $script:Yum['UiLagProbe']
    Assert-That ($busy.Over250 -ge 1 -and $busy.WorstMs -ge 450 -and $busy.WorstPage -eq 'Security') ("A busy window is noticed: worst {0} ms on '{1}', {2} times over 250 ms." -f $busy.WorstMs,$busy.WorstPage,$busy.Over250)
    Assert-That ($script:logged.Count -eq 1 -and [string]$script:logged[0] -match '^Window responsiveness \(last \d+ min\): late \d+ times over 250 ms \(\d+ over 1 s\), worst \d+ ms on the Security page\.$') ("One plain log line: {0}" -f ($script:logged -join ' | '))
    Assert-That ($script:Yum['UiLagProbe'].Over250 -eq 0 -and $script:Yum['UiLagProbe'].Worst -eq 0) 'The counters start again after each summary.'
} finally { $timer.Stop() }

$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
Assert-That ($mw -match "\`$script:Yum\['UiLagTimer'\]=Start-YumUiLagProbe") 'The main window starts the probe.'
Assert-That ($src -notmatch '(?s)function Start-YumUiLagProbe \{.*?GetNewClosure\(\).*?^\}') 'The probe tick reads $script:Yum (no GetNewClosure, which would hide it).'
Write-Host 'UiLagProbeTest passed.'
