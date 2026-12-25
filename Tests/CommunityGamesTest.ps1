#requires -Version 5.1
# 5.28.7: real game results (opt-in) and the game detection they depend on.
#  1. Games in Steam / Epic / Xbox / "Games" folders are noticed by the live loop; launchers, crash reporters,
#     installers and helpers are not.
#  2. Only the needed numbers are shared: no paths, times of day, user or PC names; names are cleaned; the check
#     rejects anything else.
#  3. Opted in with a results server: shared quietly, at most once a day, never the same sessions twice; without a
#     server it never opens the browser by itself. Not decided: asked once, after 3 games, only when the window shows.
#  4. The results server keeps only the listed fields (when Node.js is available); 5.28.9: it has no export, and its
#     daily summary (its private key summary:public) equals what Tools\Build-CommunityKnowledge.ps1 builds from the same
#     results, halves rounded the same way; everything but POST /submit is 404.
#  5. 5.28.9 (CEO): results from YUMRAM 5.28.8 (0 or "" for "not measured", rounded RAM, old names) are accepted and
#     their zeros never counted - QA's real-shaped payloads in Tests\CommunityCompat.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
try{ (Get-Process -Id $PID).PriorityClass='Idle' }catch{}
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; $script:Yum.Config['CommunityEndpoint']=''   # never the real results server in tests
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path $env:TEMP ('yum-cg-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
try{
    # ---- 1. game folders (the worker's own functions, loaded from its text)
    $wt=[IO.File]::ReadAllText((Join-Path $repo 'Core\TelemetryWorker.ps1'))
    foreach($fn in 'Test-GameFolderPath','Get-GameImagePath'){
        $m=[regex]::Match($wt,"(?ms)^function $fn \{.*?^\}(?=\r?\n(function |\r?\n|try ))"); Assert-That $m.Success "$fn is in the telemetry worker"
        . ([scriptblock]::Create($m.Value))
    }
    $games=@(
        @('DREADMOOR','C:\Program Files (x86)\Steam\steamapps\common\DREADMOOR\DREADMOOR.exe'),
        @('Borderlands4','D:\SteamLibrary\steamapps\common\Borderlands 4\OakGame\Binaries\Win64\Borderlands4.exe'),
        @('FortniteClient-Win64-Shipping','C:\Program Files\Epic Games\Fortnite\FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe'),
        @('Starfield','C:\XboxGames\Starfield\Content\Starfield.exe'),
        @('witcher3','C:\GOG Games\The Witcher 3\bin\x64\witcher3.exe'),
        # 5.28.8 (CEO): one per launcher
        @('Starfield','D:\XboxGames\Starfield\Content\Starfield.exe'),
        @('bf6','C:\Program Files\EA Games\Battlefield 6\bf6.exe'),
        @('cod','C:\Program Files (x86)\Call of Duty\_retail_\cod.exe'),
        @('Overwatch','C:\Program Files (x86)\Overwatch\_retail_\Overwatch.exe'),
        @('Wow','D:\World of Warcraft\_retail_\Wow.exe'),
        @('GenshinImpact','C:\Program Files\HoYoPlay\games\Genshin Impact game\GenshinImpact.exe'),
        @('GenshinImpact','C:\Program Files\Genshin Impact\Genshin Impact game\GenshinImpact.exe'),
        @('StarRail','D:\Star Rail\Games\StarRail.exe'),
        @('League of Legends','C:\Riot Games\League of Legends\Game\League of Legends.exe'),
        @('ACMirage','C:\Program Files (x86)\Ubisoft\Ubisoft Game Launcher\games\Assassin''s Creed Mirage\ACMirage.exe'),
        @('dota2','C:\Program Files (x86)\Steam\steamapps\common\dota 2 beta\game\bin\win64\dota2.exe'),
        @('RDR2','C:\Program Files\Rockstar Games\Red Dead Redemption 2\RDR2.exe'),
        @('GTA5','C:\Program Files\Rockstar Games\Grand Theft Auto V\GTA5.exe'),
        @('GTA5_Enhanced','D:\Rockstar Games\Grand Theft Auto V Enhanced\GTA5_Enhanced.exe'),
        @('Mercenaries','C:\Amazon Games\Library\Mercenaries\Mercenaries.exe'))
    foreach($g in $games){ Assert-That (Test-GameFolderPath -Name $g[0] -Path $g[1]) ('{0} should count as a game' -f $g[1]) }
    $not=@(
        @('steamwebhelper','C:\Program Files (x86)\Steam\bin\cef\cef.win64\steamwebhelper.exe'),
        @('UnityCrashHandler64','C:\Program Files (x86)\Steam\steamapps\common\DREADMOOR\UnityCrashHandler64.exe'),
        @('CrashReportClient','C:\Program Files\Epic Games\Fortnite\Engine\Binaries\Win64\CrashReportClient.exe'),
        @('VC_redist.x64','C:\Program Files (x86)\Steam\steamapps\common\Steamworks Shared\_CommonRedist\vcredist\2022\VC_redist.x64.exe'),
        @('EpicGamesLauncher','C:\Program Files (x86)\Epic Games\Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe'),
        @('EasyAntiCheat_EOS','C:\Program Files (x86)\EasyAntiCheat_EOS\EasyAntiCheat_EOS.exe'),
        @('start_protected_game','C:\Program Files (x86)\Steam\steamapps\common\Helldivers 2\launcher\start_protected_game.exe'),
        @('notepad','C:\Windows\System32\notepad.exe'),
        @('Minecraft','C:\XboxGames\Minecraft Launcher\Content\Minecraft.exe'),
        @('RoomEditor','C:\Program Files (x86)\Steam\steamapps\common\The Binding of Isaac Rebirth\tools\RoomEditor\RoomEditor.exe'),
        @('ItemPoolEditor','C:\Program Files (x86)\Steam\steamapps\common\The Binding of Isaac Rebirth\tools\ItemPoolEditor\ItemPoolEditor.exe'),
        @('ResourceExtractor','C:\Program Files (x86)\Steam\steamapps\common\The Binding of Isaac Rebirth\tools\ResourceExtractor\ResourceExtractor.exe'),
        @('ModUploader','C:\Program Files (x86)\Steam\steamapps\common\The Binding of Isaac Rebirth\tools\ModUploader\ModUploader.exe'),
        @('editor','C:\Program Files (x86)\Steam\steamapps\common\Barony\editor.exe'),
        @('PalServer','C:\Program Files (x86)\Steam\steamapps\common\PalServer\PalServer.exe'),
        @('Code','C:\Users\me\AppData\Local\Programs\Microsoft VS Code\Code.exe'),
        # 5.28.8 (CEO): no launcher, game client or anti-cheat counts as a game
        @('Battle.net','C:\Program Files (x86)\Battle.net\Battle.net.exe'),
        @('Overwatch Launcher','C:\Program Files (x86)\Overwatch\Overwatch Launcher.exe'),
        @('BlizzardError','C:\Program Files (x86)\Call of Duty\BlizzardError.exe'),
        @('WowVoiceProxy','D:\World of Warcraft\_retail_\WowVoiceProxy.exe'),
        @('HYP','C:\Program Files\HoYoPlay\launcher\HYP.exe'),
        @('HYP','C:\Program Files\HoYoPlay\HYP.exe'),
        @('LeagueClient','C:\Riot Games\League of Legends\LeagueClient.exe'),
        @('LeagueClientUx','C:\Riot Games\League of Legends\LeagueClientUx.exe'),
        @('RiotClientServices','C:\Riot Games\Riot Client\RiotClientServices.exe'),
        @('vgc','C:\Program Files\Riot Vanguard\vgc.exe'),
        @('EADesktop','C:\Program Files\Electronic Arts\EA Desktop\EA Desktop\EADesktop.exe'),
        @('EAAntiCheat.GameServiceLauncher','C:\Program Files\EA Games\Battlefield 6\EAAntiCheat.GameServiceLauncher.exe'),
        @('gamelaunchhelper','C:\XboxGames\Starfield\Content\gamelaunchhelper.exe'),
        @('XboxPcApp','C:\Program Files\WindowsApps\Microsoft.GamingApp_2511.1001.10.0_x64__8wekyb3d8bbwe\XboxPcApp.exe'),
        @('BEService_x64','C:\Program Files (x86)\Steam\steamapps\common\DayZ\BattlEye\BEService_x64.exe'),
        @('GameMon','C:\Games\Lost Ark\GameGuard\GameMon.exe'),
        @('upc','C:\Program Files (x86)\Ubisoft\Ubisoft Game Launcher\upc.exe'),
        @('Launcher','C:\Program Files\Rockstar Games\Launcher\Launcher.exe'),
        @('RockstarService','C:\Program Files\Rockstar Games\Launcher\RockstarService.exe'),
        @('SocialClubHelper','C:\Program Files\Rockstar Games\Social Club\SocialClubHelper.exe'),
        @('subprocess','C:\Program Files\Rockstar Games\Social Club\subprocess.exe'),
        @('PlayRDR2','C:\Program Files\Rockstar Games\Red Dead Redemption 2\PlayRDR2.exe'),
        @('PlayGTAV','C:\Program Files\Rockstar Games\Grand Theft Auto V\PlayGTAV.exe'),
        @('Amazon Games','C:\Users\me\AppData\Local\Amazon Games\App\Amazon Games.exe'),
        @('QtWebEngineProcess','C:\Program Files\HoYoPlay\1.4.5.222\QtWebEngineProcess.exe'),
        @('7z','C:\Program Files\HoYoPlay\1.4.5.222\7z.exe'),
        @('notepad','C:\Users\me\Documents\Call of Duty\players\notepad.exe'),
        @('notepad','C:\Users\me\OneDrive\Documents\Overwatch\Settings\notepad.exe'))
    # The known-games list: the big names are there for new installs, and once for saved settings (never again after a removal).
    $want='RDR2','GTA5_Enhanced','cod','GenshinImpact','League of Legends','dota2','Marvel-Win64-Shipping','RustClient','PathOfExile','FC26'
    $def=@((Get-Content -LiteralPath (Join-Path $repo 'Config\default-config.json') -Raw | ConvertFrom-Json).KnownGames)
    Assert-That (@($want | Where-Object { $def -notcontains $_ }).Count -eq 0) 'New installs know the big games by name.'
    $cfgSrc=[IO.File]::ReadAllText((Join-Path $repo 'Core\Config.ps1'))
    $mig=[regex]::Match($cfgSrc,"(?s)if\(-not \`$script:Yum.Config.Contains\('KnownGames5288'\)\)\{.*?\n    \}").Value
    Assert-That ($mig -ne '') 'The known-games update for saved settings is there.'
    $script:Yum.Config['KnownGames']=[string[]]@('cs2','COD.exe'); [void]$script:Yum.Config.Remove('KnownGames5288')
    . ([scriptblock]::Create($mig))
    $kg=@($script:Yum.Config['KnownGames'])
    Assert-That ($kg[0] -eq 'cs2' -and @($kg | Where-Object { $_ -ieq 'cod' -or $_ -ieq 'cod.exe' }).Count -eq 1 -and $kg -contains 'GenshinImpact' -and [bool]$script:Yum.Config['KnownGames5288']) ('Saved settings gain the missing names once, without doubles ({0}).' -f ($kg -join ', '))
    $script:Yum.Config['KnownGames']=[string[]]@('cs2'); . ([scriptblock]::Create($mig))
    Assert-That (@($script:Yum.Config['KnownGames']).Count -eq 1) 'After that, a name removed by hand stays removed.'
    Assert-That (-not ([IO.File]::ReadAllText((Join-Path $repo 'Core\Games.ps1')) -match 'function Find-YumGameProcess')) 'There is one game rule only (the worker''s).'
    foreach($g in $not){ Assert-That (-not (Test-GameFolderPath -Name $g[0] -Path $g[1])) ('{0} is not a game' -f $g[1]) }
    Assert-That (-not (Test-GameFolderPath -Name 'x' -Path '')) 'no path, no game'
    $me=Get-GameImagePath -ProcessId $PID
    Assert-That ($me -like '*powershell.exe') ('the path of a running process is read ({0})' -f $me)
    # the live check runs over every process quickly (it runs every 2 s)
    $Config=$script:Yum.Config
    # 5.29.3: all of the worker's functions and start values, as in the app. A list of names missed new helpers, and looking for a
    # missing one takes about 50 ms for every program.
    $ast=[Management.Automation.Language.Parser]::ParseInput($wt,[ref]$null,[ref]$null)
    . ([scriptblock]::Create((@($ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.FunctionDefinitionAst] -or $_ -is [Management.Automation.Language.AssignmentStatementAst] }) | ForEach-Object { $_.Extent.Text }) -join "`n"))
    $script:KnownGameSet=$null; $script:GameFolderCache=New-Object 'System.Collections.Generic.Dictionary[int,string]'
    $sw=[Diagnostics.Stopwatch]::StartNew(); $first=Get-GameSnapshot; $cold=$sw.ElapsedMilliseconds
    $sw.Restart(); [void](Get-GameSnapshot); $warm=$sw.ElapsedMilliseconds
    Assert-That ($warm -lt 400) ('a repeated game check takes {0} ms (expect well under 400)' -f $warm)
    Assert-That ($script:GameFolderCache.Count -gt 10) 'process paths are remembered between checks'
    "Game check on this PC: first $cold ms, then $warm ms; game running now: $([bool]$first.Detected) $($first.ProcessName)"

    # #53: a known game name inside a launcher folder is the launcher (Minecraft Launcher runs as Minecraft.exe)
    $kn0=$script:KnownGameSet; $script:KnownGameSet=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase); [void]$script:KnownGameSet.Add('Minecraft')
    $Config=@{AutoDetectGames=$false;KnownGames=@('Minecraft')}
    $ping=Join-Path $env:windir 'System32\PING.EXE'
    foreach($case in @(@('Minecraft Launcher',$false),@('Minecraft Java',$true))){
        $dir=Join-Path $tmp ('Games\'+$case[0]); New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $exe=Join-Path $dir 'Minecraft.exe'; Copy-Item -LiteralPath $ping -Destination $exe
        $pr=Start-Process -FilePath $exe -ArgumentList '-n','30','127.0.0.1' -WindowStyle Hidden -PassThru
        try{
            Start-Sleep -Milliseconds 300
            $snap=Get-GameSnapshot
            # Q-019: detection is off here (only the known names count), so a known game gives its number to leave alone, no name
            $hit=($null -ne $snap.PSObject.Properties['QuietPid'] -and [int]$snap.QuietPid -eq $pr.Id)
            Assert-That (-not [bool]$snap.Detected -and -not [string]$snap.ProcessName) ('Detection off: no game is detected or named ("{0}")' -f $case[0])
            Assert-That ($hit -eq $case[1]) ('Minecraft.exe in "{0}" counts as a game: {1} (expect {2})' -f $case[0],$hit,$case[1])
        }finally{ try{ $pr.Kill(); $pr.WaitForExit(3000) | Out-Null }catch{} }
    }
    # QA: the same known name with detection ON: detected, and named.
    $Config=@{AutoDetectGames=$true;KnownGames=@('Minecraft')}
    $exe=Join-Path $tmp 'Games\Minecraft Java\Minecraft.exe'; $pr=Start-Process -FilePath $exe -ArgumentList '-n','30','127.0.0.1' -WindowStyle Hidden -PassThru
    try{
        Start-Sleep -Milliseconds 300; $snap=Get-GameSnapshot
        Assert-That ([bool]$snap.Detected -and [int]$snap.ProcessId -eq $pr.Id -and [string]$snap.ProcessName -eq 'Minecraft') ('Detection on: a known game is detected and named ("{0}")' -f $snap.ProcessName)
    }finally{ try{ $pr.Kill(); $pr.WaitForExit(3000) | Out-Null }catch{} }
    $script:KnownGameSet=$kn0
    Assert-That (-not ((Get-Content -Raw (Join-Path $repo 'Config\default-config.json') | ConvertFrom-Json).KnownGames -contains 'Minecraft')) 'Minecraft (the launcher name) is not on the known games list'
    $dlgs=[IO.File]::ReadAllText((Join-Path $repo 'UI\Dialogs.ps1'))
    Assert-That ($dlgs.Contains('$ui.CommunityShareResults.Add_Click(') -and $dlgs.Contains('$s.IsChecked=[bool](Invoke-YumShareResultsSwitchOn)')) 'ticking "Share my game results" shows the exact text first and asks the one yes or no (#53, 5.28.9 one switch)'
    # 5.28.8 (owner: "manual submittiiong can beremoved and just be automatic"): no manual send path is left.
    $cdlg=[IO.File]::ReadAllText((Join-Path $repo 'UI\CommunityDialog.ps1')); $sx=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Settings.xaml'))
    Assert-That ($dlgs.Contains('Show-YumCommunityShareDialog -ViewOnly') -and $sx.Contains('Content="See what is shared') -and -not $sx.Contains('See and share')) 'Settings only shows what is shared (read-only)'
    Assert-That ($cdlg.Contains('$p=Get-YumSharePayloads') -and $cdlg.Contains('$g=New-YumGameSessionsPayload -Sessions @(Get-YumGameSessionsForSharing -Since $since)') -and $cdlg.Contains('$new=@(Get-YumGameSessionsForSharing -Since (Get-YumGamesShareSince))')) 'QA: turning sharing on shows exactly the games Yes will send - the same "since" as the send (none sent before)'
    Assert-That (-not $cdlg.Contains('x:Name="Always"') -and -not $cdlg.Contains('x:Name="Share"') -and -not $cdlg.Contains('PreTickAlways') -and $cdlg.Contains('Content="Yes, share automatically"') -and $cdlg.Contains('Content="No thanks"') -and $cdlg.Contains('Share your game results automatically to help everyone?')) 'the dialog is one yes or no: no Share-once button, no "Always" box'
    Assert-That ([regex]::Matches($cdlg,'Send-YumCommunityResults ').Count -eq 2) 'only the two automatic paths send (games and "Measure games")'
    # ---- 2. what is shared
    $script:Yum.ConfigDirectory=$tmp
    $now=Get-Date
    $mk={ param($name,$mins,$care,$ago,$cpu,$hot) [pscustomobject]@{Name=$name;Local=$false;Started=$now.AddHours(-$ago).ToString('o');Minutes=$mins;UserGoalGB=4;GameGoalGB=3.5;StartAvailableGB=9.1;MinAvailableGB=2.4+$ago/10;TopUps=1;FreedGB=0.6;CpuAvg=$cpu;CpuMax=$cpu+30;GpuMax=97;MaxTempC=$hot;Priority='High';Device='Desktop';OnBattery=$false;GpuState='Good';GpuText='Runs on the GPU';GpuPath='C:\Users\Jer\Games\Secret Game\game.exe';CareLevel=$care} }
    $sessions=@((& $mk 'DREADMOOR' 42.5 'Balanced' 30 35 78),(& $mk 'DREADMOOR' 20 'Balanced' 20 45 81),(& $mk 'helldivers2' 95 'Strong' 10 60 88),(& $mk 'Bad<Name>/C:\x' 5 'Weird' 5 10 $null))
    ConvertTo-Json -InputObject $sessions -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8
    $machine=[pscustomobject]@{Cpu='AMD Ryzen 7 7800X3D 8-Core Processor';CpuKey='amd ryzen 7 7800x3d 8-core processor';Cores=8;Threads=16;Hybrid=$false;CacheGroups=1;Laptop=$false;Windows='Windows 11 build 26300'}
    $all=@(Get-YumGameSessionsForSharing)
    Assert-That ($all.Count -eq 4) ('4 sessions read ({0})' -f $all.Count)
    Assert-That (@(Get-YumGameSessionsForSharing -Since $sessions[1].Started).Count -eq 2) 'only newer sessions after -Since'
    $p=New-YumGameSessionsPayload -Sessions $all -Machine $machine -Gpu 'NVIDIA GeForce RTX 4070' -RamGB 32
    Assert-That ($null -ne $p) 'a payload is made'
    Assert-That ((Test-YumGameSessionsPayload -Payload $p) -eq '') ('the payload passes its own check: {0}' -f (Test-YumGameSessionsPayload -Payload $p))
    $text=ConvertTo-YumCommunityText -Payload $p
    # 5.28.9 (CEO, I4): FreedGB, StartFreeGB, GpuCheck, Priority (true/false), PowerMode, VramPeakPct and CommitPeakPct are
    # shared now - as rounded numbers or fixed choices only (Tests\GameResultsTest.ps1); the raw ones never are.
    foreach($bad in 'GpuPath','GpuText','Started','Jer','Secret','C:\\','UserGoalGB','GameGoalGB','StartAvailableGB','MinAvailableGB','Runs on the GPU','"High"'){ Assert-That (-not $text.Contains($bad)) ('"{0}" is never shared' -f $bad) }
    $allowedGame=@('Game','CareLevel','Sessions','Minutes','CpuAvg','CpuMax','GpuMax','LowestFreeGB','TopUps','HottestC','OnBattery','FreedGB','StartFreeGB','GpuCheck','Priority','PowerMode','VramPeakPct','CommitPeakPct')
    $allowedPc=@('Cpu','CpuKey','Cores','Threads','Hybrid','Laptop','Windows','Gpu','RamGB')
    $j=$text | ConvertFrom-Json
    Assert-That (@(Compare-Object @($j.PSObject.Properties.Name) @('Schema','Kind','App','Day','Machine','Games')).Count -eq 0) 'top level: only Schema Kind App Day Machine Games'
    Assert-That (@($j.Machine.PSObject.Properties.Name | Where-Object { $_ -notin $allowedPc }).Count -eq 0) 'PC: only the listed fields'
    foreach($g in @($j.Games)){ Assert-That (@($g.PSObject.Properties.Name | Where-Object { $_ -notin $allowedGame }).Count -eq 0) ('game: only the listed fields ({0})' -f (($g.PSObject.Properties.Name) -join ',')) }
    $dm=@($j.Games | Where-Object { $_.Game -eq 'DREADMOOR' })
    Assert-That ($dm.Count -eq 1 -and $dm[0].Sessions -eq 2 -and $dm[0].Minutes -eq 63 -and $dm[0].CpuAvg -eq 40 -and $dm[0].HottestC -eq 81 -and $dm[0].LowestFreeGB -eq 4.4) ('DREADMOOR summed: {0}' -f (ConvertTo-Json $dm -Compress))
    Assert-That (@($j.Games | Where-Object { $_.Game -eq 'helldivers2' -and $_.CareLevel -eq 'Strong' }).Count -eq 1) 'each CPU care level is its own row'
    $odd=@($j.Games | Where-Object { $_.Game -like 'BadName*' })
    Assert-That ($odd.Count -eq 1 -and $odd[0].Game -eq 'BadNameCx' -and $odd[0].CareLevel -eq 'Balanced' -and -not (@($odd[0].PSObject.Properties.Name) -contains 'HottestC')) ('odd names are cleaned, unknown care levels read as Balanced, an unmeasured value is left out (5.28.9): {0}' -f (ConvertTo-Json $odd -Compress))
    # the check rejects what should not be there
    $t1=$text | ConvertFrom-Json; $t1.Games[0].Game='C:\Users\Jer\x'; Assert-That ((Test-YumGameSessionsPayload -Payload $t1) -ne '') 'a path as a game name is rejected'
    $t2=$text | ConvertFrom-Json; $t2.Games[0].CpuAvg=250; Assert-That ((Test-YumGameSessionsPayload -Payload $t2) -ne '') 'impossible load is rejected'
    $t3=$text | ConvertFrom-Json; $t3.Games[0].CareLevel='Max'; Assert-That ((Test-YumGameSessionsPayload -Payload $t3) -ne '') 'unknown care level is rejected'
    Assert-That ($null -eq (New-YumGameSessionsPayload -Sessions @() -Machine $machine -Gpu '' -RamGB 0)) 'no sessions, nothing to share'

    # ---- 3. sending and asking
    $script:Posted=@(); $script:Opened=@(); $script:Asked=0
    $postStub={ param($url,$body) $script:Posted+=,@($url,$body); '{"ok":true}' }
    $r=Send-YumCommunityResults -Payload $p -Poster $postStub
    Assert-That (-not $r.Success -and $r.NoServer -and $script:Posted.Count -eq 0) 'without a results server nothing is sent (never GitHub)'
    function Update-YumConfigValue { param($Name,$Value) $script:Yum.Config[$Name]=$Value }
    function Show-YumCommunityShareDialog { param($Reason,$Games,$Bench,[switch]$ViewOnly,[switch]$ReAsk) $script:Asked++; return $false }
    function Get-YumCommunityMachine { $machine }
    function Get-YumCommunityGpuName { 'NVIDIA GeForce RTX 4070' }
    function Get-YumCommunityRamGB { 32 }
    $script:SendOk=$true
    function Send-YumCommunityResults { param($Payload,$Poster,$Opener) $script:Posted+=,@('x',(ConvertTo-YumCommunityText -Payload $Payload)); [pscustomobject]@{Success=$script:SendOk;Reason=$(if($script:SendOk){'ok'}else{'server busy'})} }
    function Show-YumToast { param($Kind,$Text) }
    $c=$script:Yum.Config
    foreach($k in 'CommunityShareAsked','CommunityGamesSentThrough','CommunityShareFrom','CommunityLastSharedAt','CommunityLastSharedWhat','CommunityShareResults','CommunityEndpoint','CommunitySendDay','CommunitySendCount','CommunityLastGamesSendAt'){ $c[$k]=$null }
    # 5.28.9: one switch. Off: no play session is sent (and here the window is hidden, so nothing is asked either)
    $c['CommunityFirstSendNotice']=$true; $c['CommunityEndpoint']='https://results.example.test'; $script:Yum.Window=$null
    [void](Invoke-YumCommunityAfterGame)
    Assert-That ($script:Posted.Count -eq 0) 'sharing off: play sessions are not sent'
    Assert-That ((Get-YumCommunityLastSharedText) -eq 'Nothing shared yet.') 'Settings: "Nothing shared yet." before the first send'
    $c['CommunityShareResults']=$true; $c['CommunityEndpoint']=''; $c['CommunityGamesListVersion']=2   # 5.28.9: agreed to the current list
    $script:Posted=@()
    Assert-That (Invoke-YumCommunityAfterGame) 'opted in without a server: done'
    Assert-That ($script:Posted.Count -eq 0) 'opted in without a server: nothing sent, no browser opened by itself'
    $c['CommunityEndpoint']='https://results.example.test'
    Assert-That (Invoke-YumCommunityAfterGame) 'opted in: done'
    Assert-That ($script:Posted.Count -eq 1) ('opted in: shared once ({0})' -f $script:Posted.Count)
    Assert-That ([string]$c['CommunityGamesSentThrough'] -eq $sessions[3].Started) 'the newest shared session is remembered'
    Assert-That ([string]$c['CommunityLastSharedWhat'] -eq 'games:3' -and (Get-YumCommunityLastSharedText) -match '^Last shared: .+, 3 games\.$') ('Settings: "Last shared" from YUMRAM''s own record: {0}' -f (Get-YumCommunityLastSharedText))
    [void](Invoke-YumCommunityAfterGame)
    Assert-That ($script:Posted.Count -eq 1) 'the same sessions are never sent twice'
    # 5.28.8: after each game - 3 games in a row make 3 sends, each with only the new session (5.29.1: each game here ends
    # more than 10 minutes after the last send - the 10-minute gap itself is ShareEveryGameTest's)
    $more=@($sessions); $play={ param($name,$mins,$ago) $c['CommunityLastGamesSendAt']=$null; $script:more=@($script:more)+@((& $mk $name $mins 'Balanced' $ago 30 75)); ConvertTo-Json -InputObject $script:more -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8 }
    $script:more=$more
    & $play 'DREADMOOR' 30 0; [void](Invoke-YumCommunityAfterGame)
    & $play 'helldivers2' 31 -0.1; [void](Invoke-YumCommunityAfterGame)
    & $play 'DREADMOOR' 32 -0.2; [void](Invoke-YumCommunityAfterGame)
    Assert-That ($script:Posted.Count -eq 4) ('each game is sent when it closes ({0} sends)' -f $script:Posted.Count)
    $sent=$script:Posted[3][1] | ConvertFrom-Json
    Assert-That (@($sent.Games).Count -eq 1 -and $sent.Games[0].Sessions -eq 1 -and $sent.Games[0].Minutes -eq 32) ('only the new session: {0}' -f $script:Posted[3][1])
    Assert-That ((Get-YumCommunitySendsToday) -eq 4) 'four sends counted today'
    # a failed send changes nothing: the next game sends both sessions
    $script:SendOk=$false; & $play 'DREADMOOR' 33 -0.3; [void](Invoke-YumCommunityAfterGame)
    Assert-That ($script:Posted.Count -eq 5 -and (Get-YumCommunitySendsToday) -eq 4) 'a failed send is not counted'
    $script:SendOk=$true; & $play 'DREADMOOR' 34 -0.4; [void](Invoke-YumCommunityAfterGame)
    $sent=$script:Posted[5][1] | ConvertFrom-Json
    Assert-That ($script:Posted.Count -eq 6 -and @($sent.Games).Count -eq 1 -and $sent.Games[0].Sessions -eq 2) ('the next game takes the failed one along: {0}' -f $script:Posted[5][1])
    # at most 20 a day (5.29.1; was 5): once the day is full, the rest waits for the next day's first send
    Assert-That ((Get-YumCommunitySendsToday) -eq 5) 'five sends counted today'
    $c['CommunitySendCount']=$script:YumCommunityDailySends   # the day is full
    & $play 'helldivers2' 35 -0.5; [void](Invoke-YumCommunityAfterGame)
    & $play 'helldivers2' 36 -0.6; [void](Invoke-YumCommunityAfterGame)
    Assert-That ($script:Posted.Count -eq 6) 'no more sends once the day is full'
    $c['CommunitySendDay']=[datetime]::UtcNow.AddDays(-1).ToString('yyyy-MM-dd')
    Assert-That ((Get-YumCommunitySendsToday) -eq 0) 'a new day starts at 0'
    & $play 'DREADMOOR' 37 -0.7; [void](Invoke-YumCommunityAfterGame)
    $sent=$script:Posted[6][1] | ConvertFrom-Json
    $hd=@($sent.Games | Where-Object { $_.Game -eq 'helldivers2' })
    Assert-That ($script:Posted.Count -eq 7 -and @($sent.Games).Count -eq 2 -and $hd.Count -eq 1 -and $hd[0].Sessions -eq 2) ('the next day the waiting games go along: {0}' -f $script:Posted[6][1])
    # turned off: nothing is sent and nothing is asked
    $c['CommunityShareResults']=$false; $c['CommunityShareAsked']=$true; $c['CommunitySendDay']=''
    & $play 'DREADMOOR' 38 -0.8; [void](Invoke-YumCommunityAfterGame)
    Assert-That ($script:Posted.Count -eq 7 -and $script:Asked -eq 0) 'sharing off: nothing sent, never asked again'
    Assert-That (-not (Send-YumCommunityGamesNow).Tried -and $script:Posted.Count -eq 7) 'sharing off: the send step itself sends nothing'
    $c['CommunityShareAsked']=$false
    # the one yes or no
    $script:Posted=@(); Set-YumCommunityChoice -On $false
    Assert-That ([bool]$c['CommunityShareAsked'] -and -not [bool]$c['CommunityShareResults'] -and $script:Posted.Count -eq 0) 'No thanks: off, nothing sent, never asked again'
    $c['CommunityLastGamesSendAt']=$null   # 5.29.1: the yes comes more than 10 minutes after the last game send
    Set-YumCommunityChoice -On $true
    Assert-That ([bool]$c['CommunityShareAsked'] -and [bool](Get-YumCommunityConfig).ShareResults -and $script:Posted.Count -eq 1) 'Yes: on (automatic from now) and what is there is sent now'
    & {
        function Get-YumCpuKnowledge { @{} }
        function New-YumCommunityPayload { param($Knowledge) $p }
        $c['CommunityShareResults']=$false; $c['CommunityShareAsked']=$true; $script:Posted=@()
        Invoke-YumCommunityAfterBenchmark
        Assert-That ($script:Posted.Count -eq 0 -and $script:Asked -eq 0) '"Measure games" with sharing off sends and asks nothing'
        Assert-That (-not (Send-YumCommunityBenchNow).Tried -and $script:Posted.Count -eq 0) '"Measure games" off: the send step itself sends nothing'
        $c['CommunityShareResults']=$true
        Invoke-YumCommunityAfterBenchmark
        Assert-That ($script:Posted.Count -eq 1 -and $script:Asked -eq 0) '"Measure games" with sharing on is sent by itself'
        $c['CommunityShareResults']=$false; $c['CommunityShareAsked']=$false
        Invoke-YumCommunityAfterBenchmark
        Assert-That ($script:Posted.Count -eq 1 -and $script:Asked -eq 1) '"Measure games" asks once when never decided'
        $script:Asked=0; $c['CommunityShareAsked']=$true
    }
    $c['CommunitySendDay']=''; $c['CommunitySendCount']=0; $c['CommunityShareAsked']=$false
    Add-YumCommunitySend; Add-YumCommunitySend
    Assert-That ((Get-YumCommunitySendsToday) -eq 2 -and [string]$c['CommunitySendDay'] -eq [datetime]::UtcNow.ToString('yyyy-MM-dd')) 'sends are counted by the UTC day, like the results server'
    $c['CommunitySendDay']=''; $c['CommunitySendCount']=0; $c['CommunityShareAsked']=$false
    # not decided yet: asked once, after 3 games, only while the window is on screen and no game runs
    foreach($k in 'CommunityGamesSentThrough','CommunityShareFrom'){ $c[$k]='' }; $c['CommunityShareResults']=$false; $script:Posted=@()
    $script:Yum.Window=$null
    Assert-That (-not (Invoke-YumCommunityAfterGame)) 'window hidden: try again later'
    $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}
    $script:Yum.GameSession=@{Name='x'}
    Assert-That (-not (Invoke-YumCommunityAfterGame)) 'a game is running: try again later'
    $script:Yum.GameSession=$null
    Assert-That (Invoke-YumCommunityAfterGame) 'asked'
    Assert-That ($script:Asked -eq 1 -and $script:Posted.Count -eq 0) 'asked once, nothing sent without a yes'
    $c['CommunityShareAsked']=$true
    [void](Invoke-YumCommunityAfterGame); Assert-That ($script:Asked -eq 1) 'never asked twice'
    $c['CommunityShareAsked']=$false
    ConvertTo-Json -InputObject @($sessions[0],$sessions[1]) -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8
    [void](Invoke-YumCommunityAfterGame); Assert-That ($script:Asked -eq 1) 'not asked before 3 games'
    Assert-That (-not [bool](Get-Content -Raw (Join-Path $repo 'Config\default-config.json') | ConvertFrom-Json).CommunityShareResults) 'sharing game results is off by default'

    # ---- 4. the results server keeps only the listed fields
    $node=Get-Command node -ErrorAction SilentlyContinue
    if($node){
        $js=Join-Path $tmp 'worker.mjs'; Copy-Item (Join-Path $repo 'Server\community-worker.js') $js
        $extra=$text | ConvertFrom-Json; $extra.Machine | Add-Member NoteProperty UserName 'Jer'; $extra.Games[0] | Add-Member NoteProperty Path 'C:\x'
        $in=Join-Path $tmp 'in.json'; [IO.File]::WriteAllText($in,(ConvertTo-Json $extra -Depth 6))
        $runner=Join-Path $tmp 'run.mjs'
        [IO.File]::WriteAllText($runner,@'
import w from "./worker.mjs"; import fs from "fs";
const store = new Map(); const ttl = {}; const env = { RESULTS: { get: async k => store.get(k) ?? null, put: async (k, v, o) => { store.set(k, v); ttl[k] = o && (o.expiration ?? ("ttl:" + o.expirationTtl)); }, list: async ({ prefix }) => ({ keys: [...store.keys()].filter(k => k.startsWith(prefix)).map(name => ({ name })), list_complete: true }) } };
const body = fs.readFileSync(process.argv[2], "utf8");
const r1 = await w.fetch(new Request("https://x/submit", { method: "POST", body, headers: { "cf-connecting-ip": "127.0.0.1" } }), env);
const bad = JSON.parse(body); bad.Games[0].Game = "C:\\Users\\x"; const r2 = await w.fetch(new Request("https://x/submit", { method: "POST", body: JSON.stringify(bad) }), env);
const ex = [...store.entries()].filter(([k]) => k.startsWith("sub:")).map(([, v]) => JSON.parse(v));
const paths = [["GET", "/export"], ["GET", "/summary"], ["GET", "/"], ["GET", "/submit"], ["POST", "/export"], ["GET", "/anything"]];
const notFound = []; for (const [m, p] of paths) notFound.push((await w.fetch(new Request("https://x" + p, { method: m, headers: { authorization: "Bearer t" } }), env)).status);
const exportGone = notFound.every(s => s === 404);
const r3 = await w.fetch(new Request("https://x/submit", { method: "POST", body, headers: { "cf-connecting-ip": "127.0.0.1" } }), env);
const n0 = new Date(); const eod = Math.floor(Date.UTC(n0.getUTCFullYear(), n0.getUTCMonth(), n0.getUTCDate() + 1) / 1000);
const keys = [...store.keys()]; const salts = keys.filter(k => k.startsWith("salt:")); const rl = keys.filter(k => k.startsWith("rl:")); const subs = keys.filter(k => k.startsWith("sub:"));
console.log(JSON.stringify({ eod, exportGone, notFound, ok: r1.status, bad: r2.status, stored: ex, salts: salts.length, saltTtl: ttl[salts[0]], saltLen: (store.get(salts[0]) || "").length, rl: rl.length, rlTtl: ttl[rl[0]], rlCount: store.get(rl[0]), subTtl: subs.map(k => ttl[k]), raw: [...store.values()].join("|") }));
'@)
        Push-Location $tmp; try{ $out=& $node.Source $runner $in 2>&1 | Out-String }finally{ Pop-Location }
        $res=$out | ConvertFrom-Json
        Assert-That ($res.ok -eq 200 -and $res.bad -eq 400 -and @($res.stored).Count -eq 1) ('server: accepts good, rejects a path: {0}' -f $out)
        Assert-That ([bool]$res.exportGone) ('5.28.9: everything but POST /submit is 404 - no export, no summary, no page: {0}' -f (@($res.notFound) -join ','))
        $wsrc=[IO.File]::ReadAllText((Join-Path $repo 'Server\community-worker.js'))
        Assert-That (-not $wsrc.Contains('pathname === "/export"') -and -not $wsrc.Contains('pathname === "/summary"') -and -not $wsrc.Contains('EXPORT_TOKEN') -and -not $wsrc.Contains('"YUMRAM results server"')) 'the export and summary routes, the token and the catch-all page are gone'
        $eod=[int64]$res.eod
        Assert-That (($eod % 86400) -eq 0) 'the end of the UTC day is a day boundary'
        Assert-That ($res.salts -eq 1 -and [int64]$res.saltTtl -eq ($eod+86400) -and $res.saltLen -eq 64) ('one random salt for the day, gone at the end of the next UTC day: {0}' -f $out)
        Assert-That ($res.rl -eq 1 -and [int64]$res.rlTtl -eq ($eod+86400) -and [int]$res.rlCount -eq 2) ('one counter per address and day, gone at the end of the next UTC day: {0}' -f $out)
        Assert-That (@($res.subTtl).Count -eq 2 -and @($res.subTtl | Where-Object { [int64]$_ -ne ($eod+63072000) }).Count -eq 0) ('every result of the day gets the same expiry, end of today + 2 years: {0}' -f $out)
        Assert-That (@(@($res.saltTtl,$res.rlTtl)+@($res.subTtl) | Where-Object { ([int64]$_ % 86400) -ne 0 }).Count -eq 0) 'no expiry shows a time of day'
        Assert-That (-not ([string]$res.raw).Contains('127.0.0.1')) 'the address is never stored'
        $st=ConvertTo-Json $res.stored -Depth 6
        Assert-That (-not $st.Contains('Jer') -and -not $st.Contains('C:\\x') -and $st.Contains('DREADMOOR')) ('server keeps only the listed fields: {0}' -f $st)
        # 5.28.9: the daily summary. Results go in through /submit (today), the Cron Trigger runs "tomorrow".
        $mk={ param($cpu,$ram,$laptop,$games) [ordered]@{Schema=1;Kind='yumram-game-sessions';App='5.28.9';Day='2026-12-14';Machine=[ordered]@{Cpu=$cpu;CpuKey=$cpu.ToLower();Cores=8;Threads=16;Hybrid=$false;Laptop=$laptop;Windows='26100';Gpu='QA GPU';RamGB=$ram};Games=@($games)} }
        $gm={ param($name,$min,$tops,$low,$hot) [ordered]@{Game=$name;CareLevel='Balanced';Sessions=1;Minutes=$min;CpuAvg=40;CpuMax=80;GpuMax=90;LowestFreeGB=$low;TopUps=$tops;HottestC=$hot;OnBattery=$false} }
        $bm={ param($cpu,$win,$off) [ordered]@{Schema=1;Kind='yumram-game-benchmark';App='5.28.9';Day='2026-12-14';Machine=[ordered]@{Cpu=$cpu;CpuKey=$cpu.ToLower();Cores=6;Threads=12;Hybrid=$false;CacheGroups=1;Laptop=$false;Windows=$win};Results=@([ordered]@{GameClass='Light';Game='Light';Load='Half';GameCpuShare=0.5;Low1=[ordered]@{Off=$off;Gentle=($off+1);Balanced=($off+2);Strong=($off+3)}})} }
        $posts=@(
            (& $mk 'QA CPU 1' 16 $true @((& $gm 'QaGame' 60 1 6.0 96),(& $gm 'Marvel' 45 0 5.0 80))),
            (& $mk 'QA CPU 2' 16 $false @((& $gm 'QaGame' 135 1 5.0 91),(& $gm 'Marvel-Win64-Shipping' 30 2 4.0 70))),
            (& $mk 'QA CPU 3' 16 $true @((& $gm 'QaGame' 50 0 0 0),(& $gm 'Marvel Rivals' 20 0 3.0 99))),
            (& $mk 'QA CPU 4' 15 $false @((& $gm 'QaGame' 80 3 7.0 85))),
            (& $mk 'QA CPU 5' 32 $false @((& $gm 'QaGame' 70 0 9.0 60),(& $gm 'TwoPcGame' 30 0 2.0 70))),
            (& $mk 'QA CPU 6' 32 $true @((& $gm 'TwoPcGame' 40 1 3.0 75))),
            (& $mk 'QA CPU 7' 0 $true @((& $gm 'QaGame' 40 0 4.0 70))),
            (& $bm 'QA Bench CPU' '26100' 60),(& $bm 'QA Bench CPU' '26200' 64),(& $bm 'QA Bench CPU' '22631' 70),(& $bm 'Other CPU' '26100' 50))
        foreach($f in @(Get-ChildItem (Join-Path $PSScriptRoot 'CommunityCompat') -Filter '?-*.json')){ $posts+=(Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json) }
        # CEO/QA: halves are rounded the same way on both sides (away from zero) - each lands exactly on ...5:
        # HalfHours 63 min = 1.05 h; HalfTops 1 top-up in 8 h = 0.125/h; HalfLow median of 0.2 and 0.3 GB = 0.25;
        # HalfHot 1 of 8 laptops and 1 of 8 desktops hot = 0.125.
        $hp=0; $half={ param($ram,$lap,$g) $script:hp++; (& $mk ('Half CPU {0}' -f $script:hp) $ram $lap @($g)) }
        foreach($m in 21,21,21){ $posts+=(& $half 16 $true (& $gm 'HalfHours' $m 0 4.0 70)) }
        foreach($t in 1,0,0){ $posts+=(& $half 16 $false (& $gm 'HalfTops' 160 $t 4.0 70)) }
        foreach($l in 0.2,0.2,0.3,0.3){ $posts+=(& $half 16 $false (& $gm 'HalfLow' 30 0 $l 70)) }
        for($i=0;$i -lt 8;$i++){ $posts+=(& $half 16 $true (& $gm 'HalfHot' 30 0 4.0 $(if($i -eq 0){96}else{80}))) }
        for($i=0;$i -lt 8;$i++){ $posts+=(& $half 16 $false (& $gm 'HalfHot' 30 0 4.0 $(if($i -eq 0){91}else{80}))) }
        $pin=Join-Path $tmp 'posts.json'; [IO.File]::WriteAllText($pin,(ConvertTo-Json -InputObject @($posts) -Depth 8))
        $srun=Join-Path $tmp 'summary.mjs'
        [IO.File]::WriteAllText($srun,@'
import w from "./worker.mjs"; import fs from "fs";
const store = new Map(); const ttl = {}; const env = { RESULTS: { get: async k => store.get(k) ?? null, put: async (k, v, o) => { store.set(k, v); ttl[k] = o && o.expiration; }, list: async ({ prefix }) => ({ keys: [...store.keys()].filter(k => k.startsWith(prefix)).sort().map(name => ({ name })), list_complete: true }) } };
const posts = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const codes = []; let ip = 0;
for (const p of posts) codes.push((await w.fetch(new Request("https://x/submit", { method: "POST", body: JSON.stringify(p), headers: { "cf-connecting-ip": "10.0.0." + (++ip) } }), env)).status);
const early = store.has("summary:public") ? 200 : 404;
const run = async t => { const jobs = []; await w.scheduled({ scheduledTime: t }, env, { waitUntil: p => jobs.push(p) }); await Promise.all(jobs); };
const n0 = new Date(); const tomorrow = Date.UTC(n0.getUTCFullYear(), n0.getUTCMonth(), n0.getUTCDate() + 1, 0, 15);
await run(n0.getTime());
const sameDay = store.has("summary:public") ? JSON.parse(store.get("summary:public")) : null;
await run(tomorrow); const first = store.get("summary:public"); await run(tomorrow);
const served = (await w.fetch(new Request("https://x/summary"), env)).status;
const months = [...store.keys()].filter(k => k.startsWith("month:"));
console.log(JSON.stringify({ codes, early, sameDayGames: sameDay ? sameDay.Games.length : -1, served, twice: first === store.get("summary:public"),
  summary: JSON.parse(store.get("summary:public")), overview: JSON.parse(store.get("summary:overview")), months: months.length, monthTtl: ttl[months[0]], stored: [...store.entries()].filter(([k]) => k.startsWith("sub:")).map(([, v]) => JSON.parse(v)) }));
'@)
        Push-Location $tmp; try{ $sout=& $node.Source $srun $pin 2>&1 | Out-String }finally{ Pop-Location }
        $sr=$sout | ConvertFrom-Json
        Assert-That (@($sr.codes | Where-Object { $_ -ne 200 }).Count -eq 0) ('every test result, the 5.28.8 ones too, is accepted: {0}' -f (@($sr.codes) -join ','))
        Assert-That ($sr.early -eq 404 -and $sr.sameDayGames -eq 0 -and $sr.served -eq 404) ('no summary before the first run, today''s results wait for the day to end, and the summary is never served (only kept in KV): {0}/{1}/{2}' -f $sr.early,$sr.sameDayGames,$sr.served)
        Assert-That ([bool]$sr.twice -and $sr.months -eq 1 -and ([int64]$sr.monthTtl % 86400) -eq 0 -and [int64]$sr.monthTtl -gt (([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())+63000000)) ('a day is folded once; the month''s totals go 2 years after its newest result, at a day''s end ({0} months)' -f $sr.months)
        $sg=@($sr.summary.Games); $qa=$sg | Where-Object { $_.Game -eq 'QaGame' -and $_.RamBand -eq '16' }
        Assert-That ($null -ne $qa -and [int]$qa.Pcs -eq 4 -and [double]$qa.LowFreeGB -eq 6 -and @($sg | Where-Object { $_.Game -eq 'TwoPcGame' }).Count -eq 0 -and @($sg | Where-Object { $_.Game -eq 'Marvel Rivals' -and [int]$_.Pcs -eq 3 }).Count -eq 1) ('summary: groups of 3+ PCs only, one name per game, zeros not counted: {0}' -f (ConvertTo-Json $sg -Compress))
        Assert-That ([int]$sr.overview.GameRowsKeptBack -ge 1 -and [int]$sr.overview.Sessions -ge 7 -and [int]$sr.overview.Benchmarks -eq 4 -and @($sr.overview.PSObject.Properties.Name | Where-Object { $_ -notin 'Kind','Updated','Days','Sessions','Benchmarks','GamePcs','GameRows','GameRowsKeptBack','Cpus','CpusKeptBack' }).Count -eq 0) ('the overview holds counts only: {0}' -f (ConvertTo-Json $sr.overview -Compress))
        # The same numbers as Tools\Build-CommunityKnowledge.ps1 from the same stored results.
        $exf=Join-Path $tmp 'stored.json'; $bout=Join-Path $tmp 'built.json'
        [IO.File]::WriteAllText($exf,(ConvertTo-Json -InputObject @($sr.stored) -Depth 8))
        $null=& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'Tools\Build-CommunityKnowledge.ps1') -ExportFile $exf -Out $bout 2>&1
        $built=Get-Content -LiteralPath $bout -Raw | ConvertFrom-Json
        $norm={ param($x) ConvertTo-Json -InputObject @($x) -Depth 8 -Compress }
        Assert-That ((& $norm $built.Games) -eq (& $norm $sg)) ('Games: the server''s summary equals the builder''s: {0} vs {1}' -f (& $norm $sg),(& $norm $built.Games))
        $hv=@{}; foreach($r in $sg){ if([string]$r.Game -like 'Half*'){ $hv[[string]$r.Game]=$r } }
        Assert-That ($hv.Count -eq 4 -and [double]$hv.HalfHours.Hours -eq 1.1 -and [double]$hv.HalfTops.TopUpsPerHour -eq 0.13 -and [double]$hv.HalfLow.LowFreeGB -eq 0.3 -and [double]$hv.HalfHot.HotLaptopShare -eq 0.13 -and [double]$hv.HalfHot.HotDesktopShare -eq 0.13) ('halves round away from zero on the server: {0}' -f (ConvertTo-Json @($hv.Values) -Compress))
        $bh=@{}; foreach($r in @($built.Games)){ if([string]$r.Game -like 'Half*'){ $bh[[string]$r.Game]=$r } }
        Assert-That ($bh.Count -eq 4 -and [double]$bh.HalfHours.Hours -eq 1.1 -and [double]$bh.HalfTops.TopUpsPerHour -eq 0.13 -and [double]$bh.HalfLow.LowFreeGB -eq 0.3 -and [double]$bh.HalfHot.HotLaptopShare -eq 0.13 -and [double]$bh.HalfHot.HotDesktopShare -eq 0.13) ('... and the same in the builder: {0}' -f (ConvertTo-Json @($bh.Values) -Compress))
        Assert-That ((& $norm $built.Cpus) -eq (& $norm $sr.summary.Cpus) -and @($sr.summary.Cpus).Count -eq 1 -and [int]@($sr.summary.Cpus)[0].Contributors -eq 3) ('Cpus: the server''s summary equals the builder''s: {0} vs {1}' -f (& $norm $sr.summary.Cpus),(& $norm $built.Cpus))
        'Results server check: ran with Node.js'
    }else{ 'Results server check: skipped (no Node.js)' }

    # ---- 5. using shared results: the weekly file's Games section and what YUMRAM does with it
    $mkSub={ param($cpu,$gpu,$ram,$lap,$low,$hot,$tops,$mins) [pscustomobject]@{Schema=1;Kind='yumram-game-sessions';App='5.28.7';Day='2026-12-12';Machine=[pscustomobject]@{Cpu=$cpu;CpuKey=$cpu.ToLower();Cores=8;Threads=16;Hybrid=$false;Laptop=$lap;Windows='Windows 11 build 26100';Gpu=$gpu;RamGB=$ram};Games=@([pscustomobject]@{Game='DREADMOOR';CareLevel='Balanced';Sessions=2;Minutes=$mins;CpuAvg=40;CpuMax=80;GpuMax=99;LowestFreeGB=$low;TopUps=$tops;HottestC=$hot;OnBattery=$false})} }
    $subs=@((& $mkSub 'CPU A' 'GPU 1' 16 $true 0.9 97 3 60),(& $mkSub 'CPU B' 'GPU 2' 16 $true 1.2 96 2 60),(& $mkSub 'CPU C' 'GPU 3' 16 $false 1.0 70 2 60),(& $mkSub 'CPU A' 'GPU 1' 16 $true 1.4 80 1 30),(& $mkSub 'CPU D' 'GPU 4' 32 $false 9.5 60 0 60))
    $kn=@(New-YumGameKnowledge -Submissions $subs)
    Assert-That ($kn.Count -eq 1) ('only DREADMOOR on 16 GB has 3 different PCs ({0} rows)' -f $kn.Count)
    $k=$kn[0]
    Assert-That ($k.RamBand -eq '16' -and $k.Pcs -eq 3 -and $k.Hours -eq 3.5 -and $k.LowFreeGB -eq 1.0 -and $k.TopUpsPerHour -eq 2.29 -and $k.HotLaptopShare -eq 1 -and $k.HotDesktopShare -eq 0) ('summary: {0}' -f (ConvertTo-Json $k -Compress))
    $doc=[pscustomobject]@{Schema=1;Cpus=@();Games=@($kn | ForEach-Object { [pscustomobject]$_ })}
    $info=Get-YumCommunityGameInfo -Game 'DREADMOOR.exe' -TotalGB 15.7 -Doc $doc
    Assert-That ($null -ne $info -and $info.RunsLow -and $info.HotLaptops -and -not $info.HotDesktops -and $info.Pcs -eq 3) 'this PC (16 GB) gets the 16 GB results'
    Assert-That ($null -eq (Get-YumCommunityGameInfo -Game 'DREADMOOR' -TotalGB 31.9 -Doc $doc)) 'a 32 GB PC does not get 16 GB results'
    Assert-That ($null -eq (Get-YumCommunityGameInfo -Game 'OtherGame' -TotalGB 16 -Doc $doc)) 'other games get nothing'
    Assert-That ($null -eq (Get-YumCommunityGameInfo -Game 'DREADMOOR' -TotalGB 16 -Doc ([pscustomobject]@{Schema=1;Cpus=@()}))) 'an older file without Games is fine'
    $adv=@(Get-YumGameSessionAdvice -Session ([pscustomobject]@{Name='DREADMOOR';Device='Laptop';MaxTempC=$null;Community=$info}))
    Assert-That (@($adv | Where-Object { $_ -like '*16 GB of memory*runs low*' }).Count -eq 1 -and @($adv | Where-Object { $_ -like '*laptops run very hot*' }).Count -eq 1) ('advice: {0}' -f ($adv -join ' / '))
    # the file YUMRAM downloads: read from disk, cached, honours a kept "off" and the update check (5.28.9)
    ConvertTo-Json -InputObject $doc -Depth 6 | Set-Content -LiteralPath (Join-Path $tmp 'cpu-community.json') -Encoding UTF8
    $script:Yum['GameCommunityCache']=$null; if($script:Yum.Config.Contains('CommunityUseShared')){ [void]$script:Yum.Config.Remove('CommunityUseShared') }; $script:Yum.Config['UpdateCheckEnabled']=$true
    Assert-That ($null -ne (Get-YumCommunityGameInfo -Game 'DREADMOOR' -TotalGB 16)) 'read from the downloaded file'
    $script:Yum.Config['CommunityUseShared']=$false
    Assert-That ($null -eq (Get-YumCommunityGameInfo -Game 'DREADMOOR' -TotalGB 16)) 'kept off: not used'
    [void]$script:Yum.Config.Remove('CommunityUseShared'); $script:Yum.Config['UpdateCheckEnabled']=$false
    Assert-That ($null -eq (Get-YumCommunityGameInfo -Game 'DREADMOOR' -TotalGB 16)) 'update check off: not used'
    $script:Yum.Config['UpdateCheckEnabled']=$true
    # a game that runs low here gets a light RAM clean when it starts (automatic care), once
    $script:Cleans=0; function Request-YumCleanup { param([switch]$Force) $script:Cleans++ }
    function Set-YumGamePriority { param($Process) }
    $script:Yum.Config['AutoCleanOnGameStart']=$false; $script:Yum['LastGamePrepUtc']=$null; $script:Yum.GameSession=$null; $script:Yum.GameWasRunning=$false; $script:Yum.LastGamePid=0
    $snap=[pscustomobject]@{Game=[pscustomobject]@{Detected=$true;ProcessId=999999;ProcessName='DREADMOOR'};Memory=[pscustomobject]@{AvailableGB=5.0;TotalGB=15.7};CPU=20;GPU3D=50}
    # 5.28.9 (CEO, I5): the clean comes once the game has run 30 s (a 'game' that lives less gets none).
    $script:Yum['GameAutoCleanAt']=$null; $t0=Get-Date
    Update-YumGameState -Snapshot $snap -Now $t0; Update-YumGameState -Snapshot $snap -Now $t0.AddSeconds(5)
    Assert-That ($script:Cleans -eq 0) 'no clean in the first 30 s'
    Update-YumGameState -Snapshot $snap -Now $t0.AddSeconds(31); Update-YumGameState -Snapshot $snap -Now $t0.AddSeconds(40)
    Assert-That ($script:Cleans -eq 1) ('one light RAM clean when a memory-hungry game starts ({0})' -f $script:Cleans)
    Assert-That ($null -ne $script:Yum.GameSession.Community -and [bool]$script:Yum.GameSession.Community.RunsLow) 'the running session knows the shared results'
    $script:Yum.GameSession=$null; $script:Yum.GameWasRunning=$false; $script:Cleans=0
    $snap.Game.ProcessName='OtherGame'; $snap.Game.ProcessId=999998; Update-YumGameState -Snapshot $snap
    Assert-That ($script:Cleans -eq 0) 'no clean for a game without shared results'
    $script:Yum.GameSession=$null; $script:Yum.GameWasRunning=$false
    # the builder end to end (from a saved results-server export)
    $if=Join-Path $tmp 'export.json'; ConvertTo-Json -InputObject @($subs) -Depth 8 | Set-Content -LiteralPath $if -Encoding UTF8
    $outFile=Join-Path $tmp 'built.json'
    $bo=& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'Tools\Build-CommunityKnowledge.ps1') -ExportFile $if -Out $outFile 2>&1 | Out-String
    $built=Get-Content -LiteralPath $outFile -Raw | ConvertFrom-Json
    Assert-That (@($built.Games).Count -eq 1 -and [int]$built.Games[0].Pcs -eq 3) ('builder writes the Games section: {0}' -f $bo)
    $sh=& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'Tools\Show-CommunityGames.ps1') -ExportFile $if -Pcs 2>&1 | Out-String
    Assert-That ($sh -match '5 shared game results read, 0 rejected, 1 games, 4 different PCs' -and $sh -match 'DREADMOOR') ('viewer: {0}' -f $sh)
    $dlg=[IO.File]::ReadAllText((Join-Path $repo 'UI\CommunityDialog.ps1'))
    Assert-That (($dlg -match '(?m)^\s*if\(\$r\.Success\)\{ Add-YumCommunitySend;[^\r\n]*Set-YumCommunityGamesSent -Sessions @\(\$pick\.Sessions\);[^\r\n]*\}else\{') -and $dlg.Contains('if(-not $cfg.ShareResults -or $cfg.Endpoint -notmatch ''^https://''){ return')) 'only a send the results server confirms marks sessions as sent (#53)'
    # 5.28.8 (owner: "put it on github to show users exactly what is received"): Docs\SHARED-DATA.md shows each stored
    # record with exactly the fields the server's clean functions keep - no more, no fewer - and the dialog links to it.
    $sd=[IO.File]::ReadAllText((Join-Path $repo 'Docs\SHARED-DATA.md'))
    $blocks=@([regex]::Matches($sd,'(?s)```json\s*(.*?)```') | ForEach-Object { $_.Groups[1].Value })
    $docKeys={ param($t) @([regex]::Matches($t,'"([A-Za-z0-9]+)"\s*:') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique) }
    # 5.28.9: optional values are copied by name (put(o, "FreedGB", ...)), so quoted field names count too.
    $srvKeys={ param($name) $body=[regex]::Match($wsrc,('(?s)function {0}\(p\) \{{(.*?)\n\}}' -f $name)).Groups[1].Value; @([regex]::Matches($body,'\b([A-Z][A-Za-z0-9]*)\s*:|"([A-Z][A-Za-z0-9]*)"') | ForEach-Object { if($_.Groups[1].Success){ $_.Groups[1].Value }else{ $_.Groups[2].Value } } | Sort-Object -Unique) }
    Assert-That ($blocks.Count -eq 2) 'SHARED-DATA.md has one example of each stored record.'
    Assert-That ($blocks[0] -match '"Kind": "yumram-game-sessions"' -and $blocks[1] -match '"Kind": "yumram-game-benchmark"') 'Games played first, then Measure games.'
    foreach($pair in @(@(0,'cleanSessions'),@(1,'clean'))){
        $d=& $docKeys $blocks[$pair[0]]; $s=& $srvKeys $pair[1]
        # clean() builds Low1/Avg from the LEVELS list (Object.fromEntries), so those keys come from there.
        if($pair[1] -eq 'clean'){ $lv=@([regex]::Matches([regex]::Match($wsrc,'const LEVELS = \[([^\]]*)\]').Groups[1].Value,'"(\w+)"') | ForEach-Object { $_.Groups[1].Value }); Assert-That ($lv.Count -eq 4) 'The server''s CPU care levels.'; $s=@($s+$lv | Sort-Object -Unique) }
        $diff=@(Compare-Object $d $s | ForEach-Object { '{0}{1}' -f $_.InputObject,$_.SideIndicator })
        Assert-That ($s.Count -ge 10 -and $diff.Count -eq 0) ('SHARED-DATA.md shows exactly the fields {0}() keeps: {1}' -f $pair[1],($diff -join ', '))
    }
    foreach($k in (& $srvKeys 'cleanSessions')+(& $srvKeys 'clean') | Sort-Object -Unique){ if($k -notin 'Schema','Kind','Machine','Games','Results','Off','Gentle','Balanced','Strong'){ Assert-That ($sd -match [regex]::Escape($k)) ('The table explains {0}.' -f $k) } }
    Assert-That ($sd -match '63072000|2 years' -and $wsrc -match 'KEEP_RESULTS_SECONDS = 63072000' -and $sd -match 'IP address' -and $sd -match 'community-worker\.js') 'Kept 2 years (as the server says); IP address and the server code are named.'
    Assert-That ($sd -notmatch '(?<![\w`])@\w' -or $sd -match 'bmjsoftware@gmail\.com') 'No GitHub mention in the page.'
    Assert-That ($dlg -match 'x:Name="KeptLink"' -and $dlg.Contains("Start-Process 'https://github.com/bmjsoftware/YumRam/blob/main/Docs/SHARED-DATA.md'")) 'The sharing dialog links to the page.'
    Add-Type -AssemblyName PresentationFramework
    $xs=[regex]::Match($dlg,'(?s)\$xaml=@"\r?\n(.*?)\r?\n"@').Groups[1].Value -replace ' Style="\{(Static|Dynamic)Resource [^}]+\}"','' -replace ' FontFamily="\{(Static|Dynamic)Resource [^}]+\}"','' -replace '\{(Static|Dynamic)Resource [^}]+\}','Black'
    $xw=[Windows.Markup.XamlReader]::Parse($xs); Assert-That ($null -ne $xw.FindName('KeptLink') -and $null -ne $xw.FindName('Data')) 'The dialog still loads, with the link.'
    # ---- 5. 5.28.8 payloads: zeros are "not measured" (CEO)
    $compat=@(Get-ChildItem (Join-Path $PSScriptRoot 'CommunityCompat') -Filter '*.json' | Sort-Object Name)
    Assert-That ($compat.Count -eq 15) ('The 15 compat payloads are there ({0}).' -f $compat.Count)
    $stored=@()
    foreach($f in $compat){ $p=Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json; $r=Test-YumGameSessionsPayload -Payload $p -PersonalWords @(); Assert-That ($r -eq '') ('{0} is accepted ({1}).' -f $f.Name,$r); if($f.Name -like 'stored-*'){ $stored+=$p } }
    $kc=@(New-YumGameKnowledge -Submissions $stored -MinPcs 1)
    Assert-That (@($kc | Where-Object { [string]$_.Game -match '_BE$|-Win64-Shipping$' }).Count -eq 0 -and @($kc | Where-Object { [string]$_.Game -eq 'Marvel Rivals' }).Count -ge 1) ('Old names are published under one name: {0}' -f ((@($kc) | ForEach-Object { $_.Game }) -join ', '))
    $zsub={ param($cpu,$ram,$low,$hot,$gpu,$cpuAvg,$cpuMax) [pscustomobject]@{Schema=1;Kind='yumram-game-sessions';App='5.28.8';Day='2026-12-10';Machine=[pscustomobject]@{Cpu=$cpu;CpuKey=$cpu.ToLower();Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='26100';Gpu='';RamGB=$ram};Games=@([pscustomobject]@{Game='QaGame';CareLevel='Balanced';Sessions=1;Minutes=60;CpuAvg=$cpuAvg;CpuMax=$cpuMax;GpuMax=$gpu;LowestFreeGB=$low;TopUps=0;HottestC=$hot;OnBattery=$false})} }
    $zs=@((& $zsub 'CPU A' 16 6.0 80 90 40 85),(& $zsub 'CPU B' 16 5.0 82 92 45 88),(& $zsub 'CPU C' 16 0 $null 0 $null 0),(& $zsub 'CPU D' 16 0 $null 0 $null 0),(& $zsub 'CPU E' 16 0 0 0 $null 0),(& $zsub 'CPU F' 0 4.0 70 80 30 60),(& $zsub 'CPU G' 16 -1 -5 -1 $null -1))
    Assert-That (@($zs | Where-Object { Test-YumGameSessionsPayload -Payload $_ -PersonalWords @() }).Count -eq 0) 'Zeros (and less) from 5.28.8 pass the check.'
    $zr=@(New-YumGameKnowledge -Submissions $zs -MinPcs 1) | Where-Object { $_.Game -eq 'QaGame' -and $_.RamBand -eq '16' } | Select-Object -First 1
    Assert-That ($null -ne $zr -and [double]$zr.LowFreeGB -eq 5.5 -and [int]$zr.Pcs -eq 6 -and [double]$zr.HotLaptopShare -eq 0) ('Only measured values count: median of 6.0 / 5.0, every 16 GB PC counted, no 0 Â°C reading ({0} / {1} PCs).' -f $zr.LowFreeGB,$zr.Pcs)
    Assert-That ($null -eq (Get-YumMeasuredValue ([pscustomobject]@{A=0}) 'A') -and $null -eq (Get-YumMeasuredValue ([pscustomobject]@{A=''}) 'A') -and $null -eq (Get-YumMeasuredValue ([pscustomobject]@{A=$null}) 'A') -and $null -eq (Get-YumMeasuredValue ([pscustomobject]@{}) 'A') -and (Get-YumMeasuredValue ([pscustomobject]@{A=4.5}) 'A') -eq 4.5) 'Get-YumMeasuredValue: 0, "", null and absent are not measured.'
    # ---- 6. 5.28.9: the published summary is checked; Game Stats reads the store through Cloudflare's KV API
    $sum=[pscustomobject]@{Schema=1;Updated='2026-12-15';Note='x';Cpus=@();Games=@([pscustomobject]@{Game='QaGame';RamBand='16';Pcs=3;Hours=2.5;LowFreeGB=5.5;TopUpsPerHour=0.4;HotLaptopShare=0;HotDesktopShare=0})}
    Assert-That ((Test-YumCommunitySummary -Doc $sum) -eq '') ('A summary of 3 PCs passes: {0}' -f (Test-YumCommunitySummary -Doc $sum))
    $s2=$sum | ConvertTo-Json -Depth 5 | ConvertFrom-Json; $s2.Games[0].Pcs=2
    $s3=$sum | ConvertTo-Json -Depth 5 | ConvertFrom-Json; $s3.Games[0] | Add-Member NoteProperty Pc 'qa cpu|16|True'
    $s4=$sum | ConvertTo-Json -Depth 5 | ConvertFrom-Json; $s4.Games[0].Game='DESKTOP-AB12CDE'
    Assert-That ((Test-YumCommunitySummary -Doc $s2) -ne '' -and (Test-YumCommunitySummary -Doc $s3) -ne '' -and (Test-YumCommunitySummary -Doc $s4) -ne '' -and (Test-YumCommunitySummary -Doc ([pscustomobject]@{Schema=2})) -ne '') 'A summary with fewer than 3 PCs, a PC field, a PC name or another schema is refused.'
    $sf=Join-Path $tmp 'summary.json'; $so=Join-Path $tmp 'summary-out.json'; [IO.File]::WriteAllText($sf,(ConvertTo-Json $sum -Depth 6))
    $null=& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'Tools\Build-CommunityKnowledge.ps1') -SummaryFile $sf -Out $so 2>&1
    Assert-That ((Test-Path -LiteralPath $so) -and [string]((Get-Content -LiteralPath $so -Raw | ConvertFrom-Json).Games[0].Game) -eq 'QaGame') 'The builder publishes a checked summary as it is.'
    $sf2=Join-Path $tmp 'summary-bad.json'; $so2=Join-Path $tmp 'summary-bad-out.json'; [IO.File]::WriteAllText($sf2,(ConvertTo-Json $s2 -Depth 6))
    & { $ErrorActionPreference='Continue'; $null=& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'Tools\Build-CommunityKnowledge.ps1') -SummaryFile $sf2 -Out $so2 2>&1 }   # it fails on purpose
    Assert-That (-not (Test-Path -LiteralPath $so2)) 'The builder writes nothing from a summary that fails the check.'
    . (Join-Path $repo 'Tools\CommunityKv.ps1')
    $script:KvCalls=New-Object System.Collections.Generic.List[string]
    $kvStub={ param($Uri,$Headers)
        $script:KvCalls.Add(('{0} {1}' -f $Uri,$Headers['Authorization']))
        if($Uri -match '/keys\?' -and $Uri -notmatch 'cursor='){ return [pscustomobject]@{result=@([pscustomobject]@{name='sub:2026-12-14:a'});result_info=[pscustomobject]@{cursor='c2'}} }
        if($Uri -match '/keys\?'){ return [pscustomobject]@{result=@([pscustomobject]@{name='sub:2026-12-14:b'});result_info=[pscustomobject]@{cursor=''}} }
        if($Uri -match 'sub%3A2026-12-14%3Aa$'){ return '{"Kind":"yumram-game-sessions","Games":[{"Game":"A"}]}' }
        return [pscustomobject]@{Kind='yumram-game-sessions';Games=@([pscustomobject]@{Game='B'})} }
    $keepTok=$env:YUMRAM_KV_READ_TOKEN
    try{
        $env:YUMRAM_KV_READ_TOKEN=''
        $noTok=''; try{ [void](Read-YumResultsKv -Account 'acct1' -Namespace 'ns1' -Invoke $kvStub) }catch{ $noTok=$_.Exception.Message }
        Assert-That ($noTok -match 'YUMRAM_KV_READ_TOKEN' -and $script:KvCalls.Count -eq 0) 'Without YUMRAM_KV_READ_TOKEN nothing is asked.'
        $env:YUMRAM_KV_READ_TOKEN='read-only-test'
        $kv=@(Read-YumResultsKv -Account 'acct1' -Namespace 'ns1' -Invoke $kvStub)
        $one=Read-YumResultsKvValue -Account 'acct1' -Namespace 'ns1' -Key 'sub:2026-12-14:a' -Invoke $kvStub
    }finally{ $env:YUMRAM_KV_READ_TOKEN=$keepTok }
    Assert-That ([string]$one.Games[0].Game -eq 'A') 'Read-YumResultsKvValue reads one key.'
    Assert-That (-not (Get-Command Read-YumResultsKv).Parameters.ContainsKey('Token') -and -not ([IO.File]::ReadAllText((Join-Path $repo 'Tools\Show-CommunityGames.ps1'))).Contains('-Token')) 'The token is never a parameter (it would land in PowerShell''s history).'
    $bsrc=[IO.File]::ReadAllText((Join-Path $repo 'Tools\Build-CommunityKnowledge.ps1'))
    Assert-That ($bsrc -match "Read-YumResultsKvValue -Account \`$Account -Namespace \`$Namespace -Key 'summary:public'" -and $bsrc -notmatch 'SummaryUrl|/summary') 'The builder reads summary:public through the KV API, never a public address.'
    Assert-That ($kv.Count -eq 2 -and [string]$kv[0].Games[0].Game -eq 'A' -and [string]$kv[1].Games[0].Game -eq 'B') ('Read-YumResultsKv reads every page and value ({0}).' -f $kv.Count)
    Assert-That (@($script:KvCalls | Where-Object { $_ -notmatch '^https://api\.cloudflare\.com/client/v4/accounts/acct1/storage/kv/namespaces/ns1/' -or $_ -notmatch 'Bearer read-only-test$' }).Count -eq 0 -and @($script:KvCalls | Where-Object { $_ -match 'prefix=sub%3A' }).Count -eq 2) ('Only Cloudflare''s KV API, with the token in the header: {0}' -f ($script:KvCalls -join ' | '))
    'CommunityGamesTest passed.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
