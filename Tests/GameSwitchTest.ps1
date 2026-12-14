#requires -Version 5.1
# 5.28.9 (CEO, I5 + I6, release blockers): game sessions do not restart, and RAM cleans do not fire mid-play, when
# detection flips between programs; Lightyear Frontier (FarMech-Win64-Shipping) is detected and named.
# Seen in the owner's log: REPO -> "Minecraft" -> REPO within 20 s = two sessions and two cleans; 4-14 s "Minecraft"
# blips each got a clean. Stand-in clock, processes and clean - nothing is cleaned, no file outside a temp folder.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-gameswitch-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$savedDir=$script:Yum.ConfigDirectory
try{
    $script:Yum.ConfigDirectory=$tmp
    $script:Yum.Config.AutoCleanOnGameStart=$true
    # Stand-ins: the clean, the priority, the log, the per-tick session work.
    $script:Cleans=New-Object System.Collections.Generic.List[string]; $script:Logs=New-Object System.Collections.Generic.List[string]; $script:Prio=0
    function Request-YumCleanup { param([switch]$Force) $script:Cleans.Add([string]$script:Yum.GameSession.Name); return $true }
    function Set-YumGamePriority { param($Process) $script:Prio++; return $true }
    function Write-YumLog { param([string]$Message) $script:Logs.Add($Message) }
    function Update-YumGameSession { param($Snapshot) }
    function Get-Process { param([int]$Id,$ErrorAction) [pscustomobject]@{Id=$Id;ProcessName='x'} }
    $snap={ param([int]$GamePid,[string]$Name,[string]$Title='')
        [pscustomobject]@{Game=[pscustomobject]@{Detected=($GamePid -gt 0);ProcessId=$GamePid;ProcessName=$Name;Title=$Title};Memory=[pscustomobject]@{AvailableGB=6.0;TotalGB=15.7};CPU=20;GPU3D=50} }
    $reset={ $script:Cleans.Clear(); $script:Logs.Clear(); $script:Prio=0; $script:Yum.GameSession=$null; $script:Yum.GameWasRunning=$false; $script:Yum.LastGamePid=0; $script:Yum['GameCandidate']=$null; $script:Yum['GameAutoCleanAt']=$null; $script:Yum['LastGamePrepUtc']=$null }
    $none={ param($p) 0 }; $alive={ param($p) $true }
    $tick={ param([datetime]$At,[int]$GamePid,[string]$Name,[string]$Title='',$ParentOf=$none,$IsAlive=$alive) Update-YumGameState -Snapshot (& $snap $GamePid $Name $Title) -Now $At -ParentOf $ParentOf -IsAlive $IsAlive }
    $detected={ @($script:Logs | Where-Object { $_ -like 'Game detected:*' }).Count }

    # 1. The owner's 02:45 sequence: REPO running (since 02:30, cleaned once then), Minecraft detected 02:45:07-02:45:26,
    #    REPO again 02:45:27, closed 02:45:53. One session for REPO, no extra clean.
    & $reset
    $t=[datetime]'2026-12-13 02:30:00'
    for($i=0;$i -le 40;$i++){ & $tick $t.AddSeconds($i) 17936 'REPO' }
    Assert-That ($script:Cleans.Count -eq 1 -and $script:Cleans[0] -eq 'REPO') ('REPO gets its one start clean 30 s in ({0}).' -f ($script:Cleans -join ','))
    $t=[datetime]'2026-12-13 02:45:07'
    for($i=0;$i -lt 20;$i++){ & $tick $t.AddSeconds($i) 23120 'Minecraft' }
    for($i=20;$i -lt 46;$i++){ & $tick $t.AddSeconds($i) 17936 'REPO' }
    Assert-That ((& $detected) -eq 1 -and $script:Yum.GameSession.Name -eq 'REPO' -and [int]$script:Yum.GameSession.ProcessId -eq 17936) ('02:45: REPO keeps its one session ({0} "Game detected" lines).' -f (& $detected))
    Assert-That ($script:Cleans.Count -eq 1) ('02:45: no extra clean ({0} cleans).' -f $script:Cleans.Count)
    Assert-That ($script:Prio -eq 1) 'The priority is set once.'
    & $tick $t.AddSeconds(46) 0 $null
    Assert-That ($null -eq $script:Yum.GameSession -and ($script:Logs -contains 'Game closed.')) 'Closing ends the session.'

    # 2. Five short "Minecraft" blips (4-14 s, minutes apart): no clean at all.
    & $reset
    $t=[datetime]'2026-12-12 00:57:00'
    foreach($len in 4,9,14,6,11){ for($i=0;$i -lt $len;$i++){ & $tick $t.AddSeconds($i) 4444 'Minecraft' }; & $tick $t.AddSeconds($len) 0 $null; $t=$t.AddMinutes(9) }
    Assert-That ($script:Cleans.Count -eq 0) ('Short blips get no clean ({0}).' -f $script:Cleans.Count)

    # 3. A starter and its game, detection flipping every second for 2 minutes: one session, one clean, the child followed.
    foreach($pair in @(@('Marvel','Marvel-Win64-Shipping',''),@('DREADMOOR','Dreadmoor-Win64-Shipping','DREADMOOR'),@('LightyearFrontier','FarMech-Win64-Shipping',''))){
        & $reset
        $parent=@{ 701=0; 702=701 }; $po={ param($p) [int]$parent[[int]$p] }
        $t=[datetime]'2026-12-13 10:00:00'
        for($i=0;$i -lt 120;$i++){ if($i % 2){ & $tick $t.AddSeconds($i) 702 $pair[1] $pair[2] $po }else{ & $tick $t.AddSeconds($i) 701 $pair[0] $pair[2] $po } }
        Assert-That ((& $detected) -eq 1 -and $script:Cleans.Count -eq 1 -and $script:Prio -eq 1) ('{0} / {1}: one session, one clean, priority once ({2} sessions, {3} cleans).' -f $pair[0],$pair[1],(& $detected),$script:Cleans.Count)
        Assert-That ([int]$script:Yum.GameSession.ProcessId -eq 702) ('{0}: the session follows the game''s own program (the child).' -f $pair[1])
    }
    Assert-That ($script:Yum.GameSession.Name -eq 'Lightyear Frontier') ('FarMech-Win64-Shipping is shown as Lightyear Frontier ({0}).' -f $script:Yum.GameSession.Name)

    # 4. Another game for 30 s takes over; its own clean waits for the 10-minute cooldown.
    & $reset
    $t=[datetime]'2026-12-13 12:00:00'
    for($i=0;$i -lt 40;$i++){ & $tick $t.AddSeconds($i) 100 'GameA' }
    for($i=40;$i -lt 110;$i++){ & $tick $t.AddSeconds($i) 200 'GameB' }
    Assert-That ((& $detected) -eq 2 -and $script:Yum.GameSession.Name -eq 'GameB') 'A game that stays the detected one for 30 s takes over.'
    Assert-That ($script:Cleans.Count -eq 1 -and @($script:Logs | Where-Object { $_ -match 'at most one per 10 min' }).Count -eq 1) ('At most one automatic clean per 10 minutes ({0}).' -f $script:Cleans.Count)
    for($i=0;$i -lt 40;$i++){ & $tick $t.AddMinutes(11).AddSeconds($i) 300 'GameC' $null $none { param($p) $false } }
    Assert-That ((& $detected) -eq 3 -and $script:Cleans.Count -eq 2) 'The session''s game gone: the new one takes over at once, and after 10 minutes it gets its clean.'

    # 5. Names: one key per game.
    Assert-That ((Get-YumGameKey 'FarMech-Win64-Shipping') -eq (Get-YumGameKey 'LightyearFrontier') -and (Get-YumGameKey 'Lightyear Frontier') -eq 'lightyearfrontier' -and (Get-YumGameKey 'Marvel-Win64-Shipping') -eq (Get-YumGameKey 'Marvel Rivals') -and (Get-YumGameKey 'Dreadmoor-Win64-Shipping.exe') -eq (Get-YumGameKey 'DREADMOOR')) 'Get-YumGameKey: a starter, its -Win64-Shipping program and the title are one game.'
    Assert-That ((Get-YumGameShownName -ProcessName 'FarMech-Win64-Shipping') -eq 'Lightyear Frontier' -and (Get-YumGameShownName -ProcessName 'x-Win64-Shipping' -Title 'Some Game') -eq 'Some Game' -and (Get-YumGameShownName -ProcessName 'REPO.exe') -eq 'REPO') 'Get-YumGameShownName: the title, else the program''s name.'
    Assert-That ((Test-YumGameRelated -CurrentPid 1 -CurrentName 'A' -NewPid 2 -NewName 'B' -ParentOf { param($p) if($p -eq 2){1}else{0} }) -and -not (Test-YumGameRelated -CurrentPid 1 -CurrentName 'A' -NewPid 2 -NewName 'B' -ParentOf { param($p) 0 })) 'Test-YumGameRelated: parent/child yes, unrelated no.'
    Assert-That ((Get-YumParentProcessId -ProcessId $PID) -gt 0) 'Get-YumParentProcessId reads a real parent.'
    Assert-That ((Get-Command Invoke-YumGameStartClean) -ne $null) 'Invoke-YumGameStartClean is the one start clean.'

    # 6. I6: detection (Core\TelemetryWorker.ps1's own functions).
    $w=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\TelemetryWorker.ps1'))
    $a=$w.IndexOf('function Test-GameFolderPath'); $b=$w.IndexOf('function Get-GameImagePath'); Invoke-Expression $w.Substring($a,$b-$a)
    $ly='C:\Program Files (x86)\Steam\steamapps\common\Lightyear Frontier\FarMech\Binaries\Win64\FarMech-Win64-Shipping.exe'
    Assert-That (Test-GameFolderPath -Name 'FarMech-Win64-Shipping' -Path $ly) 'FarMech-Win64-Shipping in a Steam library is a game.'
    Assert-That ((Get-GameTitleFromPath -Path $ly) -eq 'Lightyear Frontier' -and (Get-GameTitleFromPath -Path 'C:\Program Files (x86)\Steam\steamapps\common\Lightyear Frontier\LightyearFrontier.exe') -eq 'Lightyear Frontier' -and (Get-GameTitleFromPath -Path 'C:\Tools\x.exe') -eq '') 'Get-GameTitleFromPath: the library folder''s name, the same for the starter and the game.'
    Assert-That ((Test-UnrealGameName -Name 'Proj-Win64-Shipping' -Path 'D:\My stuff 2\Proj\Binaries\Win64\Proj-Win64-Shipping.exe') -and (Test-UnrealGameName -Name 'Proj-WinGDK-Shipping' -Path 'E:\X\Proj-WinGDK-Shipping.exe') -and -not (Test-UnrealGameName -Name 'Proj-Win64-Shipping' -Path 'C:\Windows\Temp\Proj-Win64-Shipping.exe') -and -not (Test-UnrealGameName -Name 'Proj' -Path 'D:\x\Proj.exe')) 'Test-UnrealGameName: an Unreal game counts wherever it is installed (not in Windows'' folders).'
    $hits=@([pscustomobject]@{ProcessId=1;ProcessName='LightyearFrontier';WorkingSet=50MB},[pscustomobject]@{ProcessId=2;ProcessName='FarMech-Win64-Shipping';WorkingSet=5GB},[pscustomobject]@{ProcessId=3;ProcessName='Other';WorkingSet=9GB})
    Assert-That ([int](Select-GameHit -Hits $hits -ForegroundPid 3).ProcessId -eq 3 -and [int](Select-GameHit -Hits $hits).ProcessId -eq 2 -and [int](Select-GameHit -Hits @($hits[0],$hits[2])).ProcessId -eq 3 -and $null -eq (Select-GameHit -Hits @())) 'Select-GameHit: the one in front, else the Unreal game program, else the biggest - never just the first found.'
    Assert-That ($w -match 'Test-UnrealGameName -Name \$p\.ProcessName -Path \$ip' -and $w -match 'Select-GameHit -Hits \$hits\.ToArray\(\) -ForegroundPid \$fg' -and $w -notmatch 'folderHit') 'The live snapshot collects every game process and chooses one.'
} finally { $script:Yum.ConfigDirectory=$savedDir; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'GameSwitchTest passed.'
