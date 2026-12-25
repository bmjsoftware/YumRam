#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (lines 185, 235, 250): the ransomware guard asks in its own window. Neither answer is given by Enter, by Esc or by a key
# pressed a moment before; the buttons work only after a quiet second in front. An alarm that comes while the question is open is
# written to the log and said in the window at once. The window is built here, not shown; nothing is paused and no sound is played.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
Initialize-YumTheme

# Stand-ins for what reaches outside the window: the log, bringing to the front (with its sound), the answer's action, the toast.
$script:Log=New-Object System.Collections.Generic.List[string]; $script:Front=0; $script:Done=New-Object System.Collections.Generic.List[string]
function Write-YumLog { param([string]$Message) $script:Log.Add($Message) }
$realFront=${function:Set-YumRansomFront}; $script:Yum['RansomWindow']=$null; & $realFront   # Set-YumRansomFront itself: with no question open it does nothing
function Set-YumRansomFront { param([switch]$Sound) $script:Front++ }
function Invoke-YumRansomIncidentAction { param($Incident,[string]$Action) $script:Done.Add(('{0}:{1}' -f $Action,$Incident.Name)); return [pscustomobject]@{Success=$true;Message='done'} }
function Show-YumToast { param([string]$Text,[string]$Kind) }
function New-Alarm {
    param([int]$ProcId=4242,[string]$Name='notes.exe',[bool]$Paused=$true,[string]$Reason='changed a protected decoy file',[string[]]$Others=@(),[bool]$Restored=$false,[string]$Suspect='')
    return [pscustomobject]@{Pid=$ProcId;StartTime=[long]($ProcId*10);Name=$Name;ExePath=$(if($Name){'C:\Tools\'+$Name}else{''});Paused=$Paused;Reason=$Reason;File='C:\Users\Example\Documents\~keep-1.docx'
        Others=$Others;Restored=$Restored;SuspectName=$Suspect;SuspectPath=$(if($Suspect){'C:\Tools\'+$Suspect}else{''});How='had the file open'}
}
function Get-BoxText($Box){ return (New-Object Windows.Documents.TextRange($Box.Document.ContentStart,$Box.Document.ContentEnd)).Text.Trim() }
function Send-Click($Button){ $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
$endText='YUMRAM ends the program and moves its file to quarantine if it can. You can put the file back later. Anything not saved in the program is lost.'
$goText='only if you know this program and trust it. If it''s the one changing your files, it goes on doing that.'

# 1. The words (Get-YumRansomQuestion), each case its own.
$q=Get-YumRansomQuestion -Incident (New-Alarm -Others 'sync.exe','backup.exe')
Assert-That ($q.Heading -ceq 'YUMRAM paused a program: notes.exe' -and $q.Path -ceq 'C:\Tools\notes.exe') ('Heading and file: {0}' -f $q.Heading)
Assert-That ($q.Body[0] -ceq 'Something changed a protected decoy file in C:\Users\Example\Documents. Ransomware does this while it locks your files. YUMRAM paused notes.exe because it had one of these files open. It may only have been reading the file, as backup and sync programs do. It stays paused until you choose.') ('What happened: {0}' -f $q.Body[0])
Assert-That ($q.Body.Count -eq 2 -and $q.Body[1] -ceq 'These programs also had one of the files open, and YUMRAM didn''t pause them: sync.exe, backup.exe') 'The other programs that had the file open are named.'
Assert-That ($q.Choices.Count -eq 2 -and $q.Choices[0].Action -eq 'End' -and $q.Choices[0].Button -ceq 'End it' -and $q.Choices[0].Text -ceq $endText -and $q.Choices[1].Action -eq 'Resume' -and $q.Choices[1].Button -ceq 'Let it carry on' -and $q.Choices[1].Text -ceq $goText) 'Both answers say what they do.'
$many=Get-YumRansomQuestion -Incident (New-Alarm -Others 'a.exe','b.exe','c.exe','d.exe','e.exe','f.exe','g.exe')
Assert-That ($many.Body[1].EndsWith('didn''t pause them: a.exe, b.exe, c.exe, d.exe, e.exe and 2 more')) ('At most five names: {0}' -f $many.Body[1])
$alone=Get-YumRansomQuestion -Incident (New-Alarm); Assert-That ($alone.Body.Count -eq 1) 'Without other programs that sentence is left out.'
$run=Get-YumRansomQuestion -Incident (New-Alarm -Paused $false)
Assert-That ($run.Heading -ceq 'Something is changing your files, and YUMRAM couldn''t pause this program: notes.exe' -and $run.Body[0].Contains(' notes.exe had one of these files open. ') -and $run.Body[0].EndsWith('It''s still running.') -and $run.Body[0] -notmatch 'YUMRAM paused|stays paused' -and $run.Choices[1].Button -ceq 'Leave it running') ('A program that couldn''t be paused is never called paused: {0}' -f $run.Body[0])
foreach($why in '','acted like ransomware'){
    $old=Get-YumRansomQuestion -Incident (New-Alarm -Restored $true -Reason $why)
    Assert-That ($old.Heading -ceq 'This program is still paused: notes.exe' -and $old.Body.Count -eq 1 -and $old.Body[0] -ceq 'It stays paused until you choose.') ('A pause from before without its reason gets a clean question: {0}' -f ($old.Body -join ' / '))
}
$none=Get-YumRansomQuestion -Incident (New-Alarm -ProcId 0 -Name '' -Paused $false -Suspect 'busy.exe')
Assert-That ($none.Heading -ceq 'Something is changing your files' -and @($none.Choices).Count -eq 0 -and $none.Body[0] -match 'so nothing was paused\.$' -and $none.Body[1] -match 'busy\.exe' -and $none.Body[2] -match 'Full scan') 'With no program known, nothing is offered to end.'
$plain=Get-YumRansomIncidentText -Incident (New-Alarm)
Assert-That ($plain.Contains('End it: '+$endText) -and $plain.Contains('Let it carry on: '+$goText) -and $plain.StartsWith('YUMRAM paused a program: notes.exe')) 'The same question as plain text.'

# 2. The message beside the clock (Get-YumRansomNotice).
$n=Get-YumRansomNotice -Incident (New-Alarm); Assert-That ($n.Title -ceq 'YUMRAM paused a program' -and $n.Text -ceq 'Something is changing your files the way ransomware does. YUMRAM paused notes.exe. Open YUMRAM to choose what happens.') 'Notice: paused.'
$n=Get-YumRansomNotice -Incident (New-Alarm -Paused $false); Assert-That ($n.Title -ceq 'YUMRAM couldn''t pause a program' -and $n.Text -ceq 'Something is changing your files the way ransomware does, and notes.exe is still running. Open YUMRAM to choose what happens.') 'Notice: not paused.'
$n=Get-YumRansomNotice -Incident (New-Alarm -ProcId 0 -Name '' -Paused $false); Assert-That ($n.Title -ceq 'Something is changing your files' -and $n.Text -ceq 'It looks like ransomware. YUMRAM doesn''t know which program it is, and nothing was paused. Open YUMRAM to see what to do.') 'Notice: program not known.'
Assert-That ($null -eq (Get-YumRansomNotice -Incident (New-Alarm -Restored $true))) 'A program still paused from before gets its question, no new notice.'

# 3. When the buttons work (Test-YumRansomReady, Set-YumRansomActive, Test-YumRansomClick). The clock stands; Shift moves it.
$st=@{Watch=(New-Object Diagnostics.Stopwatch);Shift=5000;Since=0;Active=$false;Ready=$false;Press=$false;PressOk=$false}
Assert-That (-not (Test-YumRansomReady -St $st)) 'Not in front: no.'
Set-YumRansomActive -St $st -Active $true
$st.Shift=5400; Assert-That (-not (Test-YumRansomReady -St $st -Press)) 'A press 0.4 s after it came to the front doesn''t count.'
$st.Shift=6300; Assert-That (-not (Test-YumRansomReady -St $st -Press)) 'A press 0.9 s after the last press doesn''t count either: the second starts again.'
$st.Shift=6900; Assert-That (-not (Test-YumRansomReady -St $st)) 'Still inside the second.'
$st.Shift=7300; Assert-That (Test-YumRansomReady -St $st -Press) 'After a quiet second a press counts.'
$st.Shift=7310; Assert-That (Test-YumRansomReady -St $st -Press) 'From then on they work.'
$st.Press=$true; $st.PressOk=$false; Assert-That (-not (Test-YumRansomClick -St $st)) 'A press that began too early gives no answer, even when it ends later.'
$st.PressOk=$true; Assert-That (Test-YumRansomClick -St $st) 'A press that began in time does.'
Set-YumRansomActive -St $st -Active $false; Assert-That (-not $st.Press -and -not (Test-YumRansomClick -St $st)) 'Something else in front: the buttons stop working.'
$st.Shift=8000; Set-YumRansomActive -St $st -Active $true
$st.Shift=8999; Assert-That (-not (Test-YumRansomClick -St $st)) 'Back in front: the second starts again, also for a screen reader''s press.'
$st.Shift=9000; Assert-That (Test-YumRansomClick -St $st) 'A screen reader''s press counts after the second.'

# 4. The window (New-YumRansomWindow; its text is filled by Set-YumRansomText).
$inc=New-Alarm -Others 'sync.exe'; $q=Get-YumRansomQuestion -Incident $inc
$w=New-YumRansomWindow -Incident $inc -Question $q; $script:Yum['RansomWindow']=$w; $script:Yum['RansomDialogOpen']=$true
$end=$w.FindName('End'); $go=$w.FindName('Resume'); $body=$w.FindName('Body'); $ws=$w.Tag
Assert-That ($w.Title -ceq 'YUMRAM ransomware guard' -and $w.ShowInTaskbar -and $w.MaxHeight -le [Windows.SystemParameters]::WorkArea.Height) 'It has its own taskbar button and fits on the screen.'
Assert-That (-not $end.IsDefault -and -not $end.IsCancel -and -not $go.IsDefault -and -not $go.IsCancel) 'Neither Enter nor Esc is an answer.'
Assert-That ([object]::ReferenceEquals($end.Style,$go.Style) -and $end.MinWidth -eq $go.MinWidth -and [string]$end.Content -ceq 'End it' -and [string]$go.Content -ceq 'Let it carry on') 'Both buttons look alike.'
Assert-That ([Windows.Automation.AutomationProperties]::GetHelpText($end) -ceq 'YUMRAM ends the program and moves its file to quarantine if it can.' -and [Windows.Automation.AutomationProperties]::GetHelpText($go) -ceq 'If it''s the one changing your files, it goes on doing that.') 'A screen reader says with each button what it does.'
$shown=Get-BoxText $body
Assert-That ($body.IsReadOnly -and [Windows.Automation.AutomationProperties]::GetName($body) -ceq $q.Heading -and $shown.StartsWith($q.Heading) -and $shown.Contains('C:\Tools\notes.exe') -and $shown.Contains($q.Body[0]) -and $shown.Contains('sync.exe') -and $shown.Contains('End it: '+$endText) -and $shown.Contains('Let it carry on: '+$goText)) ('The whole question stands in one text that can be read with the keyboard: {0}' -f $shown)
$w.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.FrameworkElement]::LoadedEvent)))
Assert-That ([object]::ReferenceEquals([Windows.Input.FocusManager]::GetFocusedElement($w),$body)) 'The keyboard starts in the text, on neither button.'
Send-Click $end; Assert-That ($script:Done.Count -eq 0 -and -not $ws.Answered) 'A click while the window isn''t in front does nothing.'
Set-YumRansomActive -St $ws -Active $true
Send-Click $end; Assert-That ($script:Done.Count -eq 0 -and -not $ws.Answered) 'A click in the first second does nothing.'
$w.Close(); Assert-That ([object]::ReferenceEquals($script:Yum['RansomWindow'],$w) -and [bool]$script:Yum['RansomDialogOpen'] -and -not $ws.Answered) 'Closing the window is no answer: it stays.'

# 5. Alarms while the question is open (Receive-YumRansomAlarms, Write-YumRansomAlarm, Add-YumRansomAlarm).
$script:YumRansomGuard=[pscustomobject]@{Incidents=(New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]')}; $script:Yum['RansomPending']=$null
$ws.Shift=1500; $ws.Press=$true; $ws.PressOk=$true; [Windows.Input.FocusManager]::SetFocusedElement($w,$null)
$script:YumRansomGuard.Incidents.Enqueue((New-Alarm -ProcId 5151 -Name 'second.exe' -Others 'sync.exe')); Receive-YumRansomAlarms
$alarm=$w.FindName('Alarm')
Assert-That (@($script:Log | Where-Object { $_ -match '^Ransomware guard alarm: second\.exe ' }).Count -eq 1 -and @($script:Log | Where-Object { $_ -match 'not paused: sync\.exe' }).Count -eq 1) 'The alarm is in the log when it happens, with the other programs.'
Assert-That ($script:Yum['RansomPending'].Count -eq 1 -and $w.FindName('AlarmBox').Visibility -eq 'Visible' -and (Get-BoxText $alarm) -ceq 'There''s been another alarm. YUMRAM also paused second.exe and asks you about it next.') ('It is said in the open window: {0}' -f (Get-BoxText $alarm))
Assert-That ([Windows.Automation.AutomationProperties]::GetName($alarm) -ceq 'There''s been another alarm.' -and [object]::ReferenceEquals([Windows.Input.FocusManager]::GetFocusedElement($w),$alarm) -and $script:Front -eq 1) 'The keyboard goes to the new sentence and the window asks for the front.'
Send-Click $end; Assert-That ($script:Done.Count -eq 0 -and -not $ws.Answered) 'A press that was going on when the alarm came gives no answer.'
$ws.Press=$false; [Windows.Input.FocusManager]::SetFocusedElement($w,$null)
$script:YumRansomGuard.Incidents.Enqueue((New-Alarm -ProcId 6161 -Name 'third.exe')); Receive-YumRansomAlarms
Assert-That ($script:Yum['RansomPending'].Count -eq 2 -and (Get-BoxText $alarm) -match 'also paused second\.exe' -and $null -eq [Windows.Input.FocusManager]::GetFocusedElement($w)) 'The same sentence again leaves the keyboard where it is: the next question is still second.exe.'
foreach($i in 1..3){ $script:YumRansomGuard.Incidents.Enqueue((New-Alarm -ProcId 0 -Name '' -Paused $false -Suspect 'busy.exe')) }; Receive-YumRansomAlarms
Assert-That ((Get-BoxText $alarm) -ceq 'There''s been another alarm, and nothing was paused this time. Your files may still be changing. Once you answer here, YUMRAM shows you what it found.' -and [object]::ReferenceEquals([Windows.Input.FocusManager]::GetFocusedElement($w),$alarm)) ('An alarm with nothing paused is said as such: {0}' -f (Get-BoxText $alarm))
Assert-That ($script:Yum['RansomPending'].Count -eq 3 -and @($script:Log | Where-Object { $_ -match '^Ransomware guard alarm: ' }).Count -eq 5) 'Three alarms without a known program: all in the log, one question.'
$script:YumRansomGuard.Incidents.Enqueue((New-Alarm -ProcId 7171 -Name 'fourth.exe')); Receive-YumRansomAlarms
Assert-That ((Get-BoxText $alarm) -match 'nothing was paused this time') 'That sentence stays when a paused program follows.'
Assert-That (-not (Confirm-YumExitWithPausedPrograms -Ask { param($i) throw 'asked a second question' })) 'Exit while the question is open: YUMRAM stays open and shows the question.'
$script:YumRansomGuard=$null

# 6. The answer (Complete-YumRansomQuestion).
Send-Click $go
Assert-That ($script:Done.Count -eq 1 -and $script:Done[0] -ceq 'Resume:notes.exe' -and $ws.Answered -and $null -eq $script:Yum['RansomWindow'] -and -not [bool]$script:Yum['RansomDialogOpen']) ('After a quiet second in front the answer is taken, once: {0}' -f ($script:Done -join ','))
Send-Click $end; Assert-That ($script:Done.Count -eq 1) 'A second press after the answer does nothing.'

# 7. A program that isn't known: one button, nothing to end.
$inc=New-Alarm -ProcId 0 -Name '' -Paused $false; $w=New-YumRansomWindow -Incident $inc -Question (Get-YumRansomQuestion -Incident $inc); $script:Yum['RansomWindow']=$w
Assert-That ($w.FindName('End').Visibility -eq 'Collapsed' -and [string]$w.FindName('Resume').Content -ceq 'OK' -and -not $w.FindName('Resume').IsDefault) 'Only OK is offered.'
Assert-That (Confirm-YumExitWithPausedPrograms -Ask { param($i) 'Keep' }) 'That window doesn''t keep YUMRAM from closing.'
Set-YumRansomActive -St $w.Tag -Active $true; $w.Tag.Shift=1500; Send-Click $w.FindName('Resume')
Assert-That ($script:Done.Count -eq 1 -and $null -eq $script:Yum['RansomWindow']) 'OK closes it and does nothing else.'

# 8. In the files.
$ps=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\RansomGuard.ps1')); $cs=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\RansomGuard.cs'))
$sh=[regex]::Match($ps,'(?s)function Show-YumRansomIncident \{.*?\n\}').Value
Assert-That ($sh -and $sh -notmatch 'YesNo' -and $sh -notmatch 'MainWindow' -and $sh.Contains("'YUMRAM ransomware guard','OK','Warning'")) 'No Yes / No box is left, and YUMRAM''s main window isn''t opened over what you are doing.'
Assert-That ($cs.Contains('if (!Eligible(h.Key) || HasLease(h.Key, h.Value)) return false;') -and $cs.Contains('if (!Eligible(h.Key) || HasLease(h.Key, h.Value) || (h.Key == inc.Pid && h.Value == inc.StartTime)) continue;')) 'A program that is paused already is not picked a second time.'
Assert-That ($ps -notmatch 'put it back later\)' -and $ps -notmatch 'it is yours - let it carry on') 'The old Yes / No words are gone.'
Write-Host 'GuardQuestionTest passed.'
