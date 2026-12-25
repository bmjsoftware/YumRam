#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Q-019 (CEO, 22 Dec 2026): "Detect games automatically" off. Two protections stay for the games YUMRAM knows by name: the
# running game is left alone, and YUMRAM stays quiet. Nothing is kept, named in the log, shared or learned.
#  1  the real worker gives a process number and no name; also to every reader of the "game running" state
#  2  a whole game with Automatic care off and on: no session, no file, no name, no clean, no priority, no power plan
#  3  the switch turned off during a game: that session is dropped, also when YUMRAM closes right then; on again: a new one
#  4  the two protections: not trimmed, not slowed down, background jobs and notices wait
#  5  the texts
# Stand-ins only: nothing is sent, cleaned or started; no file outside a temp folder.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; $script:Yum.Config['CommunityEndpoint']=''
. (Join-Path $repo 'UI\CommunityDialog.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-detectoff-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$savedDir=$script:Yum.ConfigDirectory
try{
    $script:Yum.ConfigDirectory=$tmp
    $y=$script:Yum; $c=$y.Config; $name='SecretGameQ019'
    $script:Logs=New-Object System.Collections.Generic.List[string]
    function Write-YumLog { param([string]$Message) $script:Logs.Add($Message) }
    function Write-YumLogException { param([string]$Context,$Exception) $script:Logs.Add(('ERROR {0}: {1}' -f $Context,$Exception.Message)) }
    function Update-YumConfigValue { param($Name,$Value) $script:Yum.Config[$Name]=$Value }
    $clean={ param([string]$When)
        $bad=@($script:Logs | Where-Object { $_ -like 'ERROR *' -or $_ -match $name }); Assert-That ($bad.Count -eq 0) ('{0}: no error and no game name in the log ({1})' -f $When,($bad -join ' | '))
        $files=@(Get-ChildItem -LiteralPath $tmp -Recurse -File | Where-Object { [IO.File]::ReadAllText($_.FullName) -match $name -or $_.Name -like 'game-sessions*' }); Assert-That ($files.Count -eq 0) ('{0}: no file about the game ({1})' -f $When,(($files | ForEach-Object { $_.Name }) -join ', ')) }

    # ---- 0: the switch itself. A setting that is missing counts as on, as on a new install.
    $c.AutoDetectGames=$false; Assert-That (-not (Test-YumGameDetectionOn)) 'Switched off: detection is off.'
    $c.AutoDetectGames=$true; Assert-That (Test-YumGameDetectionOn) 'Switched on: detection is on.'
    [void]$c.Remove('AutoDetectGames'); Assert-That (Test-YumGameDetectionOn) 'No setting saved: detection is on.'

    # ---- 1: the real worker. The "game" is a Windows process that already runs; only this test's list calls it a game.
    $c.AutoDetectGames=$false; $c.KnownGames=@('svchost'); $c['CommunityShareResults']=$false; $c.GameDetectionIntervalSeconds=2.0
    $y.TelemetryCache['Snapshot']=$null; $y.TelemetryCache['LastGame']=$null
    Update-YumGameWatch
    Assert-That ($null -ne $y['GameWatchPowerShell']) 'Detection and sharing off: the watch still runs, for the two protections.'
    $sw=[Diagnostics.Stopwatch]::StartNew(); while($null -eq $y.TelemetryCache['LastGame'] -and $sw.Elapsed.TotalSeconds -lt 40){ Start-Sleep -Milliseconds 200 }
    $g=$y.TelemetryCache['Snapshot'].Game
    Assert-That (-not [bool]$g.Detected -and [int]$g.ProcessId -eq 0 -and [int]$g.QuietPid -gt 4) 'A known game runs: not detected, only a number to leave alone.'
    Assert-That (($g | ConvertTo-Json -Compress) -notmatch 'svchost') 'Its name is not passed on.'
    Assert-That ((Get-YumGamePidToProtect) -eq [int]$g.QuietPid) 'The number reaches the protections.'
    Stop-YumGameWatch
    Clear-YumGameReading; Assert-That ((Get-YumGamePidToProtect) -eq 0) 'Cleared reading: no game to protect.'
    Assert-That ((Get-YumGamePidToProtect -Snapshot $null) -eq 0 -and (Get-YumGamePidToProtect -Snapshot ([pscustomobject]@{Game=$null})) -eq 0) 'No reading at all: no game, no error.'

    # ---- 1b (QA): a game's priority is put back. Tried on this test's own process.
    $me=[Diagnostics.Process]::GetCurrentProcess(); $own=$me.PriorityClass; $wish=[string]$c.GamePriority
    try{
        $me.PriorityClass='BelowNormal'; $c.GamePriority='Normal'; $me.Refresh(); [void](Set-YumGamePriority -Process $me); $me.Refresh()
        Assert-That ([string]$me.PriorityClass -eq 'Normal') 'Raised.'
        [void](Set-YumGamePriority -Process $me); Assert-That ((Restore-YumGamePriority) -eq 1) 'One is put back, also when it was set twice.'
        $me.Refresh(); Assert-That ([string]$me.PriorityClass -eq 'BelowNormal' -and (Restore-YumGamePriority) -eq 0) 'As it was before, and once.'
        [void](Set-YumGamePriority -Process $me); $me.PriorityClass='AboveNormal'; [void](Restore-YumGamePriority); $me.Refresh(); Assert-That ([string]$me.PriorityClass -eq 'AboveNormal') 'Somebody changed it since: left alone.'
        Save-YumGamePriorityWas -Process ([pscustomobject]@{Id=$PID;StartTime=[datetime]'2001-01-01'}) -Was 'BelowNormal' -Set 'AboveNormal'; Assert-That ((Restore-YumGamePriority) -eq 0) 'Another program with the same number: left alone.'
    }finally{ $me.PriorityClass=$own; $c.GamePriority=$wish }

    # ---- stand-ins for the controller's part
    $script:Cleans=0; $script:Prio=0
    function Request-YumCleanup { param([switch]$Force) $script:Cleans++; return $true }
    function Set-YumGamePriority { param($Process) $script:Prio++; return $true }
    function Get-YumParentProcessId { param([int]$ProcessId) return 0 }
    $c.AutoCleanOnGameStart=$true
    $mem=[pscustomobject]@{TotalGB=15.7;AvailableGB=6.0;UsedPercent=60.0}
    $put={ param($Game,[datetime]$At) $y.TelemetryCache['Snapshot']=[pscustomobject]@{Timestamp=$At;Memory=$mem;CPU=20.0;GPU3D=0.0;ForegroundProcessId=0;Game=$Game}; $y.TelemetryCache['LastGame']=$At; $y.Snapshot=$y.TelemetryCache['Snapshot'] }
    $quiet=[pscustomobject]@{ProcessId=0;ProcessName=$null;Title='';Detected=$false;Local=$false;QuietPid=$PID}
    $seen=[pscustomobject]@{ProcessId=$PID;ProcessName=$name;Title=$name;Detected=$true;Local=$false}
    $none=[pscustomobject]@{ProcessId=0;ProcessName=$null;Title='';Detected=$false;Local=$false}
    $run={ param($Game,[datetime]$From,[int]$Seconds) for($i=0;$i -lt $Seconds;$i++){ $at=$From.AddSeconds($i); & $put $Game $at; Invoke-YumGameFollowTick -Now $at } }
    $mode={ param([string]$To) $y.MonitoringActive=($To -eq 'care'); $y.TelemetryTimer=$(if($To -eq 'care'){'x'}else{$null}); $y['GameWatchPowerShell']=$(if($To -eq 'watch'){'x'}else{$null}); $y['GameLookSince']=$null }
    $clear={ $y.GameSession=$null; $y.GameSessionLast=$null; $y.GameWasRunning=$false; $y['QuietGameRunning']=$false; $y['CommunityGamesPending']=$false; $script:Cleans=0; $script:Prio=0; $script:Logs.Clear() }
    $t=(Get-Date).AddMinutes(-30)

    # ---- 2: a whole game
    $plan='22222222-2222-2222-2222-222222222222'; $script:ActivePlan='11111111-1111-1111-1111-111111111111'; $oldApi=$script:YumPowerApi
    $script:YumPowerApi=@{Get={ $script:ActivePlan };List={ @('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222') };Set={ param($g) $script:ActivePlan=[string]$g; 0 };Battery={ $false }}
    try{
        $c['GamePowerMode']=$true; $c['GamePowerPlan']=$plan; $c['GamePowerPlanBattery']=''
        foreach($m in 'watch','care'){
            & $clear; & $mode $m; & $run $quiet $t 120; Invoke-YumGamePowerTick
            Assert-That ($null -eq $y.GameSession -and -not [bool]$y.GameWasRunning -and [bool]$y['QuietGameRunning']) ('{0}: a game runs, no session.' -f $m)
            Assert-That ($script:ActivePlan -ne $plan) ('{0}: Gaming power mode does not switch.' -f $m)
            & $run $none $t.AddSeconds(120) 15
            Assert-That (-not [bool]$y['QuietGameRunning'] -and -not (Test-YumGameQuiet)) ('{0}: the game closed, YUMRAM goes on as usual.' -f $m)
            Assert-That ($script:Cleans -eq 0 -and $script:Prio -eq 0 -and $null -eq $y.GameSessionLast -and -not [bool]$y['CommunityGamesPending']) ('{0}: no start clean, no priority, nothing kept, nothing to share.' -f $m)
            & $clean $m
        }
    }finally{ $script:YumPowerApi=$oldApi; $c['GamePowerMode']=$false }

    # ---- 3: turned off during a game
    foreach($how in 'the controller','closing YUMRAM'){
        & $clear; & $mode 'watch'; $c.AutoDetectGames=$true; & $run $seen $t 120
        Assert-That ($null -ne $y.GameSession -and [bool]$y.GameSession['Confirmed']) 'On: the game is a session.'
        $script:Back=0; function Restore-YumGamePriority { $script:Back++; return 0 }
        $script:Logs.Clear(); $c.AutoDetectGames=$false
        if($how -eq 'closing YUMRAM'){ Stop-YumGameSession }else{ & $put $seen $t.AddSeconds(120); Invoke-YumGameFollowTick -Now $t.AddSeconds(120) }
        Assert-That ($null -eq $y.GameSession -and $null -eq $y.GameSessionLast -and -not [bool]$y['CommunityGamesPending']) ('Off during a game ({0}): the session is dropped.' -f $how)
        if($how -eq 'the controller'){ Assert-That ($script:Back -ge 1) 'And the game gets its own priority back.' }
        & $clean ('off during a game, '+$how)
    }
    & $clear; $c.AutoDetectGames=$false; & $run $quiet $t 40; $c.AutoDetectGames=$true; & $run $seen $t.AddSeconds(40) 40
    Assert-That ($null -ne $y.GameSession -and [datetime]$y.GameSession.Started -ge $t.AddSeconds(40) -and -not [bool]$y['QuietGameRunning']) 'On again: a session that starts then, not earlier.'

    # ---- 4: the two protections
    & $clear; $c.AutoDetectGames=$false; & $mode 'watch'; & $run $quiet $t 3
    $me=Get-Process -Id $PID; $c.ProtectGame=$true
    Assert-That (Test-YumProtectedProcess -Process $me -ForegroundPid 0 -GamePid (Get-YumGamePidToProtect)) 'The game is not trimmed.'
    Assert-That ((Test-YumCpuBalanceEligible -P ([pscustomobject]@{Name=$name;Id=$PID;SessionId=1;Priority='Normal';Path='C:\x\y.exe'}) -ForegroundPid 0 -ForegroundName '' -GamePid (Get-YumGamePidToProtect) -Settings (Get-YumCpuBalanceSettings)) -eq 'protected-id') 'The game is not slowed down.'
    Assert-That ((Test-YumGameQuiet) -and (Test-YumVpnGameRunning)) 'Background jobs wait, and the VPN is not switched by itself.'
    Assert-That (-not (Test-YumAutoAppUpdateConditions).Ok -and (Test-YumAutoAppUpdateConditions).Reason -eq 'a game is running') 'No program updates during the game.'
    $y['QuietGameRunning']=$true; $y.LastCleanup=Get-Date; $s=Get-YumSnapshotCopy; $c.MinimumAvailableGB=8.0; $c['GameMinimumAvailableGB']=2.0
    Assert-That (Test-YumGameRamHold -Snapshot $s) 'Automatic care waits between two clean-ups while the game runs.'
    $y.LastCleanup=(Get-Date).AddMinutes(-30); Assert-That (-not (Test-YumGameRamHold -Snapshot $s)) 'After a few minutes it may free memory again.'
    $y.LastCleanup=Get-Date; $s.Memory=[pscustomobject]@{TotalGB=15.7;AvailableGB=0.5;UsedPercent=97.0}; Assert-That (-not (Test-YumGameRamHold -Snapshot $s)) 'Really low memory never waits.'
    # The leak watch names programs that keep growing: not the game, with detection off.
    $grow={ $st=@{}; for($i=0;$i -lt 40;$i++){ $st['LeakAt']=$null; Update-YumLeakWatch -ById @{4242=[pscustomobject]@{Id=4242;ProcessName=$name;PagedMemorySize64=[int64](500+60*$i)*1MB}} -State $st }; return $st }
    & $put ([pscustomobject]@{ProcessId=0;ProcessName=$null;Title='';Detected=$false;Local=$false;QuietPid=4242}) (Get-Date); $script:Logs.Clear()
    $st=& $grow; Assert-That ($st['LeakHist'].Count -eq 0 -and $script:Logs.Count -eq 0) ('Leak watch: the game is left out ({0} kept: {1}; pid {2}; log: {3}).' -f $st['LeakHist'].Count,(@($st['LeakHist'].Keys) -join ','),(Get-YumGamePidToProtect),($script:Logs -join ' | '))
    & $put $none (Get-Date); $st=& $grow; Assert-That (@($script:Logs | Where-Object { $_ -like 'Leak watch:*' }).Count -eq 1) 'Leak watch: any other growing program is still named.'
    # Every place that asks for the running game in order to leave it alone uses the one function that knows both cases.
    foreach($f in 'Core\Cleanup.ps1','Core\MemoryReclaim.ps1','Core\GameLaunch.ps1','UI\Dialogs.ps1','UI\HealthPage.ps1','UI\UpdatesPage.ps1','UI\SecurityPage.ps1'){
        $x=[IO.File]::ReadAllText((Join-Path $repo $f)); Assert-That ($x -match 'Get-YumGamePidToProtect') ('{0} leaves the game alone with detection off.' -f $f)
        $left=@([regex]::Matches($x,'Game\.Detected')).Count; $may=$(if($f -eq 'Core\MemoryReclaim.ps1'){1}else{0})   # the anti-stutter option: only for a detected game
        Assert-That ($left -eq $may) ('{0}: {1} places still ask for a detected game (expected {2}).' -f $f,$left,$may)
    }

    # ---- 5: texts
    $c['CommunityEndpoint']='https://example.invalid/results'; $c['CommunityShareResults']=$true; $c['CommunityFirstSendNotice']=$true
    Assert-That ((Get-YumCommunityShareStatusText) -match 'games you play from now on aren''t shared.*Games saved before this can still be shared while sharing is on\. To stop that, turn off sharing or delete the saved sessions\. "Measure games" results are still shared') 'Privacy: sharing on, detection off is said there.'
    $c.AutoDetectGames=$true; Assert-That ((Get-YumCommunityShareStatusText) -notmatch 'from now on aren''t shared') 'Detection on: not said.'
    $c['CommunityShareResults']=$false; $c.AutoDetectGames=$false; Assert-That ((Get-YumCommunityShareStatusText) -notmatch 'from now on aren''t shared') 'Sharing off: not said.'
    $doc=[IO.File]::ReadAllText((Join-Path $repo 'Docs\SHARED-DATA.md'))
    Assert-That ($doc -match 'only so that it doesn''t disturb it') 'Docs\SHARED-DATA.md says what stays.'
    'PASS: with "Detect games automatically" off a known game is left alone, and nothing about it is kept, named or shared.'
}finally{
    try{ Stop-YumGameWatch -ForGood }catch{}
    $script:Yum.ConfigDirectory=$savedDir
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
