#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Q-131 (D-048): the new setup over the published 5.29.0 when that doesn't answer. GitHub's machines ONLY: it installs, opens
# and closes YUMRAM and moves the mouse pointer.
#   d) somebody is typing while the setup's note appears: every letter still arrives and the window typed in stays in front.
#      Counter-test: an ordinary window in its place does take the letters or the front, so this check would notice it.
#   a) 5.29.0 can't answer at all (it is frozen from outside): the setup gives up, nothing has changed, and no note appears over
#      another program. Then 5.29.0 runs on: it stays open, isn't closed by the old request, and its Guard still notices a program.
#      The same with the setup's own window: the message QA wrote is on the screen (a picture is kept).
#   b) the same setup again works.
#   e) 5.29.0 closes in the few seconds after the setup took its request back: the update goes on, and no message appears.
#   c) a new 5.29.0 whose window clock stands still because of an open help text (Q-021): the setup's own note at the pointer
#      closes the help text, and the setup goes through at the first try. Nobody moves the pointer.
# How the clock is seen from outside: YUMRAM's window timer takes its own "show the window" signal every second or two. The
# signal is set here; if it is still there 8 seconds later, no window timer has run.
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'This test runs only on GitHub''s machines.' }
$Repo=(Resolve-Path -LiteralPath $Repo).Path; if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }; [void][IO.Directory]::CreateDirectory($Out)
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,WindowsBase,System.Windows.Forms,System.Drawing
Add-Type -Namespace Yum -Name Pointer -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y); [DllImport("user32.dll")] public static extern void mouse_event(uint f,int x,int y,uint d,System.UIntPtr e); [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);'
[void][Yum.Pointer]::SetProcessDPIAware()
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @'
using System; using System.Drawing; using System.Runtime.InteropServices; using System.Windows.Forms;
public static class YumFront {
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr w, uint f);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr w, out uint process);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr w, uint m, IntPtr a, IntPtr b);
    public static bool Press(int button) { return PostMessage(new IntPtr(button), 0xF5, IntPtr.Zero, IntPtr.Zero); }   // BM_CLICK
    public static IntPtr UnderPointer() { return GetAncestor(WindowFromPoint(Cursor.Position), 2); }   // the whole window, not the text in it
    [DllImport("ntdll.dll")] public static extern int NtSuspendProcess(IntPtr process);
    [DllImport("ntdll.dll")] public static extern int NtResumeProcess(IntPtr process);
}
'@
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
function Move-To([int]$X,[int]$Y){ [void][Yum.Pointer]::SetCursorPos($X,$Y); Start-Sleep -Milliseconds 100; [Yum.Pointer]::mouse_event(1,1,0,0,[UIntPtr]::Zero); Start-Sleep -Milliseconds 100; [Yum.Pointer]::mouse_event(1,-1,0,0,[UIntPtr]::Zero) }
function Move-Away{ $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; Move-To 2 ($b.Height-2) }   # the corner of the taskbar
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
function Get-HelpTexts{
    $w=Get-Window; if($null -eq $w){ return @() }
    $c=New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition($A::ProcessIdProperty,[int]$w.Id)),(New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::ToolTip)))
    return @(foreach($x in @($A::RootElement.FindAll($T::Descendants,$c))){ try{ ([string]$x.Current.Name -replace '\s+',' ').Trim() }catch{} })
}
function Open-Old{
    foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue }; Start-Sleep 4
    Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
    if(-not (Wait-Until { $null -ne (Get-Window) } 120)){ throw '5.29.0 did not open' }
}
function Test-Stopped{ return (-not (Test-ClockRuns) -and -not (Test-ClockRuns)) }
function Stop-Clock([string]$Case){
    # The clock of 5.29.0 stops when a help text without a time limit opens while another of the window's timers is late.
    # First way: YUMRAM is started with the pointer on its Security button. The window is busy with its own start then, and
    # nothing is forced: this is what a person's pointer does when it happens to lie there.
    $button=New-Object Windows.Automation.PropertyCondition($A::AutomationIdProperty,'Security'); $spot=$null; $seen=0
    for($try=1;$try -le 12;$try++){
        Move-Away; if($spot -and $try % 2 -eq 0){ Move-To $spot.X $spot.Y }
        Open-Old; $b=$null; $clock=[Diagnostics.Stopwatch]::StartNew()
        while($null -eq $b -and $clock.Elapsed.TotalSeconds -lt 60){ try{ $b=$A::FromHandle((Get-Window).MainWindowHandle).FindFirst($T::Descendants,$button) }catch{}; if($null -eq $b){ Start-Sleep -Milliseconds 300 } }
        if($null -eq $b){ throw 'the Security button of 5.29.0 was not found' }
        [void][Yum.Pointer]::SetForegroundWindow((Get-Window).MainWindowHandle); $r=$b.Current.BoundingRectangle
        $spot=[pscustomobject]@{X=[int]($r.X+$r.Width/2);Y=[int]($r.Y+$r.Height/2)}; Move-To $spot.X $spot.Y
        Start-Sleep 25; $tips=@(Get-HelpTexts); if($tips.Count){ $seen++ }
        if($try -le 3){ Say ('{0}: start {1}, pointer on the Security button: help text open {2}' -f $Case,$try,[bool]$tips.Count); Save-Picture ('{0}-start-{1}' -f $Case,$try) }
        if($tips.Count -and (Test-Stopped)){
            Say ('{0}: the window clock of 5.29.0 stands still BY ITSELF (start {1}): only the pointer was put on a button while YUMRAM opened, nothing kept the window busy. Help text "{2}"' -f $Case,$try,$tips[0].Substring(0,[Math]::Min(60,$tips[0].Length))); return $true
        }
    }
    Say ('{0}: help text open at {1} of 12 starts, the clock ran on each time' -f $Case,$seen)
    # Second way: buttons and lines with a help text, one after the other, minutes after the start. In two of three tries a second
    # PowerShell keeps the window busy by asking for its contents, as a screen reader does. The log says which it was.
    Start-Sleep 30; $opened=0; $busy=[powershell]::Create(); $box=[hashtable]::Synchronized(@{Go=$false;Stop=$false;Handle=(Get-Window).MainWindowHandle;Asked=0})
    [void]$busy.AddScript({ param($B) Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes; $E=[Windows.Automation.AutomationElement]
        while(-not $B.Stop){ if($B.Go){ try{ [void]$E::FromHandle($B.Handle).FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition).Count; $B.Asked++ }catch{} }else{ Start-Sleep -Milliseconds 20 } } }).AddArgument($box); $h=$busy.BeginInvoke()
    try{
        $w=$A::FromHandle((Get-Window).MainWindowHandle); $frame=$w.Current.BoundingRectangle
        $places=@(foreach($e in @($w.FindAll($T::Descendants,[Windows.Automation.Condition]::TrueCondition))){ try{ $c=$e.Current; $r=$c.BoundingRectangle; if([string]$c.HelpText -and -not $c.IsOffscreen -and $r.Width -gt 8 -and $r.Height -gt 8 -and $frame.Contains($r)){ [pscustomobject]@{X=[int]($r.X+[Math]::Min(20,$r.Width/2));Y=[int]($r.Y+$r.Height/2)} } }catch{} })
        if($places.Count -lt 3){ Say ('{0}: only {1} places with a help text' -f $Case,$places.Count); return $false }
        for($try=1;$try -le 180;$try++){
            Move-Away; $box.Go=$false; Start-Sleep -Milliseconds (500+(Get-Random -Maximum 900)); $forced=($try % 3 -ne 0); $p=$places[$try % $places.Count]
            $box.Go=$forced; Move-To $p.X $p.Y; Start-Sleep -Milliseconds 2600; $box.Go=$false; Start-Sleep -Milliseconds 300
            $tips=@(Get-HelpTexts); if($tips.Count){ $opened++ }
            if($tips.Count -and (Test-Stopped)){
                $why=$(if($forced){'THE WINDOW WAS KEPT BUSY FROM OUTSIDE BY THIS TEST, so this one did not happen by itself'}else{'nothing kept the window busy at this try'})
                Say ('{0}: the window clock of 5.29.0 stands still (try {1}). {2}. Help text "{3}"' -f $Case,$try,$why,$tips[0].Substring(0,[Math]::Min(60,$tips[0].Length))); return $true
            }
        }
        Say ('{0}: help text open in {1} of 180 tries; the window was asked for its contents {2} times' -f $Case,$opened,$box.Asked); return $false
    }finally{ $box.Stop=$true; try{ [void]$busy.EndInvoke($h) }catch{}; $busy.Dispose() }
}
function Get-Program{ $h=@{}; foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $dir 'App'),(Join-Path $dir 'Core'),(Join-Path $dir 'UI') -Recurse -File)+@(Get-Item -LiteralPath (Join-Path $dir 'YUMRAM.exe'),(Join-Path $dir 'VERSION'))){ $h[$f.FullName]=(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash }; return $h }
function Invoke-NewSetup([scriptblock]$Meanwhile){
    $t=Get-Date; $p=Start-Process -FilePath $NewSetup -ArgumentList '/S','/NoLaunch' -PassThru; $null=$p.Handle; if($Meanwhile){ & $Meanwhile $p }
    $c=$(if($p.WaitForExit(240000)){ [string]$p.ExitCode }else{ 'no end within 4 minutes' }); Say ('the new setup ran {0:HH:mm:ss} to {1:HH:mm:ss} and ended with {2}' -f $t,(Get-Date),$c); return $c
}
function New-SmallWindow([bool]$Quiet){
    if($Quiet){ return [Activator]::CreateInstance($script:Note,[Reflection.BindingFlags]'NonPublic,Public,Instance',$null,$null,$null) }   # the setup's own note
    $at=[Windows.Forms.Cursor]::Position; $w=New-Object Windows.Forms.Form; $w.FormBorderStyle='None'; $w.ShowInTaskbar=$false; $w.StartPosition='Manual'
    $w.TopMost=$true; $w.Size=New-Object Drawing.Size 260,60; $w.Location=New-Object Drawing.Point ($at.X-20),($at.Y-20); return $w
}
function Wait-Events([int]$Ms){ $s=[Diagnostics.Stopwatch]::StartNew(); while($s.ElapsedMilliseconds -lt $Ms){ [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 15 } }
function Test-Typing([bool]$Quiet){
    # A window of the test with a text box, the pointer in it, and letters typed before, during and after the small window.
    $f=New-Object Windows.Forms.Form; $f.StartPosition='Manual'; $f.Location=New-Object Drawing.Point 200,200; $f.Size=New-Object Drawing.Size 600,300; $b=New-Object Windows.Forms.TextBox; $b.Multiline=$true; $b.Dock='Fill'; $f.Controls.Add($b); $w=$null
    try{
        $f.Show(); $f.Activate(); [void][Yum.Pointer]::SetForegroundWindow($f.Handle); [void]$b.Focus(); Move-To 500 350; Wait-Events 800
        $front=([YumFront]::GetForegroundWindow() -eq $f.Handle); $lost=0; $under=0
        foreach($k in 'abc'.ToCharArray()){ [Windows.Forms.SendKeys]::SendWait([string]$k); Wait-Events 80 }; $first=$b.Text
        $w=New-SmallWindow $Quiet; $w.Show(); Wait-Events 300
        foreach($k in '0123456789'.ToCharArray()){ [Windows.Forms.SendKeys]::SendWait([string]$k); Wait-Events 200; if([YumFront]::GetForegroundWindow() -ne $f.Handle){ $lost++ }; if([YumFront]::UnderPointer() -eq $w.Handle){ $under++ } }
        if($Quiet){ Save-Picture 'd-typing' }; $w.Close(); Wait-Events 300
        foreach($k in 'xyz'.ToCharArray()){ [Windows.Forms.SendKeys]::SendWait([string]$k); Wait-Events 80 }
        return [pscustomobject]@{Ready=($front -and $first -eq 'abc');Text=$b.Text;Whole=($b.Text -eq 'abc0123456789xyz');Lost=$lost;Under=$under}
    }finally{ if($w){ $w.Dispose() }; $f.Close(); $f.Dispose() }
}
function Test-GuardNotices{
    # A harmless program without a signature that only waits, started from Downloads: 5.29.0's Guard writes a line about it.
    $exe=Join-Path $env:USERPROFILE ('Downloads\yum-harmless-{0}.exe' -f [guid]::NewGuid().ToString('N').Substring(0,6)); [void][IO.Directory]::CreateDirectory((Split-Path $exe))
    Add-Type -OutputType ConsoleApplication -OutputAssembly $exe -TypeDefinition 'public static class YumHarmless { public static void Main() { System.Threading.Thread.Sleep(60000); } }'
    $p=Start-Process -FilePath $exe -WindowStyle Hidden -PassThru; $name=[regex]::Escape((Split-Path $exe -Leaf))
    try{ return (Wait-Until { @(Get-LogLines | Where-Object { $_ -match "Guard: .*$name" }).Count -gt 0 } 50) }finally{ if(-not $p.HasExited){ $p.Kill() }; Start-Sleep 1; Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue }
}
function Get-Version{ return ([IO.File]::ReadAllText((Join-Path $dir 'VERSION'))).Trim() }
function Remove-Yum{
    # Everything that runs from the folder goes, also YUMRAM's own background helpers, then the folder.
    foreach($q in @(Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $PID -and ([string]$_.CommandLine).IndexOf($dir,[StringComparison]::OrdinalIgnoreCase) -ge 0 })){ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }
    if(-not (Wait-Until { try{ if(Test-Path -LiteralPath $dir){ Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop }; $true }catch{ $script:Held=$_.Exception.Message; $false } } 40)){
        Say ('still running: {0}' -f ((Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'powershell|YUMRAM|csc' } | ForEach-Object { '{0} {1}: {2}' -f $_.ProcessId,$_.Name,([string]$_.CommandLine -replace '\s+',' ') }) -join ' | ')); throw $script:Held }
}
function Test-Works([string]$Id){ $c=Invoke-NewSetup; Result "$Id the same setup works" ($c -eq '0' -and (Get-Version) -eq $new5) ('exit {0}; version there {1}' -f $c,(Get-Version)) }

