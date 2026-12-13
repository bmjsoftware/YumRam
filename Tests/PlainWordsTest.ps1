#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (group 7 spec, part 4): say what happened in words people use, and give the button that helps. No Windows
# codes, API names, hashes, "PID", "WS", "Shortfall" or "candidates" on screen; every failure has Try again (or a fix)
# and Copy details; no "check YUMRAM.log" without a button. Nothing here is shown on screen or put on the clipboard.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase

# --- sizes and the automatic-care line
Assert-That ((Format-YumMemoryAmount 0.293) -eq ('{0:N0} MB' -f 300.032) -and (Format-YumMemoryAmount 1.8) -eq ('{0:N1} GB' -f 1.8)) 'Sizes: MB under 1 GB, GB from 1 GB.'
$s=Format-YumCleanupSummary -Result ([pscustomobject]@{Success=$true;Skipped=$false;TargetReached=$false;AvailableImprovementGB=1.8;TargetShortfallGB=0.293;AfterAvailableGB=3;StopReason='Adaptive cleanup stalled; entering configured fallback.'})
Assert-That ($s -eq ('Automatic care: Freed {0} · {1} still to free.' -f (Format-YumMemoryAmount 1.8),(Format-YumMemoryAmount 0.293))) ("Freed / still to free (got '{0}')." -f $s)
$s=Format-YumCleanupSummary -Result ([pscustomobject]@{Success=$true;Skipped=$false;TargetReached=$true;AvailableImprovementGB=0.5;TargetShortfallGB=0;AfterAvailableGB=6.2})
Assert-That ($s -match '^Automatic care: goal reached' -and $s -match 'freed') ("Goal reached (got '{0}')." -f $s)
Assert-That ((Format-YumCleanupSummary -Result ([pscustomobject]@{Success=$false;Skipped=$false;Reason='NtSetSystemInformation 0xC0000061'})) -notmatch '0x|Nt') 'A failure shows no code.'
Assert-That ((Format-YumCleanupSummary -Result ([pscustomobject]@{Success=$true;Skipped=$true;Reason='x'})) -eq 'Automatic care: nothing to do right now.') 'Nothing to do.'
foreach($m in 'Safe','Balanced','Aggressive'){ $h=Get-YumModeHelpText -Mode $m; Assert-That ($h -and $h -notmatch '(?i)candidate|pass') ("Mode help for {0} in plain words: {1}" -f $m,$h) }

# --- errors in one plain sentence
$denied=New-Object UnauthorizedAccessException('Access to the path ''C:\Windows\x'' is denied.')
Assert-That ((ConvertTo-YumPlainError $denied) -match '^Windows didn''t allow this without administrator rights') 'Access denied: administrator rights, in plain words.'
$com=New-Object System.Runtime.InteropServices.COMException('The operation failed. (Exception from HRESULT: 0x80004005)',-2147467259)
$plain=ConvertTo-YumPlainError $com
Assert-That ($plain -notmatch '0x' -and $plain -match 'The operation failed') ("Codes are taken out (got '{0}')." -f $plain)
Assert-That ((ConvertTo-YumPlainError 'Couldn''t save the file.') -eq 'Couldn''t save the file.') 'YUMRAM''s own sentences pass through.'
$d=Get-YumErrorDetails -ErrorInfo $com -Context 'Testing'
Assert-That ($d -match 'COMException \(0x80004005\)' -and $d -match 'Testing' -and $d -match '^YUMRAM ') 'Copy details carries the code, the type and what YUMRAM was doing.'
Assert-That (-not (Copy-YumDetails -Text '')) 'Nothing to copy: nothing copied.'

