#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (owner: "what if people play more than one game"): two games at once, or a small companion game that is open all day.
#  1  the game that is played stays the game, also beside one that uses more memory
#  2  a game nobody has played for 15 minutes is "only open"
#  3  every running game is left alone, whichever one YUMRAM follows
#  4  nothing waits for a game that is only open, and everything waits again as soon as it is played
#  5  files that waited for a game are looked at after the next start (Q-082)
# Made-up games, windows and clock. No program is started, trimmed or slowed down.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-twogames-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$savedDir=$script:Yum.ConfigDirectory; $savedFile=$script:Yum.ConfigFile
try{
    $script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=(Join-Path $tmp 'config.json'); $y=$script:Yum
    $script:Logs=New-Object System.Collections.Generic.List[string]
    function Write-YumLog { param([string]$Message) $script:Logs.Add($Message) }
    function Write-YumLogException { param([string]$Context,$Exception) $script:Logs.Add(('ERROR {0}: {1}' -f $Context,$Exception.Message)) }
    $src=[IO.File]::ReadAllText((Join-Path $repo 'Core\TelemetryWorker.ps1')); $ast=[Management.Automation.Language.Parser]::ParseInput($src,[ref]$null,[ref]$null)
    $want='Test-SameGameFolder','Update-GameFront','Select-GameHit','Test-ForegroundFullScreen'
    $fns=@($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in $want },$true)); Assert-That ($fns.Count -eq $want.Count) 'The worker has the functions.'
    . ([scriptblock]::Create(($fns | ForEach-Object { $_.Extent.Text }) -join "`n"))
    $script:GameIdleMinutes=[int][regex]::Match($src,'\$script:GameIdleMinutes=(\d+)').Groups[1].Value; Assert-That ($script:GameIdleMinutes -eq 15) '15 minutes.'

    $lib='D:\SteamLibrary\steamapps\common\'
    $both={ @([pscustomobject]@{ProcessId=100;ProcessName='BigGame';Title='Big Game';WorkingSet=300MB;Path=($lib+'Big Game\BigGame.exe')},[pscustomobject]@{ProcessId=200;ProcessName='Companion';Title='Companion';WorkingSet=900MB;Path=($lib+'Companion\Companion.exe')}) }
    # One look every 5 seconds: which game is it, and is anybody playing? -Front 0 = another program is in front.
    $script:Clock=[datetime]'2026-12-22 18:00:00'
    $look={ param([int]$Seconds,[int]$Front,[string]$FrontPath='C:\Program Files\Browser\browser.exe',[bool]$Full=$false,$Hits=$null)
        $r=$null
        for($i=0;$i -lt $Seconds;$i+=5){ $script:Clock=$script:Clock.AddSeconds(5); $h=@($(if($null -ne $Hits){ & $Hits }else{ & $both })); $idle=Update-GameFront -Hits $h -ForegroundPid $(if($Front){$Front}else{999}) -ForegroundPath $FrontPath -FullScreen $Full -Now $script:Clock; $r=[pscustomobject]@{Pid=[int](Select-GameHit -Hits $h -ForegroundPid $(if($Front){$Front}else{999})).ProcessId;Idle=[bool]$idle} }
        $r }
    $new={ $script:GameFront=@{}; $script:GameFrontAt=$null }

    # ---- 1
    & $new; $r=& $look 600 100; Assert-That ($r.Pid -eq 100 -and -not $r.Idle) 'The game in front is the game.'
    $r=& $look 300 0; Assert-That ($r.Pid -eq 100 -and -not $r.Idle) 'Five minutes in another window: still the played game, not the companion with more memory.'
    $r=& $look 10 200; Assert-That ($r.Pid -eq 200) 'A click on the companion: it is in front.'
    $r=& $look 60 0; Assert-That ($r.Pid -eq 100) 'After that click the played game is the game again.'
    $r=& $look 1200 200; $r=& $look 5 0; Assert-That ($r.Pid -eq 200) 'Really played for 20 minutes: now it is the other one.'
    Assert-That ((Select-GameHit -Hits (& $both) -ForegroundPid 0).ProcessId -eq 200) 'Without any note, the larger one, as before.'

    # ---- 2
    & $new; $only={ (& $both)[1] }
    $r=& $look 840 0 -Hits $only; Assert-That (-not $r.Idle) 'A game that just started counts as played, also before its window is in front.'
    $r=& $look 120 0 -Hits $only; Assert-That ($r.Idle -and $r.Pid -eq 200) 'Never in front for 15 minutes: only open.'
    $r=& $look 5 200 -Hits $only; Assert-That (-not $r.Idle) 'In front: played, at the next look.'
    $r=& $look 1000 0 -Hits $only; Assert-That $r.Idle 'Only open again.'
    $r=& $look 5 0 -Full $true -Hits $only; Assert-That (-not $r.Idle) 'Something full screen: YUMRAM stays quiet.'
    $r=& $look 1000 0 -Hits $only; $r=& $look 5 0 -FrontPath ($lib+'Companion\bin\Window.exe') -Hits $only; Assert-That (-not $r.Idle) 'A window from the game''s own folder counts as the game.'
    $r=& $look 1000 0; Assert-That $r.Idle 'Two games, nobody plays either.'; $r=& $look 5 100; Assert-That (-not $r.Idle) 'One of the two is played.'
    $h=@(& $only); $h[0].ProcessName='Another'; [void](& $look 1000 0 -Hits $only); Assert-That (-not (Update-GameFront -Hits $h -ForegroundPid 999 -Now $script:Clock)) 'A new program with a used process number starts afresh.'
    foreach($c in @(@('D:\S\steamapps\common\A\Bin\a.exe','D:\S\steamapps\common\A\a.exe',$true),@('D:\S\steamapps\common\A\a.exe','D:\S\steamapps\common\A\Bin\w.exe',$true),@('D:\S\steamapps\common\A\a.exe','D:\S\steam.exe',$false),@('D:\S\steamapps\common\A\a.exe','D:\S\steamapps\common\AB\b.exe',$false),@('D:\a.exe','D:\x\b.exe',$false),@('','D:\x\b.exe',$false))){ Assert-That ((Test-SameGameFolder -GamePath $c[0] -FrontPath $c[1]) -eq $c[2]) ('Same game folder: {0} | {1}' -f $c[0],$c[1]) }
    Assert-That ((Test-ForegroundFullScreen) -is [bool]) 'Without the Windows call: no error.'

    # ---- 3
    $mk={ param([bool]$Idle,[bool]$On=$true) [pscustomobject]@{ForegroundProcessId=1;CPU=5;GPU3D=0;Memory=[pscustomobject]@{AvailableGB=6.0;TotalGB=16.0;UsedPercent=60};Game=[pscustomobject]@{ProcessId=$(if($On){4444}else{0});ProcessName=$(if($On){'BigGame'}else{$null});Title='';Detected=$On;Local=$false;QuietPid=4444;Pids=[int[]]@(4444,[Diagnostics.Process]::GetCurrentProcess().Id,5555);Idle=$Idle}} }
    $y.Snapshot=& $mk $false
    foreach($id in 4444,5555){ Assert-That (Test-YumRunningGamePid -Id $id) "Running game: $id" }; Assert-That (-not (Test-YumRunningGamePid -Id 6666) -and -not (Test-YumRunningGamePid -Id 0)) 'Nothing else.'
    $set=[pscustomobject]@{Exclusions=@()}; $row={ param($Id) [pscustomobject]@{Name='whatever';Id=$Id;SessionId=1;Priority='Normal';Path='D:\x.exe'} }
    Assert-That ((Test-YumCpuBalanceEligible -P (& $row 5555) -ForegroundPid 1 -ForegroundName '' -GamePid 4444 -Settings $set) -eq 'protected-id') 'CPU care: the second game is left alone.'
    Assert-That ((Test-YumCpuBalanceEligible -P (& $row 6666) -ForegroundPid 1 -ForegroundName '' -GamePid 4444 -Settings $set) -ne 'protected-id') 'CPU care: another program is not a game.'
    $other=Get-Process | Where-Object { $_.Id -ne $PID -and $_.Id -gt 4 -and $_.ProcessName -eq 'explorer' } | Select-Object -First 1
    if($null -ne $other){
        $y.Config['ProtectedProcesses']=@(); $y.Snapshot.Game.Pids=[int[]]@(4444); $was=Test-YumProtectedProcess -Process $other -GamePid 4444
        $y.Snapshot.Game.Pids=[int[]]@(4444,$other.Id); Assert-That ((Test-YumProtectedProcess -Process $other -GamePid 4444) -and -not $was) 'RAM care: the second game is protected.'
        $y.Config['ProtectGame']=$false; Assert-That (-not (Test-YumProtectedProcess -Process $other -GamePid 4444)) '"Never trim the active game" off: neither is.'; $y.Config['ProtectGame']=$true
    }
    Assert-That ([IO.File]::ReadAllText((Join-Path $repo 'Core\MemoryReclaim.ps1')) -match '\$p\.Id -eq \$GamePid -or \(Test-YumRunningGamePid') 'Free RAM leaves it alone too.'

    # ---- 4: a companion's session is running; what waits, and what doesn't
    $script:Yum.GameSession=@{Name='Companion';ProcessId=4444;Started=(Get-Date).AddHours(-1);GoalGB=2.5;GoalMeasured=$true;LastTopUp=(Get-Date);Confirmed=$true;Local=$false;PriorityPid=4444;MissingSince=$null;CleanChecked=$true}; $y.GameWasRunning=$true
    function Update-YumGameSession { param($Snapshot,[switch]$CareOff) }; function Save-YumRunningGame { param($Now) }
    $y.Config.MinimumAvailableGB=4.0; $y.Config['AutoDetectGames']=$true
    $state={ '{0}{1}{2}{3}{4}' -f [int](Test-YumGamePlaying),[int](Test-YumGameQuiet),[int]((Get-YumEffectiveGoalGB) -eq 2.5),[int](Test-YumGameRamHold -Snapshot $y.Snapshot),[int]((Test-YumAutoAppUpdateConditions).Reason -eq 'a game is running') }
    $y.Snapshot=& $mk $false; Update-YumGameState -Snapshot $y.Snapshot -IsAlive { $true } -ParentOf { 0 }; Assert-That ((& $state) -eq '11111') ('Played: everything waits ({0}).' -f (& $state))
    $y.Snapshot=& $mk $true; Update-YumGameState -Snapshot $y.Snapshot -IsAlive { $true } -ParentOf { 0 }; Assert-That ((& $state) -eq '00000') ('Only open: nothing waits ({0}).' -f (& $state))
    Assert-That ($null -ne $y.GameSession -and $y.GameWasRunning) 'The session itself goes on.'
    Update-YumGameState -Snapshot $y.Snapshot -IsAlive { $true } -ParentOf { 0 }; Assert-That (@($script:Logs | Where-Object { $_ -match 'nobody has played it' }).Count -eq 1) 'One log line, not one per look.'
    Assert-That (-not (@($script:Logs) -match 'Companion|BigGame')) 'The line names no game.'
    $y.Snapshot=& $mk $false; Update-YumGameState -Snapshot $y.Snapshot -IsAlive { $true } -ParentOf { 0 }; Assert-That ((& $state) -eq '11111') 'Played again: everything waits again.'
    # detection off: the same, without a session
    $y.Config['AutoDetectGames']=$false; $y.Snapshot=& $mk $false $false; Update-YumGameState -Snapshot $y.Snapshot; Assert-That (Test-YumGameQuiet) 'Detection off, a game is played: quiet.'
    $y.Snapshot=& $mk $true $false; Update-YumGameState -Snapshot $y.Snapshot; Assert-That (-not (Test-YumGameQuiet)) 'Detection off, only open: not quiet.'
    # closed while it was only open: nothing sticks for the next game
    $y.Config['AutoDetectGames']=$true; $y.GameSession=$null; $y.GameWasRunning=$false
    Update-YumGameState -Snapshot ([pscustomobject]@{Game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Title='';Detected=$false;Local=$false}}); Assert-That (-not [bool]$y['GameIdle'] -and -not (Test-YumGameQuiet)) 'Closed: forgotten.'
    Set-YumGameIdle -Idle $true; Assert-That ([bool]$y['GameIdle']) 'The mark itself.'; Set-YumGameIdle -Idle $false
    # ---- 5: a made-up watched folder; the scan itself is replaced by a list
    $w=Join-Path $tmp 'watched'; $deep=Join-Path $w 'a\b'; $top=Join-Path $tmp 'top'; New-Item -ItemType Directory -Path $deep,(Join-Path $top 'sub') | Out-Null
    function Get-YumFileGuardFolders { @([pscustomobject]@{Path=$w;Sub=$true},[pscustomobject]@{Path=$top;Sub=$false}) }
    function Get-YumFileGuardExclusions { @() }
    $script:Scanned=@(); function Start-YumFileGuardScan { param([string[]]$Paths) $script:Scanned+=@($Paths | ForEach-Object { [IO.Path]::GetFileName($_) }) }
    $put={ param($Path,$When) [IO.File]::WriteAllText($Path,'made-up'); if($When){ [IO.File]::SetCreationTimeUtc($Path,$When); [IO.File]::SetLastWriteTimeUtc($Path,$When) } }
    $until={ param($Test) $end=(Get-Date).AddSeconds(15); while(-not (& $Test) -and (Get-Date) -lt $end){ Start-Sleep -Milliseconds 100 }; [bool](& $Test) }
    & $put (Join-Path $w 'old.zip') ([datetime]::UtcNow.AddDays(-3))
    $y.Config['GuardEnabled']=$true; $y.Config['GuardFiles']=$true; $y['FileGuard']=$null; $y['GameIdle']=$false; $y.GameWasRunning=$true
    Invoke-YumFileGuardTick; Assert-That (-not [string]$y.Config['GuardWaitingSince']) 'Nothing waits: nothing is written.'
    & $put (Join-Path $deep 'during.zip'); & $put (Join-Path $top 'startup.bat'); & $put (Join-Path $top 'sub\notwatched.bat'); & $put (Join-Path $w 'photo.jpg')
    Assert-That (& $until { $y.FileGuard.Watch.Pending -eq 2 }) 'Two files wait for the game.'
    Invoke-YumFileGuardTick; $mark=[string]$y.Config['GuardWaitingSince']; Assert-That ($mark -and -not $script:Scanned.Count) 'During the game: not looked at, and the time is kept.'
    $file=[IO.File]::ReadAllText((Join-Path $tmp 'config.json')); Assert-That ($file.Contains('GuardWaitingSince') -and $file -notmatch 'during\.zip|startup\.bat') 'Only the time is saved, no file name.'
    Invoke-YumFileGuardTick; Assert-That ([string]$y.Config['GuardWaitingSince'] -eq $mark) 'The first time stays.'
    # the PC is shut down during the game, and started again
    [void](Stop-YumFileGuard); $y['FileGuard']=$null; $y.GameWasRunning=$false; $y.Config=(ConvertTo-YumHashtable ($file | ConvertFrom-Json))
    Assert-That ([string]$y.Config['GuardWaitingSince'] -eq $mark) ('Read back at the next start: {0} | {1}' -f $mark,$y.Config['GuardWaitingSince'])
    Invoke-YumFileGuardTick; Assert-That (& $until { -not $y.FileGuard.Watch.CatchingUp -and $y.FileGuard.Watch.Pending -eq 2 }) ('Both are found again: {0}' -f $y.FileGuard.Watch.Pending)
    Start-Sleep -Milliseconds 2300; Invoke-YumFileGuardTick
    Assert-That ((@($script:Scanned | Sort-Object) -join '|') -eq 'during.zip|startup.bat') ('Both are checked, nothing older or elsewhere: {0}' -f ($script:Scanned -join '|'))
    Invoke-YumFileGuardTick; Assert-That (-not [string]$y.Config['GuardWaitingSince']) 'Afterwards the time is gone.'
    $y.Config['GuardWaitingSince']='rubbish'; Assert-That (-not (Start-YumFileGuardCatchUp -Watch $y.FileGuard.Watch) -and -not [string]$y.Config['GuardWaitingSince']) 'A broken value is dropped.'
    Set-YumFileGuardWaiting -Waiting $false; [void](Stop-YumFileGuard)
    Assert-That (-not (@($script:Logs) -match '^ERROR')) ('No errors: {0}' -f ($script:Logs -join ' | '))
}finally{ $script:Yum.ConfigDirectory=$savedDir; $script:Yum.ConfigFile=$savedFile; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'TwoGamesTest passed: the played game stays the game, every game is left alone, and nothing waits for one that is only open.'
