#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Q-019 (CEO): games are noticed with Automatic care off too, and "Delete saved game sessions".
#  1  when the small game watch runs, and when nothing looks for games at all
#  2  the real watch worker: finds a game, reads memory for it, leaves Automatic care's own readings alone, stops
#  3  the controller: a session with Automatic care off, no memory freed, one session when it is turned on or off mid-game,
#     no old "a game is running" left when nobody looks any more
#  4  Gaming power mode follows a game with Automatic care off
#  5  deleting: none, one, 20; during a game; while a session is being saved; not-yet-shared sessions are never sent
#  6  the texts next to the switches, and what stays tied to Automatic care
# Stand-ins only: nothing is sent, cleaned or started; no file outside a temp folder. The "game" of part 2 is a Windows
# process that is already running, and only this test's own list says it is a game.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; $script:Yum.Config['CommunityEndpoint']=''
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-gamewatch-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$savedDir=$script:Yum.ConfigDirectory
try{
    $script:Yum.ConfigDirectory=$tmp
    $y=$script:Yum; $c=$y.Config
    $script:Logs=New-Object System.Collections.Generic.List[string]
    function Write-YumLog { param([string]$Message) $script:Logs.Add($Message) }
    function Write-YumLogException { param([string]$Context,$Exception) $script:Logs.Add(('ERROR {0}: {1}' -f $Context,$Exception.Message)) }
    function Update-YumConfigValue { param($Name,$Value) $script:Yum.Config[$Name]=$Value }
    $noErrors={ $e=@($script:Logs | Where-Object { $_ -like 'ERROR *' }); Assert-That ($e.Count -eq 0) ('No errors in the log: {0}' -f ($e -join ' | ')) }

    # ---- 1: wanted or not
    Assert-That ((Test-YumGameWatchWanted -CareOn $false) -and -not (Test-YumGameWatchWanted -CareOn $true)) 'The watch runs exactly while Automatic care does not look itself (GameDetectionOffTest: what it does with detection off).'

    # ---- 2: the real worker
    $c.AutoDetectGames=$true; $c.KnownGames=@('svchost'); $c['CommunityShareResults']=$false; $c.GameDetectionIntervalSeconds=2.0
    $y.TelemetryCache['Snapshot']=$null; $y.TelemetryCache['LastGame']=$null; $core0=$y.TelemetryCache['LastCore']; $v0=[int]$y.TelemetryCache['SnapshotVersion']; $gpu0=$y.TelemetryCache['LastGpu']
    $wait={ param([scriptblock]$Until,[int]$Seconds=40) $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $Seconds){ if(& $Until){ return $true }; Start-Sleep -Milliseconds 200 }; return $false }
    Update-YumGameWatch
    Assert-That ($null -ne $y['GameWatchPowerShell'] -and $null -eq $y.TelemetryTimer -and -not [bool]$y.MonitoringActive) 'The watch runs and Automatic care still counts as off.'
    Assert-That (& $wait { $null -ne $y.TelemetryCache['LastGame'] }) 'The watch looked for a game.'
    $s=$y.TelemetryCache['Snapshot']
    Assert-That ($null -ne $s -and [bool]$s.Game.Detected -and [string]$s.Game.ProcessName -and [double]$s.Memory.AvailableGB -gt 0) 'It found the "game" (or a real one running here) and read memory for it.'
    Assert-That (& $wait { ([datetime]$y.TelemetryCache['Snapshot'].Timestamp) -gt ([datetime]$s.Timestamp) } 15) 'It keeps reading while the game runs.'
    Assert-That ($y.TelemetryCache['LastCore'] -eq $core0 -and [int]$y.TelemetryCache['SnapshotVersion'] -eq $v0 -and $y.TelemetryCache['LastGpu'] -eq $gpu0) 'Automatic care''s own readings and the graphics reading are untouched.'
    $y.TelemetryTimer='x'; Update-YumGameWatch; $y.TelemetryTimer=$null
    Assert-That ($null -eq $y['GameWatchPowerShell'] -and $null -eq $y['GameWatchRunspace']) 'Automatic care looks itself: the watch stops.'
    $c.KnownGames=@('no-such-game-q019'); $c.AutoDetectGames=$true; $y.TelemetryCache['LastGame']=$null
    # Games in library folders count too now; the look itself is what matters here, whatever runs on this PC.
    $y.TelemetryCache['Snapshot']=[pscustomobject]@{Timestamp=(Get-Date);Memory=[pscustomobject]@{TotalGB=15.7;AvailableGB=0.001;UsedPercent=99.9};CPU=90.0;GPU3D=0.0;ForegroundProcessId=0;Game=[pscustomobject]@{ProcessId=1;ProcessName='x';Title='x';Detected=$true;Local=$false}}
    Update-YumGameWatch
    Assert-That (& $wait { $null -ne $y.TelemetryCache['LastGame'] }) 'Detection on, sharing off: the watch looks too.'
    Assert-That ([double]$y.TelemetryCache['Snapshot'].Memory.AvailableGB -ne 0.001) 'The low memory reading of a game that closed does not stay.'
    Stop-YumGameWatch -ForGood; Update-YumGameWatch
    Assert-That ($null -eq $y['GameWatchPowerShell']) 'Closing YUMRAM: the window''s timer does not start it again.'
    $y['GameWatchClosed']=$false
    # started twice: still one worker; and none while Automatic care is on
    Start-YumGameWatch; $one=$y['GameWatchPowerShell']; Start-YumGameWatch
    Assert-That ($null -ne $one -and [object]::ReferenceEquals($one,$y['GameWatchPowerShell'])) 'A second start does not make a second worker.'
    Stop-YumGameWatch; $y.TelemetryTimer='x'; Start-YumGameWatch
    Assert-That ($null -eq $y['GameWatchPowerShell']) 'With Automatic care on the watch does not start.'
    $y.TelemetryTimer=$null
    # what the worker writes down: a memory reading gets its own time; when memory cannot be read, the last one stays with
    # its old time, so it never looks fresh (the "RAM is low" notice depends on that)
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $repo 'Core\TelemetryWorker.ps1'),[ref]$null,[ref]$null)
    $fn=@($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Publish-Watch' },$true))
    . ([scriptblock]::Create($fn[0].Extent.Text))
    $old=(Get-Date).AddMinutes(-10); $at=Get-Date; $g=[pscustomobject]@{ProcessId=5;ProcessName='REPO';Title='REPO';Detected=$true;Local=$false}
    $Cache=[hashtable]::Synchronized(@{Snapshot=[pscustomobject]@{Timestamp=$old;Memory='old memory';CPU=1.0;GPU3D=7.0;ForegroundProcessId=0;Game=$null};LastCore='core';SnapshotVersion=3;LastGame=$null})
    Publish-Watch -Memory $null -CPU 12.0 -Game $g -ForegroundPid 5 -Looked $true -At $at
    $s=$Cache['Snapshot']; Assert-That ($s.Memory -eq 'old memory' -and $s.Timestamp -eq $old -and [bool]$s.Game.Detected -and $s.GPU3D -eq 7.0 -and $Cache['LastGame'] -eq $at) 'Memory not readable: the game is still written down, the old memory reading keeps its old time.'
    Publish-Watch -Memory 'new memory' -CPU 12.0 -Game $g -ForegroundPid 5 -Looked $false -At (Get-Date)
    $s=$Cache['Snapshot']; Assert-That ($s.Memory -eq 'new memory' -and ((Get-Date)-[datetime]$s.Timestamp).TotalSeconds -lt 30 -and $Cache['LastGame'] -eq $at) 'Memory read without a look for games: new time for memory, not for the look.'
    Assert-That ($Cache['LastCore'] -eq 'core' -and $Cache['SnapshotVersion'] -eq 3) 'Automatic care''s own readings are not touched by it.'
    & $noErrors

    # ---- 3: the controller's part, with a stand-in clock
    $script:Cleans=0; $script:Prio=0
    function Request-YumCleanup { param([switch]$Force) $script:Cleans++; return $true }
    function Set-YumGamePriority { param($Process) $script:Prio++; return $true }
    function Get-YumParentProcessId { param([int]$ProcessId) return 0 }
    $c.AutoCleanOnGameStart=$true
    $mem=[pscustomobject]@{TotalGB=15.7;AvailableGB=6.0;UsedPercent=60.0}
    function Get-YumMemoryTelemetry { [pscustomobject]@{TotalGB=15.7;AvailableGB=9.5;UsedPercent=39.5} }
    $see={ param([bool]$On,[datetime]$At) $y.TelemetryCache['Snapshot']=[pscustomobject]@{Timestamp=$At;Memory=$mem;CPU=20.0;GPU3D=0.0;ForegroundProcessId=0;Game=[pscustomobject]@{Detected=$On;ProcessId=$(if($On){$PID}else{0});ProcessName=$(if($On){'REPO'}else{$null});Title=$(if($On){'REPO'}else{''});Local=$false}}; $y.TelemetryCache['LastGame']=$At }
    $mode={ param([string]$To,[datetime]$At) $y.MonitoringActive=($To -eq 'care'); $y.TelemetryTimer=$(if($To -eq 'care'){'x'}else{$null}); $y['GameWatchPowerShell']=$(if($To -eq 'watch'){'x'}else{$null}); if($To -ne 'none'){ $y['GameLookSince']=$At } }
    $clear={ $y.GameSession=$null; $y.GameSessionLast=$null; $y.GameWasRunning=$false; $y.LastGamePid=0; $y['GameCandidate']=$null; $y['GameAutoCleanAt']=$null; $y['LastGamePrepUtc']=$null; $y['GameLookOffSince']=$null; $script:Cleans=0; $script:Prio=0; $script:Logs.Clear(); Remove-Item -LiteralPath (Get-YumGameSessionPath) -Force -ErrorAction SilentlyContinue }
    $saved={ $p=Get-YumGameSessionPath; if(Test-Path -LiteralPath $p){ @(Read-YumJsonList -Path $p) } }
    $run={ param([datetime]$From,[int]$Seconds,[bool]$Game) for($i=0;$i -lt $Seconds;$i++){ $at=$From.AddSeconds($i); & $see $Game $at; Invoke-YumGameFollowTick -Now $at } }

    # Automatic care off all the time: one session, saved, nothing cleaned
    & $clear; $t=(Get-Date).AddMinutes(-30); & $mode 'watch' $t
    & $run $t 120 $true
    Assert-That ($null -ne $y.GameSession -and [bool]$y.GameSession['Confirmed'] -and [bool]$y.GameWasRunning) 'Care off: the game is a session.'
    Assert-That ($script:Cleans -eq 0) 'Care off: no clean at the game''s start, although that switch is on.'
    Assert-That ($null -eq $y.GameSession['GoalGB'] -and -not [bool]$y.GameSession['GoalMeasured']) 'Care off: no memory goal is measured.'
    & $run $t.AddSeconds(120) 12 $false
    $l=@(& $saved)
    Assert-That ($l.Count -eq 1 -and [double]$l[0].Minutes -ge 1.9 -and [double]$l[0].Minutes -le 2.1 -and [bool]$l[0].CareOff) ('Care off: one saved session of 2 minutes ({0}).' -f ($l | ConvertTo-Json -Compress))
    Assert-That ((Format-YumGameSessionLine -Session $l[0]) -match 'Automatic care was off' -and (Format-YumGameSessionLine -Session $l[0]) -notmatch 'no RAM top-ups needed') 'The last-game line says care was off, not that no top-ups were needed.'
    Assert-That ([bool]$y['CommunityGamesPending'] -and (Test-YumGameSessionShareable $l[0])) 'It can be shared like any other session (when the person said yes).'
    & $noErrors

    # Automatic care on all the time: as before, one clean 30 s in
    & $clear; & $mode 'care' $t; & $run $t 60 $true
    Assert-That ($script:Cleans -eq 1 -and -not [bool]$y.GameSession['CareOff']) ('Care on: the start clean as before ({0}).' -f $script:Cleans)
    & $run $t.AddSeconds(60) 12 $false

    # On -> off -> on during one game: one session with the whole length, and no clean while care is off
    & $clear; & $mode 'watch' $t; & $run $t 60 $true
    $first=$y.GameSession
    $y.MonitoringActive=$false; $y.TelemetryTimer='x'; $y['GameWatchPowerShell']=$null; Invoke-YumGameFollowTick -Now $t.AddSeconds(60)
    Assert-That ([object]::ReferenceEquals($first,$y.GameSession)) 'The moment between the two does not end the session.'
    & $mode 'care' $t.AddSeconds(61); & $see $false $t.AddSeconds(50); Invoke-YumGameFollowTick -Now $t.AddSeconds(62)
    Assert-That ($null -eq $y.GameSession['MissingSince']) 'An older "no game" look is not used after a switch.'
    & $run $t.AddSeconds(63) 60 $true
    & $mode 'none' $t; $c.AutoDetectGames=$true; for($i=0;$i -lt 3;$i++){ Invoke-YumGameFollowTick -Now $t.AddSeconds(123+$i) }
    Assert-That ([object]::ReferenceEquals($first,$y.GameSession) -and [bool]$y.GameWasRunning) 'Care turned off: the session waits for the watch.'
    & $mode 'watch' $t.AddSeconds(126); & $run $t.AddSeconds(127) 53 $true
    Assert-That ([object]::ReferenceEquals($first,$y.GameSession) -and $script:Cleans -eq 0) ('Still the same session, no extra clean ({0}).' -f $script:Cleans)
    & $run $t.AddSeconds(180) 12 $false
    $l=@(& $saved); Assert-That ($l.Count -eq 1 -and [double]$l[0].Minutes -ge 2.9 -and [double]$l[0].Minutes -le 3.1 -and -not [bool]$l[0].CareOff) ('One session of 3 minutes ({0}).' -f ($l | ConvertTo-Json -Compress))
    & $noErrors

    # Nobody looks any more (the watch can't start): the session ends, is saved, and the old reading is gone
    & $clear; & $mode 'watch' $t; & $run $t 90 $true
    & $mode 'none' $t; Invoke-YumGameFollowTick -Now $t.AddSeconds(90); Invoke-YumGameFollowTick -Now $t.AddSeconds(121)
    Assert-That ($null -eq $y.GameSession -and -not [bool]$y.GameWasRunning -and @(& $saved).Count -eq 1) 'Nobody looks: the session ends and is saved.'
    Assert-That (-not [bool](Get-YumSnapshotCopy).Game.Detected -and [double](Get-YumSnapshotCopy).Memory.AvailableGB -eq 9.5) 'The old "game running" is cleared, and memory is read again.'
    # An old reading alone (Automatic care turned off before this version left one behind)
    & $see $true $t; $y.Snapshot=$y.TelemetryCache['Snapshot']; Invoke-YumGameFollowTick -Now $t.AddSeconds(122); Invoke-YumGameFollowTick -Now $t.AddSeconds(153)
    Assert-That (-not [bool](Get-YumSnapshotCopy).Game.Detected) 'A leftover reading is cleared too.'
    # memory cannot be read at that moment: the game is cleared all the same
    & $see $true $t; $goodMemory=${function:Get-YumMemoryTelemetry}; function Get-YumMemoryTelemetry { $null }
    Clear-YumGameReading; $s=Get-YumSnapshotCopy
    Assert-That (-not [bool]$s.Game.Detected -and [double]$s.Memory.AvailableGB -eq 6.0) 'Memory not readable: the game is cleared, the last memory reading stays.'
    Set-Item -Path function:Get-YumMemoryTelemetry -Value $goodMemory
    # The watch cannot start: the session does not hang for ever
    & $clear; & $mode 'watch' $t; & $run $t 70 $true; & $mode 'none' $t; $c.AutoDetectGames=$true
    Invoke-YumGameFollowTick -Now $t.AddSeconds(70); Assert-That ($null -ne $y.GameSession) 'It waits for the watch first.'
    Invoke-YumGameFollowTick -Now $t.AddSeconds(101); Assert-That ($null -eq $y.GameSession -and @(& $saved).Count -eq 1) 'After 30 s without anyone looking, the session is saved.'
    & $noErrors

    # The "RAM is low" notice with Automatic care off: not during a game, and not from the game's old reading afterwards
    $script:Notices=0; function Show-YumTrayNotice { param($Title,$Text) $script:Notices++ }
    function Get-YumCpuBalanceState { @{LeakNotices=$null} }
    & $clear; & $mode 'watch' $t; $c.MinimumAvailableGB=8.0; $c['LowRamAlertEnabled']=$true; $y['CommunityGamesPending']=$false; $y['CommunityPromptPending']=$false; $y.ControllerBackoffSeconds=0
    $low={ param([bool]$Game,[int]$OldSeconds=0) & $see $Game (Get-Date).AddSeconds(-1*$OldSeconds); $y['LowRamNoticeAt']=$null; $y['LowRamSince']=(Get-Date).AddMinutes(-3); Update-YumNoticesUi }
    $y['LowRamCareOffShown']=$false
    & $low $false 60; Assert-That ($script:Notices -eq 0) 'Care off, an old reading: no notice.'
    & $mode 'none' $t; & $low $false; Assert-That ($script:Notices -eq 0) 'Care off and nothing looks for games: no fresh reading, so no notice.'
    & $mode 'watch' $t
    & $low $true; Assert-That ($script:Notices -eq 0 -and $null -eq $y['LowRamSince']) 'Care off, a game runs: no notice, and the two minutes start again afterwards.'
    & $low $false; Assert-That ($script:Notices -eq 1) 'Care off, no game, really low: the notice, with the real number.'
    & $low $false; Assert-That ($script:Notices -eq 1) 'Care off: not a second time, also hours later.'
    $y['LowRamCareOffShown']=$false; & $low $false; Assert-That ($script:Notices -eq 2) 'After a new start of YUMRAM it may come once more.'
    & $mode 'care' $t; & $low $true; Assert-That ($script:Notices -eq 2) 'Care on: unchanged (no notice while it can still help).'
    $y.ControllerBackoffSeconds=60; & $low $true; Assert-That ($script:Notices -eq 3) 'Care on and nothing more to free: the notice as before.'
    $y.ControllerBackoffSeconds=0

    # ---- 4: Gaming power mode
    $script:Restored=0; $script:PlanSet=''; $active='11111111-1111-1111-1111-111111111111'; $fast='22222222-2222-2222-2222-222222222222'
    $script:ActivePlan=$active; $oldApi=$script:YumPowerApi
    $script:YumPowerApi=@{Get={ $script:ActivePlan };List={ @('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222') };Set={ param($g) $script:ActivePlan=[string]$g; 0 };Battery={ $false }}
    try{
        $c['GamePowerMode']=$true; $c['GamePowerPlan']=$fast; $c['GamePowerPlanBattery']=''
        & $clear; & $mode 'watch' $t; & $run $t 40 $true; Invoke-YumGamePowerTick
        Assert-That ($script:ActivePlan -eq $fast) 'Care off: the picked power plan is used during the game.'
        & $mode 'none' $t; Invoke-YumGameFollowTick -Now $t.AddSeconds(41); Invoke-YumGamePowerTick
        Assert-That ($script:ActivePlan -eq $fast) 'Switching care does not flip the plan back and forth.'
        & $mode 'watch' $t.AddSeconds(42); & $run $t.AddSeconds(43) 12 $false; Invoke-YumGamePowerTick
        Assert-That ($script:ActivePlan -eq $active) 'After the game the old plan is back.'
    }finally{ $script:YumPowerApi=$oldApi; $c['GamePowerMode']=$false }

    # ---- 5: deleting
    & $clear; & $mode 'none' $t
    $ses={ param([int]$Ago,[string]$Name='REPO') [pscustomobject]@{Name=$Name;Local=$false;Started=(Get-Date).AddMinutes(-1*$Ago).ToString('o');Minutes=30;UserGoalGB=6;GameGoalGB=$null;StartAvailableGB=8.2;MinAvailableGB=3.1;TopUps=1;FreedGB=0.4;CpuAvg=30;CpuMax=70;GpuMax=$null;MaxTempC=80;Priority='Kept';Device='Laptop';OnBattery=$false;GpuState='Good';GpuText='';GpuPath='';PowerMode='Balanced';VramPeakPct=$null;CommitPeakPct=50;CareLevel='Balanced';CareOff=$true;Community=$null} }
    $put={ param([object[]]$List) ConvertTo-Json -InputObject @($List) -Depth 4 | Set-Content -LiteralPath (Get-YumGameSessionPath) -Encoding UTF8 }
    Assert-That ((Get-YumSavedGameSessionCount) -eq 0 -and (Get-YumSavedGameSessionsLine) -match '^No game sessions') 'Nothing saved: the line says so.'
    $r=Remove-YumGameSessions; Assert-That ([bool]$r.Success -and $r.Count -eq 0) 'Deleting nothing works.'
    foreach($n in 1,20){
        & $put @(1..$n | ForEach-Object { & $ses (1000-$_*40) }); $y.GameSessionLast=$null
        Assert-That ((Get-YumSavedGameSessionCount) -eq $n -and $null -ne (Get-YumLastGameSession)) ('{0} saved.' -f $n)
        $y['CommunityGamesPending']=$true
        $r=Remove-YumGameSessions
        Assert-That ([bool]$r.Success -and $r.Count -eq $n -and -not (Test-Path -LiteralPath (Get-YumGameSessionPath)) -and $null -eq (Get-YumLastGameSession) -and -not [bool]$y['CommunityGamesPending']) ('{0} deleted: file, last-game report and waiting send are gone.' -f $n)
    }
    # a damaged file, and the half-written one next to it
    [IO.File]::WriteAllText((Get-YumGameSessionPath),'{ not json'); [IO.File]::WriteAllText((Get-YumGameSessionPath)+'.tmp','x')
    Assert-That ((Get-YumSavedGameSessionCount) -eq -1 -and (Get-YumSavedGameSessionsLine) -match 'could not be read') 'A damaged file: the line says so.'
    Assert-That ([bool](Remove-YumGameSessions).Success -and @(Get-ChildItem -LiteralPath $tmp -Filter 'game-sessions*').Count -eq 0) 'A damaged file is deleted too.'
    # a file that is held open cannot be deleted: said, nothing pretended
    & $put @(& $ses 60); $y.GameSessionLast=$null; $n0=[int]$y['GameSessionsDeleted']; $fs=[IO.File]::Open((Get-YumGameSessionPath),[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try{ $script:Logs.Clear(); $r=Remove-YumGameSessions; Assert-That (-not [bool]$r.Success -and $r.Reason -and [int]$y['GameSessionsDeleted'] -eq $n0 -and (Get-YumSavedGameSessionCount) -eq 1) 'Not deletable: it says so and nothing changes.' }finally{ $fs.Dispose(); $script:Logs.Clear() }

    # during a game: the running one goes on and is saved alone
    & $clear; $c.AutoDetectGames=$true; & $put @(1..5 | ForEach-Object { & $ses (900-$_*40) 'Old Game' }); & $mode 'watch' $t; & $run $t 60 $true
    $live=$y.GameSession; [void](Remove-YumGameSessions)
    Assert-That ([object]::ReferenceEquals($live,$y.GameSession)) 'Deleting during a game does not end it.'
    & $run $t.AddSeconds(60) 40 $true; & $run $t.AddSeconds(100) 12 $false
    $l=@(& $saved); Assert-That ($l.Count -eq 1 -and $l[0].Name -eq 'REPO' -and [double]$l[0].Minutes -ge 1.5) ('Only the running game is saved afterwards ({0}).' -f (@($l | ForEach-Object { $_.Name }) -join ','))

    # while another thread holds the file's lock (a session being saved), deleting waits for it
    $rs=[runspacefactory]::CreateRunspace(); $rs.Open(); $ps=[powershell]::Create(); $ps.Runspace=$rs
    try{
        [void]$ps.AddScript('param($Lock,$Flag) [Threading.Monitor]::Enter($Lock); try{ $Flag.Held=$true; Start-Sleep -Milliseconds 1500; $Flag.Done=$true }finally{ [Threading.Monitor]::Exit($Lock) }')
        $flag=[hashtable]::Synchronized(@{Held=$false;Done=$false}); [void]$ps.AddArgument($y.GameSessionLock); [void]$ps.AddArgument($flag); $as=$ps.BeginInvoke()
        Assert-That (& $wait { [bool]$flag.Held } 20) 'The other thread has the lock.'
        [void](Remove-YumGameSessions); Assert-That ([bool]$flag.Done) 'Deleting waited until the save was finished.'
        [void]$ps.EndInvoke($as)
    }finally{ $ps.Dispose(); $rs.Dispose() }
    Assert-That (-not (Test-Path -LiteralPath (Get-YumGameSessionPath))) 'And nothing old came back.'

    # not shared yet: never sent
    $script:Sent=0; function Send-YumCommunityResults { param($Payload,$Poster) $script:Sent++; return [pscustomobject]@{Success=$true;Reason='ok'} }
    function Get-YumCommunityMachine { [pscustomobject]@{Cpu='AMD Ryzen 7 5800H';CpuKey='amd ryzen 7 5800h';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='Windows 11 build 26300'} }
    function Get-YumCommunityGpuName { 'X' }
    function Get-YumCommunityRamGB { 16 }
    function Show-YumToast { param($Kind,$Text,$Seconds) }
    foreach($k in @($c.Keys | Where-Object { $_ -like 'Community*' })){ $c.Remove($k) }
    $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityShareResults']=$true; $c['CommunityShareAsked']=$true; $c['CommunityFirstSendNotice']=$true; $c['CommunityGamesListVersion']=$script:YumGamesShareListVersion
    & $put @(& $ses 60); [void](Remove-YumGameSessions); $r=Send-YumCommunityGamesNow
    Assert-That (-not [bool]$r.Tried -and $script:Sent -eq 0) 'Deleted before the send: not sent.'
    & $put @(& $ses 60)
    $realSelect=${function:Select-YumGameSessionsToSend}
    function Select-YumGameSessionsToSend { param([object[]]$Sessions) $p=& $realSelect -Sessions $Sessions; [void](Remove-YumGameSessions); return $p }
    $r=Send-YumCommunityGamesNow; Assert-That (-not [bool]$r.Tried -and $script:Sent -eq 0) 'Deleted while the send was being prepared: not sent.'
    Set-Item -Path function:Select-YumGameSessionsToSend -Value $realSelect
    & $put @(& $ses 60); $r=Send-YumCommunityGamesNow; Assert-That ([bool]$r.Success -and $script:Sent -eq 1) 'A new session afterwards is sent as usual, also one played with Automatic care off.'
    # Q-019 (CEO, 22 Dec 2026): "Detect games automatically" off, games saved before. They can still be shared while sharing is on,
    # and the text names two ways to stop that. Both have to work: deleting them, and turning sharing off.
    $c.AutoDetectGames=$false; $c['CommunityLastGamesSendAt']=$null; & $put @(& $ses 55); $r=Send-YumCommunityGamesNow
    Assert-That ([bool]$r.Success -and $script:Sent -eq 2) 'Detection off, sharing on: a game saved before is still shared, as the text says.'
    $c['CommunityLastGamesSendAt']=$null; & $put @(& $ses 52); [void](Remove-YumGameSessions); $r=Send-YumCommunityGamesNow; [void](Invoke-YumCommunityAfterGame)
    Assert-That (-not [bool]$r.Tried -and $script:Sent -eq 2) 'Detection off, saved sessions deleted: nothing more is sent.'
    $c['CommunityShareResults']=$false; $c['CommunityLastGamesSendAt']=$null; & $put @(& $ses 51); $r=Send-YumCommunityGamesNow; [void](Invoke-YumCommunityAfterGame)
    Assert-That (-not [bool]$r.Tried -and $script:Sent -eq 2) 'Detection off, sharing turned off: nothing more is sent.'
    $c.AutoDetectGames=$true
    $c['CommunityShareResults']=$false; $c['CommunityLastGamesSendAt']=$null; & $put @(& $ses 50); [void](Invoke-YumCommunityAfterGame)
    Assert-That ($script:Sent -eq 2) 'Someone who said no: nothing is sent.'

    # the question itself
    $quiet=Get-YumDeleteGameSessionsText; $busy=Get-YumDeleteGameSessionsText -Running $true
    Assert-That ($busy.StartsWith($quiet) -and $busy.Length -gt $quiet.Length -and $busy -match 'saved as a new session when it ends') 'During a game the question adds that the game goes on, and says the rest unchanged.'
    $script:Asked=$null; $script:Answer=$false; function Show-YumConfirmOption { param($Title,$Heading,$Message,$Option,$OptionNote,$Checked,$OkText,$CancelText,[switch]$Warning) $script:Asked=@{Heading=$Heading;Message=$Message;Ok=$OkText}; [pscustomobject]@{Ok=$script:Answer;Checked=$false} }
    $y.GameSession=$null
    Assert-That (-not (Invoke-YumDeleteGameSessionsFlow) -and (Get-YumSavedGameSessionCount) -eq 1) 'Answered no: nothing is deleted.'
    foreach($w in 'never be shared','already shared stay with us','Measure games','log can still name games'){ Assert-That ($script:Asked.Message -match [regex]::Escape($w)) ('The question says: {0}' -f $w) }
    Assert-That ($script:Asked.Message -notmatch 'playing now') 'No game runs: no word about one.'
    $y.GameSession=@{Name='x'}; $script:Answer=$true
    Assert-That ((Invoke-YumDeleteGameSessionsFlow) -and (Get-YumSavedGameSessionCount) -eq 0 -and $script:Asked.Message -match 'playing now goes on') 'Answered yes during a game: deleted, and the question said the game goes on.'
    $y.GameSession=$null

    # ---- 6: texts and what stays tied to Automatic care
    $sx=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Settings.xaml')); $mx=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\MainWindow.xaml')); $mw=[IO.File]::ReadAllText((Join-Path $repo 'UI\MainWindow.ps1')); $doc=[IO.File]::ReadAllText((Join-Path $repo 'Docs\SHARED-DATA.md'))
    Assert-That ($sx -match 'x:Name="AutoDetectGames"[\s\S]{0,400}even when &quot;Share my game results&quot; is off\. You can delete them here\.' -and $sx -match 'x:Name="GameSessionsDelete"') 'Settings: kept on this PC even with sharing off, and the delete button right there.'
    Assert-That ($sx -match 'keeps no new game sessions, and games you play from now on aren''t shared\. Games saved before this can still be shared while sharing is on\. To stop that, turn off sharing or delete the saved sessions\. YUMRAM still checks whether a game it knows is running, only so that it doesn''t disturb it') 'Settings: what "off" means is explained.'
    Assert-That ($mx -match 'x:Name="AutoGame"[\s\S]{0,300}Delete them in Settings') 'Overview: the same, with where to delete them.'
    Assert-That ($doc -match 'Delete saved game sessions' -and $doc -match 'game-sessions\.json') 'Docs\SHARED-DATA.md says it too.'
    foreach($f in 'Invoke-YumVramWatch','Invoke-YumGameStandbyGuard'){ Assert-That ($mw -match ('MonitoringActive\)\{ ?(try\{ ?)?'+$f)) ('{0} still runs only with Automatic care on.' -f $f) }
    Assert-That ($mw -match 'Stop-YumGameWatch -ForGood\}catch\{\};Stop-YumMonitoring' -and $mw -match 'Update-YumGameWatch') 'The window starts the watch and stops it for good on closing.'
    'PASS: games are noticed with Automatic care off, nothing is cleaned then, and saved game sessions can be deleted.'
}finally{
    try{ Stop-YumGameWatch -ForGood }catch{}
    $script:Yum.ConfigDirectory=$savedDir
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
