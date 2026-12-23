#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (owner: ONE game-sharing switch instead of three; CEO's rules): "Share my game results" covers the games you play
# and the "Measure games" results. Using other people's results never depends on sharing: it has no switch of its own
# any more - the weekly public game tips file follows the update check, and a saved "off" is kept. Checked here:
#  1. the upgrade from an older YUMRAM, through the real start-up (Initialize-YumConfig) with an old config.json:
#     both on -> on; both off -> off and not asked again; exactly one on -> OFF and asked once more; never answered -> asked.
#  2. no send without consent, for each kind - including games played before an upgrade that turned sharing off, which
#     are never sent even after a later yes; turning it off stops at once and drops what was not sent.
#  3. "Last shared" comes from YUMRAM's own record; Settings says what both kinds send, and the deletion claim matches
#     what the results server really does.
#  4. "See what is shared" is readable, built from the same payloads as the exact text: every field a payload carries is
#     named in the readable view (a new field without plain words fails here).
# Stand-ins only: nothing is sent, nothing outside a temp folder is written.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repo 'App\Bootstrap.ps1')

$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-oneshare-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $tmp 'Config') -Force | Out-Null
try{
    Copy-Item (Join-Path $repo 'Config\default-config.json') (Join-Path $tmp 'Config\default-config.json')
    Copy-Item (Join-Path $repo 'VERSION') (Join-Path $tmp 'VERSION')
    $def=Get-Content (Join-Path $repo 'Config\default-config.json') -Raw | ConvertFrom-Json
    $names=@($def.PSObject.Properties.Name)
    Assert-That (-not [bool]$def.CommunityShareResults -and -not [bool]$def.CommunityShareAsked -and $names -notcontains 'CommunityUseShared') 'Defaults: sharing off and not asked; no switch for using shared results (it follows the update check).'
    foreach($old in 'CommunityShareEnabled','CommunityGamesShareEnabled','CommunityAsked','CommunityGamesAsked','CommunityGamesLastSent'){ Assert-That ($names -notcontains $old) ('{0} is gone from the defaults.' -f $old) }

    # ---- 1. The upgrade, through the real start-up with a saved config.json from 5.28.8.
    $mkOld={ param([bool]$Bench,[bool]$Games,[bool]$BenchAsked,[bool]$GamesAsked,[bool]$UseShared,[string]$LastSent)
        $u=[ordered]@{}; foreach($p in $def.PSObject.Properties){ $u[$p.Name]=$p.Value }
        foreach($k in 'CommunityShareResults','CommunityShareAsked','CommunityShareFrom','CommunityLastSharedAt','CommunityLastSharedWhat'){ [void]$u.Remove($k) }
        $u['CommunityEndpoint5287']=$true; $u['OnlineLookupsOptIn5288']=$true; $u['LoggingRepaired5275']=$true; $u['Logging']=$false
        $u['CommunityShareEnabled']=$Bench; $u['CommunityGamesShareEnabled']=$Games; $u['CommunityAsked']=$BenchAsked; $u['CommunityGamesAsked']=$GamesAsked
        $u['CommunityUseShared']=$UseShared; $u['CommunityGamesLastSent']=$LastSent; $u['CommunityGamesListVersion']=2
        ConvertTo-Json -InputObject $u -Depth 8 | Set-Content (Join-Path $tmp 'config.json') -Encoding UTF8
        $script:Root=$tmp; Initialize-YumConfig
        # a fresh start-up: the window and game state are set again (the window is on screen, no game runs)
        $script:Yum.Config.Logging=$false; $script:Yum.ConfigDirectory=$tmp
        $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}; $script:Yum.GameSession=$null
        return $script:Yum.Config
    }
    $before=[datetime]::UtcNow.AddSeconds(-1)
    # a) both on -> on (they agreed to both); nothing dropped
    $c=& $mkOld $true $true $true $true $true '2026-12-10T20:00:00.0000000Z'
    Assert-That ([bool]$c['CommunityShareResults'] -and [bool]$c['CommunityShareAsked'] -and [string]::IsNullOrEmpty([string]$c['CommunityShareFrom'])) 'Both on: on, nothing dropped.'
    Assert-That ([string]$c['CommunityLastSharedAt'] -eq '2026-12-10T20:00:00.0000000Z' -and [string]$c['CommunityLastSharedWhat'] -eq 'games') '"Last shared" keeps the old record of the last game send.'
    foreach($old in 'CommunityShareEnabled','CommunityGamesShareEnabled','CommunityAsked','CommunityGamesAsked','CommunityGamesLastSent'){ Assert-That (-not $c.Contains($old)) ('{0} is removed from the saved settings.' -f $old) }
    $saved=Get-Content (Join-Path $tmp 'config.json') -Raw | ConvertFrom-Json
    Assert-That ([bool]$saved.CommunityShareResults -and [bool]$saved.CommunityOneSwitch5289 -and @($saved.PSObject.Properties.Name) -notcontains 'CommunityGamesShareEnabled') 'The result is saved, once.'
    # b) both off, answered before -> off, not asked again
    $c=& $mkOld $false $false $true $false $false ''
    Assert-That (-not [bool]$c['CommunityShareResults'] -and [bool]$c['CommunityShareAsked']) 'Both off after an answer: off and not asked again.'
    Assert-That ($c.Contains('CommunityUseShared') -and -not [bool]$c['CommunityUseShared'] -and -not (Test-YumUseSharedResults) -and -not (Get-YumCommunityConfig).UseShared) 'Someone who turned "Use game results shared by other people" off keeps it off (no switch needed).'
    Assert-That ((Get-YumCommunityLastSharedText) -eq 'Nothing shared yet.') 'Nothing sent before: "Nothing shared yet."'
    # b2) both off, never asked -> off, asked once as usual (off by default, one ask)
    $c=& $mkOld $false $false $false $false $true ''
    Assert-That (-not [bool]$c['CommunityShareResults'] -and -not [bool]$c['CommunityShareAsked']) 'Never answered: off, and the one ask still comes.'
    Assert-That (-not $c.Contains('CommunityUseShared') -and (Test-YumUseSharedResults) -and (Get-YumCommunityConfig).UseShared) 'Using shared results was on (the old default): the key goes, and the weekly file follows the update check.'
    $c['UpdateCheckEnabled']=$false; Assert-That (-not (Test-YumUseSharedResults) -and -not (Get-YumCommunityConfig).UseShared) 'Update check off: no weekly game tips file either.'
    Assert-That ((Get-YumAboutPrivacyText) -match '^On this PC now: checks for a new YUMRAM off  •') 'About: checks for a new YUMRAM off, no game tips file mentioned.'
    $c['UpdateCheckEnabled']=$true; Assert-That ((Get-YumAboutPrivacyText) -match 'checks for a new YUMRAM on \(with the weekly game tips file\)') 'About: the game tips file follows the update check.'
    $c['CommunityUseShared']=$false; Assert-That ((Get-YumAboutPrivacyText) -match 'checks for a new YUMRAM on \(game tips file off\)') 'About: a kept "off" is shown.'
    [void]$c.Remove('CommunityUseShared')
    # c) only "Share how my games run" on -> OFF, asked again, games played so far dropped
    $c=& $mkOld $false $true $false $true $true ''
    Assert-That (-not [string]::IsNullOrEmpty([string]$c['CommunityShareFrom'])) 'Only games on: what was not sent is dropped (a "from" time is set).'
    $from=[datetime]::Parse([string]$c['CommunityShareFrom'],[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
    Assert-That (-not [bool]$c['CommunityShareResults'] -and -not [bool]$c['CommunityShareAsked'] -and $from -ge $before) 'Only games on: OFF, asked once more, what was not sent is dropped.'
    # d) only "Share my game benchmark results" on -> OFF, asked again
    $c=& $mkOld $true $false $true $false $true ''
    Assert-That (-not [bool]$c['CommunityShareResults'] -and -not [bool]$c['CommunityShareAsked'] -and -not [string]::IsNullOrEmpty([string]$c['CommunityShareFrom'])) 'Only benchmark on: OFF, asked once more.'
    # once only: a later start never runs it again (a choice made after the update is kept)
    $c['CommunityShareResults']=$true; [void](Save-YumConfig); Initialize-YumConfig
    Assert-That ([bool]$script:Yum.Config['CommunityShareResults']) 'The upgrade runs once; a choice made after it is kept.'
    # the same rules straight on the function (a config that was never saved by 5.28.8)
    $m=[ordered]@{CommunityShareEnabled=$true;CommunityGamesShareEnabled=$false;CommunityAsked=$true}
    Convert-YumShareSwitches -Config $m -Now ([datetime]'2026-12-14T10:00:00Z').ToUniversalTime()
    Assert-That (-not [bool]$m['CommunityShareResults'] -and -not [bool]$m['CommunityShareAsked'] -and [string]$m['CommunityShareFrom'] -like '2026-12-14T10:00:00*' -and [bool]$m['CommunityOneSwitch5289'] -and -not $m.Contains('CommunityShareEnabled')) 'Convert-YumShareSwitches: exactly one on -> off, asked again.'
    $m['CommunityShareResults']=$true; Convert-YumShareSwitches -Config $m
    Assert-That ([bool]$m['CommunityShareResults']) 'Convert-YumShareSwitches does nothing the second time.'

    # ---- 2. No send without consent, for each kind.
    $script:Yum.Config.Logging=$false
    $script:Yum.ConfigDirectory=$tmp
    $c=$script:Yum.Config
    $script:Posted=New-Object System.Collections.ArrayList
    function Send-YumCommunityResults { param($Payload,$Poster) [void]$script:Posted.Add([string]$Payload.Kind); [pscustomobject]@{Success=$true;Reason='ok'} }
    function Update-YumConfigValue { param($Name,$Value) $script:Yum.Config[$Name]=$Value }
    function Show-YumToast { param($Kind,$Text) }
    $script:Shown=New-Object System.Collections.ArrayList; $script:Answer=$false
    function Show-YumCommunityShareDialog { param($Reason,$Games,$Bench,[switch]$ViewOnly,[switch]$ReAsk) [void]$script:Shown.Add([pscustomobject]@{Games=$Games;Bench=$Bench;ReAsk=[bool]$ReAsk}); if(-not $ViewOnly){ Set-YumCommunityChoice -On $script:Answer }; return $script:Answer }
    $bench=[pscustomobject]@{Schema=1;Kind='yumram-cpu-results';App='5.28.9';Machine=[pscustomobject]@{Cpu='x'}}
    function Get-YumCpuKnowledge { @{} }
    function New-YumCommunityPayload { param($Knowledge) $bench }
    function Get-YumCommunityMachine { [pscustomobject]@{Cpu='AMD Ryzen 7 7800X3D';CpuKey='amd ryzen 7 7800x3d';Cores=8;Threads=16;Hybrid=$false;CacheGroups=1;Laptop=$false;Windows='Windows 11 build 26300'} }
    function Get-YumCommunityGpuName { 'NVIDIA GeForce RTX 4070' }
    function Get-YumCommunityRamGB { 32 }
    $now=Get-Date
    $mk={ param($name,$hoursAgo) [pscustomobject]@{Name=$name;Local=$false;Started=$now.AddHours(-$hoursAgo).ToString('o');Minutes=30;StartAvailableGB=9.0;MinAvailableGB=4.0;TopUps=0;FreedGB=0;CpuAvg=40;CpuMax=70;GpuMax=90;MaxTempC=75;Priority='Kept';Device='Desktop';OnBattery=$false;GpuState='';GpuText='';GpuPath='';CareLevel='Balanced'} }
    $writeGames={ param($list) ConvertTo-Json -InputObject @($list) -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8 }
    $old3=@((& $mk 'OldGameA' 30),(& $mk 'OldGameB' 20),(& $mk 'OldGameC' 10))
    & $writeGames $old3
    $c['CommunityEndpoint']='https://results.example.test'; $c['CommunitySendDay']=''; $c['CommunitySendCount']=0; $c['CommunityGamesSentThrough']=''
    $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}; $script:Yum.GameSession=$null

    # c) again, as the user meets it: only games was on, the upgrade turned it off. Nothing of either kind is sent.
    [void](& $mkOld $false $true $false $true $true ''); $c=$script:Yum.Config; $script:Yum.ConfigDirectory=$tmp
    $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityGamesSentThrough']=''
    Assert-That (-not (Send-YumCommunityGamesNow).Tried -and -not (Send-YumCommunityBenchNow).Tried -and $script:Posted.Count -eq 0) 'Upgrade case "only games on": neither kind is sent.'
    Invoke-YumCommunityAfterBenchmark
    Assert-That ($script:Posted.Count -eq 0 -and $script:Shown.Count -eq 1 -and -not $script:Shown[0].ReAsk) 'After "Measure games": asked once with the new text (both kinds), nothing sent.'
    Assert-That ($null -eq $script:Shown[0].Games -and $null -ne $script:Shown[0].Bench) 'The question shows no game played before the upgrade - those are never sent.'
    Assert-That ([bool]$c['CommunityShareAsked'] -and -not [bool]$c['CommunityShareResults']) 'No thanks: off, not asked again.'
    Invoke-YumCommunityAfterBenchmark; [void](Invoke-YumCommunityAfterGame)
    Assert-That ($script:Shown.Count -eq 1 -and $script:Posted.Count -eq 0) 'Not asked twice; still nothing sent.'
    # ... now the person says yes from Settings: the old games still never go, a game played after the upgrade does.
    $up=[datetime]::Parse([string]$c['CommunityShareFrom'],[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
    $newGame=(& $mk 'NewGame' 0); $newGame.Started=$up.AddMilliseconds(1).ToString('o')
    & $writeGames (@($old3)+@($newGame))
    $script:Answer=$true; $script:Shown.Clear()
    Assert-That (Invoke-YumShareResultsSwitchOn) 'Yes in Settings turns it on.'
    $g=$script:Shown[0].Games
    Assert-That ($null -ne $g -and (@($g.Games | ForEach-Object { [string]$_.Game }) -join ',') -eq 'NewGame') ('The question shows only the game played after the upgrade: {0}' -f (@($g.Games | ForEach-Object { [string]$_.Game }) -join ','))
    Assert-That (($script:Posted -join ',') -eq 'yumram-game-sessions,yumram-cpu-results') ('Yes sends what the question showed, both kinds: {0}' -f ($script:Posted -join ','))
    Assert-That ((Get-YumCommunityLastSharedText) -match '^Last shared: .+, benchmark results\.$') ('"Last shared" is YUMRAM''s own record: {0}' -f (Get-YumCommunityLastSharedText))
    # turning it off (Settings untick): nothing more is sent, and a game played before "off" that was not sent yet is
    # dropped for good; a game played after it is turned on again does go.
    $script:Posted.Clear(); Start-Sleep -Milliseconds 50
    $tOff=Get-Date
    Set-YumShareResultsOff
    Assert-That (-not (Send-YumCommunityGamesNow).Tried -and -not (Send-YumCommunityBenchNow).Tried -and $script:Posted.Count -eq 0) 'Off: stops at once - neither kind is sent.'
    Assert-That ([datetime]::Parse([string]$c['CommunityShareFrom'],[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() -ge $tOff.ToUniversalTime().AddSeconds(-1)) 'Off records when: games before it that were not sent are dropped.'
    # played while sharing was on, after the last send, but not sent before "off" (e.g. the 5-a-day limit)
    $notSent=(& $mk 'NotSentYet' 0); $notSent.Started=$tOff.AddMilliseconds(-20).ToString('o')
    $afterOn=(& $mk 'AfterOn' 0); $afterOn.Started=$tOff.AddMinutes(5).ToString('o')
    & $writeGames (@($old3)+@($newGame,$notSent,$afterOn))
    $c['CommunityShareResults']=$true   # on again (as after a later yes)
    $c['CommunityLastGamesSendAt']=[datetime]::UtcNow.AddMinutes(-15).ToString('o')   # 5.29.1: a later yes - the 10-minute gap is over
    $r=Send-YumCommunityGamesNow
    Assert-That ($r.Tried -and $script:Posted.Count -eq 1 -and (Get-YumCommunityLastSharedText) -match ', 1 game\.$' -and [string]$c['CommunityGamesSentThrough'] -eq $afterOn.Started) ('On again: only the game played after it was turned back on is sent - never the one not sent before "off" ({0}).' -f (Get-YumCommunityLastSharedText))
    # b) both off and answered: nothing is sent or asked, for either kind
    [void](& $mkOld $false $false $true $true $true ''); $c=$script:Yum.Config; $script:Yum.ConfigDirectory=$tmp
    $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityGamesSentThrough']=''; $script:Posted.Clear(); $script:Shown.Clear()
    & $writeGames (@($old3)+@((& $mk 'Later' -0.1)))
    Invoke-YumCommunityAfterBenchmark; [void](Invoke-YumCommunityAfterGame)
    Assert-That ($script:Posted.Count -eq 0 -and $script:Shown.Count -eq 0) 'Both off: never sent, never asked again.'
    # a) both on: both kinds keep going, no question
    [void](& $mkOld $true $true $true $true $true ''); $c=$script:Yum.Config; $script:Yum.ConfigDirectory=$tmp
    $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityGamesSentThrough']=[datetime]::UtcNow.AddDays(-5).ToString('o'); $c['CommunitySendDay']=''; $script:Posted.Clear(); $script:Shown.Clear()
    Invoke-YumCommunityAfterBenchmark; [void](Invoke-YumCommunityAfterGame)
    Assert-That (($script:Posted -join ',') -eq 'yumram-cpu-results,yumram-game-sessions' -and $script:Shown.Count -eq 0) ('Both on: both kinds sent, nothing asked: {0}' -f ($script:Posted -join ','))
    # never answered: nothing sent before the one yes
    [void](& $mkOld $false $false $false $false $true ''); $c=$script:Yum.Config; $script:Yum.ConfigDirectory=$tmp
    $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityGamesSentThrough']=''; $script:Posted.Clear(); $script:Shown.Clear(); $script:Answer=$false
    [void](Invoke-YumCommunityAfterGame)
    Assert-That ($script:Posted.Count -eq 0 -and $script:Shown.Count -eq 1 -and $null -ne $script:Shown[0].Games -and $null -ne $script:Shown[0].Bench) 'Never answered: after 3 games the one question shows both kinds; nothing sent without the yes.'

    # ---- 3. What Settings says.
    $sx=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Settings.xaml'))
    Assert-That ($sx.Contains('x:Name="CommunityShareResults" Content="Share my game results, to help games run better (opt-in)"') -and -not $sx.Contains('CommunityGamesShareEnabled') -and -not $sx.Contains('CommunityShareEnabled')) 'Privacy and data: ONE switch, "Share my game results".'
    $detail=[regex]::Match($sx,'x:Name="CommunityShareResults"[^>]*/>\s*<TextBlock Text="([^"]*(?:&quot;[^"]*)*)"').Groups[1].Value.Replace('&quot;','"')
    foreach($w in "the game's name","play time","CPU and graphics load","lowest free memory","memory top-ups","hottest reading","CPU care level","graphics card","memory size","laptop or desktop","Windows build","YUMRAM version","CPU model and layout","frame rates","no ID","new results are sent by themselves after each game","privately to the YUMRAM results server","only combined numbers from 3 or more PCs","Nothing already sent can be linked to you (no ID)","Turning it off stops sending at once"){
        Assert-That ($detail.Contains($w)) ('Settings says what is sent and how: "{0}" ({1})' -f $w,$detail)
    }
    $intro=Get-YumShareResultsIntro
    foreach($w in "free memory at the start","Windows' power mode","frame rates YUMRAM's own test game reached","no ID that identifies you"){ Assert-That ($intro.Contains($w)) ('The question lists: {0}' -f $w) }
    Assert-That ($sx.Contains('x:Name="CommunityLastShared"')) 'The "Last shared" line is under the switch.'
    Assert-That (-not $sx.Contains('CommunityUseShared')) '"Use game results shared by other people" has no switch any more.'
    $upd=[regex]::Match($sx,'x:Name="UpdateCheckEnabled"[^>]*/>\s*<TextBlock Text="([^"]*)"').Groups[1].Value
    Assert-That ($upd.Contains('Once a week it also downloads a public file of game tips from other players (nothing about you is sent).')) ('The update check says it also downloads the game tips file: {0}' -f $upd)
    Assert-That (@($script:YumInstallChoiceKeys) -notcontains 'CommunityUseShared') 'Not an install choice any more.'
    $c=$script:Yum.Config
    $script:Yum.ConfigDirectory=$tmp
    Assert-That (-not [bool]$script:YumConfigNotSaved) 'A normal start saves its settings (Config.ps1 sets YumConfigNotSaved itself; no test stand-in).'
    foreach($v in $true,$false){
        if($c.Contains('CommunityUseShared')){ [void]$c.Remove('CommunityUseShared') }
        [IO.File]::WriteAllText((Join-Path $tmp 'install-choices.json'),('{{ "CommunityUseShared": {0} }}' -f $(if($v){'true'}else{'false'})))
        Import-YumInstallChoices
        Assert-That ($c.Contains('CommunityUseShared') -eq (-not $v)) ('Setup''s silent /NoSharedResults still keeps the file off; an "on" from an older setup changes nothing ({0}).' -f $v)
    }
    [void]$c.Remove('CommunityUseShared')
    $setup=[IO.File]::ReadAllText((Join-Path $repo 'Launcher\YumramSetup.cs'))
    Assert-That (-not $setup.Contains('shared = new CheckBox') -and $setup.Contains('"/NoSharedResults"') -and $setup.Contains('Check GitHub for YUMRAM updates (and a weekly file of game tips)')) 'Setup: no checkbox; the update check names the game tips file; /NoSharedResults still works.'
    # one yes per purpose: using shared results never looks at the sharing switch
    $games=[IO.File]::ReadAllText((Join-Path $repo 'Core\Games.ps1')); $comm=[IO.File]::ReadAllText((Join-Path $repo 'Core\Community.ps1'))
    Assert-That (-not ($games -match 'CommunityShareResults|ShareResults')) 'Using other people''s results never depends on sharing your own (no give-to-get).'
    # the deletion claim is what the results server really does: each result expires 2 years after the day it arrived
    $wk=[IO.File]::ReadAllText((Join-Path $repo 'Server\community-worker.js'))
    Assert-That ($wk.Contains('const KEEP_RESULTS_SECONDS = 63072000;') -and $wk.Contains('{ expiration: endOfTodayUtc() + KEEP_RESULTS_SECONDS }')) 'The server deletes each result 2 years after it arrives (KV expiration), as Settings and the question say.'
    $who=(Get-YumCommunityShareDialogText).How
    Assert-That ($who.Contains('The results server deletes what you sent about 2 years after it arrives.') -and $detail.Contains('The results server deletes what you sent about 2 years after it arrives.')) 'The question and Settings say it in the same words ("about": end of the arrival day + 2 years).'

    # ---- 4. "See what is shared": readable, from the same payloads as the exact text.
    . (Join-Path $repo 'Core\Community.ps1')   # the real payload builders again (section 2 used stand-ins)
    $machine=[pscustomobject]@{Cpu='AMD Ryzen 7 5800X 8-Core Processor';CpuKey='amd ryzen 7 5800x';Cores=8;Threads=16;Hybrid=$true;CacheGroups=2;Laptop=$false;Windows='Windows 11 build 26100'}
    $now2=[datetime]::Now
    $ss=@(foreach($n in 'Fortnite','Minecraft'){ [pscustomobject]@{Name=$n;Local=$false;Started=$now2.AddHours(-2).ToString('o');Minutes=75;StartAvailableGB=9.2;MinAvailableGB=2.9;TopUps=2;FreedGB=1.4;CpuAvg=40;CpuMax=70;GpuMax=90;MaxTempC=81;Priority='Raised';Device='Desktop';OnBattery=$false;GpuState='Good';GpuText='';GpuPath='';CareLevel='Balanced';PowerMode='Balanced';VramPeakPct=63;CommitPeakPct=48} })
    $gp=New-YumGameSessionsPayload -Sessions $ss -Machine $machine -Gpu 'NVIDIA GeForce RTX 3070' -RamGB 32
    $kn=[pscustomobject]@{Knowledge=@([pscustomobject]@{GameClass='Medium';GameKey='Medium';Hog='Half';GameShareNoHog=0.42;Low1ByLevel=[pscustomobject]@{Off=58;Gentle=71;Balanced=76;Strong=79};AvgByLevel=[pscustomobject]@{Off=120;Gentle=131;Balanced=138;Strong=141}})}
    $bp=New-YumCommunityPayload -Knowledge $kn -Machine $machine
    Assert-That ($null -ne $gp -and $null -ne $bp -and @($gp.Games).Count -eq 2) 'Stand-in payloads built by the real builders.'
    $fields=@(@(Get-YumShareFieldNames $gp)+@(Get-YumShareFieldNames $bp)+@(Get-YumShareFieldNames $gp.Machine)+@(Get-YumShareFieldNames $bp.Machine)+@($gp.Games | ForEach-Object { Get-YumShareFieldNames $_ })+@($bp.Results | ForEach-Object { Get-YumShareFieldNames $_ })) | Select-Object -Unique
    Assert-That ($fields.Count -ge 40) ('Every field the payloads carry is checked ({0}).' -f $fields.Count)
    $dw=Get-YumCommunityShareDialogText -Games $gp -Bench $bp -ViewOnly
    $missing=@($fields | Where-Object { @($dw.View.Included) -notcontains $_ -or -not $script:YumShareFieldWords.Contains($_) })
    Assert-That ($missing.Count -eq 0) ('Every field sent is named in the readable view; missing: {0}' -f ($missing -join ', '))
    Assert-That ($dw.Data -eq ('--- Games you play ---'+[Environment]::NewLine+(ConvertTo-YumCommunityText -Payload $gp)+[Environment]::NewLine+[Environment]::NewLine+'--- After "Measure games" ---'+[Environment]::NewLine+(ConvertTo-YumCommunityText -Payload $bp))) 'The exact text below it is the same payloads, unchanged.'
    # ... and that is what goes out: the same content, only without the layout spaces. The day it is sent, no time of day (D-041).
    $conf=${function:Get-YumCommunityConfig}; function Get-YumCommunityConfig { [pscustomobject]@{ShareResults=$true;UseShared=$true;Endpoint='https://example.invalid';FeedUrl=''} }
    try{ foreach($pl in $gp,$bp){
        $script:Sent=@(); $r=Send-YumCommunityResults -Payload $pl -Poster { param($Url,$Body) $script:Sent+=[string]$Body; '{"ok":true}' }
        Assert-That ($r.Success -and $script:Sent.Count -eq 1) ('Sent once to the stand-in: {0}' -f $r.Reason)
        $flat={ param($t) ConvertTo-Json -InputObject ($t | ConvertFrom-Json) -Depth 8 -Compress }
        Assert-That ((& $flat $script:Sent[0]) -ceq (& $flat (ConvertTo-YumCommunityText -Payload $pl))) ('{0}: what goes out is what is shown.' -f $pl.Kind)
        Assert-That ([string]$pl.Day -match '^\d{4}-\d\d-\d\d$' -and $script:Sent[0] -notmatch '\d\d:\d\d') ('{0}: the day, no time of day.' -f $pl.Kind)
    } }finally{ Set-Item function:script:Get-YumCommunityConfig -Value $conf; Set-Item function:Get-YumCommunityConfig -Value $conf }
    $r0=@($dw.View.Games)[0]; $p0=@($gp.Games)[0]
    Assert-That ($r0.Game -eq [string]$p0.Game -and $r0.Lowest -eq ('{0:0.0} GB' -f [double]$p0.LowestFreeGB) -and $r0.Hottest -eq ('{0} °C' -f [int]$p0.HottestC) -and $r0.TopUps -eq [string][int]$p0.TopUps -and $r0.Played -eq '1 h 15 min') ('The games table shows the payload''s own values: {0}' -f ($r0 | Out-String))
    Assert-That ((@($dw.View.Pc | ForEach-Object { $_.Label }) -join ',') -eq 'CPU,CPU layout,Graphics card,Memory,Laptop or desktop,Windows,YUMRAM version' -and @($dw.View.Pc)[1].Value -eq '8 cores, 16 threads, performance and efficiency cores, cores in 2 groups') 'Your PC: CPU, layout, graphics card, memory, laptop or desktop, Windows build, YUMRAM version.'
    $b0=@($dw.View.Bench)[0]
    Assert-That ($b0.Game -eq 'Medium' -and $b0.Load -eq 'Half' -and $b0.Off -eq '58' -and $b0.Strong -eq '79') '"Measure games": frame rates by CPU care level.'
    Assert-That ($dw.ViewText.Contains($script:YumShareNeverText) -and $script:YumShareNeverText.Contains('any ID')) 'The short "Never shared" line.'
    $extra=[ordered]@{}; foreach($k in $p0.Keys){ $extra[$k]=$p0[$k] }; $extra['SomethingNew']=1
    $gx=[ordered]@{}; foreach($k in $gp.Keys){ $gx[$k]=$gp[$k] }; $gx['Games']=@($extra)
    Assert-That (@((Get-YumShareReadable -Games $gx).Included) -notcontains 'SomethingNew') 'A new field without plain words is not counted as shown (so the check above would fail).'
    $nw=Get-YumCommunityShareDialogText
    Assert-That ($nw.ViewText.Contains('Nothing played yet. '+(Get-YumShareWords).Games) -and $nw.ViewText.Contains('Nothing measured yet. '+(Get-YumShareWords).Bench)) 'Nothing yet: the view still says in words what each kind will send.'
    Assert-That ((Get-YumShareFieldValue $gp 'Kind') -eq 'yumram-game-sessions' -and (Get-YumShareFieldValue $machine 'Cores') -eq 8 -and $null -eq (Get-YumShareFieldValue $machine 'Nope') -and $null -eq (Get-YumShareFieldValue $null 'Cpu')) 'One reader for both payload shapes (ordered tables and objects).'
    $dlg=[IO.File]::ReadAllText((Join-Path $repo 'UI\CommunityDialog.ps1'))
    $dx=[regex]::Match($dlg,'(?s)\$xaml=@"\r?\n(.*?)\r?\n"@').Groups[1].Value
    # drawn for real (WPF, not shown): the parts in order, tables with screen-reader names
    Add-Type -AssemblyName PresentationFramework
    $plain=$dx -replace ' Style="\{(Static|Dynamic)Resource [^}]+\}"','' -replace ' FontFamily="\{(Static|Dynamic)Resource [^}]+\}"','' -replace '\{(Static|Dynamic)Resource [^}]+\}','Black'
    $win=[Windows.Markup.XamlReader]::Parse($plain); $panel=$win.FindName('Readable')
    Add-YumShareReadableView -Window $win -Panel $panel -View $dw.View
    $kids=@($panel.Children)
    $names=@($kids | Where-Object { $_ -is [System.Windows.Controls.Grid] } | ForEach-Object { [System.Windows.Automation.AutomationProperties]::GetName($_) })
    $heads=@($kids | Where-Object { $_ -is [System.Windows.Controls.TextBlock] } | ForEach-Object { $_.Text })
    Assert-That (($names -join ',') -eq 'Your PC,Your games,Measure games results' -and $heads[0] -eq 'YOUR PC' -and $heads -contains 'YOUR GAMES' -and $heads[-1] -eq $script:YumShareNeverText) ('Drawn: Your PC, Your games, "Measure games", never shared ({0} / {1})' -f ($names -join ','),($heads -join ' | '))
    $gg=@($kids | Where-Object { $_ -is [System.Windows.Controls.Grid] })[1]
    Assert-That ($gg.RowDefinitions.Count -eq 3 -and @($gg.Children | Where-Object { [System.Windows.Automation.AutomationProperties]::GetName($_) -eq 'Game: Fortnite' }).Count -eq 1) 'The games table: a header and one row per game, each cell named for screen readers.'
    Add-YumShareReadableView -Window $win -Panel $panel -View (Get-YumShareReadable)
    Assert-That (@($panel.Children | Where-Object { $_ -is [System.Windows.Controls.TextBlock] -and $_.Text -like 'Nothing played yet.*' }).Count -eq 1 -and @($panel.Children | Where-Object { $_ -is [System.Windows.Controls.TextBlock] -and $_.Text -like 'Nothing measured yet.*' }).Count -eq 1) 'Nothing yet: drawn as words, the view is redrawn from scratch.'
    Assert-That ($dx -match 'x:Name="Readable" AutomationProperties.Name="[^"]+"' -and $dx -match '<Expander x:Name="ExactBox" Header="Show the exact text that is sent" IsExpanded="False"' -and $dx -match 'x:Name="CopyExact"[^>]*AutomationProperties.Name="Copy the exact text"' -and $dx -match '(?s)<Expander x:Name="ExactBox".*x:Name="Data".*</Expander>' -and $dx -notmatch '#[0-9A-Fa-f]{6}') 'Readable first; the exact text collapsed below it, monospace, with Copy; screen-reader names; theme colours only.'
    Assert-That ((Get-YumAboutPrivacyText) -match 'sharing your game results (on|off)\.$') 'About: one line for sharing.'
    # ---- 5. QA/CEO (5.28.9): a game tips "off" saved before 5.28.9 (or by setup's /NoSharedResults) has no switch any
    # more, so Settings shows it with "Turn on" (and About points there). Shown only while that off exists.
    $c=$script:Yum.Config; $c['UpdateCheckEnabled']=$true; if($c.Contains('CommunityUseShared')){ [void]$c.Remove('CommunityUseShared') }
    $sxDoc=[xml][IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Settings.xaml'))
    $nodeOf={ param($doc,$n) @($doc.SelectNodes(('//*[@*[local-name()="Name"]="{0}"]' -f $n)))[0] }
    $rowX=& $nodeOf $sxDoc 'TipsOffRow'; $txtX=& $nodeOf $sxDoc 'TipsOffText'; $btnX=& $nodeOf $sxDoc 'TipsTurnOn'
    Assert-That ($null -ne $rowX -and [string]$rowX.Visibility -eq 'Collapsed' -and [string]$txtX.Text -eq 'Game tips file: off (you turned it off before).' -and [string]$btnX.Content -eq 'Turn on') 'Settings: the line "Game tips file: off (you turned it off before). Turn on", hidden by default.'
    $before=@($rowX.SelectNodes('preceding-sibling::*')); Assert-That ($before.Count -ge 2 -and [string]$before[-1].Text -like '*Once a week it also downloads a public file of game tips*' -and [string]$before[-2].Name -eq 'UpdateCheckEnabled') 'It sits right under "Check GitHub for a new YUMRAM" and its words.'
    $row=New-Object System.Windows.Controls.WrapPanel
    Update-YumTipsOffRow -Row $row
    Assert-That ([string]$row.Visibility -eq 'Collapsed') 'A fresh install (no saved off) never shows the line.'
    $c['CommunityUseShared']=$false
    Update-YumTipsOffRow -Row $row
    Assert-That ([string]$row.Visibility -eq 'Visible' -and -not (Test-YumUseSharedResults)) 'A saved off: the line shows, and the tips file is not used.'
    # CEO: the same line in Privacy and data, where people look - only while update checks are on too
    $prX=& $nodeOf $sxDoc 'PrivacyTipsOffRow'; $prB=& $nodeOf $sxDoc 'PrivacyTipsTurnOn'; $prBefore=@($prX.SelectNodes('preceding-sibling::*'))
    Assert-That ($null -ne $prX -and [string]$prX.Visibility -eq 'Collapsed' -and [string]@($prX.SelectNodes('*'))[0].Text -eq 'Game tips file: off (you turned it off before).' -and [string]$prB.Content -eq 'Turn on' -and [string]$prBefore[-1].Name -eq 'PrivacyUpdates') 'Privacy and data: the same line and "Turn on", under the update-check line, hidden by default.'
    $prow=New-Object System.Windows.Controls.WrapPanel
    Update-YumTipsOffRow -Row $prow -OnlyWithUpdates
    Assert-That ([string]$prow.Visibility -eq 'Visible') 'Privacy and data shows it while the off is saved and update checks are on.'
    $c['UpdateCheckEnabled']=$false; Update-YumTipsOffRow -Row $prow -OnlyWithUpdates; Update-YumTipsOffRow -Row $row
    Assert-That ([string]$prow.Visibility -eq 'Collapsed' -and [string]$row.Visibility -eq 'Visible') 'With update checks off: hidden in Privacy and data (turning updates on comes first), still shown under Updates.'
    $c['UpdateCheckEnabled']=$true
    Assert-That ((Test-YumTipsTurnedOff) -and -not (Test-YumTipsTurnedOff -Config @{CommunityUseShared=$true}) -and -not (Test-YumTipsTurnedOff -Config @{}) -and -not (Test-YumTipsTurnedOff -Config $null)) 'Only a saved false counts as "turned off before".'
    $dlgSrc=[IO.File]::ReadAllText((Join-Path $repo 'UI\Dialogs.ps1'))
    Assert-That ($dlgSrc.Contains('$tipsOn.Add_Click({param($s,$e) try{ if(Enable-YumSharedResults){ [void](Save-YumConfig) }; Update-YumTipsOffRow -Row $s.Tag.Updates; Update-YumTipsOffRow -Row $s.Tag.Privacy -OnlyWithUpdates;') -and $dlgSrc.Contains('foreach($tipsOn in @($window.FindName(''TipsTurnOn''),$window.FindName(''PrivacyTipsTurnOn''))){')) '"Turn on" (either place) clears the saved off, saves and hides both lines.'
    Assert-That (-not ($dlgSrc -match 'UpdateCheckEnabled\.IsChecked -and -not \[bool\]\$script:Yum\.Config\[''UpdateCheckEnabled''\]\)\{ \[void\]\(Enable-YumSharedResults\)')) 'No silent route: ticking the update check again does not clear it behind your back.'
    Assert-That (Enable-YumSharedResults) 'Turn on: the saved off is cleared.'
    Update-YumTipsOffRow -Row $row
    Update-YumTipsOffRow -Row $prow -OnlyWithUpdates
    Assert-That ([string]$row.Visibility -eq 'Collapsed' -and [string]$prow.Visibility -eq 'Collapsed' -and (Test-YumUseSharedResults) -and -not (Enable-YumSharedResults)) 'After "Turn on": both lines are gone and the tips file is used again.'
    # ... and the next check really downloads it (update check on; a stand-in for the download, nothing goes online)
    $fetched=New-Object System.Collections.Generic.List[string]
    $feed=('{{"Schema":{0},"Cpus":[]}}' -f $script:YumCommunitySchema)
    $c['CommunityUseShared']=$false
    Assert-That (-not (Update-YumCommunityKnowledge -Force -Getter { param($u) $fetched.Add($u); $feed }.GetNewClosure()) -and $fetched.Count -eq 0) 'While the off is saved the tips file is not downloaded.'
    [void](Enable-YumSharedResults)
    Assert-That ((Update-YumCommunityKnowledge -Force -Getter { param($u) $fetched.Add($u); $feed }.GetNewClosure()) -and $fetched.Count -eq 1) 'After "Turn on" the next check downloads the tips file.'
    $c['UpdateCheckEnabled']=$false
    Assert-That (-not (Update-YumCommunityKnowledge -Force -Getter { param($u) $fetched.Add($u); $feed }.GetNewClosure()) -and $fetched.Count -eq 1) 'With the update check off it is still not downloaded.'
    $c['UpdateCheckEnabled']=$true
    $axDoc=[xml][IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\About.xaml')); $tipsBtn=& $nodeOf $axDoc 'TipsOn'
    Assert-That ($null -ne $tipsBtn -and [string]$tipsBtn.Content -eq 'Turn the game tips file on in Settings' -and [string]$tipsBtn.Visibility -eq 'Collapsed' -and $dlgSrc.Contains('$to.Add_Click({ try{ $script:Yum[''SettingsPage'']=0; Open-YumPage -Key ''Settings'' }catch{} })')) 'About: the button goes to the same "Turn on" in Settings, hidden by default.'
    $fakeEls=@{PrivacyState=(New-Object System.Windows.Controls.TextBlock);TipsOn=(New-Object System.Windows.Controls.Button)}
    $fakeWin=New-Object psobject; $fakeWin | Add-Member -MemberType ScriptMethod -Name FindName -Value { param($n) $fakeEls[$n] }.GetNewClosure()
    $c['CommunityUseShared']=$false; Set-YumAboutPrivacyState -Window $fakeWin
    Assert-That ([string]$fakeEls.TipsOn.Visibility -eq 'Visible' -and $fakeEls.PrivacyState.Text.Contains('(game tips file off)')) ('About shows the button while the off is saved: {0}' -f $fakeEls.PrivacyState.Text)
    [void](Enable-YumSharedResults); Set-YumAboutPrivacyState -Window $fakeWin
    Assert-That ([string]$fakeEls.TipsOn.Visibility -eq 'Collapsed' -and $fakeEls.PrivacyState.Text.Contains('(with the weekly game tips file)')) 'After "Turn on" About hides it and says the tips file is used.'
}finally{
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host 'OneShareSwitchTest passed (upgrade: 4 cases + never answered; no send without consent for either kind; Settings words; game tips follow the update check; readable "See what is shared" names every field).'
