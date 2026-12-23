#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Q-131: an open help text can stop the window clock of the published 5.29.0 (Q-021), and then it doesn't hear the new setup
# asking it to close. GitHub's machines ONLY: it installs, opens and closes YUMRAM and moves the mouse pointer.
#   a) help text open, clock stopped: the new setup gives up and nothing has changed
#   b) pointer away, the clock runs again: the same setup works
#   c) a new 5.29.0, help text open, clock stopped: the setup gives up; then "Exit YUMRAM" from the icon near the clock: the setup works
# How the clock is seen from outside: YUMRAM's window timer takes its own "show the window" signal every second or two. The
# signal is set here; if it is still there 8 seconds later, no window timer has run.
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'This test runs only on GitHub''s machines.' }
$Repo=(Resolve-Path -LiteralPath $Repo).Path; if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }; [void][IO.Directory]::CreateDirectory($Out)
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,WindowsBase,System.Windows.Forms,System.Drawing
Add-Type -Namespace Yum -Name Pointer -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y); [DllImport("user32.dll")] public static extern void mouse_event(uint f,int x,int y,uint d,System.UIntPtr e); [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
[void][Yum.Pointer]::SetProcessDPIAware()
$dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $script:Bad=0; $script:Log=Join-Path $Out 'help-text.txt'; $script:Ran=@{}
$A=[Windows.Automation.AutomationElement]; $T=[Windows.Automation.TreeScope]
function Say([string]$t){ $l='[{0:HH:mm:ss}] {1}' -f (Get-Date),$t; Write-Host $l; Add-Content -LiteralPath $script:Log -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail){ $script:Ran[$Id]=$true; if(-not $Pass){ $script:Bad++ }; Say ('{0} {1}: {2}' -f $(if($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
function Get-Yum{ @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir\App\YUMRAM.ps1*" } | ForEach-Object { [int]$_.ProcessId }) }
function Wait-Until([scriptblock]$What,[int]$Seconds){ $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt $Seconds){ if(& $What){ return $true }; Start-Sleep -Milliseconds 500 }; return $false }
function Get-Window{ foreach($i in Get-Yum){ $p=Get-Process -Id $i -ErrorAction SilentlyContinue; if($p -and $p.MainWindowHandle -ne [IntPtr]::Zero){ return $p } }; return $null }
function Get-LogLines{ $p=Join-Path $dir 'YUMRAM.log'; if(-not (Test-Path -LiteralPath $p)){ return @() }; $s=New-Object IO.StreamReader((New-Object IO.FileStream($p,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete'))); try{ return @($s.ReadToEnd() -split "`r?`n" | Where-Object { $_ }) }finally{ $s.Dispose() } }
function Show-Log([int]$Last,[string]$When){ Say ('5.29.0''s own log, {0}:' -f $When); foreach($l in @(Get-LogLines | Select-Object -Last $Last)){ Say ('    {0}' -f ($l -replace '(?i)[a-z]:\\[^"|]*\\','...\')) } }
function Save-Picture([string]$Name){ try{ $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; $m=New-Object Drawing.Bitmap $b.Width,$b.Height; $g=[Drawing.Graphics]::FromImage($m); $g.CopyFromScreen($b.Location,[Drawing.Point]::Empty,$b.Size); $m.Save((Join-Path $Out "$Name.png")); $g.Dispose(); $m.Dispose() }catch{ Say ('No picture: {0}' -f $_.Exception.Message) } }
function Move-To([int]$X,[int]$Y){ [void][Yum.Pointer]::SetCursorPos($X-3,$Y); Start-Sleep -Milliseconds 60; [void][Yum.Pointer]::SetCursorPos($X,$Y); [Yum.Pointer]::mouse_event(1,1,0,0,[UIntPtr]::Zero) }
function Move-Away{ $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; Move-To ($b.Width-4) 4 }
function Test-ClockRuns{
    # True = a window timer took the signal. When none did, the signal is taken back here, so nothing is left waiting.
    $ev=[Threading.EventWaitHandle]::OpenExisting('Local\YUMRAM-V5-ShowWindow')
    try{
        [void]$ev.Set(); Start-Sleep -Milliseconds 3500; if(-not $ev.WaitOne(0)){ return $true }   # taken: it runs
        [void]$ev.Set(); Start-Sleep 9; return (-not $ev.WaitOne(0))   # still there: looked at once more, for longer
    }finally{ $ev.Dispose() }
}
function Find-In($From,[string]$Name,$Type){ $c=New-Object Windows.Automation.PropertyCondition($A::NameProperty,$Name); if($Type){ $c=New-Object Windows.Automation.AndCondition($c,(New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,$Type))) }; return $From.FindFirst($T::Descendants,$c) }
function Install-Old{
    $p=Start-Process -FilePath $OldSetup -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle; if(-not $p.WaitForExit(240000) -or $p.ExitCode){ throw '5.29.0 did not install' }
    Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
    if(-not (Wait-Until { $null -ne (Get-Window) } 120)){ throw '5.29.0 did not open' }; Start-Sleep 40
}
function Get-HelpWindows{ $n=0; $w=Get-Window; if($null -eq $w){ return 0 }; foreach($x in @($A::RootElement.FindAll($T::Children,(New-Object Windows.Automation.PropertyCondition($A::ProcessIdProperty,[int]$w.Id))))){ try{ if([int]$x.Current.NativeWindowHandle -ne [int]$w.MainWindowHandle -and -not $x.Current.IsOffscreen){ $n++ } }catch{} }; return $n }
function Stop-Clock([string]$Case){
    # Holds the pointer on a line whose help text has no time limit in 5.29.0. The clock only stops when another of the window's
    # timers is late at the very moment the text opens. A busy window is what makes them late; here a second PowerShell keeps it
    # busy by asking for its contents, as a screen reader does. Nothing of YUMRAM is changed. Tried again until it happens.
    $opened=0; $busy=[powershell]::Create(); $box=[hashtable]::Synchronized(@{Go=$false;Stop=$false;Handle=(Get-Window).MainWindowHandle;Asked=0})
    [void]$busy.AddScript({ param($B) Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes; $E=[Windows.Automation.AutomationElement]
        while(-not $B.Stop){ if($B.Go){ try{ [void]$E::FromHandle($B.Handle).FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition).Count; $B.Asked++ }catch{} }else{ Start-Sleep -Milliseconds 20 } } }).AddArgument($box); $h=$busy.BeginInvoke()
    try{
        $w=$A::FromHandle((Get-Window).MainWindowHandle)
        for($try=1;$try -le 150;$try++){
            Move-Away; $box.Go=$false; Start-Sleep -Milliseconds (700+(Get-Random -Maximum 900))
            if($try % 10 -eq 1){
                $page=$(if($try % 20 -eq 1){'Startup apps'}else{"What's running"})
                $b=Find-In $w $page ([Windows.Automation.ControlType]::Button); if($null -eq $b){ throw "the button $page was not found" }
                $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); Start-Sleep 4
                $line=@($w.FindAll($T::Descendants,(New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::Text))) | Where-Object { $_.Current.HelpText.Length -gt 60 -and $_.Current.BoundingRectangle.Width -gt 100 -and -not $_.Current.IsOffscreen })[0]
                if($null -eq $line){ Say ('try {0}: no line with a help text on this page yet' -f $try); continue }
                $r=$line.Current.BoundingRectangle; $text=[string]$line.Current.HelpText
            }
            if($null -eq $line){ continue }
            $box.Go=($try % 3 -ne 0); Move-To ([int]($r.X+60)) ([int]($r.Y+$r.Height/2)); Start-Sleep -Milliseconds 2600; $box.Go=$false; Start-Sleep -Milliseconds 400
            $open=Get-HelpWindows; if($open){ $opened++ }
            if($try -in 1,2,3,11){ Say ('try {0}, page {1}: help text open: {2}' -f $try,$page,[bool]$open); if($try -in 1,11){ Save-Picture ('{0}-try-{1}' -f $Case,$try) } }
            if($open -and -not (Test-ClockRuns)){
                Say ('{0}: the window clock of 5.29.0 stands still (try {1}, page {2}, window kept busy {3}, help text "{4}...")' -f $Case,$try,$page,($try % 3 -ne 0),$text.Substring(0,50)); return $true
            }
        }
        Say ('{0}: help text open in {1} of 150 tries; the window was asked for its contents {2} times' -f $Case,$opened,$box.Asked); return $false
    }finally{ $box.Stop=$true; try{ [void]$busy.EndInvoke($h) }catch{}; $busy.Dispose() }
}
function Get-Program{ $h=@{}; foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $dir 'App'),(Join-Path $dir 'Core'),(Join-Path $dir 'UI') -Recurse -File)+@(Get-Item -LiteralPath (Join-Path $dir 'YUMRAM.exe'),(Join-Path $dir 'VERSION'))){ $h[$f.FullName]=(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash }; return $h }
function Invoke-NewSetup{ $t=Get-Date; $p=Start-Process -FilePath $NewSetup -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle; $c=$(if($p.WaitForExit(240000)){ [string]$p.ExitCode }else{ 'no end within 4 minutes' }); Say ('the new setup ran {0:HH:mm:ss} to {1:HH:mm:ss} and ended with {2}' -f $t,(Get-Date),$c); return $c }
function Get-Version{ return ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim() }
function Test-GivesUp([string]$Id){
    $before=Get-Program; $old=@(Get-Yum); $n=@(Get-LogLines).Count; $c=Invoke-NewSetup; Save-Picture "$Id-after-the-setup"
    $after=Get-Program; $diff=@($before.Keys | Where-Object { $after[$_] -ne $before[$_] }).Count+[Math]::Abs($after.Count-$before.Count); $same=(@(Get-Yum) -join ',') -eq ($old -join ',')
    $new=@(Get-LogLines | Select-Object -Skip $n); Show-Log 12 'right after the setup gave up'
    Say ('log lines since the setup started: {0}; "Asked to close" among them: {1}' -f $new.Count,[bool]@($new | Where-Object { $_ -match 'Asked to close' }).Count)
    Result "$Id the setup gives up, nothing has changed" ($c -notin '0','no end within 4 minutes' -and (Get-Version) -eq '5.29.0' -and $diff -eq 0 -and $same -and $old.Count -eq 1) ('exit {0}; version there {1}; program files changed {2} of {3}; the same YUMRAM still open {4}' -f $c,(Get-Version),$diff,$before.Count,$same)
    return
}
function Test-Works([string]$Id){ $c=Invoke-NewSetup; Result "$Id the same setup works" ($c -eq '0' -and (Get-Version) -eq $new5) ('exit {0}; version there {1}' -f $c,(Get-Version)) }

try{
    Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
    # ---- the published 5.29.0, compared with its published checksum, and the new setup of this branch
    $o=Invoke-Native { gh release download v5.29.0 --repo $env:GITHUB_REPOSITORY --dir (Join-Path $Out 'pub') --pattern 'YUMRAM-Setup-5.29.0.exe' }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $OldSetup=Join-Path $Out 'pub\YUMRAM-Setup-5.29.0.exe'; if((Get-FileHash -LiteralPath $OldSetup -Algorithm SHA256).Hash -ne '0ca3f97e2d3fe31061b8e1c8776f303a471ce96166ae3f4c3df342ad63b25c88'){ throw 'Not the published 5.29.0.' }
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Repo 'Tools\Build-Release.ps1') -OutDir (Join-Path $Out 'new') }; if($LASTEXITCODE){ throw ('Build failed: {0}' -f (($o | Select-Object -Last 5) -join ' | ')) }
    $new5=([IO.File]::ReadAllText((Join-Path $Repo 'VERSION'))).Trim(); $NewSetup=Join-Path $Out "new\YUMRAM-Setup-$new5.exe"; Say ('the published 5.29.0 (checksum compared) and the new setup {0}' -f $new5)

    # ---- a and b
    Install-Old; Result 'control' (Test-ClockRuns) 'without a help text the window clock of 5.29.0 runs'
    if(-not (Stop-Clock 'a')){ Save-Picture 'a-clock-never-stopped'; throw 'a: the clock never stopped in 150 tries, so there is no result' }
    Save-Picture 'a-help-text-open'; Test-GivesUp 'a'
    Result 'a the help text was still holding the clock at the end' (-not (Test-ClockRuns)) 'measured again after the setup'
    Move-Away; $runs=$false; for($i=1;$i -le 5 -and -not $runs;$i++){ $runs=Test-ClockRuns }; Result 'b pointer away, the clock runs again' $runs ('at measurement {0}' -f ($i-1)); Save-Picture 'b-pointer-away'
    Test-Works 'b'
    foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue }; Start-Sleep 5

    # ---- c, from a fresh 5.29.0
    Move-Away; Remove-Item -LiteralPath $dir -Recurse -Force; Install-Old
    if(-not (Stop-Clock 'c')){ Save-Picture 'c-clock-never-stopped'; throw 'c: the clock never stopped in 150 tries, so there is no result' }
    Test-GivesUp 'c'
    # "Exit YUMRAM" from the icon near the clock, with the mouse, as the setup's message says.
    $root=$A::RootElement; $tray=$root.FindFirst($T::Children,(New-Object Windows.Automation.PropertyCondition($A::ClassNameProperty,'Shell_TrayWnd'))); if($null -eq $tray){ throw 'c: this machine shows no taskbar, so there is no result' }
    function Get-Icon{ foreach($w in @($root.FindAll($T::Children,[Windows.Automation.Condition]::TrueCondition)) | Where-Object { $_.Current.ClassName -match 'Shell_TrayWnd|NotifyIconOverflowWindow|TopLevelWindowForOverflowXamlIsland' }){ foreach($b in $w.FindAll($T::Descendants,(New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::Button)))){ if($b.Current.Name -match '^YUMRAM' -and $b.Current.BoundingRectangle.Width -gt 4 -and -not $b.Current.IsOffscreen){ return $b } } }; return $null }
    $icon=Get-Icon
    if($null -eq $icon){
        $more=@($tray.FindAll($T::Descendants,(New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::Button))) | Where-Object { $_.Current.Name -match 'Chevron|hidden icons' })[0]
        if($null -ne $more){ $r=$more.Current.BoundingRectangle; Move-To ([int]($r.X+$r.Width/2)) ([int]($r.Y+$r.Height/2)); [Yum.Pointer]::mouse_event(2,0,0,0,[UIntPtr]::Zero); [Yum.Pointer]::mouse_event(4,0,0,0,[UIntPtr]::Zero); Start-Sleep 3; $icon=Get-Icon }
    }
    if($null -eq $icon){ Save-Picture 'c-no-icon'; throw 'c: the icon near the clock was not found, so there is no result' }
    $r=$icon.Current.BoundingRectangle; Move-To ([int]($r.X+$r.Width/2)) ([int]($r.Y+$r.Height/2)); [Yum.Pointer]::mouse_event(8,0,0,0,[UIntPtr]::Zero); [Yum.Pointer]::mouse_event(16,0,0,0,[UIntPtr]::Zero); Start-Sleep 3; Save-Picture 'c-menu-of-the-icon'
    $exit=Find-In $root 'Exit YUMRAM' ([Windows.Automation.ControlType]::MenuItem); if($null -eq $exit){ throw 'c: the menu of the icon was not found, so there is no result' }
    $r=$exit.Current.BoundingRectangle; Move-To ([int]($r.X+$r.Width/2)) ([int]($r.Y+$r.Height/2)); [Yum.Pointer]::mouse_event(2,0,0,0,[UIntPtr]::Zero); [Yum.Pointer]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
    $gone=Wait-Until { @(Get-Yum).Count -eq 0 } 90; Show-Log 8 'after Exit YUMRAM'; Result 'c Exit YUMRAM from the icon closes it' $gone 'clicked with the mouse'
    Test-Works 'c'
}catch{ $script:Bad++; Say ('NO RESULT: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Show-Log 12 'at that moment' }
finally{ foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue } }
Say ('SUMMARY: {0} of 8 checks ran, {1} not passed' -f $script:Ran.Count,$script:Bad)
if($script:Bad -or $script:Ran.Count -ne 8){ exit 1 }; exit 0
