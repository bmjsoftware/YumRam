#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.15: "Help everyone" - shows exactly what would be shared from "Measure games" and lets the user decide.
# 5.28.8 (owner: "we should have it send data after each game closes" and "manual submittiiong can beremoved and just be
# automatic user shouldnt have to worry or be responsible for that"): sharing is one on/off choice. Off by default; the
# one-time question (with the exact text) is the only way it turns on besides the Settings switch. When on, new results
# are sent quietly after each game (and after each "Measure games"), at most 5 times a day - the results server's own
# limit, counted by the same UTC day so a send is never refused. Nothing is sent without that one yes.
# 5.28.9 (owner: one game-sharing switch instead of three): "Share my game results" covers both kinds - the games you
# play and the "Measure games" results. The question and "See what is shared" always show both. Turning it off stops
# sending at once and drops what was not sent yet. Using other people's results never depends on sharing (the weekly
# public file follows the update check, Test-YumUseSharedResults).

# 5.29.1 (owner via CEO: "just have it automatically send after closure of each game"): sent after each game, all day -
# at least 10 minutes apart (a game that ends sooner goes out by itself when the 10 minutes are up), at most 20 sends a
# day per PC (more waits for the next send, up to 40 games each). The results server takes 30 a day per address.
$script:YumCommunityDailySends=20
$script:YumCommunityMinGapMinutes=10

function Get-YumCommunitySendsToday {
    # Successful sends today, counted by the UTC day like the results server (30 per address per day since 5.29.1).
    $day=[datetime]::UtcNow.ToString('yyyy-MM-dd')
    $c=$script:Yum.Config
    $d=''; try{ $d=[string]$c['CommunitySendDay'] }catch{}
    if($d -ne $day){ return 0 }
    $n=0; try{ $n=[int]$c['CommunitySendCount'] }catch{}
    return $n
}

function Add-YumCommunitySend {
    $n=(Get-YumCommunitySendsToday)+1
    Update-YumConfigValue -Name CommunitySendDay -Value ([datetime]::UtcNow.ToString('yyyy-MM-dd'))
    Update-YumConfigValue -Name CommunitySendCount -Value $n
}

function Set-YumCommunityLastShared {
    # YUMRAM's own record of the last send, for the "Last shared" line in Settings. Nothing is sent for it.
    param([string]$What)
    Update-YumConfigValue -Name CommunityLastSharedAt -Value ((Get-Date).ToUniversalTime().ToString('o'))
    Update-YumConfigValue -Name CommunityLastSharedWhat -Value $What
    Update-YumConfigValue -Name CommunityLastProblem -Value ''   # 5.29.0: a send that worked clears the last problem
}

function Set-YumCommunityProblem {
    # 5.29.0 (CEO, friends' sharing): a send that did not work is no longer only a log line - Settings shows it under
    # "Last shared", and once a day a notice says so (the next game tries again). Nothing is sent for it.
    param([string]$Reason,[switch]$NoToast)
    $r=([string]$Reason).Trim(); if($r.Length -gt 200){ $r=$r.Substring(0,200) }
    Update-YumConfigValue -Name CommunityLastProblem -Value $r
    Update-YumConfigValue -Name CommunityLastProblemAt -Value ((Get-Date).ToUniversalTime().ToString('o'))
    if($NoToast){ return }
    $day=[datetime]::UtcNow.ToString('yyyy-MM-dd'); $shown=''; try{ $shown=[string]$script:Yum.Config['CommunityProblemToastDay'] }catch{}
    if($shown -eq $day){ return }
    Update-YumConfigValue -Name CommunityProblemToastDay -Value $day
    try{ Show-YumToast -Kind 'Warn' -Text ('Your game results could not be shared this time: {0} YUMRAM tries again after your next game. Details: Settings > Privacy and data.' -f $(if($r -match '[.!?]$'){$r}else{$r+'.'})) }catch{}
}

function Test-YumShareReAskWaiting {
    # Sharing is on, but the few new numbers 5.28.9 added wait for the person's OK. 5.29.1 (owner via CEO, "never stop
    # sending"): in the meantime YUMRAM keeps sending, after each game, only the numbers they already agreed to.
    # Q-019: never next to the notice before the first game - that one shows the whole list, so it counts for both.
    try{ $cfg=Get-YumCommunityConfig; return ([bool]$cfg.ShareResults -and $cfg.Endpoint -match '^https://' -and -not (Test-YumGamesShareListAgreed) -and -not (Test-YumFirstSendNoticeWaiting)) }catch{ return $false }
}

# 5.29.1 (owner via CEO: "either optin or no"): one switch. People who share get a notice - not a question - when the list
# of shared numbers grows; the new numbers are added only after that notice was really on screen once. These are the
# numbers list 2 (YUMRAM 5.28.9) added to what people agreed to with "Share how my games run" (YUMRAM 5.28.8).
$script:YumGamesListNewFields=@('FreedGB','StartFreeGB','GpuCheck','Priority','PowerMode','VramPeakPct','CommitPeakPct')
$script:YumGamesListNewExamples=[ordered]@{FreedGB='1.4 GB';StartFreeGB='9 GB';GpuCheck='Good';Priority='yes';PowerMode='Balanced';VramPeakPct='90 %';CommitPeakPct='65 %'}

function Get-YumShareNewNumbers {
    # The new numbers in plain words, each with an example - from this PC's own results when there are any. Pure.
    param($Games=$null)
    $g=$null; try{ $g=@(Get-YumShareFieldValue $Games 'Games')[0] }catch{}
    $out=New-Object System.Collections.Generic.List[string]
    foreach($k in $script:YumGamesListNewFields){
        $v=$null; if($null -ne $g){ $v=Get-YumShareFieldValue $g $k }
        $ex=if($null -eq $v -or "$v" -eq ''){ [string]$script:YumGamesListNewExamples[$k] }
            elseif($k -eq 'Priority'){ $(if([bool]$v){'yes'}else{'no'}) }
            elseif($k -in 'FreedGB','StartFreeGB'){ '{0} GB' -f $v }
            elseif($k -in 'VramPeakPct','CommitPeakPct'){ '{0} %' -f $v }
            else{ [string]$v }
        $w=[string]$script:YumShareFieldWords[$k]; if($w.Length){ $w=$w.Substring(0,1).ToUpper()+$w.Substring(1) }
        $out.Add(('{0} - for example {1}' -f $w,$ex))
    }
    return @($out)
}

function Test-YumShareNoticeMoment {
    # 5.29.1: a calm moment for the notice - YUMRAM's window is on screen (not hidden, not minimized) and no game runs.
    $w=$script:Yum.Window
    if($null -eq $w -or -not $w.IsVisible -or $w.WindowState -eq [System.Windows.WindowState]::Minimized){ return $false }
    return (-not (Test-YumGamePlaying))
}

function Set-YumShareNoticeShown {
    # 5.29.1: the notice about the new numbers counts as shown only once it is really on screen - called from the
    # notice window's ContentRendered (QA: never before the window exists; a window that fails changes nothing) - and
    # only at a calm moment (Test-YumShareNoticeMoment). From then on the new numbers are sent. Returns $false (nothing
    # changed) otherwise: the previous list keeps going out and the notice waits for the next calm moment.
    if(-not (Test-YumShareNoticeMoment)){ return $false }
    Update-YumConfigValue -Name CommunityGamesListVersion -Value $script:YumGamesShareListVersion
    try{ Write-YumLog ('Sharing notice shown (list {0})' -f $script:YumGamesShareListVersion) }catch{}
    return $true
}
function Set-YumFirstSendNoticeSeen {
    # Q-019: the notice before the first game was seen: from now on games are sent, with the whole list it showed.
    Update-YumConfigValue -Name CommunityFirstSendNotice -Value $true
    Update-YumConfigValue -Name CommunityGamesListVersion -Value $script:YumGamesShareListVersion
    try{ Write-YumLog 'Sharing notice shown (before the first game results are sent)' }catch{}
}

function Update-YumFirstSendNoticeSeen {
    # Q-019 (QA): it counts as seen after 2 seconds in one piece in front of the person, not the moment it is drawn - a notice
    # hidden right away was not seen. -OnScreen: it is in front now. Returns $true once it counts.
    param([hashtable]$State,[bool]$OnScreen,[datetime]$Now=[datetime]::UtcNow)
    if([bool]$State.Seen){ return $true }
    if(-not $OnScreen){ $State.Since=$null; return $false }
    if($null -eq $State.Since){ $State.Since=$Now; return $false }
    if(($Now-[datetime]$State.Since).TotalSeconds -lt 2){ return $false }
    $State.Seen=$true; Set-YumFirstSendNoticeSeen
    return $true
}

