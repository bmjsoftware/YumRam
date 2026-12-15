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
    function Show-YumCommunityShareDialog { param($Reason,$Games,$Bench,[switch]$ViewOnly,[switch]$ReAsk) if($ReAsk){ $script:Asked++ }; return $false }
    $c=$script:Yum.Config
    $reset={ foreach($k in @($c.Keys | Where-Object { $_ -like 'Community*' })){ $c.Remove($k) }; $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityShareResults']=$true; $c['CommunityShareAsked']=$true; foreach($k in 'CommunityReAskQueued','CommunityReAskOffered','CommunityGamesPending'){ $script:Yum[$k]=$null }; $script:Sent.Clear(); $script:Logged.Clear(); $script:Toasts.Clear(); $script:Asked=0 }
    $fields={ param($p) @(@($p.Games)[0].PSObject.Properties.Name) }

    # ---- 1: the agreed numbers keep going out; the new ones only after a yes
    $one=[ordered]@{Schema=1;Kind='yumram-game-sessions';App='5.29.1';Day='2026-12-15';Machine=[ordered]@{Cpu='C';CpuKey='c';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='W';Gpu='G';RamGB=16};Games=@([ordered]@{Game='A';CareLevel='Balanced';Sessions=1;Minutes=30;CpuAvg=30;CpuMax=70;GpuMax=90;LowestFreeGB=3.1;TopUps=1;HottestC=80;OnBattery=$false;FreedGB=0.4;StartFreeGB=8;GpuCheck='Good';Priority=$true;PowerMode='Balanced';VramPeakPct=80;CommitPeakPct=55})}
    $o=ConvertTo-YumGamesOldList -Payload $one
    Assert-That ((@(Get-YumFieldNames $o.Games[0]) -join ',') -eq ($script:YumGamesOldListGameFields -join ',')) ('Old list: exactly the 5.28.8 game fields, in order: {0}' -f (@(Get-YumFieldNames $o.Games[0]) -join ','))
    Assert-That ((@(Get-YumFieldNames $o.Machine) -join ',') -eq ($script:YumGamesOldListMachineFields -join ',') -and $o.Kind -eq 'yumram-game-sessions' -and $o.Schema -eq 1) 'Old list: the 5.28.8 machine fields; the frame (Schema, Kind, App, Day) unchanged.'
    Assert-That ($null -eq (ConvertTo-YumGamesOldList -Payload $null) -and (@(Get-YumFieldNames $one.Games[0]) -contains 'PowerMode')) 'Old list: nothing stays nothing; the original is not changed.'
    Assert-That ((Test-YumGameSessionsPayload -Payload ((ConvertTo-YumCommunityText -Payload $o) | ConvertFrom-Json) -PersonalWords @()) -eq '') 'The shorter result passes the app''s own check (the server takes it as 5.28.8 results).'
    & $reset; $c['CommunityGamesListVersion']=$null
    & $play 'Game One'
    $r=Send-YumCommunityGamesNow
    $f=& $fields $script:Sent[0]
    Assert-That ($r.Tried -and $r.Success -and $script:Sent.Count -eq 1 -and @($f | Where-Object { $_ -notin $script:YumGamesOldListGameFields }).Count -eq 0) ('Not agreed yet: sent anyway, with the agreed numbers only: {0}' -f ($f -join ','))
    $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}; $script:Yum.GameSession=$null
    $c['CommunityLastGamesSendAt']=$null; & $play 'Game Two'
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Sent.Count -eq 2 -and $script:Asked -eq 1) 'After a game: sent first, then the question is offered once.'
    $c['CommunityLastGamesSendAt']=$null; & $play 'Game Three'
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Sent.Count -eq 3 -and $script:Asked -eq 1) 'The next game is sent; the question is not pushed again this start.'
    $c['CommunityGamesListVersion']=$script:YumGamesShareListVersion; $c['CommunityLastGamesSendAt']=$null; & $play 'Game Four'
    [void](Send-YumCommunityGamesNow); $f=& $fields $script:Sent[3]
    Assert-That (($f -contains 'PowerMode') -and ($f -contains 'FreedGB') -and ($f -contains 'VramPeakPct')) 'After a yes: the new numbers go too.'

    # ---- 2: "Not now" / X keep sharing on and drop nothing; the question comes back in a week
    & $reset; $c['CommunityGamesListVersion']=$null; $c['CommunityGamesSentThrough']=''
    $before=@{From=[string]$c['CommunityShareFrom'];Through=[string]$c['CommunityGamesSentThrough']}
    Set-YumShareReAskNotNow
    Assert-That ([bool]$c['CommunityShareResults'] -and [string]$c['CommunityShareFrom'] -eq $before.From -and [string]$c['CommunityGamesSentThrough'] -eq $before.Through) 'Not now: sharing stays on and nothing is dropped.'
    Assert-That ((Test-YumShareReAskSnoozed) -and @($script:Logged | Where-Object { $_ -match '^Community: the few new numbers stay off for now - game results keep going out' }).Count -eq 1) 'Not now: said in the log; not offered again for now.'
    $c['CommunityLastGamesSendAt']=$null; & $play 'Game Five'
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Sent.Count -ge 1 -and $script:Asked -eq 0) 'After Not now: games still go out, no question.'
    $script:Yum['CommunityReAskQueued']=$null; Assert-That (-not (Request-YumShareReAskAtStart)) 'After Not now: nothing queued at the next start either.'
    $c['CommunityReAskNotNowUntil']=[datetime]::UtcNow.AddDays(-1).ToString('o'); $script:Yum['CommunityReAskOffered']=$null; $c['CommunityLastGamesSendAt']=$null; & $play 'Game Six'
    Assert-That (-not (Test-YumShareReAskSnoozed) -and (Invoke-YumCommunityAfterGame) -and $script:Asked -eq 1) 'A week later: offered again.'
    $dlg=[IO.File]::ReadAllText((Join-Path $repo 'UI\CommunityDialog.ps1'))
    $i1=$dlg.IndexOf('if($ReAsk -and -not [bool]$state.Yes){ Set-YumShareReAskNotNow; return $false }'); $i2=$dlg.IndexOf('Set-YumCommunityChoice -On ([bool]$state.Yes)')
    Assert-That ($i1 -gt 0 -and $i2 -gt $i1) 'In the question about the new numbers, closing it or "Not now" never reaches the off path.'
    $w=Get-YumCommunityShareDialogText -ReAsk -Reason 'x'
    Assert-That ($w.Yes -eq 'Add the new numbers' -and $w.No -eq 'Not now' -and $w.How.Contains('"Not now" or closing this window changes nothing') -and $w.How.Contains('To stop sharing, untick "Share my game results"')) 'The question says what Not now means and how to stop.'
    & $reset; $c['CommunityGamesListVersion']=$script:YumGamesShareListVersion; & $play 'Game Seven'
    Set-YumShareResultsOff
    Assert-That (-not (Send-YumCommunityGamesNow).Tried -and $script:Sent.Count -eq 0) 'Unticking "Share my game results" still stops sending.'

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
    Assert-That ($script:YumCommunityDailySends -eq 20 -and $script:YumCommunityMinGapMinutes -eq 10 -and $script:YumShareNotNowDays -eq 7) 'Limits: 20 a day, 10 minutes apart, Not now for a week.'
    $x=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Settings.xaml'))
    Assert-That ($x.Contains('new results are sent by themselves after each game, privately') -and -not $x.Contains('5 times a day')) 'Settings says "after each game".'
    Assert-That ((Get-YumCommunityShareDialogText).How -notmatch '5 times a day') 'The question no longer says 5 times a day.'
    Write-Host 'ShareEveryGameTest passed.'
}finally{
    $script:Yum.ConfigDirectory=$savedDir
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
