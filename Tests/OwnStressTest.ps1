#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.7 (user: "whole point of the program is to do it itself like OCCT ... not rely on other programs"):
#  1. YUMRAM's own graphics card test (Direct3D 11, part of Windows) runs on every graphics chip, and a wrong answer or
#     a wrong graphics memory read-back is caught and counted (test-only fault switches).
#  2. The stability test offers 2 minutes, 15 minutes and 1 hour; the longer ones also run RAM patterns for minutes.
#  3. The Health page asks for the length with one click, shows the time left and has a Stop button.
#  4. OCCT is not found, offered, installed or shown anywhere a user can see.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
foreach($m in 'Core\LiveReadings.ps1','Core\Benchmark.ps1'){ . (Join-Path $repoRoot $m) }
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
try{ (Get-Process -Id $PID).PriorityClass='BelowNormal' }catch{}

# 1. Graphics card test (a PC or test runner without a Direct3D 11 chip reports it, and the rest still runs).
Initialize-YumGpuStressType
$g=[YumGpuStress]::Start(3,10)
$sw=[Diagnostics.Stopwatch]::StartNew(); while(-not $g.AllDone -and $sw.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 200 }
Assert-That $g.AllDone 'The graphics card test ends by itself.'
$chips=@($g.Gpus | Where-Object { [int64]$_.Rounds -gt 0 })
if($chips.Count){
    foreach($c in $chips){ Assert-That ([int64]$c.Errors -eq 0 -and [int64]$c.VramErrors -eq 0 -and [int64]$c.VramPasses -gt 0 -and [int64]$c.TestedMB -ge 64) ('{0}: clean run has no errors and tests graphics memory ({1} rounds, {2} MB x {3}).' -f $c.Name,$c.Rounds,$c.TestedMB,$c.VramPasses) }
    [YumGpuStress]::TestFaultEvery=2; [YumGpuStress]::TestVramFault=$true
    try{
        $f=[YumGpuStress]::Start(3,10)
        $sw=[Diagnostics.Stopwatch]::StartNew(); while(-not $f.AllDone -and $sw.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 200 }
        foreach($c in @($f.Gpus | Where-Object { [int64]$_.Rounds -gt 0 })){ Assert-That ([int64]$c.Errors -gt 0 -and [int64]$c.VramErrors -gt 0) ('{0}: wrong answers and wrong graphics memory are caught.' -f $c.Name) }
    } finally { [YumGpuStress]::TestFaultEvery=0; [YumGpuStress]::TestVramFault=$false }
    $gpuNote='{0} graphics chip(s) tested' -f $chips.Count
} else {
    Assert-That ([string]$g.Problem -or @($g.Gpus | Where-Object { [string]$_.Problem }).Count) 'No testable graphics chip is reported, not hidden.'
    $gpuNote='no Direct3D 11 graphics chip here: ' + [string]$g.Problem
}
$cancel=[YumGpuStress]::Start(600,10); Start-Sleep -Milliseconds 500; $cancel.Cancel=$true
$sw=[Diagnostics.Stopwatch]::StartNew(); while(-not $cancel.AllDone -and $sw.Elapsed.TotalSeconds -lt 30){ Start-Sleep -Milliseconds 100 }
Assert-That $cancel.AllDone ('Stop ends the graphics card test within seconds ({0:N1} s).' -f $sw.Elapsed.TotalSeconds)