function Complete-YumFirstSendNotice {
    # Q-019: the notice is closed. A button or the X is an answer, however quick; YUMRAM itself closing is not one. Returns
    # $true when sharing goes on ("Stop sharing" turns it off and drops what was not sent).
    param([hashtable]$State)
    if([bool]$State.Off){
        if(-not [bool]$State.Seen){ $State.Seen=$true; Set-YumFirstSendNoticeSeen }
        Set-YumShareResultsOff; try{ Write-YumLog 'Community: sharing turned off from the notice before the first game - no game was sent.' }catch{}
        return $false
    }
    if([bool]$State.Seen){ return $true }
    if(-not [bool]$State.Yes -and [bool]$script:Yum['ExitRequested']){ return $false }
    $State.Seen=$true; Set-YumFirstSendNoticeSeen
    return $true
}

function Test-YumShareOffByUpdate {
    # 5.29.0 (CEO, case b): 5.28.9 joined the two old switches into one. Someone who had exactly ONE of them on was
    # switched OFF and is to be asked again (Convert-YumShareSwitches). Only that leaves sharing off, not asked, with
    # CommunityShareFrom set - every answer (yes, no, the switch, Stop sharing) marks it asked. So this needs no new
    # setting and also finds PCs 5.28.9 already moved over.
    try{
        $c=$script:Yum.Config; $cfg=Get-YumCommunityConfig
        if([bool]$cfg.ShareResults -or $cfg.Endpoint -notmatch '^https://'){ return $false }
        $asked=$false; try{ $asked=[bool]$c['CommunityShareAsked'] }catch{}
        $from=''; try{ $from=[string]$c['CommunityShareFrom'] }catch{}
        return (-not $asked -and -not [string]::IsNullOrWhiteSpace($from))
    }catch{ return $false }
}

function Get-YumOnlineLookupsQuestion {
    # What the one-time question about online lookups says: why it is asked, what is sent and to whom. Pure.
    return @'
This was on. In earlier versions, Reset in Settings could turn it on without telling you. So YUMRAM turned it off, and nothing is looked up until you answer.

When it is on, only for programs YUMRAM can't identify on this PC:
• What's on my PC sends the program, publisher and product name to Bing (Microsoft), then opens up to 4 of the most trustworthy result pages. Those sites see a visit from YUMRAM.
• "Look it up" in Uninstall programs sends the name and publisher to Pollinations.ai (a free automated text service), then to Wikipedia.

No files, no ID and no account are sent. When it is off, YUMRAM still names the programs it can identify on this PC.

You can change this at any time in Settings > Privacy and data.
'@
}

function Request-YumOnlineLookupsAnswer {
    # 5.29.3 (Q-038, CEO): asked once, when YUMRAM's window is on screen and no game runs. Closing the window means no.
    # Returns $true when it asked.
    if(-not $script:Yum.Config.Contains('OnlineLookupsAsk')){ return $false }
    if([bool]$script:Yum.Config['EnableOnlineResearch']){ $script:Yum.Config.Remove('OnlineLookupsAsk'); [void](Save-YumConfig); return $false }   # turned on in Settings or setup meanwhile
    if([bool]$script:Yum['OnlineLookupsAsking'] -or -not (Test-YumShareNoticeMoment)){ return $false }
    $script:Yum['OnlineLookupsAsking']=$true
    try{
        $a=Show-YumConfirmOption -Title 'YUMRAM - Privacy' -Heading 'Look up unknown programs online?' -Message (Get-YumOnlineLookupsQuestion) -OkText 'Turn it on' -CancelText 'Leave it off' -DefaultCancel
        $yes=($null -ne $a -and [bool]$a.Ok)
        $script:Yum.Config.Remove('OnlineLookupsAsk'); Update-YumConfigValue -Name EnableOnlineResearch -Value $yes
        try{ Write-YumLog ('Looking up unknown programs online: asked once after the update, answer: {0}.' -f $(if($yes){'on'}else{'off'})) }catch{}
    }finally{ $script:Yum['OnlineLookupsAsking']=$false }
    return $true
}

function Request-YumShareReAskAtStart {
    # 5.29.0 (CEO, friends' sharing): the one-time question was only asked right after a new game, with the window open,
    # in the same run - someone who keeps YUMRAM in the tray never saw it, and nothing was ever sent while Settings said
    # "on". Now, once per start, a waiting question is queued: it shows the next time the window is on screen (no game
    # running), and Settings says why with a button for it. Both 5.28.9 cases: (a) on, the longer list not agreed yet
    # ("Paused"); (b) turned off by the 5.28.9 update. Returns $true when it queued it.
    if([bool]$script:Yum['CommunityReAskQueued']){ return $false }
    $script:Yum['CommunityReAskQueued']=$true
    if(Test-YumFirstSendNoticeWaiting){
        if(@(Get-YumGameSessionsForSharing -Since (Get-YumGamesShareSince)).Count -eq 0){ return $false }   # nothing to send yet
        try{ Write-YumLog 'Community: before the first game results are sent, YUMRAM shows once what is sent (when its window is open and no game runs).' }catch{}
    }elseif(Test-YumShareReAskWaiting){
        # 5.29.1: nothing is paused - results keep going out; the notice about the new numbers waits for the window.
        try{ Write-YumLog 'Community: game results go out after each game; YUMRAM shows the few new numbers once (when its window is open) before it adds them.' }catch{}
    }elseif(Test-YumShareOffByUpdate){
        try{ Write-YumLog 'Community: game results are off - the 5.28.9 update turned sharing off until you look at the new list of what is shared (it asks when its window is open; or Settings > Privacy and data).' }catch{}
    }else{ return $false }
    $script:Yum['CommunityGamesPending']=$true; $script:Yum['CommunityGamesNextTry']=[datetime]::UtcNow
    return $true
}

function Invoke-YumShareReview {
    # 5.29.0: Settings' "Review ..." button - the same question window as the one asked by itself, with the exact text of
    # what will be shared; nothing changes without the person's own answer there. Returns $true for yes.
    $p=Get-YumSharePayloads
    if(Test-YumFirstSendNoticeWaiting){
        if(-not (Test-YumShareNoticeMoment)){ return $false }
        $on=[bool](Show-YumCommunityShareDialog -FirstSend -Games $p.Games -Bench $p.Bench)
        if($on){ $script:Yum['CommunityGamesPending']=$true; $script:Yum['CommunityGamesNextTry']=[datetime]::UtcNow }   # what waited goes out now
        return $on
    }
    if(Test-YumShareReAskWaiting){
        if(-not (Test-YumShareNoticeMoment)){ return $false }
        $games=$p.Games; if($null -eq $games){ $games=(Get-YumSharePayloads -All).Games }   # 5.29.1: already sent - show the kind of result
        return [bool](Show-YumCommunityShareDialog -ReAsk -Games $games -Bench $p.Bench)
    }
    if(Test-YumShareOffByUpdate){ return [bool](Show-YumCommunityShareDialog -Reason $script:YumShareOffByUpdateReason -Games $p.Games -Bench $p.Bench) }
    return $false
}

function Update-YumShareSettingsRow {
    # 5.29.0: Settings > Privacy and data - the line under "Share my game results" and the review button (shown only
    # while a question waits for the person's answer).
    param($Last,$Button,$Switch=$null)
    try{ if($null -ne $Last){ $Last.Text=(Get-YumCommunityShareStatusText) } }catch{}
    try{ if($null -ne $Switch){ $Switch.IsChecked=[bool](Get-YumCommunityConfig).ShareResults } }catch{}
    try{
        if($null -ne $Button){
            if(Test-YumFirstSendNoticeWaiting){ $Button.Content='Show what is sent…'; $Button.Visibility='Visible' }
            elseif(Test-YumShareReAskWaiting){ $Button.Content='Show what is new…'; $Button.Visibility='Visible' }
            elseif(Test-YumShareOffByUpdate){ $Button.Content='Review what is shared…'; $Button.Visibility='Visible' }
            else{ $Button.Visibility='Collapsed' }
        }
    }catch{}
}


$script:YumShareOffByUpdateReason='You shared one of the two kinds of game results. YUMRAM 5.28.9 made them one switch and turned it off until you look at what it shares now.'

