#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-059): "Close program" waited 0.7 seconds and then offered to force the program closed, also while it was asking
# "Save changes?", without a word about that question.
#  1  what a program is doing is recognised: closed, asking, no window, just open
#  2  the wait ends when it closes or asks, and never freezes YUMRAM's window
#  3  force is offered only with the reason, never happens without a yes, and not when the program closed meanwhile
# Uses a window of this test that is never shown, and a command line that waits; no program of the person is touched.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
Add-Type -AssemblyName PresentationFramework,System.Windows.Forms; . (Join-Path $repo 'UI\Dialogs.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function New-Waiter{ $i=New-Object Diagnostics.ProcessStartInfo("$env:windir\System32\cmd.exe",'/c pause'); $i.UseShellExecute=$false; $i.CreateNoWindow=$true; $i.RedirectStandardInput=$true; $i.RedirectStandardOutput=$true; [Diagnostics.Process]::Start($i) }
$form=New-Object Windows.Forms.Form; $w=$form.Handle; $all=New-Object Collections.Generic.List[object]
try{
    # ---- 1
    $p=New-Waiter; $all.Add($p)
    Assert-That ((Get-YumCloseState -Process $p -Window $w) -eq 'Open') 'A window that takes input: open.'
    $form.Enabled=$false; Assert-That ((Get-YumCloseState -Process $p -Window $w) -eq 'Asking') 'A window locked by its own question: asking.'
    Assert-That ((Get-YumCloseState -Process $p -Window ([IntPtr]::Zero)) -eq 'NoWindow') 'No window.'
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
    foreach($st in 'Asking','Open','Hung','NoWindow'){ $q=Get-YumEndTaskQuestion -Name 'Notes' -State $st; Assert-That ($q -match '^Notes ' -and $q -match 'Force it to close anyway\? Anything not saved in it is lost\.$') $st; Assert-That (($q -match 'whether to save') -eq ($st -in 'Asking','Open')) ('{0}: {1}' -f $st,$q) }
    $script:Asked=@(); $script:Answer=$false; $script:Meanwhile=$null
    function Show-YumEndTaskQuestion { param([string]$Text) $script:Asked+=$Text; if($script:Meanwhile){ $script:Meanwhile.StandardInput.WriteLine(); [void]$script:Meanwhile.WaitForExit(5000) }; return $script:Answer }
    $script:State='Asking'; function Wait-YumProgramClose { param($Process,$Window,$Seconds) $script:State }
    $p=New-Waiter; $all.Add($p); $r=Complete-YumEndTask -Process $p -Name 'Notes'
    Assert-That (-not $r.Success -and -not $p.HasExited -and $script:Asked.Count -eq 1 -and $script:Asked[0] -match 'is asking you something' -and $r.Reason -match 'waiting for your answer') ('No: it is left alone: {0}' -f $r.Reason)
    $script:Meanwhile=$p; $r=Complete-YumEndTask -Process $p -Name 'Notes'; Assert-That ($r.Success -and $r.Reason -match 'closed normally') 'The person answered the program while the question was open: closed, no error.'
    $script:Meanwhile=$null; $script:Answer=$true; $p=New-Waiter; $all.Add($p); $r=Complete-YumEndTask -Process $p -Name 'Notes'; Assert-That ($r.Success -and $p.WaitForExit(5000) -and $r.Reason -match 'force-ended') 'Yes: it is closed.'
    $script:State='Closed'; $n=$script:Asked.Count; $r=Complete-YumEndTask -Process $p -Name 'Notes'; Assert-That ($r.Success -and $script:Asked.Count -eq $n) 'Closed by itself: no second question.'
    $script:Yum['EndTaskBusy']=$true; $r=Invoke-YumEndTask -Process $p; Assert-That (-not $r.Success -and $r.Reason -match 'still waiting') 'Not twice at the same time.'; $script:Yum['EndTaskBusy']=$false
    $src=[IO.File]::ReadAllText((Join-Path $repo 'UI\Dialogs.ps1')); Assert-That ($src -match "'YUMRAM - Confirm Force End','YesNo','Warning','No'\)" -and $src -notmatch 'Start-Sleep -Milliseconds 700') 'No is the default answer; no fixed 0.7 seconds.'
}finally{ foreach($x in $all){ try{ if(-not $x.HasExited){ $x.Kill() } }catch{} }; $form.Dispose() }
'EndTaskTest passed: a program that asks "Save changes?" gets its time, and the person is told.'
