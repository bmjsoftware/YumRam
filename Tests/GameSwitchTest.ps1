#requires -Version 5.1
# 5.28.9 (CEO, I5 + I6, release blockers): game sessions do not restart, and RAM cleans do not fire mid-play, when
# detection flips between programs; Lightyear Frontier (FarMech-Win64-Shipping) is detected and named.
# Seen in the owner's log: REPO -> "Minecraft" -> REPO within 20 s = two sessions and two cleans; 4-14 s "Minecraft"
# blips each got a clean. Stand-in clock, processes and clean - nothing is cleaned, no file outside a temp folder.
# #78 (CEO 2026-12-14): a session only from 30 s on (then "Game detected", priority once - on the game, not its starter);
# "Game closed" only after 10 s missing; titles only from store libraries; name-only Unreal games never shared; no
# shared name with the user or PC name in it.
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
    function Set-YumGamePriority { param($Process) $script:Prio++; $script:PrioPid=[int]$Process.Id; return $true }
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
    Assert-That ($null -ne $script:Yum.GameSession -and -not ($script:Logs -contains 'Game closed.')) 'One missed detection keeps the session (10 s grace).'
    for($i=47;$i -le 56;$i++){ & $tick $t.AddSeconds($i) 0 $null }
    Assert-That ($null -eq $script:Yum.GameSession -and ($script:Logs -contains 'Game closed.')) 'Missing for 10 s ends the session.'

    # 2. Five short "Minecraft" blips (4-14 s, minutes apart): no clean at all.
    & $reset
    $t=[datetime]'2026-12-12 00:57:00'
    $sessFile=Get-YumGameSessionPath; $nSaved={ if(Test-Path -LiteralPath $sessFile){ @(Read-YumJsonList -Path $sessFile).Count }else{ 0 } }; $before=& $nSaved
    foreach($len in 4,9,14,6,11){ for($i=0;$i -lt $len;$i++){ & $tick $t.AddSeconds($i) 4444 'Minecraft' }; for($i=$len;$i -le $len+12;$i++){ & $tick $t.AddSeconds($i) 0 $null }; $t=$t.AddMinutes(9) }
    Assert-That ($script:Cleans.Count -eq 0) ('Short blips get no clean ({0}).' -f $script:Cleans.Count)
    Assert-That ($script:Prio -eq 0 -and (& $detected) -eq 0 -and $null -eq $script:Yum.GameSession -and (& $nSaved) -eq $before) ('Under 30 s is not a session: no "Game detected", no priority, nothing saved ({0} detected, {1} priority).' -f (& $detected),$script:Prio)
    Assert-That (@($script:Logs | Where-Object { $_ -match 'ran under 30 s' }).Count -eq 5 -and -not ($script:Logs -contains 'Game closed.')) ('One short log line per blip ({0}).' -f ($script:Logs -join ' | '))

    # 3. A starter and its game, detection flipping every second for 2 minutes: one session, one clean, the child followed.
    foreach($pair in @(@('Marvel','Marvel-Win64-Shipping',''),@('DREADMOOR','Dreadmoor-Win64-Shipping','DREADMOOR'),@('LightyearFrontier','FarMech-Win64-Shipping',''))){
        & $reset
        $parent=@{ 701=0; 702=701 }; $po={ param($p) [int]$parent[[int]$p] }
        $t=[datetime]'2026-12-13 10:00:00'
        for($i=0;$i -lt 120;$i++){ if($i % 2){ & $tick $t.AddSeconds($i) 702 $pair[1] $pair[2] $po }else{ & $tick $t.AddSeconds($i) 701 $pair[0] $pair[2] $po } }
        Assert-That ((& $detected) -eq 1 -and $script:Cleans.Count -eq 1 -and $script:Prio -eq 1) ('{0} / {1}: one session, one clean, priority once ({2} sessions, {3} cleans).' -f $pair[0],$pair[1],(& $detected),$script:Cleans.Count)
        Assert-That ([int]$script:Yum.GameSession.ProcessId -eq 702 -and $script:PrioPid -eq 702) ('{0}: the session follows the game''s own program (the child), and its priority is raised on it, not the starter ({1}).' -f $pair[1],$script:PrioPid)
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
    foreach($p in @(@('Proj-Win64-Shipping','Proj'),@('Maine-WinGDK-Shipping','Maine'),@('Game-Win64-Test','Game'),@('TslGame_BE','TslGame'),@('EldenRing_EAC.exe','EldenRing'))){
        Assert-That ((Get-YumGameShownName -ProcessName $p[0]) -eq $p[1] -and (Get-YumGameKey $p[0]) -eq (Get-YumGameKey $p[1])) ('{0} is shown as {1}, with the same key.' -f $p[0],$p[1]) }
    # Personal names (#78): the user and PC name, a Windows-made PC name, a Users folder.
    $pw=@(Get-YumPersonalWords -Names 'Jane.Smith','DESKTOP-4F2K9QX','Bo')
    Assert-That (($pw -join ',') -eq 'jane,smith,4f2k9qx') ('Get-YumPersonalWords: parts of 3+ characters, no "desktop" ({0}).' -f ($pw -join ','))
    Assert-That ((Test-YumNameHasPersonal -Name 'Jane Quest' -Words $pw) -and (Test-YumNameHasPersonal -Name 'JaneSmithGame' -Words $pw) -and (Test-YumNameHasPersonal -Name 'DESKTOP-AB12CDE' -Words @()) -and (Test-YumNameHasPersonal -Name 'Users Demo' -Words @()) -and -not (Test-YumNameHasPersonal -Name 'Lightyear Frontier' -Words $pw) -and -not (Test-YumNameHasPersonal -Name 'Desktop Dungeons' -Words @())) 'Test-YumNameHasPersonal: user / PC names refused, game names kept.'
    $okRow={ param($name) [pscustomobject]@{Schema=$script:YumCommunitySchema;Kind='yumram-game-sessions';App='t';Day='2026-12-14';Machine=[pscustomobject]@{Cpu='QA CPU';CpuKey='qa';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='26300'};Games=@([pscustomobject]@{Game=$name;CareLevel='Balanced';Sessions=1;Minutes=5;TopUps=0;OnBattery=$false})} }
    Assert-That ((Test-YumGameSessionsPayload -Payload (& $okRow 'Jane Quest') -PersonalWords $pw) -ne '' -and (Test-YumGameSessionsPayload -Payload (& $okRow 'Fortnite') -PersonalWords $pw) -eq '') 'The payload check refuses a game name with the user or PC name in it.'
    $u=[string]$env:USERNAME
    if((@(Get-YumPersonalWords) | Where-Object { $_.Length -ge 3 }).Count){
        $mine=@([pscustomobject]@{Name=('{0} Quest' -f ($u -replace '[^A-Za-z0-9]',''));Started='2026-12-14T10:00:00Z';Minutes=5;TopUps=0;CareLevel='Balanced';OnBattery=$false;Local=$false},[pscustomobject]@{Name='Fortnite';Started='2026-12-14T11:00:00Z';Minutes=5;TopUps=0;CareLevel='Balanced';OnBattery=$false;Local=$false})
        $pl=New-YumGameSessionsPayload -Sessions $mine -Machine ([pscustomobject]@{Cpu='QA CPU';CpuKey='qa';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='26300'}) -Gpu '' -RamGB 16
        Assert-That ((@($pl.Games | ForEach-Object { $_.Game }) -join ',') -eq 'Fortnite') 'A game named after this PC''s user is left out of what is shared.'
    }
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
    Assert-That ($w -match 'Get-GameVerdict -Name \$p\.ProcessName -Path \$ip' -and $w -match 'Test-UnrealGameName -Name \$Name -Path \$Path' -and $w -match 'Select-GameHit -Hits \$hits\.ToArray\(\) -ForegroundPid \$fg' -and $w -notmatch 'folderHit') 'The live snapshot collects every game process and chooses one.'
    # #78: titles only from a store's library, never a "Games" folder of the user's own, nothing under C:\Users.
    foreach($p in 'D:\Games\Jane Smith\Binaries\Win64\Proj-Win64-Shipping.exe','D:\Jane\Games\Secret Project 2026\Proj-Win64-Shipping.exe','C:\Users\Jane\Games\MyStuff\run.exe','C:\Users\Jane\SteamLibrary\steamapps\common\Some Game\g.exe','D:\Jane\FarMech\Binaries\Win64\FarMech-Win64-Shipping.exe','D:\Work\ClientX_Confidential\Builds\Demo-Win64-Shipping.exe'){
        Assert-That ((Get-GameTitleFromPath -Path $p) -eq '') ('No title from {0}.' -f $p) }
    Assert-That ((Get-YumGameShownName -ProcessName 'FarMech-Win64-Shipping' -Title (Get-GameTitleFromPath -Path 'D:\Jane\FarMech\Binaries\Win64\FarMech-Win64-Shipping.exe')) -ne 'Jane') 'D:\Jane\FarMech\...: never "Jane".'
    Assert-That ((Get-GameTitleFromPath -Path 'C:\XboxGames\Grounded\Content\Maine-WinGDK-Shipping.exe') -eq 'Grounded' -and (Get-GameTitleFromPath -Path 'D:\GOG Games\Cyberpunk 2077\bin\x64\Cyberpunk2077.exe') -eq 'Cyberpunk 2077' -and (Get-GameTitleFromPath -Path 'C:\Riot Games\VALORANT\live\VALORANT.exe') -eq 'VALORANT') 'Store libraries still give the title.'
    foreach($n in 'ShaderCompileWorker','UnrealLightmass','UnrealPak','UE4PrereqSetup_x64','UEPrereqSetup_x64','CrashReportClient','UnrealCEFSubProcess'){
        Assert-That (-not (Test-GameFolderPath -Name $n -Path "E:\SteamLibrary\steamapps\common\DREADMOOR\Engine\Binaries\Win64\$n.exe") -and -not (Test-GameFolderPath -Name $n -Path "E:\SteamLibrary\steamapps\common\DREADMOOR\$n.exe")) ('{0} is never a game.' -f $n) }
    Assert-That ($w -match 'Local=\(\[string\]::IsNullOrWhiteSpace\(\[string\]\$c\.Title\) -and \[string\]\$c\.ProcessName -match') 'The snapshot marks a name-only Unreal game Local.'

    # 7. #78: a name-only Unreal game is tracked here but never shared; a session's minutes end when it was last seen.
    & $reset; Remove-Item -LiteralPath $sessFile -Force -ErrorAction SilentlyContinue
    $t=[datetime]'2026-12-14 09:00:00'
    $loc={ param([datetime]$At,[int]$GamePid,[string]$Name,[bool]$Local) Update-YumGameState -Snapshot ([pscustomobject]@{Game=[pscustomobject]@{Detected=($GamePid -gt 0);ProcessId=$GamePid;ProcessName=$Name;Title='';Local=$Local};Memory=[pscustomobject]@{AvailableGB=6.0;TotalGB=15.7};CPU=20;GPU3D=50}) -Now $At -ParentOf $none -IsAlive $alive }
    for($i=0;$i -le 90;$i+=2){ & $loc $t.AddSeconds($i) 900 'Proj-Win64-Shipping' $true }
    for($i=92;$i -le 104;$i+=2){ & $loc $t.AddSeconds($i) 0 '' $false }
    for($i=0;$i -le 90;$i+=2){ & $loc $t.AddMinutes(5).AddSeconds($i) 901 'cs2' $false }
    for($i=92;$i -le 104;$i+=2){ & $loc $t.AddMinutes(5).AddSeconds($i) 0 '' $false }
    $saved=@(Read-YumJsonList -Path $sessFile)
    Assert-That ($saved.Count -eq 2 -and [string]$saved[0].Name -eq 'Proj' -and [bool]$saved[0].Local -and -not [bool]$saved[1].Local) ('Both games are saved here, the name-only one marked Local ({0}).' -f (($saved | ForEach-Object { '{0}/{1}' -f $_.Name,$_.Local }) -join ','))
    Assert-That ([double]$saved[0].Minutes -eq 1.5) ('Minutes end when the game was last seen, not after the 10 s wait ({0}).' -f $saved[0].Minutes)
    $share=@(Get-YumGameSessionsForSharing)
    Assert-That ($share.Count -eq 1 -and [string]$share[0].Name -eq 'cs2') 'Only the store/known game is offered for sharing.'
    $pl=New-YumGameSessionsPayload -Sessions $saved -Machine ([pscustomobject]@{Cpu='QA CPU';CpuKey='qa';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='26300'}) -Gpu '' -RamGB 16
    Assert-That ((@($pl.Games | ForEach-Object { $_.Game }) -join ',') -eq 'cs2') 'The share payload leaves a Local game out even when handed it.'
    # Close-YumGameSessionState: an unconfirmed session is dropped with one line; a confirmed one is saved.
    $script:Logs.Clear(); $script:Yum.GameSession=[hashtable]::Synchronized(@{Name='Blip';ProcessId=5;Started=$t;Confirmed=$false})
    Close-YumGameSessionState -Closed
    Assert-That ($null -eq $script:Yum.GameSession -and ($script:Logs -join '|') -match 'Blip PID 5 ran under 30 s' -and -not ($script:Logs -contains 'Game closed.')) 'Close-YumGameSessionState drops a session under 30 s.'
    # 8. #78 privacy MUST (CEO): a program found only through a "Games" folder (or a "-Shipping" name) works here but is never
    #    shared; a store library's title or a game YUMRAM knows is. QA's three paths.
    & $reset; Remove-Item -LiteralPath $sessFile -Force -ErrorAction SilentlyContinue
    $paths=@('D:\Games\Jane\SecretProject2026\SecretProject2026.exe','C:\Users\Jane.Smith\Games\MyStuff\run.exe','D:\Games\ClientX\ClientX_Confidential_Build.exe')
    foreach($pp in $paths){ Assert-That ((Test-GameFolderPath -Name ([IO.Path]::GetFileNameWithoutExtension($pp)) -Path $pp) -and (Get-GameTitleFromPath -Path $pp) -eq '') ('Detected as a game, but with no store title: {0}' -f $pp) }
    $cases=@(@(910,'SecretProject2026',''),@(911,'run',''),@(912,'ClientX_Confidential_Build',''),@(913,'cs2',''),@(914,'Hades','Hades'),@(915,'FarMech-Win64-Shipping',''))
    $ttl={ param([datetime]$At,[int]$GamePid,[string]$Name,[string]$Title) Update-YumGameState -Snapshot ([pscustomobject]@{Game=[pscustomobject]@{Detected=($GamePid -gt 0);ProcessId=$GamePid;ProcessName=$Name;Title=$Title;Local=$false};Memory=[pscustomobject]@{AvailableGB=6.0;TotalGB=15.7};CPU=20;GPU3D=50}) -Now $At -ParentOf $none -IsAlive $alive }
    $k=0
    foreach($cs in $cases){
        $t0=$t.AddMinutes(10+5*$k); $k++
        for($i=0;$i -le 90;$i+=2){ & $ttl $t0.AddSeconds($i) $cs[0] $cs[1] $cs[2] }
        for($i=92;$i -le 104;$i+=2){ & $ttl $t0.AddSeconds($i) 0 '' '' }
    }
    $saved=@(Read-YumJsonList -Path $sessFile)
    $flags=($saved | ForEach-Object { '{0}/{1}' -f $_.Name,[bool]$_.Local }) -join ','
    Assert-That ($flags -eq 'SecretProject2026/True,run/True,ClientX_Confidential_Build/True,cs2/False,Hades/False,Lightyear Frontier/False') ('All six are tracked here; only the store title and the games YUMRAM knows may be shared ({0}).' -f $flags)
    $share=@(Get-YumGameSessionsForSharing)
    Assert-That ((@($share | ForEach-Object { $_.Name }) -join ',') -eq 'cs2,Hades,Lightyear Frontier') ('Offered for sharing: {0}' -f (@($share | ForEach-Object { $_.Name }) -join ','))
    $pl=New-YumGameSessionsPayload -Sessions $saved -Machine ([pscustomobject]@{Cpu='QA CPU';CpuKey='qa';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='26300'}) -Gpu '' -RamGB 16
    $games=(@($pl.Games | ForEach-Object { $_.Game }) | Sort-Object) -join ','
    Assert-That ($games -eq 'cs2,Hades,Lightyear Frontier' -and ($pl | ConvertTo-Json -Depth 6) -notmatch 'Secret|ClientX|"run"') ('The payload: {0}' -f $games)
    # Sessions saved by an older YUMRAM (no Local field): only games YUMRAM knows.
    $old=@([pscustomobject]@{Name='SecretProject2026';Minutes=5;Started='2026-12-14T09:00:00'},[pscustomobject]@{Name='cs2';Minutes=5;Started='2026-12-14T09:10:00'},[pscustomobject]@{Name='Marvel Rivals';Minutes=5;Started='2026-12-14T09:20:00'},[pscustomobject]@{Name='run';Minutes=5;Started='2026-12-14T09:30:00'})
    Assert-That ((@($old | Where-Object { Test-YumGameSessionShareable $_ } | ForEach-Object { $_.Name }) -join ',') -eq 'cs2,Marvel Rivals') 'Older saved sessions: only games YUMRAM knows are shareable.'
    Assert-That ((Test-YumKnownGameName 'VALORANT-Win64-Shipping') -and (Test-YumKnownGameName 'FarMech-Win64-Shipping') -and (Test-YumKnownGameName 'League of Legends') -and -not (Test-YumKnownGameName 'Proj-Win64-Shipping') -and -not (Test-YumKnownGameName '')) 'Test-YumKnownGameName compares by game key.'
    $dk=@((Get-Content -LiteralPath (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json).KnownGames)
    Assert-That ($dk.Count -gt 20 -and @($dk | Where-Object { $script:YumShippedKnownGames -notcontains [string]$_ }).Count -eq 0) ('The default config''s KnownGames are all on YUMRAM''s own list: missing {0}' -f (@($dk | Where-Object { $script:YumShippedKnownGames -notcontains [string]$_ }) -join ','))
} finally { $script:Yum.ConfigDirectory=$savedDir; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'GameSwitchTest passed.'