function Get-YumCommunityLastSharedText {
    # Settings › Privacy and data, under the switch: "Last shared: <date, time>, 2 games" or "Nothing shared yet."
    $c=$script:Yum.Config
    $at=''; $what=''; try{ $at=[string]$c['CommunityLastSharedAt']; $what=[string]$c['CommunityLastSharedWhat'] }catch{}
    if([string]::IsNullOrWhiteSpace($at)){ return 'Nothing shared yet.' }
    $t=$null; try{ $t=[datetime]::Parse($at,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() }catch{ return 'Nothing shared yet.' }
    $w=switch -regex ($what){
        '^games:1$'      { '1 game'; break }
        '^games:(\d+)$'  { ('{0} games' -f $Matches[1]); break }
        '^bench$'        { 'benchmark results'; break }
        default          { 'game results' }
    }
    return ('Last shared: {0}, {1}.' -f $t.ToString('g'),$w)
}

function Get-YumCommunityShareStatusText {
    # 5.29.0 (CEO, friends' sharing): Settings' line under the switch - "Last shared" plus, when it applies, that sharing
    # is paused until the person answers, and the last try that did not work (newer than the last send that did).
    $parts=New-Object System.Collections.Generic.List[string]
    $on=$false; try{ $on=[bool](Get-YumCommunityConfig).ShareResults }catch{}
    if($on -and -not (Test-YumGameDetectionOn)){ $parts.Add('On, but games you play from now on aren''t shared, because "Detect games automatically" is off (Settings > CPU and gaming). Games saved before this can still be shared while sharing is on. To stop that, turn off sharing or delete the saved sessions. "Measure games" results are still shared.') }
    elseif(Test-YumFirstSendNoticeWaiting){ $parts.Add('On. Before the first game goes out, YUMRAM shows you once what is sent, the next time its window is open and no game is running.') }
    elseif(Test-YumShareReAskWaiting){ $parts.Add('On: your game results go out after each game. A few new numbers are added after YUMRAM has shown them to you once - press "Show what is new" to see them now.') }
    elseif(Test-YumShareOffByUpdate){ $parts.Add('Off: the 5.28.9 update turned it off until you look at the new list of what is shared - press "Review what is shared".') }
    $parts.Add((Get-YumCommunityLastSharedText))
    $c=$script:Yum.Config
    $why=''; $at=''; $ok=''; try{ $why=[string]$c['CommunityLastProblem']; $at=[string]$c['CommunityLastProblemAt']; $ok=[string]$c['CommunityLastSharedAt'] }catch{}
    if(-not [string]::IsNullOrWhiteSpace($why) -and -not [string]::IsNullOrWhiteSpace($at)){
        $pt=$null; try{ $pt=[datetime]::Parse($at,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind) }catch{}
        $okt=[datetime]::MinValue; try{ if($ok){ $okt=[datetime]::Parse($ok,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind) } }catch{}
        if($null -ne $pt -and $pt.ToUniversalTime() -gt $okt.ToUniversalTime()){ $parts.Add(('Last try did not work ({0}): {1}' -f $pt.ToLocalTime().ToString('g'),$why)) }
    }
    # 5.29.3 (Q-014): why the last game was not shared - before, only the log knew, or nothing did.
    if($on -and (Test-YumGameDetectionOn)){ try{ $w=Get-YumGameWaitCode; $say=Get-YumGameWaitText -Code $w.Code -Name $w.Name; if($say){ $parts.Add($say) } }catch{} }
    return ($parts -join ' ')
}

function Get-YumShareResultsIntro {
    # Everything "Share my game results" sends, in plain words - the question window, "See what is shared" and Settings
    # (UI\Xaml\Settings.xaml, pinned by CommunityGamesTest) say the same.
    $w=Get-YumShareWords
    return ('{0} Only what is shown below is shared. {1} {2} {3}' -f $w.Purpose,$w.Games,$w.Bench,$w.Never)
}

function Get-YumShareWords {
    # The parts of Get-YumShareResultsIntro: why, what each kind sends, what is never sent. The readable view uses the
    # parts for a kind with nothing yet, so the question always names every field of both kinds.
    return [pscustomobject]@{
        Purpose='These numbers show how games run on PCs like yours, so YUMRAM can learn the best settings for each game and each kind of PC - for you and for everyone.'
        Games='After each game you play: the game''s name, play time, CPU and graphics load, free memory at the start and the lowest free memory, memory top-ups and how much they freed, the highest graphics memory and committed memory use (in steps of 5 %), hottest reading, CPU care level, whether YUMRAM raised the game''s priority, the graphics check''s result (Good / Bad / Auto / Unknown) and Windows'' power mode; with your CPU, graphics card, memory size, laptop or desktop, Windows build and YUMRAM version.'
        Bench='After "Measure games": your CPU model and layout, laptop or desktop, Windows build, YUMRAM version and the frame rates YUMRAM''s own test game reached.'
        Never='No files or folders, other programs, user or PC names, times of day, and no ID that identifies you.'
    }
}

# 5.28.9 (owner: "see what is shared should look better then just code"): plain words for every field a shared result
# carries. The readable view ("See what is shared" and the question) names each field from this list; a field without
# words here is not in Get-YumShareReadable's Included list, and OneShareSwitchTest fails.
$script:YumShareFieldWords=[ordered]@{
    Schema='the format version'; Kind='which kind of result it is'; Day='the day it is sent (no time of day)'; App='YUMRAM version'
    Machine='your PC'; Games='your games'; Results='the "Measure games" results'
    Cpu='CPU'; CpuKey='a short form of the CPU name (to group the same CPU)'; Cores='cores'; Threads='threads'
    Hybrid='performance and efficiency cores'; CacheGroups='how the CPU''s cores are grouped'; Gpu='graphics card'; RamGB='memory'; Laptop='laptop or desktop'; Windows='Windows build'
    Game='game'; CareLevel='the CPU care level'; Sessions='how many times it was played'; Minutes='play time'
    CpuAvg='average CPU load'; CpuMax='highest CPU load'; GpuMax='highest graphics load'; LowestFreeGB='lowest free memory'
    TopUps='memory top-ups'; HottestC='hottest reading'; OnBattery='whether it ran on battery'; FreedGB='how much memory the top-ups freed'
    StartFreeGB='free memory at the start (in steps of 0.5 GB)'; GpuCheck='the graphics check (Good / Bad / Auto / Unknown)'
    Priority='whether YUMRAM raised its priority'; PowerMode='Windows'' power mode'
    VramPeakPct='highest graphics memory use (in steps of 5 %)'; CommitPeakPct='highest committed memory use (in steps of 5 %)'
    GameClass='the kind of test game'; Load='background load'; GameCpuShare='the game''s share of the CPU'
    Low1='1% low frame rate at each CPU care level'; Avg='average frame rate at each CPU care level'
}
$script:YumShareNeverText='Never shared: files or folders, other programs, user or PC names, the time of day, or any ID that identifies you.'

function Get-YumShareFieldNames {
    param($Object)
    if($null -eq $Object){ return @() }
    if($Object -is [System.Collections.IDictionary]){ return @($Object.Keys | ForEach-Object { [string]$_ }) }
    return @($Object.PSObject.Properties | ForEach-Object { $_.Name })
}

function Get-YumShareFieldValue {
    param($Object,[string]$Name)
    if($null -eq $Object){ return $null }
    if($Object -is [System.Collections.IDictionary]){ if($Object.Contains($Name)){ return $Object[$Name] }; return $null }
    $p=$Object.PSObject.Properties[$Name]; if($null -ne $p){ return $p.Value }; return $null
}

function Get-YumShareReadable {
    # The readable view of the same payloads the exact text shows (never a second source): "Your PC" rows, "Your games"
    # table, the "Measure games" table, and for each part one line naming the other numbers sent. Included = every field
    # named somewhere in the view (OneShareSwitchTest: every field a payload carries must be in it).
    param($Games=$null,$Bench=$null)
    $inc=New-Object 'System.Collections.Generic.HashSet[string]'
    $words=$script:YumShareFieldWords
    $also={ param([string[]]$Keys,[string]$Lead)
        $k=@($Keys | Where-Object { $_ -and -not $inc.Contains($_) -and $words.Contains($_) } | Select-Object -Unique)
        foreach($x in $k){ [void]$inc.Add($x) }
        if($k.Count -eq 0){ return '' }
        return ($Lead+((@($k | ForEach-Object { [string]$words[$_] })) -join ', ')+'.')
    }
    $gm=Get-YumShareFieldValue $Games 'Machine'; $bm=Get-YumShareFieldValue $Bench 'Machine'
    $pick={ param($n) $v=Get-YumShareFieldValue $gm $n; if($null -eq $v -or "$v" -eq ''){ $v=Get-YumShareFieldValue $bm $n }; return $v }
    $pc=New-Object System.Collections.Generic.List[object]
    $row={ param($Label,$Value,[string[]]$Keys) if($null -ne $Value -and "$Value" -ne ''){ $pc.Add([pscustomobject]@{Label=$Label;Value=[string]$Value}); foreach($x in $Keys){ [void]$inc.Add($x) } } }
    & $row 'CPU' (& $pick 'Cpu') @('Cpu')
    $cores=& $pick 'Cores'
    if($null -ne $cores -and [int]$cores -gt 0){
        $lay=('{0} cores, {1} threads' -f [int]$cores,[int](& $pick 'Threads'))
        if([bool](& $pick 'Hybrid')){ $lay+=', performance and efficiency cores' }
        $cg=& $pick 'CacheGroups'; if($null -ne $cg -and [int]$cg -gt 1){ $lay+=(', cores in {0} groups' -f [int]$cg) }
        & $row 'CPU layout' $lay @('Cores','Threads','Hybrid','CacheGroups')
    }
    & $row 'Graphics card' (& $pick 'Gpu') @('Gpu')
    $ram=& $pick 'RamGB'; if($null -ne $ram -and [int]$ram -gt 0){ & $row 'Memory' ('{0} GB' -f [int]$ram) @('RamGB') }
    $lap=& $pick 'Laptop'; if($null -ne $lap){ & $row 'Laptop or desktop' $(if([bool]$lap){'Laptop'}else{'Desktop'}) @('Laptop') }
    & $row 'Windows' (& $pick 'Windows') @('Windows')
    $app=Get-YumShareFieldValue $Games 'App'; if(-not $app){ $app=Get-YumShareFieldValue $Bench 'App' }
    & $row 'YUMRAM version' $app @('App')
    if($null -ne $gm -or $null -ne $bm){ [void]$inc.Add('Machine') }
    $top=@(@(Get-YumShareFieldNames $Games)+@(Get-YumShareFieldNames $Bench)+@(Get-YumShareFieldNames $gm)+@(Get-YumShareFieldNames $bm))
    # --- your games
    $gRows=New-Object System.Collections.Generic.List[object]; $gOther=''
    $gList=@(Get-YumShareFieldValue $Games 'Games' | Where-Object { $null -ne $_ })
    if($gList.Count){
        [void]$inc.Add('Games')
        $names=@($gList | ForEach-Object { [string](Get-YumShareFieldValue $_ 'Game') })
        foreach($g in $gList){
            $n=[string](Get-YumShareFieldValue $g 'Game')
            if(@($names | Where-Object { $_ -eq $n }).Count -gt 1){ $n=('{0} ({1})' -f $n,[string](Get-YumShareFieldValue $g 'CareLevel')) }
            $min=[int](Get-YumShareFieldValue $g 'Minutes'); $ses=[int](Get-YumShareFieldValue $g 'Sessions')
            $t=if($min -ge 60){ '{0} h {1} min' -f [math]::Floor($min/60),($min%60) }else{ '{0} min' -f $min }
            if($ses -gt 1){ $t+=(' ({0} times)' -f $ses) }
            $low=Get-YumShareFieldValue $g 'LowestFreeGB'; $hot=Get-YumShareFieldValue $g 'HottestC'; $tu=Get-YumShareFieldValue $g 'TopUps'
            $gRows.Add([pscustomobject]@{Game=$n;Played=$t
                Lowest=$(if($null -ne $low){ '{0:0.0} GB' -f [double]$low }else{ '-' })
                Hottest=$(if($null -ne $hot){ '{0} °C' -f [int]$hot }else{ '-' })
                TopUps=$(if($null -ne $tu){ [string][int]$tu }else{ '-' })})
        }
        foreach($x in 'Game','Minutes','Sessions','LowestFreeGB','HottestC','TopUps'){ [void]$inc.Add($x) }
        $gOther=& $also @($gList | ForEach-Object { Get-YumShareFieldNames $_ }) 'Also sent for each game: '
    }
    # --- "Measure games"
    $bRows=New-Object System.Collections.Generic.List[object]; $bOther=''
    $bList=@(Get-YumShareFieldValue $Bench 'Results' | Where-Object { $null -ne $_ })
    if($bList.Count){
        [void]$inc.Add('Results')
        $fps={ param($o,$lvl) $v=Get-YumShareFieldValue $o $lvl; if($null -eq $v){ '-' }else{ '{0:0}' -f [double]$v } }
        foreach($b in $bList){
            $n=[string](Get-YumShareFieldValue $b 'Game'); if(-not $n){ $n=[string](Get-YumShareFieldValue $b 'GameClass') }
            $l1=Get-YumShareFieldValue $b 'Low1'
            $bRows.Add([pscustomobject]@{Game=$n;Load=[string](Get-YumShareFieldValue $b 'Load');Off=(& $fps $l1 'Off');Gentle=(& $fps $l1 'Gentle');Balanced=(& $fps $l1 'Balanced');Strong=(& $fps $l1 'Strong')})
        }
        foreach($x in 'Game','Load','Low1'){ [void]$inc.Add($x) }
        $bOther=& $also @($bList | ForEach-Object { Get-YumShareFieldNames $_ }) 'Also sent for each test: '
    }
    $pcOther=& $also $top 'Also sent: '
    return [pscustomobject]@{Pc=$pc.ToArray();PcOther=$pcOther;Games=$gRows.ToArray();GamesOther=$gOther;Bench=$bRows.ToArray();BenchOther=$bOther
        NoGames=('Nothing played yet. '+(Get-YumShareWords).Games)
        NoBench=('Nothing measured yet. '+(Get-YumShareWords).Bench+' ("Measure games" is in Settings › CPU and gaming.)')
        Never=$script:YumShareNeverText;Included=@($inc)}
}

function Add-YumShareReadableView {
    # Draws Get-YumShareReadable into the dialog's panel with the theme's own styles and colours (screen-reader names on
    # each part). The exact text stays below it, collapsed.
    param([Parameter(Mandatory)]$Window,[Parameter(Mandatory)]$Panel,[Parameter(Mandatory)]$View)
    $text={ param([string]$s,[string]$style,[string]$margin='0,0,0,0',[switch]$Bold)
        $t=New-Object System.Windows.Controls.TextBlock; $t.Text=$s; $t.TextWrapping='Wrap'; $t.Margin=$margin
        if($style){ $st=$Window.TryFindResource($style); if($null -ne $st){ $t.Style=$st } }else{ $t.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty,'Text') }
        if($Bold){ $t.FontWeight='SemiBold' }
        return $t }
    $table={ param([string]$name,[string[]]$heads,[object[]]$rows,[string[]]$props)
        $g=New-Object System.Windows.Controls.Grid; $g.Margin='0,4,0,0'
        [System.Windows.Automation.AutomationProperties]::SetName($g,$name)
        for($c=0;$c -lt $heads.Count;$c++){ $cd=New-Object System.Windows.Controls.ColumnDefinition; $cd.Width=$(if($c -eq 0){ New-Object System.Windows.GridLength 1,'Star' }else{ [System.Windows.GridLength]::Auto }); $g.ColumnDefinitions.Add($cd) }
        for($r=0;$r -le $rows.Count;$r++){ $g.RowDefinitions.Add((New-Object System.Windows.Controls.RowDefinition)) }
        for($c=0;$c -lt $heads.Count;$c++){ $h=& $text $heads[$c] 'Caption' $(if($c -eq 0){'0,0,12,4'}else{'12,0,0,4'}); if($c -gt 0){ $h.TextAlignment='Right' }; [System.Windows.Controls.Grid]::SetColumn($h,$c); [void]$g.Children.Add($h) }
        for($r=0;$r -lt $rows.Count;$r++){ for($c=0;$c -lt $props.Count;$c++){
            $v=& $text ([string]$rows[$r].($props[$c])) '' $(if($c -eq 0){'0,2,12,2'}else{'12,2,0,2'})
            if($c -gt 0){ $v.TextAlignment='Right' }
            [System.Windows.Automation.AutomationProperties]::SetName($v,('{0}: {1}' -f $heads[$c],[string]$rows[$r].($props[$c])))
            [System.Windows.Controls.Grid]::SetRow($v,$r+1); [System.Windows.Controls.Grid]::SetColumn($v,$c); [void]$g.Children.Add($v) } }
        return $g }
    $Panel.Children.Clear()
    [void]$Panel.Children.Add((& $text 'YOUR PC' 'StatLabel' '0,0,0,4'))
    $pg=& $table 'Your PC' @('','') @($View.Pc) @('Label','Value')
    foreach($el in @($pg.Children)){ if([System.Windows.Controls.Grid]::GetRow($el) -eq 0){ $el.Visibility='Collapsed' }elseif([System.Windows.Controls.Grid]::GetColumn($el) -eq 0){ $el.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty,'TextMuted') }else{ $el.TextAlignment='Left' } }
    $pg.ColumnDefinitions[0].Width=[System.Windows.GridLength]::Auto; $pg.ColumnDefinitions[1].Width=New-Object System.Windows.GridLength 1,'Star'
    [void]$Panel.Children.Add($pg)
    if(@($View.Pc).Count -eq 0){ [void]$Panel.Children.Add((& $text 'With each result: your CPU, graphics card, memory, laptop or desktop, Windows build and YUMRAM version.' 'Caption' '0,0,0,0')) }
    if($View.PcOther){ [void]$Panel.Children.Add((& $text $View.PcOther 'Caption' '0,4,0,0')) }
    [void]$Panel.Children.Add((& $text 'YOUR GAMES' 'StatLabel' '0,16,0,0'))
    if(@($View.Games).Count){
        [void]$Panel.Children.Add((& $table 'Your games' @('Game','Played','Lowest free memory','Hottest','Top-ups') @($View.Games) @('Game','Played','Lowest','Hottest','TopUps')))
        if($View.GamesOther){ [void]$Panel.Children.Add((& $text $View.GamesOther 'Caption' '0,4,0,0')) }
    }else{ [void]$Panel.Children.Add((& $text $View.NoGames 'Caption' '0,4,0,0')) }
    [void]$Panel.Children.Add((& $text 'AFTER "MEASURE GAMES" - FRAME RATES (1% LOW) BY CPU CARE LEVEL' 'StatLabel' '0,16,0,0'))
    if(@($View.Bench).Count){
        [void]$Panel.Children.Add((& $table 'Measure games results' @('Test','Background load','Off','Gentle','Balanced','Strong') @($View.Bench) @('Game','Load','Off','Gentle','Balanced','Strong')))
        if($View.BenchOther){ [void]$Panel.Children.Add((& $text $View.BenchOther 'Caption' '0,4,0,0')) }
    }else{ [void]$Panel.Children.Add((& $text $View.NoBench 'Caption' '0,4,0,0')) }
    [void]$Panel.Children.Add((& $text $View.Never 'Caption' '0,16,0,0' -Bold))
}

