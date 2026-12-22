#requires -Version 5.1
# 5.29.1 (owner via CEO): "just have it automatically send after closure of each game" and "never stop sending".
#  1  people who already share keep sending after every game, with the numbers they agreed to (YUMRAM 5.28.8); the few
#     new numbers 5.28.9 added go out only after they say yes
#  2  the question about them is only offered: "Not now" and its X change nothing (sharing stays on, nothing is
#     dropped) and it comes back by itself in a week; unticking "Share my game results" still stops sharing
#  3  after each game, all day: at least 10 minutes apart (a game ending sooner goes out by itself when they are up),
#     at most 20 sends a day, the rest with the next send; the results server's own "daily limit" is not a problem
# Stand-ins only: nothing is sent, no file outside a temp folder.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; $script:Yum.Config['CommunityEndpoint']=''
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-everygame-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$savedDir=$script:Yum.ConfigDirectory
try{
    $script:Yum.ConfigDirectory=$tmp
    $script:Logged=New-Object System.Collections.Generic.List[string]
    function Write-YumLog { param([string]$Message) $script:Logged.Add($Message) }
    function Update-YumConfigValue { param($Name,$Value) $script:Yum.Config[$Name]=$Value }
    $script:Toasts=New-Object System.Collections.Generic.List[string]
    function Show-YumToast { param($Kind,$Text) $script:Toasts.Add([string]$Text) }
    $machine=[pscustomobject]@{Cpu='AMD Ryzen 7 5800H';CpuKey='amd ryzen 7 5800h';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='Windows 11 build 26300'}
    function Get-YumCommunityMachine { $machine }
    function Get-YumCommunityGpuName { 'X' }
    function Get-YumCommunityRamGB { 16 }
    $ses={ param($name,[datetime]$at) $o=[ordered]@{Name=$name;Local=$false;Started=$at.ToUniversalTime().ToString('o');Minutes=30;StartAvailableGB=8.2;MinAvailableGB=3.1;TopUps=1;FreedGB=0.4;CpuAvg=30;CpuMax=70;GpuMax=90;MaxTempC=80;Priority='Raised';OnBattery=$false;GpuState='Good';CareLevel='Balanced';PowerMode='Balanced';VramPeakPct=81;CommitPeakPct=57}; [pscustomobject]$o }
    $script:List=New-Object System.Collections.Generic.List[object]
    $play={ param($name) $script:List.Add((& $ses $name ([datetime]::UtcNow.AddSeconds(-1*(100-$script:List.Count))))); ConvertTo-Json -InputObject $script:List.ToArray() -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8 }
    $script:Sent=New-Object System.Collections.Generic.List[object]; $script:Answer=[pscustomobject]@{Success=$true;Reason='ok'}
    function Send-YumCommunityResults { param($Payload,$Poster) $script:Sent.Add(((ConvertTo-YumCommunityText -Payload $Payload) | ConvertFrom-Json)); return $script:Answer }
    $script:Asked=0
    # the real notice marks itself shown from its ContentRendered (on screen); this stand-in does the same, unless it "fails"
    $script:DialogFails=$false
    function Show-YumCommunityShareDialog { param($Reason,$Games,$Bench,[switch]$ViewOnly,[switch]$ReAsk) if($ReAsk){ $script:Asked++; if(-not $script:DialogFails){ [void](Set-YumShareNoticeShown) } }; return $false }
    $c=$script:Yum.Config
    $reset={ foreach($k in @($c.Keys | Where-Object { $_ -like 'Community*' })){ $c.Remove($k) }; $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityShareResults']=$true; $c['CommunityShareAsked']=$true; $c['CommunityFirstSendNotice']=$true; foreach($k in 'CommunityReAskQueued','CommunityReAskOffered','CommunityGamesPending'){ $script:Yum[$k]=$null }; $script:Sent.Clear(); $script:Logged.Clear(); $script:Toasts.Clear(); $script:Asked=0 }
    $fields={ param($p) @(@($p.Games)[0].PSObject.Properties.Name) }

    # ---- 1: the agreed numbers keep going out; the new ones only after a yes
    $one=[ordered]@{Schema=1;Kind='yumram-game-sessions';App='5.29.1';Day='2026-12-15';Machine=[ordered]@{Cpu='C';CpuKey='c';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='W';Gpu='G';RamGB=16};Games=@([ordered]@{Game='A';CareLevel='Balanced';Sessions=1;Minutes=30;CpuAvg=30;CpuMax=70;GpuMax=90;LowestFreeGB=3.1;TopUps=1;HottestC=80;OnBattery=$false;FreedGB=0.4;StartFreeGB=8;GpuCheck='Good';Priority=$true;PowerMode='Balanced';VramPeakPct=80;CommitPeakPct=55})}
    $o=ConvertTo-YumGamesOldList -Payload $one
    Assert-That ((@(Get-YumFieldNames $o.Games[0]) -join ',') -eq ($script:YumGamesOldListGameFields -join ',')) ('Old list: exactly the 5.28.8 game fields, in order: {0}' -f (@(Get-YumFieldNames $o.Games[0]) -join ','))
    Assert-That ((@(Get-YumFieldNames $o.Machine) -join ',') -eq ($script:YumGamesOldListMachineFields -join ',') -and $o.Kind -eq 'yumram-game-sessions' -and $o.Schema -eq 1) 'Old list: the 5.28.8 machine fields; the frame (Schema, Kind, App, Day) unchanged.'
    Assert-That ($null -eq (ConvertTo-YumGamesOldList -Payload $null) -and (@(Get-YumFieldNames $one.Games[0]) -contains 'PowerMode')) 'Old list: nothing stays nothing; the original is not changed.'
    $extra=[ordered]@{}; foreach($k in $one.Keys){ $extra[$k]=$one[$k] }; $extra['NewTop']='x'
    Assert-That ((@(Get-YumFieldNames (ConvertTo-YumGamesOldList -Payload $extra)) -join ',') -eq ($script:YumGamesOldListTopFields -join ',')) 'Old list: a new top-level field is left out too (exactly the 5.28.8 frame).'
    Assert-That ((Test-YumGameSessionsPayload -Payload ((ConvertTo-YumCommunityText -Payload $o) | ConvertFrom-Json) -PersonalWords @()) -eq '') 'The shorter result passes the app''s own check (the server takes it as 5.28.8 results).'
    & $reset; $c['CommunityGamesListVersion']=$null
    & $play 'Game One'
    $r=Send-YumCommunityGamesNow
    $f=& $fields $script:Sent[0]
    Assert-That ($r.Tried -and $r.Success -and $script:Sent.Count -eq 1 -and @($f | Where-Object { $_ -notin $script:YumGamesOldListGameFields }).Count -eq 0) ('Before the notice: sent, with only the list already seen: {0}' -f ($f -join ','))
    # not "shown" while hidden, minimized or in a game: the previous list keeps going, nothing waits
    foreach($state in @(@{W=$null;G=$null;N='tray only'},@{W=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Minimized};G=$null;N='minimized'},@{W=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal};G=[pscustomobject]@{Name='Running'};N='in a game'})){
        $script:Yum.Window=$state.W; $script:Yum.GameSession=$state.G; $c['CommunityLastGamesSendAt']=$null; $n=$script:Sent.Count; & $play ('Game '+$state.N)
        Assert-That (-not (Invoke-YumCommunityAfterGame) -and $script:Sent.Count -eq ($n+1) -and $script:Asked -eq 0 -and -not (Test-YumGamesShareListAgreed)) ('{0}: sent with the previous list, notice not counted as shown' -f $state.N)
        $f=& $fields $script:Sent[$script:Sent.Count-1]; Assert-That (-not ($f -contains 'PowerMode')) ('{0}: no new number yet' -f $state.N)
    }
    Assert-That (@($script:Logged | Where-Object { $_ -match '^Sharing notice shown' }).Count -eq 0) 'Not shown: nothing logged as shown.'
    $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}; $script:Yum.GameSession=$null
    # QA: a notice window that fails (never on screen) changes nothing - the previous list keeps going out
    $script:DialogFails=$true; $c['CommunityLastGamesSendAt']=$null; & $play 'Game Two-a'
    [void](Invoke-YumCommunityAfterGame)
    Assert-That ($script:Asked -eq 1 -and -not (Test-YumGamesShareListAgreed)) 'The notice window failed: not counted as shown.'
    $c['CommunityLastGamesSendAt']=$null; & $play 'Game Two-b'; $script:Yum.Window=$null; [void](Invoke-YumCommunityAfterGame)
    $f=& $fields $script:Sent[$script:Sent.Count-1]; Assert-That (-not ($f -contains 'PowerMode')) 'After a failed notice: still the previous list.'
    $script:DialogFails=$false; $script:Asked=0; $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}
    $c['CommunityLastGamesSendAt']=$null; & $play 'Game Two'
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Asked -eq 1 -and (Test-YumGamesShareListAgreed)) 'Window on screen, no game: the notice shows once and counts as shown (when it is drawn).'
    Assert-That (@($script:Logged | Where-Object { $_ -eq ('Sharing notice shown (list {0})' -f $script:YumGamesShareListVersion) }).Count -eq 1) 'The log says "Sharing notice shown (list N)".'
    $c['CommunityLastGamesSendAt']=$null; & $play 'Game Three'
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Asked -eq 1) 'Shown once only - no question again.'
    $f=& $fields $script:Sent[$script:Sent.Count-1]
    Assert-That (($f -contains 'PowerMode') -and ($f -contains 'FreedGB') -and ($f -contains 'VramPeakPct')) 'After it was shown (OK or X): the new numbers go too.'
    Assert-That (@(Get-YumShareNewNumbers).Count -eq 7 -and @(Get-YumShareNewNumbers)[0] -match ' - for example ') 'The notice names each new number with an example.'

    # "shown" counts only on screen, not minimized, no game (QA G2b/G3)
    $c['CommunityGamesListVersion']=$null
    $script:Yum.Window=$null; Assert-That (-not (Set-YumShareNoticeShown) -and -not (Test-YumGamesShareListAgreed)) 'Shown? hidden (tray): no.'
    $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Minimized}; Assert-That (-not (Set-YumShareNoticeShown) -and -not (Test-YumGamesShareListAgreed)) 'Shown? minimized: no.'
    $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}; $script:Yum.GameSession=[pscustomobject]@{Name='x'}; Assert-That (-not (Set-YumShareNoticeShown) -and -not (Test-YumGamesShareListAgreed)) 'Shown? a game runs: no.'
    $script:Yum.GameSession=$null; Assert-That ((Test-YumShareNoticeMoment) -and -not (Test-YumGamesShareListAgreed)) 'A calm moment is only a moment - nothing is marked by checking it.'
    $script:Yum.GameSession=$null; Assert-That ((Set-YumShareNoticeShown) -and (Test-YumGamesShareListAgreed)) 'Shown? on screen, no game: yes - the new numbers go from now on.'
    # ---- 2: the notice's words and its one choice; the first question's promises; nobody off is switched on
    $w=Get-YumCommunityShareDialogText -ReAsk -Games $one
    Assert-That ($w.Yes -eq 'OK' -and $w.No -eq 'Turn off sharing' -and $w.Head -eq 'Game sharing now includes a few more numbers') ('Notice: "OK" and "Turn off sharing": {0} / {1}' -f $w.Yes,$w.No)
    Assert-That ($w.How.Contains('Closing this window keeps sharing on, including these new numbers.') -and $w.How.Contains('press "Turn off sharing"')) 'Notice: closing keeps sharing on with the new numbers; how to stop.'
    foreach($k in $script:YumGamesListNewFields){ $word=([string]$script:YumShareFieldWords[$k]).ToLower(); Assert-That ($w.Intro.ToLower().Contains($word)) ('Notice names {0}' -f $k) }
    Assert-That ($w.Intro.Contains('0.4 GB') -and $w.Intro.Contains('Balanced') -and $w.Intro.Contains('80 %')) 'Notice: examples from this PC''s own result.'
    Assert-That ((@(Get-YumShareNewNumbers) -join ' ').Contains('1.4 GB')) 'Notice without a result yet: plain default examples.'
    $q=Get-YumCommunityShareDialogText -Reason 'x'
    Assert-That ($q.How.Contains('The list of numbers may grow: YUMRAM always shows you what is new before it is added, and you can turn sharing off any time in Settings > Privacy and data.') -and $q.Yes -eq 'Yes, share automatically') 'The first question promises: may grow, shown first, off any time.'
    Assert-That (-not (Get-YumCommunityShareDialogText -ViewOnly).How.Contains('may grow')) '"See what is shared" (view only) has no question words.'
    $dlg=[IO.File]::ReadAllText((Join-Path $repo 'UI\CommunityDialog.ps1'))
    Assert-That ($dlg.Contains('if([bool]$state.Off){ Set-YumShareResultsOff;') -and $dlg.Contains('$w.FindName(''No'').Add_Click({param($s,$e) $s.Tag.Off=$true;')) '"Turn off sharing" in the notice turns sharing off; OK and X do not.'
    Assert-That ($dlg.Contains('if($ReAsk){ $w.Add_ContentRendered({ try{ [void](Set-YumShareNoticeShown) }catch{} }) }') -and -not ($dlg -match 'if\(-not \(Set-YumShareNoticeShown\)\)') -and ([regex]::Matches($dlg,'(?m)^[^#\r\n]*Set-YumShareNoticeShown\)').Count -eq 1)) 'The notice marks itself shown only when it is drawn - no caller marks it before.'
    & $reset; $c['CommunityGamesListVersion']=$null; & $play 'Game Seven'
    Set-YumShareResultsOff
    [void](Invoke-YumCommunityAfterGame); Assert-That (-not (Send-YumCommunityGamesNow).Tried -and $script:Sent.Count -eq 0 -and $script:Asked -eq 0) 'Turned off: nothing more is sent and no notice.'
    foreach($off in @(@{N='off, answered';R=$false;A=$true;F=''},@{N='turned off by 5.28.9 (case b), answered no';R=$false;A=$true;F=[datetime]::UtcNow.AddDays(-1).ToString('o')},@{N='never asked';R=$false;A=$false;F=''})){
        & $reset; $c['CommunityShareResults']=$off.R; $c['CommunityShareAsked']=$off.A; $c['CommunityShareFrom']=$off.F; $c['CommunityGamesListVersion']=$null; & $play ('Game '+$off.N)
        $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}; $script:Yum.GameSession=$null
        [void](Invoke-YumCommunityAfterGame)
        Assert-That ($script:Sent.Count -eq 0 -and -not [bool]$c['CommunityShareResults'] -and -not (Test-YumGamesShareListAgreed)) ('{0}: stays off, nothing sent, no notice' -f $off.N)
    }
    # ---- 3: after each game, all day - 10 minutes apart, at most 20 a day
    & $reset; $c['CommunityGamesListVersion']=$script:YumGamesShareListVersion
    & $play 'Game Eight'; [void](Send-YumCommunityGamesNow)
    & $play 'Game Nine'
    $r=Send-YumCommunityGamesNow
    Assert-That (-not $r.Tried -and [bool]$r.Wait -and $script:Sent.Count -eq 1) ('A game that ends within 10 minutes waits: {0}' -f $r.Reason)
    Assert-That (-not (Invoke-YumCommunityAfterGame)) 'It is tried again (the after-game step says "later").'
    $c['CommunityLastGamesSendAt']=[datetime]::UtcNow.AddMinutes(-11).ToString('o')
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Sent.Count -eq 2 -and @($script:Sent[1].Games | ForEach-Object { $_.Game }) -contains 'Game Nine') 'When the 10 minutes are up it goes out by itself.'
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Sent.Count -eq 2) 'Nothing new: nothing to wait for (no needless retries).'
    $c['CommunityLastSharedAt']=[datetime]::UtcNow.ToString('o'); $c['CommunityLastGamesSendAt']=[datetime]::UtcNow.AddMinutes(-11).ToString('o'); & $play 'Game Ten'
    Assert-That ((Send-YumCommunityGamesNow).Success) 'A "Measure games" send just now never holds a game back.'
    $c['CommunitySendDay']=[datetime]::UtcNow.ToString('yyyy-MM-dd'); $c['CommunitySendCount']=19; $c['CommunityLastGamesSendAt']=$null; & $play 'Game Eleven'
    Assert-That ((Send-YumCommunityGamesNow).Success -and (Get-YumCommunitySendsToday) -eq 20) 'The 20th send of the day goes.'
    $c['CommunityLastGamesSendAt']=$null; & $play 'Game Twelve'
    $r=Send-YumCommunityGamesNow
    Assert-That (-not $r.Tried -and $r.Reason -match 'already sent 20 times today') ('The 21st waits: {0}' -f $r.Reason)
    $c['CommunitySendDay']=[datetime]::UtcNow.AddDays(-1).ToString('yyyy-MM-dd')
    Assert-That ((Send-YumCommunityGamesNow).Success -and @($script:Sent[$script:Sent.Count-1].Games | ForEach-Object { $_.Game }) -contains 'Game Twelve') 'The next day it goes with the first send.'
    # the results server's own daily limit (5 before its update, 30 after) is not a problem: no notice, tomorrow it goes
    $script:Answer=[pscustomobject]@{Success=$false;Reason='The YUMRAM results server refused it (429: daily limit reached). Nothing was marked as shared.'}
    $c['CommunitySendDay']=''; $c['CommunityLastGamesSendAt']=$null; $script:Toasts.Clear(); $script:Logged.Clear(); $through=[string]$c['CommunityGamesSentThrough']; & $play 'Game Thirteen'
    $r=Send-YumCommunityGamesNow
    Assert-That (-not $r.Success -and $script:Toasts.Count -eq 0 -and [string]$c['CommunityLastProblem'] -eq '' -and [string]$c['CommunityGamesSentThrough'] -eq $through) ('The server''s daily limit: no notice, no problem shown, nothing marked as sent: {0}' -f $r.Reason)
    Assert-That ((Get-YumCommunitySendsToday) -eq $script:YumCommunityDailySends -and @($script:Logged | Where-Object { $_ -match 'go with the first send tomorrow \(nothing is lost\)' }).Count -eq 1) 'No more tries today; the log says it goes tomorrow.'
    $script:Answer=[pscustomobject]@{Success=$true;Reason='ok'}

    # ---- words and limits
    Assert-That ($script:YumCommunityDailySends -eq 20 -and $script:YumCommunityMinGapMinutes -eq 10) 'Limits: 20 a day, 10 minutes apart.'
    $x=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Settings.xaml'))
    Assert-That ($x.Contains('new results are sent by themselves after each game, privately') -and -not $x.Contains('5 times a day')) 'Settings says "after each game".'
    Assert-That ((Get-YumCommunityShareDialogText).How -notmatch '5 times a day') 'The question no longer says 5 times a day.'
    Write-Host 'ShareEveryGameTest passed.'
}finally{
    $script:Yum.ConfigDirectory=$savedDir
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
