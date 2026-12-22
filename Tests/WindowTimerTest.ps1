#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-021): the window's regular timer must not stop for good without anyone noticing.
#  - An error in one step is logged and the other steps still run; it never gets out of the turn (that is what stops a
#    timer for good: shown here with a plain timer).
#  - A timer that has stopped is noticed from another thread, started again, and each time there is a line in the log.
#  - Not a stopped timer: a turn that waits for an answer, and a PC that just woke up.
# A real message loop with real timers, no window.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function Wait-Loop([int]$Ms){
    $f=New-Object System.Windows.Threading.DispatcherFrame; $e=New-Object System.Windows.Threading.DispatcherTimer; $e.Interval=[TimeSpan]::FromMilliseconds($Ms); $e.Tag=$f
    $e.Add_Tick({ param($s,$a) $s.Stop(); $s.Tag.Continue=$false }); $e.Start()
    try{ [System.Windows.Threading.Dispatcher]::PushFrame($f) }finally{ $e.Stop() }
}
$script:Log=New-Object System.Collections.Generic.List[string]
Set-Item function:script:Write-YumLog -Value { param([string]$Message) $script:Log.Add($Message) }
Set-Item function:script:Write-YumLogException -Value { param([string]$Context,$Exception) $script:Log.Add(('{0}: {1}' -f $Context,$Exception.Message)) }

# 1. Every step of a turn has its own catch: with ALL steps failing, all are still asked, and nothing gets out.
$body=(Get-Command Invoke-YumWindowTick).ScriptBlock.ToString()
$steps=@([regex]::Matches($body,'(?m)^\s+\$y\[''WindowStep''\]=''\w+''; try\{ (?:if\([^{}]*\)\{ )?(?:\[void\]\()?((?:Update|Invoke|Start)-Yum\w+)\)?(?: \})? \}catch\{ Write-YumWindowStepError \$_ \}') | ForEach-Object { $_.Groups[1].Value })
Assert-That ($steps.Count -ge 30 -and $steps -contains 'Invoke-YumRansomGuardWatch' -and $steps -contains 'Invoke-YumGuardNotify') ('The steps were found ({0}).' -f $steps.Count)
Assert-That (@([regex]::Matches($body,'\b(?:Update|Invoke|Start)-Yum\w+')).Count -eq $steps.Count) 'No step stands outside a catch.'
$named=@([regex]::Matches($body,'\$y\[''WindowStep''\]=''(\w+)''; try\{') | ForEach-Object { $_.Groups[1].Value })
Assert-That (($named -join ',') -eq (@($steps | ForEach-Object { $_ -replace '^\w+-','' }) -join ',')) 'Every step leaves its own name for the log.'
$script:Asked=New-Object System.Collections.Generic.List[string]
foreach($s in $steps){ Set-Item ("function:script:$s") -Value ([scriptblock]::Create("`$script:Asked.Add('$s'); throw 'broken $s'")) }
$script:Yum['ShowSignal']=$null; $script:Yum.MonitoringActive=$true
$script:Yum.Window=[pscustomobject]@{IsVisible=$true}
$fake=[pscustomobject]@{Interval=[TimeSpan]::FromSeconds(1)}
$out=$null; try{ Invoke-YumWindowTick -Timer $fake }catch{ $out=$_ }
Assert-That ($null -eq $out) ('No error gets out of a turn: {0}' -f $out)
Assert-That ($script:Asked.Count -eq $steps.Count) ('Every step was asked although each one before it failed ({0} of {1}).' -f $script:Asked.Count,$steps.Count)
Assert-That (@($script:Log | Where-Object { $_ -match 'broken Invoke-YumRansomGuardWatch' }).Count -eq 1) 'What failed is in the log.'
$n=$script:Log.Count; Invoke-YumWindowTick -Timer $fake
Assert-That ($script:Log.Count -eq $n) 'The same error is not logged every second.'
Assert-That (-not [bool]$script:Yum['WindowTickBusy'] -and ([datetime]::UtcNow-[datetime]$script:Yum['WindowTickUtc']).TotalSeconds -lt 5 -and [long]$script:Yum['WindowTicks'] -eq 2) 'The turn is noted as finished.'

# 2. The timer line of the window: wired to that function, with the catch around it.
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
Assert-That ($mw -match '\$timer\.Add_Tick\(\{param\(\$tm,\$te\) try\{ Invoke-YumWindowTick -Timer \$tm \}catch\{ Write-YumWindowStepError \$_ \} \}\)') 'The window''s timer runs that function.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Controller.ps1')) -match 'Invoke-YumWindowWatch') 'The controller worker watches it.'