function Get-YumCommunityShareDialogText {
    # The question window's words (Show-YumCommunityShareDialog): always both kinds - the games (-Games, or "Nothing played
    # yet") and the "Measure games" results (-Bench, or "Nothing measured yet").
    param([string]$Reason='',$Games=$null,$Bench=$null,[switch]$ViewOnly,[switch]$ReAsk,[switch]$FirstSend)
    $nl=[Environment]::NewLine
    $gt=if($null -ne $Games){ ConvertTo-YumCommunityText -Payload $Games }else{ 'Nothing played yet. After each game you play, its numbers (as listed above) are what is shared.' }
    $bt=if($null -ne $Bench){ ConvertTo-YumCommunityText -Payload $Bench }else{ 'Nothing measured yet. After each "Measure games" (Settings › CPU and gaming), its results (as listed above) are what is shared.' }
    $text=('--- Games you play ---'+$nl+$gt+$nl+$nl+'--- After "Measure games" ---'+$nl+$bt)
    $cfg=Get-YumCommunityConfig
    $live=($cfg.Endpoint -match '^https://')
    $how=if($live){ 'When sharing is on, YUMRAM sends new results by itself after each game you play and after each "Measure games" privately to the YUMRAM results server over HTTPS. Only combined numbers from 3 or more PCs are ever published. Nothing already sent can be linked to you (no ID). The results server deletes what you sent about 2 years after it arrives. Turn it off any time in Settings › Privacy and data - nothing more is sent, and what was not sent yet is dropped.' }else{ 'Nothing is sent until the YUMRAM results server is live.' }
    $title=if($ViewOnly){'What is shared when sharing is on'}elseif($FirstSend){'Before your first game results are shared'}elseif($ReAsk){'Game sharing now includes a few more numbers'}else{'Share your game results automatically to help everyone?'}
    $lead=$(if($Reason){$Reason+' '}else{''})
    # 5.28.9 (owner): the readable view below names every field, so the top keeps only why; the exact text stays too.
    $intro=$lead+(Get-YumShareWords).Purpose+' Everything that is shared is shown below - nothing else.'
    if($ReAsk){ $intro=('From now on your game results also include these numbers (example from this PC):'+$nl+((@(Get-YumShareNewNumbers -Games $Games) | ForEach-Object { '- '+$_ }) -join $nl)+$nl+'Everything that is shared is shown below - nothing else.') }
    if($FirstSend){ $intro='You said yes to sharing your game results. No game has been sent from this PC so far. YUMRAM now notices your games with Automatic care off too, so your results go out after each game. Everything that is sent is shown below, nothing else.' }
    $view=Get-YumShareReadable -Games $Games -Bench $Bench
    $vt=@(@($view.Pc | ForEach-Object { '{0}: {1}' -f $_.Label,$_.Value })+$view.PcOther+@($view.Games | ForEach-Object { $_.Game })+$(if(@($view.Games).Count){$view.GamesOther}else{$view.NoGames})+@($view.Bench | ForEach-Object { $_.Game })+$(if(@($view.Bench).Count){$view.BenchOther}else{$view.NoBench})+$view.Never) -join [Environment]::NewLine
    # 5.29.1 (owner via CEO): the notice says plainly what closing it does; the first question promises how the list grows.
    if($FirstSend){ $how=$how+' If you close this window, sharing stays on, because you said yes to it. To stop, press "Stop sharing" here, or turn off "Share my game results" in Settings > Privacy and data, any time.' }
    elseif($ReAsk){ $how=$how+' Closing this window keeps sharing on, including these new numbers. To stop sharing, press "Turn off sharing" here, or untick "Share my game results" in Settings > Privacy and data, any time.' }
    elseif(-not $ViewOnly){ $how=$how+' The list of numbers may grow: YUMRAM always shows you what is new before it is added, and you can turn sharing off any time in Settings > Privacy and data.' }
    return [pscustomobject]@{Head=$title;Intro=$intro;View=$view;ViewText=$vt;Data=$text;How=$how;Yes=$(if($ReAsk -or $FirstSend){'OK'}else{'Yes, share automatically'});No=$(if($FirstSend){'Stop sharing'}elseif($ReAsk){'Turn off sharing'}else{'No thanks'});Buttons=$(if($ViewOnly){@('Close')}else{@('No','Yes')})}
}

