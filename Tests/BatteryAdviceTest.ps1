#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (TODO 68, "do it ourselves"): the Health check's battery line says what YUMRAM sees and never sends people to
# another program (it named MyASUS, Lenovo Vantage and Dell Power Manager for a charge limit). The real "Battery" check
# from Get-YumHealthReport runs with stand-in battery readings - powercfg is never called.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# The "Battery" step exactly as Get-YumHealthReport runs it.
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'Core\HealthCheck.ps1'),[ref]$null,[ref]$null)
$cmd=$ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.CommandElements.Count -ge 3 -and $n.CommandElements[1].Extent.Text -eq "'Battery'" },$true) | Select-Object -First 1
Assert-That ($null -ne $cmd) 'The battery check is found in the health report.'
$check=$cmd.CommandElements[2].ScriptBlock.GetScriptBlock()

$script:FakeBattery=$null
function Get-YumBatteryHealth { $script:FakeBattery }
function New-YumFakeBattery([int]$Percent,[bool]$Unstable){ [pscustomobject]@{Percent=$Percent;NowPercent=$Percent;MinPercent=$(if($Unstable){20}else{$null});MaxPercent=$(if($Unstable){70}else{$null});Unstable=$Unstable;Samples=12;DesignWh=90.0;FullWh=[math]::Round(0.9*$Percent,1);Cycles=300;Name='Stand-in'} }

# Other programs, makers' apps and "get / download / install" advice must never appear in the battery line.
$outbound='(?i)MyASUS|ASUS|Lenovo|Vantage|Dell|Power Manager|Armoury|Command Center|\bHP\b|Acer|\bMSI\b|Samsung|Surface|Razer|\bapp\b|\bapps\b|program|download|install|website|https?://|www\.|such as'
$cases=@(@(40,$false,'Battery is badly worn','Bad'),@(40,$true,'Battery is badly worn','Bad'),@(70,$false,'Battery is wearing','Warning'),@(70,$true,'Battery is wearing','Warning'),@(92,$true,'Battery gauge needs calibrating','Warning'),@(95,$false,'Battery is in good shape','Good'))
foreach($c in $cases){
    $script:FakeBattery=New-YumFakeBattery $c[0] $c[1]
    $items=@(& $check)
    Assert-That ($items.Count -eq 1 -and [string]$items[0].Name -eq $c[2] -and [string]$items[0].State -eq $c[3]) ('{0}% (unstable {1}): "{2}" ({3}).' -f $c[0],$c[1],$c[2],$c[3])
    $all=([string]$items[0].Name)+' '+([string]$items[0].Text)+' '+([string]$items[0].Advice)+' '+([string]$items[0].ActionText)
    Assert-That ($all -notmatch $outbound) ('{0}% (unstable {1}): no other program or maker''s app is named: {2}' -f $c[0],$c[1],$all)
    Assert-That ([string]$items[0].Page -eq '') 'The battery line opens no page or website.'
}

# The words people read, exactly (QA claim-checks them).
$script:FakeBattery=New-YumFakeBattery 70 $false
$w=@(& $check)[0]
Assert-That ([string]$w.Advice -eq 'Normal ageing: it holds less than when it was new, so it runs out a little sooner.') ('Worn battery advice: {0}' -f $w.Advice)
Assert-That ([string]$w.Text -like 'Holds about 70% of its charge when new (63 of 90 Wh, typical of the last 6 months)*300 charge cycles') ('What YUMRAM sees: {0}' -f $w.Text)
$script:FakeBattery=New-YumFakeBattery 92 $true
$g=@(& $check)[0]
Assert-That ([string]$g.Advice -eq 'Its charge gauge is unreliable (readings jump week to week): calibrate it - charge it full, use it on battery down to about 5%, then charge it full again in one go. The reading is right again after that.') ('Calibration advice: {0}' -f $g.Advice)
Assert-That ([string]$g.Text -match 'readings jump between 20% and 70% \(today 92%\)') 'An unstable gauge shows its readings.'

# No battery (a desktop): no line.
$script:FakeBattery=$null
Assert-That (@(& $check).Count -eq 0) 'No battery: no battery line.'
Assert-That (@(Get-YumBatteryHealthItem -Battery $null).Count -eq 0 -and [string](@(Get-YumBatteryHealthItem -Battery (New-YumFakeBattery 70 $false))[0].Name) -eq 'Battery is wearing') 'Get-YumBatteryHealthItem builds the same line on its own.'

# Nowhere in the health check file.
$hc=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1'))
Assert-That ($hc -notmatch '(?i)MyASUS|Lenovo Vantage|Dell Power Manager|battery-care (charge )?limit') 'HealthCheck.ps1 names no maker''s battery app.'
'BatteryAdviceTest passed'
