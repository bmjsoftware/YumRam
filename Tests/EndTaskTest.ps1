#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-059): "Close program" waited 0.7 seconds and then offered to force the program closed, also while it was asking
# "Save changes?", without a word about that question.
#  1  what a program is doing is recognised: closed, asking, another window, in the background, no window, just open
#  2  the wait ends when it closes or asks, and never freezes YUMRAM's window
#  3  force is offered only with the reason, never happens without a yes, and not when the program closed meanwhile
#  4  the first question comes before anything else; a no leaves the program alone
# Uses two windows of this test far outside the screen, never in front, and a command line that waits; no program of the person is touched.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
Add-Type -AssemblyName PresentationFramework,System.Windows.Forms; . (Join-Path $repo 'UI\Dialogs.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function New-Waiter{ $i=New-Object Diagnostics.ProcessStartInfo("$env:windir\System32\cmd.exe",'/c pause'); $i.UseShellExecute=$false; $i.CreateNoWindow=$true; $i.RedirectStandardInput=$true; $i.RedirectStandardOutput=$true; [Diagnostics.Process]::Start($i) }
Add-Type -Namespace YumTest -Name Win -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int t, uint flags); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int how);'
function New-FarWindow{ $f=New-Object Windows.Forms.Form; $f.FormBorderStyle='FixedToolWindow'; [void][YumTest.Win]::SetWindowPos($f.Handle,[IntPtr]::Zero,-31000,-31000,60,40,0x14); [void][YumTest.Win]::ShowWindow($f.Handle,4); $f }
$form=New-FarWindow; $w=$form.Handle; $form2=New-FarWindow; $w2=$form2.Handle; $all=New-Object Collections.Generic.List[object]
try{
    # ---- 1
    $p=New-Waiter; $all.Add($p)
    Assert-That ((Get-YumCloseState -Process $p -Window $w) -eq 'Open') 'A window that takes input: open.'
    $form.Enabled=$false; Assert-That ((Get-YumCloseState -Process $p -Window $w) -eq 'Asking') 'A window locked by its own question: asking.'
    Assert-That ((Get-YumCloseState -Process $p -Window ([IntPtr]::Zero)) -eq 'NoWindow') 'No window.'
    # Two windows: the first one closed, the program lives on in the second (QA). Then only put away, not closed.
    $form.Enabled=$true; $real=${function:Get-YumProgramWindow}; $script:Next=$w2; function Get-YumProgramWindow { param($Process) $script:Next }
    $gone=New-Object Windows.Forms.Form; $old=$gone.Handle; $gone.Dispose()
    Assert-That ((Get-YumCloseState -Process $p -Window $old) -eq 'Another') 'The first window closed, another is open.'
    $form2.Enabled=$false; Assert-That ((Get-YumCloseState -Process $p -Window $old) -eq 'Asking') 'The second one asks.'; $form2.Enabled=$true
    Assert-That ((Get-YumCloseState -Process $p -Window ([IntPtr]::Zero)) -eq 'Open') 'A window that came later: open, not "no window".'
    [void][YumTest.Win]::ShowWindow($w,0); Assert-That ((Get-YumCloseState -Process $p -Window $w) -eq 'Another') 'First window put away, another is open.'
    $script:Next=[IntPtr]::Zero; Assert-That ((Get-YumCloseState -Process $p -Window $w) -eq 'Hidden') 'Put away and no other: runs in the background.'
    Assert-That ((Get-YumCloseState -Process $p -Window $old) -eq 'NoWindow') 'Closed and no other: no window.'
    [void][YumTest.Win]::ShowWindow($w,4); $form.Enabled=$false; ${function:Get-YumProgramWindow}=$real
    Assert-That ((Get-YumProgramWindow -Process $p) -eq [IntPtr]::Zero) 'The real look at a program without a window.'
    # ---- 2
    $t=[Diagnostics.Stopwatch]::StartNew(); $s=Wait-YumProgramClose -Process $p -Window $w -Seconds 6; $a=$t.Elapsed.TotalSeconds
    Assert-That ($s -eq 'Asking' -and $a -ge 0.9 -and $a -lt 4) ('It asks: seen after {0:N1} s, not cut short.' -f $a)
    $form.Enabled=$true; $script:Ticks=0; $beat=New-Object Windows.Threading.DispatcherTimer; $beat.Interval=[TimeSpan]::FromMilliseconds(50); $beat.Add_Tick({ $script:Ticks++ }); $beat.Start()
    $t.Restart(); $s=Wait-YumProgramClose -Process $p -Window $w -Seconds 2; $a=$t.Elapsed.TotalSeconds; $beat.Stop()
    Assert-That ($s -eq 'Open' -and $a -ge 1.9) ('Still open: the whole time is given ({0:N1} s).' -f $a); Assert-That ($script:Ticks -ge 8) ('YUMRAM''s window kept working meanwhile ({0} beats).' -f $script:Ticks)
    $unlock=New-Object Windows.Threading.DispatcherTimer; $unlock.Interval=[TimeSpan]::FromMilliseconds(400); $unlock.Add_Tick({ $unlock.Stop(); $form.Enabled=$true }); $form.Enabled=$false; $unlock.Start()
    $s=Wait-YumProgramClose -Process $p -Window $w -Seconds 2; Assert-That ($s -eq 'Open') 'Locked for a moment only (saving): not a question.'
    $end=New-Object Windows.Threading.DispatcherTimer; $end.Interval=[TimeSpan]::FromMilliseconds(500); $end.Add_Tick({ $end.Stop(); $p.StandardInput.WriteLine() }); $end.Start()
    $t.Restart(); $s=Wait-YumProgramClose -Process $p -Window $w -Seconds 10; Assert-That ($s -eq 'Closed' -and $t.Elapsed.TotalSeconds -lt 8) 'Closed: the wait ends at once.'
    # ---- 3
    Assert-That ((Get-Command Show-YumEndTaskQuestion).Definition -match "MessageBox\]::Show\(.*'No'\) -eq") 'The real question: No is preselected.'   # it opens a window: not run here
    foreach($st in 'Asking','Open','Another','Hung','Hidden','NoWindow'){ $q=Get-YumEndTaskQuestion -Name 'Notes' -State $st; Assert-That ($q -match '^(One window of )?Notes ' -and $q -match 'Force it to close anyway\? Anything not saved in it is lost\.$') $st; Assert-That (($q -match 'whether to save') -eq ($st -in 'Asking','Open','Another')) ('{0}: {1}' -f $st,$q) }
    $script:Asked=@(); $script:Answer=$false; $script:Meanwhile=$null
    function Show-YumEndTaskQuestion { param([string]$Text) $script:Asked+=$Text; if($script:Meanwhile){ $script:Meanwhile.StandardInput.WriteLine(); [void]$script:Meanwhile.WaitForExit(5000) }; return $script:Answer }
    $script:State='Asking'; function Wait-YumProgramClose { param($Process,$Window,$Seconds) $script:State }
    $p=New-Waiter; $all.Add($p); $r=Complete-YumEndTask -Process $p -Name 'Notes'
    Assert-That (-not $r.Success -and -not $p.HasExited -and $script:Asked.Count -eq 1 -and $script:Asked[0] -match 'is asking you something' -and $r.Reason -match 'waiting for your answer') ('No: it is left alone: {0}' -f $r.Reason)
    $script:Meanwhile=$p; $r=Complete-YumEndTask -Process $p -Name 'Notes'; Assert-That ($r.Success -and $r.Reason -match 'closed normally') 'The person answered the program while the question was open: closed, no error.'
    $script:Meanwhile=$null; $script:Answer=$true; $p=New-Waiter; $all.Add($p); $r=Complete-YumEndTask -Process $p -Name 'Notes'; Assert-That ($r.Success -and $p.WaitForExit(5000) -and $r.Reason -match 'force-ended') 'Yes: it is closed.'
    $script:State='Closed'; $n=$script:Asked.Count; $r=Complete-YumEndTask -Process $p -Name 'Notes'; Assert-That ($r.Success -and $script:Asked.Count -eq $n) 'Closed by itself: no second question.'
    $script:Yum['EndTaskBusy']=$true; $r=Invoke-YumEndTask -Process $p; Assert-That (-not $r.Success -and $r.Reason -match 'still waiting') 'Not twice at the same time.'; $script:Yum['EndTaskBusy']=$false
    # ---- 4: the real function, only its message box is a stand-in
    $def=(Get-Command Invoke-YumEndTask).Definition; $box='[System.Windows.MessageBox]::Show('; Assert-That ($def.Contains($box)) 'The first question is a message box.'
    ${function:Invoke-YumEndTask}=[scriptblock]::Create($def.Replace($box,'$script:First.Show('))
    function Test-YumProtectedProcess { param($Process,$ForegroundPid,$GamePid) $false }
    function Get-YumSnapshotCopy { $null }
    $script:Yum['Window']=$null; $script:FirstAsked=0; $script:FirstAnswer=[System.Windows.MessageBoxResult]::No; $script:Closing=0
    $script:First=New-Object psobject; Add-Member -InputObject $script:First -MemberType ScriptMethod -Name Show -Value { $script:FirstAsked++; $script:ClosingAtQuestion=$script:Closing; $script:FirstAnswer }
    function Complete-YumEndTask { param($Process,$Name) $script:Closing++; [pscustomobject]@{Success=$true;Reason='went on'} }
    $p=New-Waiter; $all.Add($p); $r=Invoke-YumEndTask -Process $p
    Assert-That ($script:FirstAsked -eq 1 -and $script:Closing -eq 0 -and -not $r.Success -and $r.Reason -eq 'Cancelled' -and -not $p.HasExited) ('Nothing happens before the first yes: asked {0}, closing {1}, {2}' -f $script:FirstAsked,$script:Closing,$r.Reason)
    $script:FirstAnswer=[System.Windows.MessageBoxResult]::Yes; $r=Invoke-YumEndTask -Process $p
    Assert-That ($script:FirstAsked -eq 2 -and $script:ClosingAtQuestion -eq 0 -and $script:Closing -eq 1 -and $r.Reason -eq 'went on') 'Only a yes goes on.'
    $src=[IO.File]::ReadAllText((Join-Path $repo 'UI\Dialogs.ps1')); Assert-That ($src -match "'YUMRAM - Confirm Force End','YesNo','Warning','No'\)" -and $src -notmatch 'Start-Sleep -Milliseconds 700') 'No is the default answer; no fixed 0.7 seconds.'
}finally{ foreach($x in $all){ try{ if(-not $x.HasExited){ $x.Kill() } }catch{} }; $form.Dispose(); $form2.Dispose() }
'EndTaskTest passed: a program that asks "Save changes?" gets its time, and the person is told.'