function Get-YumSharePayloads {
    # What a yes sends right now: the games not sent yet (never those played before sharing was last turned off) and
    # the "Measure games" results; $null for a kind with nothing. -All: every game kept on this PC ("See what is shared").
    param([switch]$All)
    $g=$null; try{ $since=$(if($All){''}else{ Get-YumGamesShareSince }); $g=New-YumGameSessionsPayload -Sessions @(Get-YumGameSessionsForSharing -Since $since) }catch{}
    $b=$null; try{ $b=New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge) }catch{}
    return [pscustomobject]@{Games=$g;Bench=$b}
}

function Invoke-YumShareResultsSwitchOn {
    # Settings › "Share my game results" ticked: always the one question first, with exactly what Yes sends (both kinds,
    # or "Nothing played / measured yet"). Yes turns it on; No thanks or closing the window leaves it off.
    $p=Get-YumSharePayloads
    return [bool](Show-YumCommunityShareDialog -Games $p.Games -Bench $p.Bench -Reason 'This is what is shared.')
}

function Show-YumCommunityShareDialog {
    # Ask mode (default): the one-time question with the exact text. "Yes, share automatically" turns sharing on and sends
    # what is there now; "No thanks" keeps it off and the question never comes back. Returns $true for yes.
    # -ViewOnly (Settings > "See what is shared..."): the same text, read-only, with only Close - nothing can be sent here.
    # -Games / -Bench: what to show; ViewOnly without them shows every game kept on this PC and the "Measure games" results.
    # -ReAsk (5.28.9, CEO I4): sharing is on, but the list of what is sent grew. 5.29.1 (owner via CEO, "either optin or
    # no"): a notice, not a question - "OK" / "Turn off sharing"; closing it is OK. It marks itself shown once it is drawn
    # (ContentRendered -> Set-YumShareNoticeShown); a window that fails marks nothing. Returns $true unless "Turn off sharing" was pressed.
    # -FirstSend (Q-019): sharing is on, but no game was ever sent from this PC - a notice before the first one, "OK" / "Stop
    # sharing"; closing it is OK. No game is sent while it is open. Returns $true when sharing goes on.
    param([string]$Reason='',$Games=$null,$Bench=$null,[switch]$ViewOnly,[switch]$ReAsk,[switch]$FirstSend)
    try{
        if($ViewOnly -and $null -eq $Games -and $null -eq $Bench){ $p=Get-YumSharePayloads -All; $Games=$p.Games; $Bench=$p.Bench }
        $words=Get-YumCommunityShareDialogText -Reason $Reason -Games $Games -Bench $Bench -ViewOnly:$ViewOnly -ReAsk:$ReAsk -FirstSend:$FirstSend
        $xaml=@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="YUMRAM - Help make games run better" UseLayoutRounding="True" Width="680" Height="640" MinWidth="520" MinHeight="420" WindowStartupLocation="CenterOwner" ResizeMode="CanResize"
        Background="{StaticResource Bg}" Foreground="{StaticResource Text}" FontFamily="{StaticResource UiFont}" FontSize="14">
  <Grid Margin="20,16,20,14">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <StackPanel>
      <TextBlock x:Name="Head" FontSize="19" FontWeight="SemiBold" Foreground="{StaticResource Brand}" TextWrapping="Wrap"/>
      <TextBlock x:Name="Intro" Style="{StaticResource Caption}" TextWrapping="Wrap" Margin="0,6,0,10"/>
      <DockPanel Margin="0,0,0,4">
        <TextBlock DockPanel.Dock="Right" Style="{StaticResource Caption}"><Hyperlink x:Name="KeptLink" Foreground="{StaticResource Brand}" AutomationProperties.Name="What the server keeps, field by field (opens GitHub)">What the server keeps</Hyperlink></TextBlock>
        <TextBlock Text="WHAT IS SHARED" Style="{StaticResource StatLabel}"/>
      </DockPanel>
    </StackPanel>
    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" AutomationProperties.Name="What is shared">
      <StackPanel Margin="0,4,10,0">
        <Border Background="{StaticResource Surface2}" CornerRadius="6" Padding="14,12">
          <StackPanel x:Name="Readable" AutomationProperties.Name="What is shared, in plain words"/>
        </Border>
        <Expander x:Name="ExactBox" Header="Show the exact text that is sent" IsExpanded="False" Margin="0,12,0,0" Foreground="{StaticResource Text}" AutomationProperties.Name="Show the exact text that is sent">
          <StackPanel Margin="0,6,0,0">
            <TextBox x:Name="Data" AutomationProperties.Name="Exactly what is sent" IsReadOnly="True" FontFamily="Consolas" FontSize="12" TextWrapping="NoWrap" MaxHeight="320" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" Background="{StaticResource Surface2}" Foreground="{StaticResource Text}" BorderThickness="0" Padding="8"/>
            <Button x:Name="CopyExact" Content="Copy" HorizontalAlignment="Left" MinWidth="90" Margin="0,6,0,0" AutomationProperties.Name="Copy the exact text"/>
          </StackPanel>
        </Expander>
      </StackPanel>
    </ScrollViewer>
    <StackPanel Grid.Row="2" Margin="0,12,0,0">
      <TextBlock x:Name="How" Style="{StaticResource Caption}" TextWrapping="Wrap" Margin="0,0,0,10"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="No" Content="No thanks" MinWidth="110"/>
        <Button x:Name="Yes" Content="Yes, share automatically" Style="{StaticResource PrimaryButton}" MinWidth="190" Margin="8,0,0,0"/>
        <Button x:Name="Close" Content="Close" MinWidth="110" Margin="8,0,0,0"/>
      </StackPanel>
    </StackPanel>
  </Grid>
</Window>
"@
        $w=[Windows.Markup.XamlReader]::Parse($xaml)
        $w.FindName('Head').Text=$words.Head
        $w.FindName('Intro').Text=$words.Intro
        $w.FindName('Data').Text=$words.Data
        try{ Add-YumShareReadableView -Window $w -Panel $w.FindName('Readable') -View $words.View }catch{ try{ Write-YumLogException -Context 'Share dialog: readable view' -Exception $_.Exception }catch{}; $w.FindName('ExactBox').IsExpanded=$true }
        $w.FindName('CopyExact').Tag=$w.FindName('Data')
        $w.FindName('CopyExact').Add_Click({param($s,$e) try{ [System.Windows.Clipboard]::SetText([string]$s.Tag.Text); $s.Content='Copied' }catch{} })
        $w.FindName('How').Text=$words.How
        $w.FindName('Yes').Content=$words.Yes; $w.FindName('No').Content=$words.No
        foreach($n in 'Yes','No'){ $w.FindName($n).Visibility=$(if($ViewOnly){'Collapsed'}else{'Visible'}) }
        $w.FindName('Close').Visibility=$(if($ViewOnly){'Visible'}else{'Collapsed'})
        $state=@{Yes=$false;Off=$false;Window=$w}
        foreach($n in 'Yes','No','Close'){ $w.FindName($n).Tag=$state }
        $w.FindName('Yes').Add_Click({param($s,$e) $s.Tag.Yes=$true; $s.Tag.Window.Close()})
        $w.FindName('No').Add_Click({param($s,$e) $s.Tag.Off=$true; $s.Tag.Window.Close()})
        $w.FindName('Close').Add_Click({param($s,$e) $s.Tag.Window.Close()})
        # 5.28.8 (owner: "put it on github to show users exactly what is received"): every stored field in plain words.
        $w.FindName('KeptLink').Add_Click({ try{ Start-Process 'https://github.com/bmjsoftware/YumRam/blob/main/Docs/SHARED-DATA.md' }catch{} })
        # 5.28.9: Esc closes it like the other dialogs (here that is "No thanks", the same as closing the window).
        try{ Enable-YumEscapeClose -Window $w }catch{ $w.Add_KeyDown({param($s,$e) if($e.Key -eq [System.Windows.Input.Key]::Escape){ $e.Handled=$true; $s.Close() } }) }
        try{ $w.Owner=$script:Yum.Window }catch{}
        # 5.29.1 (QA): the notice about new numbers counts as shown only once it is really drawn on screen.
        if($ReAsk){ $w.Add_ContentRendered({ try{ [void](Set-YumShareNoticeShown) }catch{} }) }
        if($FirstSend){
            $state.Seen=$false; $state.Since=$null
            $tick=New-Object System.Windows.Threading.DispatcherTimer; $tick.Interval=[TimeSpan]::FromMilliseconds(250); $tick.Tag=$state
            $tick.Add_Tick({param($s,$e) try{ $d=$s.Tag.Window; if(Update-YumFirstSendNoticeSeen -State $s.Tag -OnScreen ($d.IsVisible -and $d.IsActive -and $d.WindowState -ne [System.Windows.WindowState]::Minimized -and (Test-YumShareNoticeMoment))){ $s.Stop() } }catch{ $s.Stop() } })
            $script:Yum['CommunityFirstSendOpen']=$true; $tick.Start()
            try{ [void]$w.ShowDialog() }finally{ $tick.Stop(); $script:Yum['CommunityFirstSendOpen']=$false }
            return (Complete-YumFirstSendNotice -State $state)
        }
        [void]$w.ShowDialog()
        if($ViewOnly){ return $false }
        # Closing the window without an answer counts as "No thanks": the question is never pushed again. 5.29.1: the
        # notice about new numbers only has "Turn off sharing" as a choice - OK and closing keep sharing on.
        if($ReAsk){
            if([bool]$state.Off){ Set-YumShareResultsOff; try{ Write-YumLog 'Community: sharing turned off from the notice about the new numbers - nothing more is sent.' }catch{}; return $false }
            return $true
        }
        Set-YumCommunityChoice -On ([bool]$state.Yes)
        return [bool]$state.Yes
    }catch{
        Write-YumLogException -Context 'Community share dialog failed' -Exception $_.Exception
        return $false
    }
}