# The whole test, short: the graphics card result is part of it.
$st=Invoke-YumStabilityTest -CpuSeconds 3 -RamPasses 1
Assert-That ($st.CpuErrors -eq 0 -and $st.RamErrors -eq 0 -and $st.GpuErrors -eq 0) 'A short stability test on a healthy PC finds no errors.'
if($chips.Count){ Assert-That ($st.GpuTested -and @($st.Items | Where-Object { [string]$_.Name -like 'Graphics card stable:*' }).Count -ge 1) 'The result has a line per graphics chip.' }
else{ Assert-That (@($st.Items | Where-Object { [string]$_.Name -like 'Graphics card*not tested*' }).Count -ge 1) 'A PC without a testable chip says the graphics card was not tested.' }
$noGpu=Invoke-YumStabilityTest -CpuSeconds 2 -RamPasses 1 -GpuSeconds 0
Assert-That (-not $noGpu.GpuTested -and -not @($noGpu.Items | Where-Object { [string]$_.Name -like 'Graphics card*' }).Count) '-GpuSeconds 0 leaves the graphics card out.'

# QA #44: a graphics chip that stops working part-way (driver reset) fails the test - never "stable".
if($chips.Count){
    [YumGpuStress]::TestFailAfter=3
    try{ $cr=Invoke-YumStabilityTest -CpuSeconds 3 -RamPasses 1 }finally{ [YumGpuStress]::TestFailAfter=0 }
    $fr=@($cr.Items | Where-Object { [string]$_.Name -like 'Graphics card FAILED:*' })
    Assert-That (-not $cr.Ok -and [int]$cr.GpuFailed -ge 1 -and $fr.Count -ge 1 -and $fr[0].State -eq 'Bad' -and [string]$fr[0].Text -match 'stopped responding' -and @($cr.Items)[0].State -eq 'Bad') ('A driver reset during the test is a failure: ok={0} failed={1} first="{2}"' -f $cr.Ok,$cr.GpuFailed,@($cr.Items)[0].Name)
    Assert-That (-not @($cr.Items | Where-Object { [string]$_.Name -like 'Graphics card stable:*' }).Count) 'No failed chip is called stable.'
}
# QA #44: stopped early - real run time, "RAM not tested (stopped)", graphics "no errors so far", not "stable".
$stopP=[hashtable]::Synchronized(@{Done=0;Total=0;Step='';Cancel=$true})
$sw=[Diagnostics.Stopwatch]::StartNew(); $sx=Invoke-YumStabilityTest -Progress $stopP -Minutes 60; $sw.Stop()
Assert-That ($sw.Elapsed.TotalSeconds -lt 60) ('Stop ends the 1-hour test at once ({0:N0} s).' -f $sw.Elapsed.TotalSeconds)
$first=@($sx.Items)[0]
Assert-That ([string]$first.Name -match 'stopped' -and [string]$first.Text -match 'RAM not tested \(stopped\)' -and [string]$first.Text -notmatch '48 min|2,880|0 MB of RAM') ('A stopped test says what really ran: {0}' -f $first.Text)
Assert-That (-not @($sx.Items | Where-Object { [string]$_.Name -like 'Graphics card stable:*' }).Count) 'A stopped test does not call the graphics card stable.'
# QA #44 nit: Stop during the RAM part - the graphics card already ran its full time, so it stays "stable".
if($chips.Count){
    $ramP=[hashtable]::Synchronized(@{Done=0;Total=0;Step='';Cancel=$false})
    $ps=[powershell]::Create().AddScript({ param($p) Start-Sleep -Seconds 6; $p['Cancel']=$true }).AddArgument($ramP); $h=$ps.BeginInvoke()
    try{ $rx=Invoke-YumStabilityTest -Progress $ramP -CpuSeconds 3 -RamPasses 1 -RamSeconds 60 }finally{ $ps.Dispose() }
    Assert-That (@($rx.Items)[0].Name -match 'stopped' -and @($rx.Items | Where-Object { [string]$_.Name -like 'Graphics card stable:*' }).Count -ge 1 -and -not @($rx.Items | Where-Object { [string]$_.Name -like '*no errors so far*' }).Count) ('Stop in the RAM part keeps the finished graphics test "stable": {0}' -f ((@($rx.Items) | ForEach-Object { $_.Name }) -join ' | '))
}
# QA #44: running the test again replaces its graphics lines (the speed test's "Graphics link" line stays).
$hpKeep=[regex]::Match([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1')),"\[string\]\`$_\.Name -notmatch '(\^\(Stability test[^']+)'").Groups[1].Value
Assert-That ($hpKeep -and 'Graphics card stable: X' -match $hpKeep -and 'Graphics card FAILED: X' -match $hpKeep -and 'Graphics card: X - not tested' -match $hpKeep -and 'Graphics card FOUND ERRORS: X' -match $hpKeep -and 'Graphics card did not finish in time: X' -match $hpKeep -and 'Graphics link: PCIe 4.0 x16' -notmatch $hpKeep) ('Re-runs replace the graphics lines, keep the graphics link line ({0}).' -f $hpKeep)

# 2. Lengths; the RAM part can run for a set time.
$p2=Get-YumStabilityPlan -Minutes 2; $p15=Get-YumStabilityPlan -Minutes 15; $p60=Get-YumStabilityPlan -Minutes 60
Assert-That ($p2.CpuSeconds+40 -le 120 -and ($p15.CpuSeconds+$p15.RamSeconds) -eq 900 -and ($p60.CpuSeconds+$p60.RamSeconds) -eq 3600) 'The three lengths add up to about 2 minutes, 15 minutes and 1 hour.'
$ram=New-Object YumStress+Run; $sw=[Diagnostics.Stopwatch]::StartNew()
[YumStress]::StartRam($ram,64,1,4)
while(-not $ram.RamDone -and $sw.Elapsed.TotalSeconds -lt 60){ Start-Sleep -Milliseconds 100 }
Assert-That ($ram.RamDone -and $sw.Elapsed.TotalSeconds -ge 3.5 -and [int64]$ram.RamPasses -gt 1 -and [int64]$ram.RamErrors -eq 0) ('The timed RAM test keeps going until its time is up ({0:N1} s, {1} passes).' -f $sw.Elapsed.TotalSeconds,$ram.RamPasses)

# 3. Health page: one-click length choice, time left, Stop.
$hp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1'))
$dx=[regex]::Match($hp,"(?s)function Show-YumStabilityChoice \{.*?\`$xaml=@'\r?\n(.*?)\r?\n'@").Groups[1].Value
Assert-That ($dx.Length -gt 0) 'The length choice dialog XAML is found.'
Initialize-YumTheme   # the app's shared styles, as when YUMRAM runs
$w=[Windows.Markup.XamlReader]::Parse($dx)
foreach($n in 'Q2','Q15','Q60','Cancel'){ Assert-That ($null -ne $w.FindName($n)) ("The length dialog has {0}." -f $n) }
Assert-That ($w.FindName('Cancel').IsCancel -and [string]$w.FindName('Q2').Style -ne '') 'Esc cancels; 2 minutes is the highlighted choice.'
Assert-That ($hp -match 'Invoke-YumStabilityTest -Progress \$P -Minutes \$M' -and $hp -match "Content='  Stop stability test'" -and $hp -match "\`$p\.Cancel=\`$true" -and $hp -match 'left' ) 'The test gets the chosen length, shows the time left and can be stopped.'

# 4. No OCCT anywhere a user sees it (code comments may still compare).
$seen=foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'UI') -Recurse -Include *.ps1,*.xaml -File)){
    $i=0; foreach($line in [IO.File]::ReadAllLines($f.FullName)){ $i++; $code=($line -replace '^\s*#.*$','' -replace '<!--.*?-->',''); if($line -match '^\s*(#|<!--|-|Compared with)' ){ continue }; if($code -match '(?i)occt|ocbase'){ '{0}:{1}' -f $f.Name,$i } }
}
Assert-That (-not @($seen).Count) ('OCCT is not offered or shown: ' + (@($seen) -join ', '))
Assert-That ($hp -notmatch "\`$pg -like 'winget:\*'") 'The Health page has no install-another-program button.'
"OwnStressTest passed ($gpuNote)."
