#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (open problems 3 and 31): while YUMRAM starts, the window and the background worker say which step they are
# at (Core\Logging.ps1 Write-YumStartStep). Logging only. Works in its own folder; starts nothing.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function Read-Shared([string]$File){
    # Reads a file another part of the program holds open, as a look from outside would.
    $in=New-Object IO.FileStream($File,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]'ReadWrite, Delete'))
    try{ $buf=New-Object byte[] 400; $n=$in.Read($buf,0,400); return [Text.Encoding]::ASCII.GetString($buf,0,$n) }finally{ $in.Dispose() }
}
function Get-StepPart([string]$File){ $whole=Read-Shared $File; return $whole.Substring(0,[Math]::Min(96,$whole.Length)) }
function Get-LogPart([string]$File){ $whole=Read-Shared $File; if($whole.Length -le 96){ return '' }; return $whole.Substring(96).TrimEnd() }
$tmp=Join-Path $env:TEMP ('yum-startstep-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
try{
    $script:Yum=@{ Config=[pscustomobject]@{Logging=$true;LogFileName='YUMRAM.log'}; ConfigDirectory=$tmp; LogLock=(New-Object object); StartStepsOver=$false }
    . (Join-Path $repo 'Core\Logging.ps1')
    $win=Join-Path $tmp 'start-step-window.txt'; $wrk=Join-Path $tmp 'start-step-worker.txt'; $logFile=Join-Path $tmp 'YUMRAM.log'

    # One step: the file says it, and so does the log.
    Write-YumStartStep -Who window -Step 'update check start' -Age 5
    $text=Get-StepPart $win
    Assert-That ($text.Length -eq 96 -and $text.TrimEnd() -match '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3} before update check start$') "The file holds the time, before or after, and the step: '$($text.TrimEnd())'"
    Assert-That ((Get-LogPart $win) -match '^\d\d:\d\d:\d\d\.\d{3} log done$' -and (Read-Shared $win).Length -eq 128) "The file's second half says this thread is done with the log: '$(Get-LogPart $win)'"
    $logText=[IO.File]::ReadAllText($logFile)
    Assert-That ($logText -match '\] Start step \(window\): before update check start\.\r?\n$') 'The log has the line.'

    # The next step is written over the first, with nothing of the longer one left behind.
    Write-YumStartStep -Who window -Step 'hotkey' -When after -Age 6
    $text=Get-StepPart $win
    Assert-That ($text.Length -eq 96 -and $text.TrimEnd() -match '^\S+ \S+ after hotkey$') "A shorter step leaves nothing of the longer one: '$($text.TrimEnd())'"

    # -Quiet: the file follows, the log gets no line.
    $lines=@([IO.File]::ReadAllLines($logFile)).Count
    Write-YumStartStep -Who window -Step 'YumUpdateUi' -Quiet -Age 7
    Assert-That ((Get-StepPart $win).TrimEnd() -match ' before YumUpdateUi$' -and @([IO.File]::ReadAllLines($logFile)).Count -eq $lines) 'Quiet: the file says the step, the log stays as it was.'
    # The log's three marks, in their order, around the write; a line from this thread that is no step is marked too.
    $logBody=(Get-Item 'Function:\Write-YumLog').ScriptBlock.ToString()
    $wait=$logBody.IndexOf("Set-YumStartLogMark 'log wait'"); $enter=$logBody.IndexOf('[System.Threading.Monitor]::Enter('); $write=$logBody.IndexOf("Set-YumStartLogMark 'log write'"); $add=$logBody.IndexOf('Add-Content'); $done=$logBody.IndexOf("Set-YumStartLogMark 'log done'")
    Assert-That ($wait -gt 0 -and $wait -lt $enter -and $enter -lt $write -and $write -lt $add -and $add -lt $done) 'The log says "wait" before its lock, "write" inside it and "done" after it.'
    Write-YumLog 'Any other line of this thread.'
    Assert-That ((Get-LogPart $win) -match ' log done$' -and (Get-StepPart $win).TrimEnd() -match ' before YumUpdateUi$') 'Another log line of the same thread moves the log mark and leaves the step.'
    $markBody=(Get-Item 'Function:\Set-YumStartLogMark').ScriptBlock.ToString()
    Assert-That ($markBody -notmatch 'LogLock|Monitor|Write-YumLog') 'The mark itself waits for nothing.'

    # The worker has a file of its own.
    Write-YumStartStep -Who worker -Step 'turn 1' -Age 7
    Assert-That ((Get-StepPart $wrk).TrimEnd() -match ' before turn 1$' -and (Get-StepPart $win).TrimEnd() -match ' before YumUpdateUi$') 'Window and worker each have their own file.'

    # Whatever is handed in: only letters, digits and spaces reach the file and the log.
    Write-YumStartStep -Who worker -Step 'C:\Users\someone\file.txt --flag="x"' -Age 8
    $text=(Get-StepPart $wrk).TrimEnd(); $logText=[IO.File]::ReadAllText($logFile)
    Assert-That ($text -match ' before CUserssomeonefiletxt flagx$' -and $logText -notmatch 'someone\\|--flag|file\.txt') "Only letters, digits and spaces are kept: '$text'"

    # Two minutes after the start it is over: the files are let go, and nothing more is written.
    Write-YumStartStep -Who window -Step 'late' -Age 121
    Assert-That ([bool]$script:Yum['StartStepsOver']) 'After two minutes it is over.'
    Write-YumStartStep -Who worker -Step 'later' -Age 10
    Remove-Item -LiteralPath $win,$wrk -Force
    Assert-That (-not (Test-Path -LiteralPath $win) -and -not (Test-Path -LiteralPath $wrk)) 'Both files were let go and can be removed.'
    Write-YumStartStep -Who window -Step 'after the end' -Age 10
    Assert-That (-not (Test-Path -LiteralPath $win) -and [IO.File]::ReadAllText($logFile) -notmatch 'after the end|later|late\.') 'Once over, nothing is written.'

    # With the log switched off nothing is written at all.
    $script:Yum['StartStepsOver']=$false; $script:Yum.Config.Logging=$false
    Write-YumStartStep -Who window -Step 'hotkey' -Age 5
    Assert-That (-not (Test-Path -LiteralPath $win)) 'Log switched off: no step file either.'
    $script:Yum.Config.Logging=$true; $script:Yum['StartStepsOver']=$true; Write-YumStartStep -Who window -Step 'end' -Age 5

    # The file is written without the log's lock, and before the log line.
    $body=(Get-Item 'Function:\Write-YumStartStep').ScriptBlock.ToString()
    Assert-That ($body -notmatch 'LogLock|Monitor' -and $body.IndexOf('$fs.Write(') -gt 0 -and $body.IndexOf('$fs.Write(') -lt $body.IndexOf('Write-YumLog (')) 'The step file does not wait for the log''s lock and comes first.'

    # Every place that names a step uses fixed words.
    $fixed="Write-YumStartStep -Who (?:window|worker) -Step (?:'[A-Za-z0-9 ]+'|\('(?:timer turn|turn) \{0\}' -f \`$(?:turn|script:Yum\['WindowTicks'\])\))"
    $total=0
    foreach($name in 'Core\Controller.ps1','UI\MainWindow.ps1'){
        $code=[IO.File]::ReadAllText((Join-Path $repo $name))
        $all=[regex]::Matches($code,'Write-YumStartStep').Count; $good=[regex]::Matches($code,$fixed).Count; $total+=$all
        Assert-That ($all -gt 0 -and $all -eq $good) "$name names every step with fixed words ($good of $all)."
    }
    Assert-That ($total -ge 50) "The steps are marked ($total places)."
    $mw=[IO.File]::ReadAllText((Join-Path $repo 'UI\MainWindow.ps1'))
    Assert-That ($mw -match "Write-YumStartStep -Who window -Step 'hotkey'[^\r\n]*\r?\n    try\{ Register-YumGlobalHotkey \}catch\{\}") 'The window says "hotkey" right before it registers the hotkey.'
    Assert-That ($mw -match "Write-YumStartStep -Who window -Step 'message loop'\r?\n    \[System\.Windows\.Threading\.Dispatcher\]::PushFrame\(") 'The window says "message loop" right before it starts taking messages.'
    $ctl=[IO.File]::ReadAllText((Join-Path $repo 'Core\Controller.ps1'))
    Assert-That ($ctl -match "Write-YumStartStep -Who worker -Step 'start check and window watch' -Quiet:\`$quiet\r?\n            try\{ Write-YumStartCheck;") 'The worker names the start check right before it.'

    # Uninstall knows both files.
    $launcher=[IO.File]::ReadAllText((Join-Path $repo 'Launcher\YumramLauncher.cs'))
    Assert-That ($launcher.Contains('"start-step-window.txt"') -and $launcher.Contains('"start-step-worker.txt"')) 'Uninstall removes both step files.'
    Write-Host 'StartStepTest passed: file and log line, own file per thread, fixed words, over after two minutes.'
}finally{
    try{ $script:Yum['StartStepsOver']=$true; Write-YumStartStep -Who window -Step 'end' -Age 5 }catch{}
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