# 3. A plain timer whose turn fails once really stops for good, and says it is enabled (this is what must be noticed).
$script:Turns=0; $script:FailAt=2
$t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(40)
$t.Add_Tick({ $script:Turns++; $script:Yum['WindowTicks']=[long]$script:Turns; $script:Yum['WindowTickUtc']=[datetime]::UtcNow; if($script:Turns -eq $script:FailAt){ throw 'one bad turn' } })
$script:Yum['WindowTicks']=0; $script:Yum['WindowTickUtc']=[datetime]::UtcNow; $script:Yum['WindowTickBusy']=$false; $script:Yum['WindowWatch']=$null
$script:Yum.UiTimer=$t; $t.Start()
try{ Wait-Loop 500 }catch{}
$stopped=$script:Turns; try{ Wait-Loop 500 }catch{}
Assert-That ($stopped -eq 2 -and $script:Turns -eq 2 -and $t.IsEnabled) ('A bad turn stops a timer for good ({0} turns, enabled {1}).' -f $script:Turns,$t.IsEnabled)

# 4. Noticed and started again from ANOTHER thread, as in the app, with a line each time.
$script:Yum['WindowTickUtc']=[datetime]::UtcNow.AddMinutes(-5)
$shared=[hashtable]::Synchronized(@{Lines=New-Object System.Collections.ArrayList})
$rs=[runspacefactory]::CreateRunspace(); $rs.ApartmentState='MTA'; $rs.Open()
$ps=[powershell]::Create(); $ps.Runspace=$rs
[void]$ps.AddScript({ param($Root,$Y,$Sh)
    foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Guard.ps1'){ . (Join-Path $Root $m) }
    $script:Yum=$Y; $script:Sh=$Sh
    function Write-YumLog { param([string]$Message) [void]$script:Sh.Lines.Add($Message) }
    foreach($i in 1..3){ Invoke-YumWindowWatch -StillSeconds 60 -Rounds 3 }
    [Threading.Thread]::Sleep(700)
    Invoke-YumWindowWatch -StillSeconds 60 -Rounds 3
}).AddArgument($repoRoot).AddArgument($script:Yum).AddArgument($shared)
try{
    $h=$ps.BeginInvoke(); $until=[Diagnostics.Stopwatch]::StartNew()
    while(-not $h.IsCompleted -and $until.Elapsed.TotalSeconds -lt 60){ Wait-Loop 100 }
    Assert-That $h.IsCompleted 'The watch does not wait for the window.'
    [void]$ps.EndInvoke($h); Assert-That ($ps.Streams.Error.Count -eq 0) ('No errors in the watch: {0}' -f ($ps.Streams.Error -join '; '))
} finally { $ps.Dispose(); $rs.Dispose() }
Assert-That ($script:Turns -gt 4) ('The timer has its turns again ({0}).' -f $script:Turns)
Assert-That (@($shared.Lines | Where-Object { $_ -match 'Window timer: STOPPED' }).Count -eq 1) ('The stop is in the log: {0}' -f ($shared.Lines -join ' | '))
Assert-That (@($shared.Lines | Where-Object { $_ -match 'running again after the restart' }).Count -eq 1) ('And that it runs again: {0}' -f ($shared.Lines -join ' | '))
$t.Stop()

# 5. When it must not act, and when it gives up.
$script:Started=0
$stand=New-Object psobject; $stand | Add-Member ScriptMethod Stop { } ; $stand | Add-Member ScriptMethod Start { $script:Started++ }
$script:Yum.UiTimer=$stand; $script:Yum['WindowWatch']=$null; $script:Log.Clear()
$script:Yum['WindowTickUtc']=[datetime]::UtcNow.AddHours(-8); $script:Yum['WindowTickBusy']=$false
foreach($i in 1..5){ Invoke-YumWindowWatch -Rounds 20 }
Assert-That ($script:Started -eq 0) 'The PC just woke up: not at once.'
$script:Yum['WindowTickBusy']=$true; foreach($i in 1..60){ Invoke-YumWindowWatch -Rounds 20 }
Assert-That ($script:Started -eq 0) 'A question is waiting for an answer: left alone.'
$script:Yum['WindowTickBusy']=$false; foreach($i in 1..200){ Invoke-YumWindowWatch -Rounds 20 }
Assert-That ($script:Started -eq 5 -and @($script:Log | Where-Object { $_ -cmatch 'STOPPED' }).Count -eq 5) ('Five restarts, each with its line ({0}).' -f $script:Started)
Assert-That (@($script:Log | Where-Object { $_ -match 'not tried again' }).Count -eq 1) 'Then it gives up, and says so once.'
$script:Yum['WindowWatch']=@{SinceUtc=[datetime]::UtcNow.AddMinutes(-2);Still=0;Restarts=0;RestartTurns=-1L;GaveUp=$false;Told1=$false;Told10=$false}
$script:Yum['WindowTickUtc']=[datetime]::UtcNow; $script:Log.Clear(); Invoke-YumWindowWatch; Invoke-YumWindowWatch
Assert-That ($script:Log.Count -eq 1 -and $script:Log[0] -match '^Window timer: running, \d+ turns in the first minute') 'A healthy start has one line that says so.'
$script:Yum.UiTimer=$null; Invoke-YumWindowWatch
$script:Yum.Window=$null