# --- the problem window: [Copy details] ... [Try again] [Close]
$w=New-YumProblemWindow -Heading 'Free RAM didn''t start.' -Message 'Nothing was changed.' -ActionText 'Try again' -Details 'details'
$ok=$w.FindName('Ok'); $cancel=$w.FindName('Cancel'); $copy=$w.FindName('CopyDetails')
Assert-That ([string]$ok.Content -eq 'Try again' -and $ok.Visibility -eq 'Visible' -and -not $ok.IsDefault) 'Try again is the main button.'
Assert-That ([string]$cancel.Content -eq 'Close' -and $cancel.IsDefault -and $cancel.IsCancel) 'Enter and Esc close it (closing does nothing).'
Assert-That ($null -ne $copy -and [string]$copy.Content -eq 'Copy details' -and [string]$copy.Tag -eq 'details') 'Copy details is there, with the details.'
$w.Close()
$w=New-YumProblemWindow -Heading 'x'
Assert-That ($w.FindName('Ok').Visibility -eq 'Collapsed' -and $null -eq $w.FindName('CopyDetails')) 'Without an action or details: just Close.'
$w.Close()
# Show-YumProblem: runs the action with its argument only after the button; a broken window falls back to a toast.
$script:Ran=$null
function New-YumProblemWindow { param($Title,$Heading,$Message,$ActionText,$Details) $o=[pscustomobject]@{Owner=$null}; $o | Add-Member -MemberType ScriptMethod -Name ShowDialog -Value { $true }; return $o }
Assert-That (Show-YumProblem -Heading 'Test' -ErrorInfo $com -ActionText 'Try again' -OnAction { param($a) $script:Ran=$a } -ActionArgument 'arg') 'The button answer comes back.'
Assert-That ($script:Ran -eq 'arg') 'Try again ran, with its argument.'
function New-YumProblemWindow { throw 'no window in this test' }
function Show-YumToast { param($Text,$Kind) $script:Toast=$Text }
$script:Ran=$null; $script:Toast=''
Assert-That (-not (Show-YumProblem -Heading 'Test 2' -ActionText 'Try again' -OnAction { $script:Ran='yes' })) 'No window: no action.'
Assert-That ($null -eq $script:Ran -and $script:Toast -eq 'Test 2') 'No window: the sentence still shows (toast).'

# --- the places in the spec (files of this change)
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
Assert-That ($mw -notmatch 'check YUMRAM\.log' -and $mw -match "Show-YumProblem -Heading 'Free RAM didn''t start\.'[^\r\n]*-ActionText 'Try again'") 'Free RAM failure: a sentence and Try again, not "check YUMRAM.log".'
Assert-That ($mw -notmatch "'[^'\r\n]*(WS reduced|Shortfall|trim candidates|candidates only|follow-up pass)[^'\r\n]*'") 'Overview: no WS / Shortfall / candidates / passes.'
$hp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1'))
Assert-That ($hp -notmatch 'see the log' -and @([regex]::Matches($hp,"Show-YumProblem -Heading 'The (health check|speed test|stability test) stopped before it finished\.'")).Count -eq 3) 'Health page: three failures with Try again.'
foreach($f in 'UI\GameLaunchDialog.ps1','UI\GameCpuProfilesDialog.ps1'){ $x=[IO.File]::ReadAllText((Join-Path $repoRoot $f)); Assert-That ($x -notmatch 'Details are in the log' -and $x -match "Show-YumProblem -Heading '[^']+couldn''t open\.'") "${f}: Try again instead of ""details are in the log""." }
$mr=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\MemoryReclaim.ps1')); $na=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Native.ps1'))
Assert-That ($mr -notmatch "Reason=\(?'[^']*(NTSTATUS|NtSet|Win32 \{)" -and $mr -notmatch 'Reason=\$_\.Exception\.Message' -and $na -notmatch "Reason='SetProcessWorkingSetSizeEx") 'Reclaim rows: no NTSTATUS or API names.'
$up=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Updates.ps1'))
Assert-That ($up -notmatch "throw \('The download does not match its (published|signed) SHA-256 \((expected|signed) \{0\}" -and $up -match "throw 'The update download was damaged, so YUMRAM didn''t install it\.") 'A damaged update download: no hashes on screen.'
# Still to change in files another change owns (5.28.8): take a file off once no sentence in it sends you to the log.
$pending=@('UI\Dialogs.ps1','UI\DiskCleanupPage.ps1','Core\Scanner.ps1')
foreach($f in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'Core') -Filter *.ps1 -File){
    $rel=$f.FullName.Substring($repoRoot.Length+1); $x=((([IO.File]::ReadAllText($f.FullName)) -split "?
") | Where-Object { $_.Trim() -notmatch '^#' }) -join "
"   # whole-line comments are not on screen
    $has=($x -match "['""][^'""\r\n]*\s[^'""\r\n]*(?i:YUMRAM\.log|see the log|in the log)")   # a sentence that sends you to the log
    if($rel -in $pending){ Assert-That $has ("{0} has no ""check YUMRAM.log"" left - take it off the pending list in this test." -f $rel); continue }
    Assert-That (-not $has) ("{0} still says ""check YUMRAM.log"" without a button." -f $rel)
}
'PlainWordsTest passed.'
