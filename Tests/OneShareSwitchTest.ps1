#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (owner: ONE game-sharing switch instead of three; CEO's rules): "Share my game results" covers the games you play
# and the "Measure games" results. One yes per purpose: using other people's results is its own choice and never depends
# on sharing. Checked here:
#  1. the upgrade from an older YUMRAM, through the real start-up (Initialize-YumConfig) with an old config.json:
#     both on -> on; both off -> off and not asked again; exactly one on -> OFF and asked once more; never answered -> asked.
#  2. no send without consent, for each kind - including games played before an upgrade that turned sharing off, which
#     are never sent even after a later yes; turning it off stops at once and drops what was not sent.
#  3. "Last shared" comes from YUMRAM's own record; Settings says what both kinds send, and the deletion claim matches
#     what the results server really does.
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
    Assert-That (-not [bool]$def.CommunityShareResults -and -not [bool]$def.CommunityShareAsked -and [bool]$def.CommunityUseShared) 'Defaults: sharing off and not asked; using shared results on (an install choice).'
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
    Assert-That (-not [bool]$c['CommunityUseShared']) '"Use game results shared by other people" is its own choice and is kept (off here).'
    Assert-That ((Get-YumCommunityLastSharedText) -eq 'Nothing shared yet.') 'Nothing sent before: "Nothing shared yet."'
    # b2) both off, never asked -> off, asked once as usual (off by default, one ask)
    $c=& $mkOld $false $false $false $false $true ''
    Assert-That (-not [bool]$c['CommunityShareResults'] -and -not [bool]$c['CommunityShareAsked'] -and [bool]$c['CommunityUseShared']) 'Never answered: off, and the one ask still comes.'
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
    $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityGamesSentThrough']=''; $c['CommunitySendDay']=''; $script:Posted.Clear(); $script:Shown.Clear()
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
    foreach($w in "the game's name","play time","CPU and graphics load","lowest free memory","memory top-ups","hottest reading","CPU care level","graphics card","memory size","laptop or desktop","Windows build","YUMRAM version","CPU model and layout","frame rates","no ID","at most 5 times a day","privately to the YUMRAM results server","only combined numbers from 3 or more PCs","Nothing already sent can be linked to you (no ID)","Turning it off stops sending at once"){
        Assert-That ($detail.Contains($w)) ('Settings says what is sent and how: "{0}" ({1})' -f $w,$detail)
    }
    $intro=Get-YumShareResultsIntro
    foreach($w in "free memory at the start","Windows' power mode","frame rates YUMRAM's own test game reached","no ID that identifies you"){ Assert-That ($intro.Contains($w)) ('The question lists: {0}' -f $w) }
    Assert-That ($sx.Contains('x:Name="CommunityLastShared"')) 'The "Last shared" line is under the switch.'
    $cpuTab=[regex]::Match($sx,'(?s)<TabItem Header="CPU and gaming">.*?</TabItem>').Value
    $privTab=[regex]::Match($sx,'(?s)<TabItem Header="Privacy and data">.*?</TabItem>').Value
    Assert-That ($cpuTab.Contains('x:Name="CommunityUseShared"') -and -not $privTab.Contains('CommunityUseShared') -and $cpuTab.IndexOf('x:Name="CommunityUseShared"') -gt $cpuTab.IndexOf('x:Name="CpuBench"')) '"Use game results shared by other people" sits in CPU and gaming, next to "Measure games".'
    Assert-That ($cpuTab.Contains('Once a week YUMRAM downloads a public file of shared results from GitHub (the request carries nothing about you).')) 'It keeps its text (it sends nothing about you).'
    # one yes per purpose: using shared results never looks at the sharing switch
    $games=[IO.File]::ReadAllText((Join-Path $repo 'Core\Games.ps1')); $comm=[IO.File]::ReadAllText((Join-Path $repo 'Core\Community.ps1'))
    Assert-That (-not ($games -match 'CommunityShareResults|ShareResults')) 'Using other people''s results never depends on sharing your own (no give-to-get).'
    # the deletion claim is what the results server really does: each result expires 2 years after the day it arrived
    $wk=[IO.File]::ReadAllText((Join-Path $repo 'Server\community-worker.js'))
    Assert-That ($wk.Contains('const KEEP_RESULTS_SECONDS = 63072000;') -and $wk.Contains('{ expiration: endOfTodayUtc() + KEEP_RESULTS_SECONDS }')) 'The server deletes each result 2 years after it arrives (KV expiration), as Settings and the question say.'
    $who=(Get-YumCommunityShareDialogText).How
    Assert-That ($who.Contains('the server deletes each result 2 years after it arrives')) 'The question says it too.'
    Assert-That ((Get-YumAboutPrivacyText) -match 'sharing your game results (on|off)\.$') 'About: one line for sharing.'
}finally{
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host 'OneShareSwitchTest passed (upgrade: 4 cases + never answered; no send without consent for either kind; Settings words).'