function Set-YumCommunityChoice {
    # The one yes or no: remembered, never asked again. Yes turns sharing on (both kinds) and sends what the question
    # showed (within the daily limit). No thanks keeps it off; Stop sharing (it was on) also drops what was not sent.
    param([bool]$On)
    Update-YumConfigValue -Name CommunityShareAsked -Value $true
    if(-not $On){
        if([bool](Get-YumCommunityConfig).ShareResults){ Set-YumShareResultsOff }
        else{ Update-YumConfigValue -Name CommunityShareResults -Value $false }
        return
    }
    Update-YumConfigValue -Name CommunityShareResults -Value $true
    Update-YumConfigValue -Name CommunityFirstSendNotice -Value $true   # Q-019: the question just showed everything
    Update-YumConfigValue -Name CommunityGamesListVersion -Value $script:YumGamesShareListVersion
    $tried=$false; $ok=$true; $why=New-Object System.Collections.Generic.List[string]
    foreach($r in @((Send-YumCommunityGamesNow),(Send-YumCommunityBenchNow))){
        if($null -ne $r -and [bool]$r.Tried){ $tried=$true; if(-not [bool]$r.Success){ $ok=$false }; $why.Add([string]$r.Reason) }
    }
    if($tried){ try{ Show-YumToast -Kind $(if($ok){'Ok'}else{'Warn'}) -Text ($why -join ' / ') }catch{} }
}

