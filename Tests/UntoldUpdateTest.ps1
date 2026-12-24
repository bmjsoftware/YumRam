#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (D-048, D-065): nobody is left without a word when an update didn't finish or YUMRAM.exe is gone.
#  1. YUMRAM.exe missing: seen in YUMRAM's own folder only; said once near the clock and once in the window, after two looks.
#  2. Closing by hand asks first then; the Health check has a line.
#  3. An update that never landed is said at the next start after one try - once, and not on top of the updater's own note.
# In made-up folders; nothing of YUMRAM on this PC is read or changed.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$script:tray=New-Object Collections.ArrayList; $script:toast=New-Object Collections.ArrayList; $script:logged=New-Object Collections.ArrayList
function Show-YumTrayNotice { param([string]$Title,[string]$Text,[switch]$Warning,[string]$OnClick='') [void]$script:tray.Add(('{0}|{1}' -f $Title,$Text)) }
function Show-YumToast { param([string]$Text,[string]$Kind='Ok',[int]$Seconds=4) [void]$script:toast.Add($Text) }
function Write-YumLog { param([string]$Message) [void]$script:logged.Add($Message) }
$t=Join-Path $env:TEMP ('yum-untold-'+[guid]::NewGuid().ToString('N')); $inst=Join-Path $t 'YUMRAM'; New-Item -ItemType Directory "$inst\App","$inst\Launcher" -Force | Out-Null
[IO.File]::WriteAllText("$inst\App\YUMRAM.ps1",'# app')
$exe="$inst\YUMRAM.exe"; $put={ [IO.File]::WriteAllText($exe,'made up') }
$oldDir=$script:Yum.ConfigDirectory; $oldWin=$script:Yum.Window; $oldIcon=$script:Yum.TrayIcon; $oldVer=$script:Yum.Config['Version']
try{
    $script:Yum['InstallRoot']=$inst; $script:Yum.ConfigDirectory=$inst
    # ---- 1. the look
    Assert-That (Test-YumOwnExeMissing) 'YUMRAM.exe is gone from the folder: seen.'
    & $put; Assert-That (-not (Test-YumOwnExeMissing)) 'YUMRAM.exe is there: nothing to say.'
    Remove-Item -LiteralPath $exe
    Assert-That (-not (Test-YumOwnExeMissing -Root "$t\not there")) 'A folder that can''t be reached is no answer.'
    [IO.File]::WriteAllText("$inst\Launcher\YumramLauncher.cs",'// source'); Assert-That (-not (Test-YumOwnExeMissing)) 'A copy of the source code never had a YUMRAM.exe.'; Remove-Item "$inst\Launcher\YumramLauncher.cs"

    $win=[pscustomobject]@{IsVisible=$false;WindowState=[System.Windows.WindowState]::Normal}
    $script:Yum.Window=$win; $script:Yum.TrayIcon='icon'
    $at=[datetime]'2026-12-24T10:00:00'
    Invoke-YumOwnExeWatch -Now $at; Invoke-YumOwnExeWatch -Now $at.AddSeconds(10)
    Assert-That ([int]$script:Yum['OwnExeGone'] -eq 0) 'The first look comes 20 seconds after the start.'
    Invoke-YumOwnExeWatch -Now $at.AddSeconds(21)
    Assert-That ($script:tray.Count -eq 0) 'One look alone says nothing: the file may just be being replaced.'
    Invoke-YumOwnExeWatch -Now $at.AddSeconds(52)
    Assert-That ($script:tray.Count -eq 1 -and $script:tray[0] -match 'YUMRAM\.exe is missing' -and $script:toast.Count -eq 0) 'Hidden: said near the clock.'
    Invoke-YumOwnExeWatch -Now $at.AddSeconds(60); Assert-That ($script:toast.Count -eq 0) 'Still hidden: the window waits.'
    $win.WindowState=[System.Windows.WindowState]::Minimized; $win.IsVisible=$true; Invoke-YumOwnExeWatch -Now $at.AddSeconds(70); Assert-That ($script:toast.Count -eq 0) 'Minimized counts as hidden.'
    $win.WindowState=[System.Windows.WindowState]::Normal; Invoke-YumOwnExeWatch -Now $at.AddSeconds(76)
    Assert-That ($script:toast.Count -eq 1 -and $script:tray.Count -eq 1) 'The window opens: said there too, within seconds.'
    foreach($s in 110,150,600){ Invoke-YumOwnExeWatch -Now $at.AddSeconds($s) }
    Assert-That ($script:toast.Count -eq 1 -and $script:tray.Count -eq 1 -and @($script:logged | Where-Object { $_ -match 'YUMRAM\.exe is missing' }).Count -eq 1) 'Each is said once, and logged once.'
    & $put; Invoke-YumOwnExeWatch -Now $at.AddSeconds(640); Remove-Item -LiteralPath $exe
    Invoke-YumOwnExeWatch -Now $at.AddSeconds(680); Assert-That ($script:tray.Count -eq 1) 'Gone again: again two looks.'
    Invoke-YumOwnExeWatch -Now $at.AddSeconds(720); Assert-That ($script:tray.Count -eq 2 -and $script:toast.Count -eq 2) 'Back and gone again: said again.'
    # Without the tray icon Show-YumTrayNotice keeps it for the window: no second message there.
    $script:Yum.TrayIcon=$null; $script:tray.Clear(); $script:toast.Clear()
    Assert-That ((Send-YumLastingNotice -Key 'Test' -Title 'a' -Text 'b') -and $script:tray.Count -eq 1 -and $script:toast.Count -eq 0) 'Without the tray icon it goes one way only.'
    $script:Yum.TrayIcon='icon'

    # ---- 2. closing by hand, and the Health check
    $script:asked=''
    Assert-That (-not (Confirm-YumExitWithoutExe -Ask { param($x) $script:asked=$x; $false }) -and $script:asked -match 'can''t open it again') 'Missing: closing asks first, and No keeps YUMRAM open.'
    Assert-That (Confirm-YumExitWithoutExe -Ask { param($x) $true }) 'Yes closes.'
    $ast=[Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1')),[ref]$null,[ref]$null)
    $cmd=@($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.CommandElements.Count -eq 3 -and $n.CommandElements[0].Extent.Text -eq '$add' -and $n.CommandElements[1].Extent.Text -eq "'YUMRAM itself'" },$true))
    Assert-That ($cmd.Count -eq 1) 'The Health check has the step.'
    $step=[scriptblock]::Create($cmd[0].CommandElements[2].ScriptBlock.EndBlock.Extent.Text)
    $rows=@(& $step); Assert-That ($rows.Count -eq 1 -and $rows[0].State -eq 'Bad' -and $rows[0].Name -match 'YUMRAM\.exe is missing') 'Missing: one line, "Fix this".'
    & $put; Assert-That (@(& $step).Count -eq 0 -and (Confirm-YumExitWithoutExe -Ask { param($x) throw 'asked' })) 'There: no line and no question.'
    # No text says as a fact who took the file, and the messages fit into Windows' space for them.
    foreach($w in @($script:YumOwnExeWords.Values)+@($rows[0].Text,$rows[0].Advice)){ Assert-That ($w -notmatch '(?i)(Windows Security|Defender|antivirus) (has )?(removed|deleted|took|blocked|quarantined)') "No text names a culprit as a fact: $w" }
    Assert-That ($script:YumOwnExeWords.Title.Length -le 63 -and $script:YumOwnExeWords.Text.Length -le 250) 'The message fits.'

    # ---- 3. an update that never landed
    $script:Yum.Config['Version']='5.29.3'; $script:tray.Clear(); $script:toast.Clear(); $script:Yum['StartNote']=$null
    $p=Get-YumUpdateAttemptsPath; Assert-That ($p -eq "$inst\update-attempts.json") 'The made-up folder is used.'
    $start=(Get-Date).AddMinutes(-3); $try={ param([int]$MinutesAgo) $a=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json; $a.Last=(Get-Date).AddMinutes(-$MinutesAgo).ToString('o'); ($a | ConvertTo-Json) | Set-Content -LiteralPath $p -Encoding UTF8 }
    $again={ $script:Yum['UnfinishedNext']=$null; $script:Yum['UnfinishedUpdate']=$null; $script:Yum['Notice:Unfinished']=$null }
    Assert-That ((Get-YumUnfinishedUpdate -Started $start) -eq '') 'No try: nothing to say.'
    Add-YumUpdateAttempt -Version '5.29.4'
    Assert-That ((Get-YumUnfinishedUpdate -Started $start) -eq '') 'A try of this YUMRAM itself is not over yet.'
    Assert-That ((Get-YumUnfinishedUpdate -Started (Get-Date).AddSeconds(5)) -eq '') 'A try of seconds ago can still be running.'
    & $try 5; Assert-That ((Get-YumUnfinishedUpdate -Started $start) -eq '5.29.4') 'One try of an earlier YUMRAM that never landed is found.'
    & $again; Invoke-YumUnfinishedUpdateWatch -Started $start
    Assert-That ($script:tray.Count -eq 1 -and $script:toast.Count -eq 1 -and $script:toast[0] -match '5\.29\.4' -and $script:toast[0] -match '5\.29\.3') 'Said at the next start after ONE try, with both versions.'
    Invoke-YumUnfinishedUpdateWatch -Started $start -Now (Get-Date).AddMinutes(1); & $again; Invoke-YumUnfinishedUpdateWatch -Started $start
    Assert-That ($script:tray.Count -eq 1 -and $script:toast.Count -eq 1) 'Once, also after another start.'
    Assert-That ([int](Get-YumUpdateAttempts).Count -eq 1) 'The count stays: one failed try is tried again.'
    Add-YumUpdateAttempt -Version '5.29.4'; & $try 5; & $again; $win.IsVisible=$false; Invoke-YumUnfinishedUpdateWatch -Started $start
    Assert-That ($script:tray.Count -eq 2 -and $script:toast.Count -eq 1 -and [int](Get-YumUpdateAttempts).Count -eq 2) 'The second try is counted and said again; hidden, the window waits.'
    $win.IsVisible=$true; Invoke-YumUnfinishedUpdateWatch -Started $start -Now (Get-Date).AddSeconds(30); Assert-That ($script:toast.Count -eq 2) 'Said in the window when it opens.'
    Assert-That ($script:toast[1].Length -le 250) 'It fits into Windows'' message.'
    Add-YumUpdateAttempt -Version '5.29.4'; & $try 5; & $again; $script:Yum['StartNote']='The last update was interrupted, so YUMRAM went back to version 5.29.3.'; Invoke-YumUnfinishedUpdateWatch -Started $start
    Assert-That ($script:tray.Count -eq 2 -and (Get-YumUnfinishedUpdate -Started $start) -eq '') 'The updater''s own note said it already: not twice.'
    $script:Yum['StartNote']=$null; Add-YumUpdateAttempt -Version '5.29.4'; Set-YumUnfinishedUpdateTold; & $try 5
    Assert-That ((Get-YumUnfinishedUpdate -Started $start) -eq '') 'What was said is not said again.'
    Add-YumUpdateAttempt -Version '5.29.4'; & $try 5; $script:Yum.Config['Version']='5.29.4'
    Assert-That ((Get-YumUnfinishedUpdate -Started $start) -eq '' -and -not (Test-Path -LiteralPath $p)) 'An update that landed is no failed one.'
    # A failure YUMRAM said itself, while it stayed open.
    $script:Yum.Config['Version']='5.29.3'; New-Item -ItemType Directory "$t\staged" | Out-Null; [IO.File]::WriteAllText("$t\staged\VERSION",'5.29.4')
    Register-YumUpdaterFailure -Staging "$t\staged" -Message 'Windows security stopped it.'; & $try 5
    Assert-That ((Get-YumUnfinishedUpdate -Started $start) -eq '') 'Said when it happened: not again at the next start.'

    # ---- 4. all of it is wired in
    $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
    Assert-That ($mw -match 'try\{ Invoke-YumOwnExeWatch \}' -and $mw -match 'try\{ Invoke-YumUnfinishedUpdateWatch \}' -and $mw -match '-and \(Confirm-YumExitWithoutExe\)\)\)\{ \$e\.Cancel=\$true \}') 'The window looks, and asks before it closes.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Config.ps1')) -match "if \(\`$t\) \{ \`$script:Yum\['StartNote'\] = \`$t;") 'The updater''s note is remembered for this start.'
}finally{
    $script:Yum.ConfigDirectory=$oldDir; $script:Yum.Window=$oldWin; $script:Yum.TrayIcon=$oldIcon; $script:Yum.Config['Version']=$oldVer; $script:Yum['InstallRoot']=$null
    Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host 'UntoldUpdateTest passed.'
