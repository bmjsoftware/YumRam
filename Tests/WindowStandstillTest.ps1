#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (open problems 3, 17 and 31): when the window stands still, the log says so while it lasts, and what it was doing. Twice a
# test machine was lost and the log had no word about its last seconds. No window is opened: a real timer of this test's own
# thread stands in, and the watch looks from another thread, as in YUMRAM.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
$script:Log=New-Object Collections.ArrayList; function Write-YumLog { param([string]$Message) [void]$script:Log.Add($Message) }

# 1. The rules, with a made-up meter
$clock=[pscustomobject]@{ElapsedMilliseconds=100000L}; $meter=@{Clock=$clock;Last=100000L;Interval=250}
$script:Yum['UiLagProbe']=$null; Write-YumWindowStandstill; Assert-That ($script:Log.Count -eq 0) 'No meter yet: nothing.'
$script:Yum['UiLagProbe']=$meter; $script:Yum['WindowTickBusy']=$true; $script:Yum['WindowStep']='YumRansomGuardWatch'; $script:Yum['CurrentPage']='Security'
foreach($i in 1..5){ Write-YumWindowStandstill }; Assert-That ($script:Log.Count -eq 0) 'The window answers: no line.'
$clock.ElapsedMilliseconds=8L*3600000; Write-YumWindowStandstill; $meter.Last=$clock.ElapsedMilliseconds; foreach($i in 1..5){ Write-YumWindowStandstill }
Assert-That ($script:Log.Count -eq 0) 'The PC just woke up: no line.'
foreach($i in 1..8){ $clock.ElapsedMilliseconds+=1000; Write-YumWindowStandstill }
Assert-That ($script:Log.Count -eq 1 -and $script:Log[0] -match '^Window: no answer for [678] s\. Busy with its regular turn, step YumRansomGuardWatch, page Security\. This PC: processor .+, free memory [\d.,\s]+ MB\.$') ('While it lasts, once: {0}' -f ($script:Log -join ' | '))
$meter.Last=$clock.ElapsedMilliseconds; Write-YumWindowStandstill; Write-YumWindowStandstill
Assert-That ($script:Log.Count -eq 2 -and $script:Log[1] -match '^Window: answers again after about 8 s\.$') ('When it is over, once: {0}' -f $script:Log[-1])
$script:Log.Clear(); $script:Yum['WindowTickBusy']=$false; $script:Yum['WindowStill']=$null
foreach($n in 1..30){ foreach($i in 1..9){ $clock.ElapsedMilliseconds+=1000; Write-YumWindowStandstill }; $meter.Last=$clock.ElapsedMilliseconds; Write-YumWindowStandstill }
Assert-That ($script:Log.Count -eq 40 -and $script:Log[0] -match 'something else than its regular turn') ('Not more than 20 times per start: {0} lines.' -f $script:Log.Count)

$script:Yum.TelemetryCache['Snapshot']=[pscustomobject]@{CPU=97.4}; Assert-That ((Get-YumPcStateText) -match '^processor 97 %, free memory [\d.,\s]+ MB$') ('How busy the PC is: {0}' -f (Get-YumPcStateText))
$mem=${function:Get-YumMemoryTelemetry}; function Get-YumMemoryTelemetry { throw 'x' }; $script:Yum.TelemetryCache['Snapshot']=$null; Assert-That ((Get-YumPcStateText) -eq 'processor not read yet, free memory not read') 'Not read is said, never a made-up number.'; ${function:Get-YumMemoryTelemetry}=$mem