# 6. The cause (Q-021): a tooltip's own timer. With the longest wait .NET gives it, one that opens while the window is a
#    moment behind stops every other timer; with YUMRAM's limit it does not. The end of each loop comes from another
#    thread, because a timer of the same loop could be the one that never comes.
function Get-TurnsWhileOpen([double]$LongMs){
    $script:Turns6=0
    $t6=New-Object System.Windows.Threading.DispatcherTimer; $t6.Interval=[TimeSpan]::FromMilliseconds(50); $t6.Add_Tick({ $script:Turns6++ }); $t6.Start()
    $script:Tip=New-Object System.Windows.Threading.DispatcherTimer ([System.Windows.Threading.DispatcherPriority]::Normal); $script:Tip.Interval=[TimeSpan]::FromMilliseconds($LongMs)
    [void][System.Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Send,[Action]{ [Threading.Thread]::Sleep(200); $script:Tip.Start() })
    $f=New-Object System.Windows.Threading.DispatcherFrame
    $p=[powershell]::Create(); [void]$p.AddScript({ param($F) [Threading.Thread]::Sleep(1500); $F.Continue=$false }).AddArgument($f); $h=$p.BeginInvoke()
    try{
        [System.Windows.Threading.Dispatcher]::PushFrame($f); [void]$p.EndInvoke($h); $turns=$script:Turns6
        # What the watch does (Invoke-YumWindowWatch), from another thread, while the tooltip is still open.
        $f=New-Object System.Windows.Threading.DispatcherFrame; $p.Commands.Clear()
        [void]$p.AddScript({ param($F,$T) $T.Stop(); $T.Start(); [Threading.Thread]::Sleep(800); $F.Continue=$false }).AddArgument($f).AddArgument($t6); $h=$p.BeginInvoke()
        [System.Windows.Threading.Dispatcher]::PushFrame($f); [void]$p.EndInvoke($h); $script:AfterRestart=$script:Turns6-$turns
    }finally{ $script:Tip.Stop(); $t6.Stop(); $p.Dispose() }
    return $turns
}
$show=[System.Windows.Controls.ToolTipService]::ShowDurationProperty
Assert-That (Set-YumToolTipLimit) 'The limit is set.'
Assert-That (Set-YumToolTipLimit) 'Asked twice (the window is made again after a theme change): no error.'
foreach($el in (New-Object System.Windows.Controls.Button),(New-Object System.Windows.Controls.TextBlock),(New-Object System.Windows.Controls.Border),(New-Object System.Windows.Documents.Run)){
    Assert-That ([int]$el.GetValue($show) -gt 0 -and [int]$el.GetValue($show) -le 3600000) ('A tooltip on a {0} is open for an hour at most ({1} ms).' -f $el.GetType().Name,$el.GetValue($show))
}
$own=New-Object System.Windows.Controls.Button; [System.Windows.Controls.ToolTipService]::SetShowDuration($own,60000)
Assert-That ([int]$own.GetValue($show) -eq 60000) 'A tooltip with its own time keeps it.'
$long=Get-TurnsWhileOpen ([int]::MaxValue)
Assert-That ($long -eq 0) ('The fault is there without the limit, or this test proves nothing ({0} turns).' -f $long)
Assert-That ($script:AfterRestart -ge 3) ('The watch''s restart brings the timer back while that tooltip is still open ({0} turns).' -f $script:AfterRestart)
$ok=Get-TurnsWhileOpen ([double][int](New-Object System.Windows.Controls.Button).GetValue($show))
Assert-That ($ok -ge 5) ('With YUMRAM''s limit the timers go on ({0} turns).' -f $ok)
$call=$mw.IndexOf('if(-not (Set-YumToolTipLimit))'); Assert-That ($call -gt 0 -and $call -lt $mw.IndexOf('UI\Xaml\MainWindow.xaml')) 'It is set before the window is made.'
foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI') -Recurse -File | Where-Object { $_.Extension -in '.ps1','.xaml' })){
    foreach($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName),'ShowDuration="(\d+)"')){ Assert-That ([long]$m.Groups[1].Value -le 3600000) ('{0} asks for a longer tooltip.' -f $f.Name) }
}
'WindowTimerTest passed.'