try{
    Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
    $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'; $lib=Join-Path $Out 'launcher.dll'
    $o=Invoke-Native { & $csc /nologo /target:library "/out:$lib" /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /reference:System.Management.dll /reference:System.IO.Compression.dll (Join-Path $Repo 'Launcher\YumramLauncher.cs') (Join-Path $Repo 'Launcher\SafeZip.cs') }
    if($LASTEXITCODE){ throw ('the launcher did not compile: {0}' -f ($o -join ' ')) }
    $script:Note=[Reflection.Assembly]::LoadFrom($lib).GetType('YumramLauncher').GetNestedType('ClosingNote',[Reflection.BindingFlags]'NonPublic,Public')

    # ---- d, first, because it needs no YUMRAM
    $o=Test-Typing $false; Result 'd control: an ordinary window is noticed' ($o.Ready -and (-not $o.Whole -or $o.Lost -gt 0)) ('typing worked before it: {0}; all letters arrived: {1}; another window was in front at {2} of 10 letters' -f $o.Ready,$o.Whole,$o.Lost)
    $q=Test-Typing $true; Result 'd the setup''s note takes nothing from somebody typing' ($q.Ready -and $q.Whole -and $q.Lost -eq 0 -and $q.Under -eq 10) ('typing worked before it: {0}; all letters arrived: {1}; another window was in front at {2} of 10 letters; the small window was under the pointer at {3} of 10' -f $q.Ready,$q.Whole,$q.Lost,$q.Under)

    # ---- the published 5.29.0, compared with its published checksum, and the new setup of this branch
    $o=Invoke-Native { gh release download v5.29.0 --repo $env:GITHUB_REPOSITORY --dir (Join-Path $Out 'pub') --pattern 'YUMRAM-Setup-5.29.0.exe' }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $OldSetup=Join-Path $Out 'pub\YUMRAM-Setup-5.29.0.exe'; if((Get-FileHash -LiteralPath $OldSetup -Algorithm SHA256).Hash -ne '0ca3f97e2d3fe31061b8e1c8776f303a471ce96166ae3f4c3df342ad63b25c88'){ throw 'Not the published 5.29.0.' }
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Repo 'Tools\Build-Release.ps1') -OutDir (Join-Path $Out 'new') }; if($LASTEXITCODE){ throw ('Build failed: {0}' -f (($o | Select-Object -Last 5) -join ' | ')) }
    $new5=([IO.File]::ReadAllText((Join-Path $Repo 'VERSION'))).Trim(); $NewSetup=Join-Path $Out "new\YUMRAM-Setup-$new5.exe"; Say ('the published 5.29.0 (checksum compared) and the new setup {0}' -f $new5)

    # ---- a and b
    Move-Away; Install-Old; Result 'control 5.29.0 answers and guards' ((Test-ClockRuns) -and (Test-GuardNotices)) 'its window clock runs, and Guard writes about a harmless program from Downloads'
    $before=Get-Program; $old=@(Get-Yum); $n=@(Get-LogLines).Count; $p=Get-Process -Id $old[0]; [void][YumFront]::NtSuspendProcess($p.Handle)
    try{ $c=Invoke-NewSetup; Save-Picture 'a-after-the-setup' }finally{ [void][YumFront]::NtResumeProcess($p.Handle) }
    $after=Get-Program; $diff=@($before.Keys | Where-Object { $after[$_] -ne $before[$_] }).Count+[Math]::Abs($after.Count-$before.Count)
    Result 'a the setup gives up, nothing has changed' ($c -eq '1' -and $old.Count -eq 1 -and (Get-Version) -eq '5.29.0' -and $diff -eq 0) ('exit {0}; version there {1}; program files changed {2} of {3}' -f $c,(Get-Version),$diff,$before.Count)
    Start-Sleep 60; $new=@(Get-LogLines | Select-Object -Skip $n); Show-Log 8 'a minute after 5.29.0 could run again'; Save-Picture 'a-a-minute-later'
    $asked=@($new | Where-Object { $_ -match 'Asked to close' }).Count; $back=@($new | Where-Object { $_ -match 'request to close was taken back' }).Count
    Result 'a 5.29.0 stays open' ((@(Get-Yum) -join ',') -eq ($old -join ',') -and $asked -eq 0 -and $back -eq 1 -and (Test-ClockRuns)) ('the same YUMRAM is open; it was not told to close later: {0}; the setup wrote that it took its request back: {1}; its window clock runs' -f ($asked -eq 0),($back -eq 1))
    Result 'a 5.29.0 still protects' (Test-GuardNotices) 'its Guard writes about another harmless program from Downloads'
    Result 'a no note over another program' (@($new | Where-Object { $_ -match 'small note is shown' }).Count -eq 0) 'the pointer was on the taskbar, not on YUMRAM'
    # The same with the setup's window: "Install" is found by its name and pressed.
    $p=Get-Process -Id $old[0]; [void][YumFront]::NtSuspendProcess($p.Handle); $said=''; $w=$null
    try{
        $s=Start-Process -FilePath $NewSetup -PassThru; $null=$s.Handle; $idIs=New-Object Windows.Automation.PropertyCondition($A::ProcessIdProperty,[int]$s.Id)
        # The window is there before its buttons are, and it doesn't answer while it installs: both are waited for.
        $texts={ try{ @($A::RootElement.FindFirst($T::Children,$idIs).FindAll($T::Descendants,[Windows.Automation.Condition]::TrueCondition) | ForEach-Object { [string]$_.Current.Name }) }catch{} }
        if(-not (Wait-Until { $script:Go=$null; try{ $script:Go=Find-In ($A::RootElement.FindFirst($T::Children,$idIs)) 'Install' }catch{}; $null -ne $script:Go } 90)){ throw ('the setup''s window or its button "Install" is not there; texts: '+(@(& $texts) -join ' | ')) }
        if(-not [YumFront]::Press($script:Go.Current.NativeWindowHandle)){ throw 'the button "Install" could not be pressed' }
        # What the window says is written down each time it changes, with the second it was seen at.
        $clock=[Diagnostics.Stopwatch]::StartNew(); $before2=''
        while($clock.Elapsed.TotalSeconds -lt 150 -and -not $said){
            Start-Sleep -Milliseconds 500; $all=@(& $texts); $now2=(@($all | Where-Object { $_ -match 'nstall' -and $_ -notmatch '^(Keeps RAM|Install to|YUMRAM)' }) -join ' | ')
            if($now2 -ne $before2){ $before2=$now2; Say ('    the setup''s window after {0:N0} s ({1} texts, still open {2}): {3}' -f $clock.Elapsed.TotalSeconds,$all.Count,(-not $s.HasExited),($now2 -replace '\s+',' ')) }
            $hit=@($all | Where-Object { $_ -match 'Could not install|^Installed\.' }); if($hit.Count){ $said=[string]$hit[0] }
            if($s.HasExited){ Say ('    the setup has ended by itself with {0}' -f $s.ExitCode); break }
        }
        Save-Picture 'a-the-message'; Show-Log 6 'while the setup''s window is open'
    }finally{ [void][YumFront]::NtResumeProcess($p.Handle); if($s -and -not $s.HasExited){ [void]$s.CloseMainWindow(); if(-not $s.WaitForExit(10000)){ $s.Kill() } } }
    Result 'a the message on the screen' ($said -match "^Could not install: YUMRAM didn't close, so nothing was changed\. Your old version is still open\." -and (Get-Version) -eq '5.29.0' -and (@(Get-Yum) -join ',') -eq ($old -join ',')) ('the window said "{0}"; version there {1}' -f ($said -replace '\s+',' '),(Get-Version))
    Start-Sleep 15
    Test-Works 'b'

    # ---- e, from a fresh 5.29.0: it is ended from outside right after the setup took its request back
    Remove-Yum; Install-Old
    $n=@(Get-LogLines).Count; $e0=@(Get-Yum); $p=Get-Process -Id $e0[0]; [void][YumFront]::NtSuspendProcess($p.Handle)
    $c=Invoke-NewSetup { param($s) $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt 90 -and -not $s.HasExited -and -not @(Get-LogLines | Select-Object -Skip $n | Where-Object { $_ -match 'request to close was taken back' }).Count){ Start-Sleep -Milliseconds 100 }; Stop-Process -Id $e0[0] -Force -ErrorAction SilentlyContinue }
    $on=@(Get-LogLines | Select-Object -Skip $n | Where-Object { $_ -match 'closed in the meantime, so the update goes on' }).Count
    Result 'e it closes after all: the update goes on' ($c -eq '0' -and (Get-Version) -eq $new5 -and $on -eq 1) ('exit {0}; version there {1}; the setup wrote that it goes on: {2}' -f $c,(Get-Version),($on -eq 1))

    # ---- c, from a fresh 5.29.0
    Move-Away; Remove-Yum; Install-Old
    if(-not (Stop-Clock 'c')){ Save-Picture 'c-clock-never-stopped'; throw 'c: the clock never stopped, so there is no result' }
    $n=@(Get-LogLines).Count; $at=[Windows.Forms.Cursor]::Position; $script:Fronts=New-Object Collections.Generic.List[string]; $was=@(Get-Yum)
    # Which window is in front from the start of the setup until 5.29.0 has closed: its program, and "new" for one of YUMRAM's that
    # wasn't open before. That 5.29.0 itself leaves the front when it closes is what the update is for.
    $look={ param($Setup) $h=[YumFront]::GetForegroundWindow(); $id=[uint32]0; [void][YumFront]::GetWindowThreadProcessId($h,[ref]$id); $q=Get-Process -Id ([int]$id) -ErrorAction SilentlyContinue
        $o=$(if($h -eq [IntPtr]::Zero -or $null -eq $q){'none'}elseif($was -contains [int]$id){'5.29.0'}elseif([int]$id -eq $Setup.Id -or $q.ProcessName -match 'YUMRAM'){'THE SETUP ('+$q.ProcessName+')'}else{$q.ProcessName}); if(-not $script:Fronts.Contains($o)){ $script:Fronts.Add($o) } }
    $c=Invoke-NewSetup { param($p) $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt 40 -and -not $p.HasExited -and -not @(Get-LogLines | Select-Object -Skip $n | Where-Object { $_ -match 'small note is shown' }).Count){ & $look $p; Start-Sleep -Milliseconds 20 }
        Save-Picture 'c-the-note'; while($w.Elapsed.TotalSeconds -lt 60 -and -not $p.HasExited -and (Get-Process -Id $was[0] -ErrorAction SilentlyContinue)){ & $look $p; Start-Sleep -Milliseconds 20 } }
    $now=[Windows.Forms.Cursor]::Position; Show-Log 14 'after the setup'; $noted=@(Get-LogLines | Select-Object -Skip $n | Where-Object { $_ -match 'small note is shown' }).Count
    Result 'c the setup frees a stuck 5.29.0 at the first try' ($c -eq '0' -and (Get-Version) -eq $new5 -and $noted -ge 1) ('exit {0}; version there {1}; notes shown {2}' -f $c,(Get-Version),$noted)
    Result 'c nothing was moved or put in front, and YUMRAM is open again' ($now -eq $at -and $script:Fronts.Count -gt 0 -and -not @($script:Fronts | Where-Object { $_ -match '^THE SETUP' }).Count -and (Wait-Until { @(Get-Yum).Count -eq 1 } 60)) ('pointer where it was: {0}; in front until 5.29.0 had closed: {1}' -f ($now -eq $at),($script:Fronts -join ', '))
}catch{ $script:Bad++; Say ('NO RESULT: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Show-Log 12 'at that moment' }
finally{ foreach($i in Get-Yum){ Stop-Process -Id $i -Force -ErrorAction SilentlyContinue } }
Say ('SUMMARY: {0} of 12 checks ran, {1} not passed' -f $script:Ran.Count,$script:Bad)
if($script:Bad -or $script:Ran.Count -ne 12){ exit 1 }; exit 0