# 2. Start check
$script:Log.Clear(); $script:Yum['StartCheckTold']=0; $script:Yum['WindowTicks']=88L
foreach($k in 'RansomGuardObject','RansomGuardProblem','RansomGuardStart'){ $script:Yum[$k]=$null }; $script:Yum['RansomGuardTried']=$false; $script:Yum.Config['RansomGuard']=$true
Write-YumStartCheck -Age 29; Assert-That ($script:Log.Count -eq 0) 'Not before 30 seconds.'
$script:Yum['RansomGuardStart']=Get-Date; Write-YumStartCheck -Age 31; Write-YumStartCheck -Age 45
Assert-That ($script:Log.Count -eq 1 -and $script:Log[0] -match '^Start check: 31 s after the start the window''s timer had 88 turns\. Ransomware guard: waits for its 20 seconds\. This PC: ') ('At 30 s: {0}' -f $script:Log[0])
$script:Yum['RansomGuardTried']=$true; Write-YumStartCheck -Age 61; Write-YumStartCheck -Age 90
Assert-That ($script:Log.Count -eq 2 -and $script:Log[1] -match 'Ransomware guard: starting\.') 'At 60 s again, because the guard is not on yet.'
foreach($c in @(@('RansomGuardObject','x','on'),@('RansomGuardProblem','C:\secret','did not start'))){
    $script:Log.Clear(); $script:Yum['StartCheckTold']=0; $script:Yum['RansomGuardObject']=$null; $script:Yum['RansomGuardProblem']=$null; $script:Yum[$c[0]]=$c[1]
    Write-YumStartCheck -Age 30; Write-YumStartCheck -Age 60
    Assert-That ($script:Log[0] -match ('Ransomware guard: '+$c[2]+'\.') -and $script:Log.Count -eq $(if($c[2] -eq 'on'){1}else{2}) -and ($script:Log -join '') -notmatch 'secret') ('{0}: {1}' -f $c[2],($script:Log -join ' | '))
}
$script:Log.Clear(); $script:Yum['StartCheckTold']=0; Write-YumStartCheck -Age 75; Write-YumStartCheck -Age 90; Assert-That ($script:Log.Count -eq 1) 'A slow start: one line, late.'
$script:Log.Clear(); $script:Yum['StartCheckTold']=0; Write-YumStartCheck; Assert-That ($script:Log.Count -le 1) 'It can tell how long this program has been running.'

# 3. For real: this thread stands still, another thread sees it while it lasts
$lines=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)); $script:Yum['WindowStill']=$null; $script:Yum['WindowTickBusy']=$true; $script:Yum['WindowStep']='YumGameWatch'
$pump={ param([int]$Ms) $f=New-Object System.Windows.Threading.DispatcherFrame; $e=New-Object System.Windows.Threading.DispatcherTimer; $e.Interval=[TimeSpan]::FromMilliseconds($Ms); $e.Tag=$f; $e.Add_Tick({ param($s,$a) $s.Stop(); $s.Tag.Continue=$false }); $e.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($f) }
$t=Start-YumUiLagProbe; $rs=[runspacefactory]::CreateRunspace(); $rs.Open(); $ps=[powershell]::Create(); $ps.Runspace=$rs
try{
    & $pump 600
    [void]$ps.AddScript({ param($Root,$Y,$Lines) foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Guard.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; $script:Lines=$Lines
        function Write-YumLog { param([string]$Message) [void]$script:Lines.Add(('{0}|{1}' -f [bool]$script:Yum['TestStill'],$Message)) }
        $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt 5){ Write-YumWindowStandstill -LateMs 800 -Rounds 3; Start-Sleep -Milliseconds 100 } }).AddArgument($repoRoot).AddArgument($script:Yum).AddArgument($lines)
    $h=$ps.BeginInvoke(); & $pump 700
    $script:Yum['TestStill']=$true; [Threading.Thread]::Sleep(2500); $script:Yum['TestStill']=$false
    $until=[Diagnostics.Stopwatch]::StartNew(); while(-not $h.IsCompleted -and $until.Elapsed.TotalSeconds -lt 60){ & $pump 100 }
    Assert-That $h.IsCompleted 'The watch does not wait for the window.'; [void]$ps.EndInvoke($h)
    Assert-That ($ps.Streams.Error.Count -eq 0) ('No errors: {0}' -f ($ps.Streams.Error -join '; '))
}finally{ $t.Stop(); $ps.Dispose(); $rs.Dispose(); $script:Yum['UiLagProbe']=$null }
$no=@($lines | Where-Object { $_ -match 'Window: no answer' }); $again=@($lines | Where-Object { $_ -match 'answers again' })
Assert-That ($no.Count -ge 1 -and $no[0] -match '^True\|.*step YumGameWatch' -and $again.Count -eq $no.Count) ('Seen from the other thread while this one stood still: {0}' -f ($lines -join ' / '))

# 4. It is connected, before the watch that acts
$ct=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Controller.ps1'))
Assert-That ($ct -match 'try\{ Write-YumStartCheck; Write-YumWindowStandstill \}catch\{\}[^\r\n]*\r?\n\s+try\{ Invoke-YumWindowWatch \}') 'The controller worker looks every second.'
Write-Output ('WindowStandstillTest passed: {0}' -f ($no[0] -replace '^True\|',''))