function Set-YumShareResultsOff {
    # "Share my game results" off (Settings, No thanks, Stop sharing): nothing more is sent from now on, and what was not
    # sent yet is dropped - games played before this moment are never sent (Get-YumGamesShareSince).
    Update-YumConfigValue -Name CommunityShareResults -Value $false
    Update-YumConfigValue -Name CommunityShareAsked -Value $true
    Update-YumConfigValue -Name CommunityShareFrom -Value ((Get-Date).ToUniversalTime().ToString('o'))
}

function Send-YumCommunityBenchNow {
    # The "Measure games" results, when sharing is on. Returns Tried / Success / Reason.
    $cfg=Get-YumCommunityConfig
    if(-not $cfg.ShareResults -or $cfg.Endpoint -notmatch '^https://'){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='sharing is off or the results server is not live'} }
    if((Get-YumCommunitySendsToday) -ge $script:YumCommunityDailySends){ return [pscustomobject]@{Tried=$false;Success=$false;Reason=('already sent {0} times today - the next send takes these too' -f $script:YumCommunityDailySends)} }
    $payload=New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge)
    if($null -eq $payload){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='nothing to send'} }
    $r=Send-YumCommunityResults -Payload $payload
    if($r.Success){ Add-YumCommunitySend; Set-YumCommunityLastShared -What 'bench' }else{ try{ Write-YumLog ('Community: benchmark results not shared this time - {0}' -f $r.Reason) }catch{}; Set-YumCommunityProblem -Reason $r.Reason -NoToast }
    return [pscustomobject]@{Tried=$true;Success=[bool]$r.Success;Reason=[string]$r.Reason}
}

function Send-YumCommunityGamesNow {
    # The game sessions not sent yet, when sharing is on. 5.29.1: after each game, at least 10 minutes apart (Wait: try
    # again when they are up) and at most 20 sends a day; more waits for the next send, so nothing is lost. A failed send
    # changes nothing, so the next try sends those sessions too. Never a game played before sharing was last turned off.
    # Until the few new numbers are agreed to, only the numbers agreed to before are sent. Returns Tried / Success / Reason.
    $cfg=Get-YumCommunityConfig
    if(-not $cfg.ShareResults -or $cfg.Endpoint -notmatch '^https://'){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='sharing is off or the results server is not live'} }
    # Q-019: no game before the person has seen what is sent, and none while that notice is open.
    if((Test-YumFirstSendNoticeWaiting) -or [bool]$script:Yum['CommunityFirstSendOpen']){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='the first game waits until YUMRAM has shown once what is sent'} }
    $oldList=-not (Test-YumGamesShareListAgreed)   # 5.29.1 (owner via CEO): never stop sending - the agreed numbers only
    if((Get-YumCommunitySendsToday) -ge $script:YumCommunityDailySends){ return [pscustomobject]@{Tried=$false;Success=$false;Reason=('already sent {0} times today - the next send takes these too' -f $script:YumCommunityDailySends)} }
    # 5.29.0 (CEO, friends' sharing): a game kept on this PC (not from a game store's library, not a game YUMRAM knows) is
    # still never sent - but the log now says so, once per game, instead of nothing at all.
    try{
        if($null -eq $script:Yum['CommunityKeptLogged']){ $script:Yum['CommunityKeptLogged']=New-Object 'System.Collections.Generic.HashSet[string]' }
        foreach($k in @(Get-YumGameSessionsKeptHere -Since (Get-YumGamesShareSince))){
            if($script:Yum['CommunityKeptLogged'].Add(([string]$k.Name+'|'+[string]$k.Started))){ Write-YumLog ('Community: {0} stays on this PC - it is not from a game store''s library and not a game YUMRAM knows, so it is never shared.' -f [string]$k.Name) }
        }
    }catch{}
    $deletions=[int]$script:Yum['GameSessionsDeleted']   # Q-019: checked again right before sending
    $new=@(Get-YumGameSessionsForSharing -Since (Get-YumGamesShareSince))
    if($new.Count -eq 0){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='nothing new to send'} }
    $last=''; try{ $last=[string]$script:Yum.Config['CommunityLastGamesSendAt'] }catch{}   # games only: a "Measure games" send never holds a game back
    if($last){
        $lt=$null; try{ $lt=[datetime]::Parse($last,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() }catch{}
        if($null -ne $lt -and [datetime]::UtcNow -lt $lt.AddMinutes($script:YumCommunityMinGapMinutes) -and [datetime]::UtcNow -ge $lt.AddMinutes(-1)){
            return [pscustomobject]@{Tried=$false;Success=$false;Wait=$true;Reason=('the last send was less than {0} minutes ago - this one goes out by itself when they are up' -f $script:YumCommunityMinGapMinutes)}
        }
    }
    # 5.29.0 (QA): what fits one send (oldest first); the rest waits for the next send and is never marked as shared.
    $pick=Select-YumGameSessionsToSend -Sessions $new
    $payload=$pick.Payload
    if($null -eq $payload){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='nothing new to send'} }
    if($oldList){ $payload=ConvertTo-YumGamesOldList -Payload $payload }
    if($pick.Left -gt 0){ try{ Write-YumLog ('Community: {0} newer game sessions wait for the next send (one send carries at most {1} games and {2} bytes).' -f $pick.Left,$script:YumCommunityMaxGames,$script:YumCommunityMaxBytes) }catch{} }
    # Q-019: the saved sessions were deleted since they were read above: they are never sent.
    if([int]$script:Yum['GameSessionsDeleted'] -ne $deletions){ return [pscustomobject]@{Tried=$false;Success=$false;Reason='nothing new to send'} }
    $r=Send-YumCommunityResults -Payload $payload
    if((-not $r.Success) -and ([string]$r.Reason -match '\(429: daily limit reached\)')){
        # 5.29.1: the results server's own daily limit (5 a day before its update, 30 after): not a problem - nothing is
        # lost, these go with the first send tomorrow. Said once in the log, no notice.
        Update-YumConfigValue -Name CommunitySendDay -Value ([datetime]::UtcNow.ToString('yyyy-MM-dd')); Update-YumConfigValue -Name CommunitySendCount -Value $script:YumCommunityDailySends
        try{ Write-YumLog 'Community: the results server takes no more today - these game results go with the first send tomorrow (nothing is lost).' }catch{}
        return [pscustomobject]@{Tried=$true;Success=$false;Reason='the results server takes no more today - these go with the first send tomorrow'}
    }
    if($r.Success){ Add-YumCommunitySend; Update-YumConfigValue -Name CommunityLastGamesSendAt -Value ([datetime]::UtcNow.ToString('o')); Set-YumCommunityGamesSent -Sessions @($pick.Sessions); Set-YumCommunityLastShared -What ('games:{0}' -f @($payload.Games).Count) }else{ try{ Write-YumLog ('Community: game results not shared this time - {0}' -f $r.Reason) }catch{}; Set-YumCommunityProblem -Reason $r.Reason }
    return [pscustomobject]@{Tried=$true;Success=[bool]$r.Success;Reason=[string]$r.Reason}
}

function Get-YumSavedGameSessionsLine {
    # Settings, next to "Delete saved game sessions": how many are kept on this PC.
    $n=Get-YumSavedGameSessionCount
    if($n -lt 0){ return 'The saved game sessions could not be read. You can still delete them.' }
    if($n -eq 0){ return 'No game sessions are saved on this PC.' }
    if($n -eq 1){ return '1 game session is saved on this PC.' }
    return ('{0} game sessions are saved on this PC.' -f $n)
}

function Invoke-YumDeleteGameSessionsFlow {
    # Q-019 (CEO): "Delete saved game sessions" - asks first, saying what goes and what stays. Returns $true when deleted.
    $running=($null -ne $script:Yum.GameSession)
    $a=Show-YumConfirmOption -Title 'YUMRAM - Delete saved game sessions' -Heading 'Delete the saved game sessions on this PC?' -Message (Get-YumDeleteGameSessionsText -Running $running) -OkText 'Delete' -CancelText 'Keep them' -Warning
    if(-not [bool]$a.Ok){ return $false }
    $r=Remove-YumGameSessions
    if([bool]$r.Success){ Show-YumToast -Kind Ok -Text 'The saved game sessions are deleted.' }
    else{ Show-YumToast -Kind Warn -Text 'The saved game sessions could not be deleted. Please try again.' }
    return [bool]$r.Success
}

function Invoke-YumCommunityAfterBenchmark {
    # Called on the UI thread once "Measure games" has finished: sent by itself when sharing is on, asked once (both
    # kinds) when the user never decided, otherwise nothing.
    try{
        $cfg=Get-YumCommunityConfig
        if($cfg.Endpoint -notmatch '^https://'){ return }   # 5.28.7: nothing can be shared until the results server is live
        if($cfg.ShareResults){
            $r=Send-YumCommunityBenchNow
            if([bool]$r.Tried){ try{ Show-YumToast -Kind $(if($r.Success){'Ok'}else{'Warn'}) -Text ([string]$r.Reason) }catch{} }
            return
        }
        $asked=$false;try{$asked=[bool]$script:Yum.Config['CommunityShareAsked']}catch{}
        if($asked){ return }
        $p=Get-YumSharePayloads
        if($null -ne $p.Bench){ [void](Show-YumCommunityShareDialog -Reason 'Game measurement finished.' -Games $p.Games -Bench $p.Bench) }
    }catch{ try{Write-YumLogException -Context 'Community after-benchmark step failed' -Exception $_.Exception}catch{} }
}

function Set-YumCommunityGamesSent {
    # Remembers which game sessions were shared (the newest start time sent), so the same ones are not sent again - unless
    # the server's confirmation was lost on the way (then they can arrive more than once; Docs/COMMUNITY.md says so).
    param([object[]]$Sessions=@(Get-YumGameSessionsForSharing))
    try{
        $last=$null; $lastAt=[datetime]::MinValue
        foreach($s in @($Sessions)){ try{ $t=[datetime]::Parse([string]$s.Started,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime(); if($t -gt $lastAt){ $lastAt=$t; $last=[string]$s.Started } }catch{} }
        if($last){ Update-YumConfigValue -Name CommunityGamesSentThrough -Value $last }
    }catch{}
}

function Request-YumWaitingGamesAtStart {
    # 5.29.3 (Q-014): when YUMRAM starts, games that are saved but not sent yet (YUMRAM was closed during or right after the
    # game, the day's sends were used up, a send failed) go out by themselves two minutes later. Before, they waited for the
    # next game. Only for someone who said yes to sharing; it never asks. Returns $true when something is waiting.
    try{
        $cfg=Get-YumCommunityConfig; if(-not [bool]$cfg.ShareResults -or $cfg.Endpoint -notmatch '^https://'){ return $false }
        if(@(Get-YumGameSessionsForSharing -Since (Get-YumGamesShareSince)).Count -eq 0){ return $false }
        $script:Yum['CommunityGamesNextTry']=[datetime]::UtcNow.AddMinutes(2); $script:Yum['CommunityGamesPending']=$true
        return $true
    }catch{ return $false }
}

function Invoke-YumCommunityAfterGame {
    # Called on the UI thread shortly after a game session was saved. Sharing on: sends the new sessions quietly (only to
    # the YUMRAM results server, after each game: 10 minutes apart, at most 20 a day). Never decided: asks once (both kinds), after 3 or more games,
    # when the window is on screen and no game runs. Turned off: nothing. Returns $true when it is done with this request
    # ($false: try again later, e.g. the window is hidden).
    try{
        $cfg=Get-YumCommunityConfig; $c=$script:Yum.Config
        if(Test-YumFirstSendNoticeWaiting){
            # Q-019 (CEO): an earlier yes, but no game was ever sent: the notice first, at a calm moment, then the games.
            if(@(Get-YumGameSessionsForSharing -Since (Get-YumGamesShareSince)).Count -eq 0){ return $true }
            if(-not (Test-YumShareNoticeMoment)){ return $false }
            $p=Get-YumSharePayloads
            if(-not (Show-YumCommunityShareDialog -FirstSend -Games $p.Games -Bench $p.Bench)){ return $true }
            $r=Send-YumCommunityGamesNow
            return (-not [bool]($null -ne $r -and $r.PSObject.Properties['Wait'] -and $r.Wait))
        }
        if($cfg.ShareResults -and -not (Test-YumGamesShareListAgreed)){
            # 5.29.1 (owner via CEO, "either optin or no"): sharing was turned on for the older, shorter list. The results
            # go out first - after each game, with that list - and the notice about the few new numbers shows when the
            # window is on screen and no game runs; it marks itself shown once drawn, and from then on the new numbers go too.
            # Nothing waits on it and nothing is dropped.
            if($cfg.Endpoint -notmatch '^https://'){ return $true }
            $r=Send-YumCommunityGamesNow
            $wait=[bool]($null -ne $r -and $r.PSObject.Properties['Wait'] -and $r.Wait)
            if(-not (Test-YumShareNoticeMoment)){ return $false }   # tray-only, minimized or in a game: not now, try later
            $p=Get-YumSharePayloads
            $games=$p.Games; if($null -eq $games){ $games=(Get-YumSharePayloads -All).Games }   # just sent: show the kind of result instead
            [void](Show-YumCommunityShareDialog -ReAsk -Games $games -Bench $p.Bench)
            return (-not $wait)
        }
        if($cfg.ShareResults){
            # 5.29.1: a send held back by the 10-minute gap returns $false, so it is tried again (every minute) and goes
            # out by itself when the 10 minutes are up.
            $r=Send-YumCommunityGamesNow
            return (-not [bool]($null -ne $r -and $r.PSObject.Properties['Wait'] -and $r.Wait))
        }
        if(Test-YumShareOffByUpdate){
            # 5.29.0 (CEO, case b): turned off by the 5.28.9 update - asked when the window is next on screen (no game
            # running), not only after 3 new games; the question shows exactly what is shared, both kinds.
            $w=$script:Yum.Window
            if($null -eq $w -or -not $w.IsVisible -or $w.WindowState -eq [System.Windows.WindowState]::Minimized){
                if(-not [bool]$script:Yum['CommunityReAskLogged']){ $script:Yum['CommunityReAskLogged']=$true; try{ Write-YumLog 'Community: game results not shared - the 5.28.9 update turned sharing off until you answer (it asks when its window is open).' }catch{} }
                return $false
            }
            if(Test-YumGamePlaying){ return $false }
            $p=Get-YumSharePayloads
            [void](Show-YumCommunityShareDialog -Reason $script:YumShareOffByUpdateReason -Games $p.Games -Bench $p.Bench)
            return $true
        }
        $asked=$false; try{ $asked=[bool]$c['CommunityShareAsked'] }catch{}
        if($asked){ return $true }
        if($cfg.Endpoint -notmatch '^https://'){ return $true }   # 5.28.7: no point asking before the results server is live
        if(@(Get-YumGameSessionsForSharing -Since (Get-YumGamesShareSince)).Count -eq 0){ return $true }
        if(@(Get-YumGameSessionsForSharing).Count -lt 3){ return $true }
        $w=$script:Yum.Window
        if($null -eq $w -or -not $w.IsVisible -or $w.WindowState -eq [System.Windows.WindowState]::Minimized){ return $false }
        if(Test-YumGamePlaying){ return $false }
        $p=Get-YumSharePayloads
        [void](Show-YumCommunityShareDialog -Reason 'You have played a few games with YUMRAM.' -Games $p.Games -Bench $p.Bench)
        return $true
    }catch{ try{Write-YumLogException -Context 'Community after-game step failed' -Exception $_.Exception}catch{}; return $true }
}
