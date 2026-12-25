#requires -Version 5.1
# 5.29.0 (CEO, friends' sharing - "sharing is on but only my results arrive"): every reason nothing was sent is now said.
#  1  the one-time "Keep sharing?" question is queued at start and asked when the window is next on screen; Settings
#     shows "Paused" with a "Review and keep sharing" button (before: only after a new game, in the same run, unlogged)
#  2  a send that did not work: logged, shown in Settings ("Last try did not work"), one notice a day at most
#  3  the results server's own reason ("413: too large") is in the log
#  4  sent without layout spaces - 20 games no longer pass the results server's 16 KB (same content as shown)
#  5  one game the checks refuse is left out on its own (logged) - not the whole share
#  6  a game kept on this PC (never shared) is named in the log once
# Stand-ins only: nothing is sent, no file outside a temp folder.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; $script:Yum.Config['CommunityEndpoint']=''
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-sharereasons-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$savedDir=$script:Yum.ConfigDirectory
try{
    $script:Yum.ConfigDirectory=$tmp
    $script:Logged=New-Object System.Collections.Generic.List[string]
    function Write-YumLog { param([string]$Message) $script:Logged.Add($Message) }
    function Update-YumConfigValue { param($Name,$Value) $script:Yum.Config[$Name]=$Value }
    $script:Toasts=New-Object System.Collections.Generic.List[string]
    function Show-YumToast { param($Kind,$Text) $script:Toasts.Add([string]$Text) }
    $machine=[pscustomobject]@{Cpu='AMD Ryzen 7 5800H with Radeon Graphics';CpuKey='amd ryzen 7 5800h with radeon graphics';Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='Windows 11 build 26300'}
    $ses={ param($name,$mins,[hashtable]$x=@{}) $o=[ordered]@{Name=$name;Local=$false;Started=(Get-Date).AddHours(-1).ToString('o');Minutes=$mins;StartAvailableGB=8.2;MinAvailableGB=3.1;TopUps=1;FreedGB=0.4;CpuAvg=30;CpuMax=70;GpuMax=90;MaxTempC=80;Priority='Raised';OnBattery=$false;GpuState='Good';CareLevel='Balanced';PowerMode='Balanced';VramPeakPct=81;CommitPeakPct=57}; foreach($k in $x.Keys){ $o[$k]=$x[$k] }; [pscustomobject]$o }

    # ---- 5: one bad game is left out, the rest is shared
    $script:Logged.Clear()
    $p=New-YumGameSessionsPayload -Sessions @((& $ses 'Game One' 30 @{FreedGB=-5}),(& $ses 'Game Two' 40)) -Machine $machine -Gpu 'X' -RamGB 16
    Assert-That ($null -ne $p -and @($p.Games).Count -eq 1 -and $p.Games[0].Game -eq 'Game Two') ('One bad game is left out, the other is kept: {0}' -f (ConvertTo-Json $p -Depth 6 -Compress))
    Assert-That ((Test-YumGameSessionsPayload -Payload $p) -eq '') 'What is left passes the whole check.'
    Assert-That (@($script:Logged | Where-Object { $_ -eq 'Community: Game One left out of the shared game results - bad freed memory.' }).Count -eq 1) ('The log names the game and why: {0}' -f ($script:Logged -join ' | '))
    Assert-That ($null -eq (New-YumGameSessionsPayload -Sessions @((& $ses 'Game One' 30 @{FreedGB=-5})) -Machine $machine -Gpu 'X' -RamGB 16)) 'Only bad games: nothing to send.'
    $ok=New-YumGameSessionsPayload -Sessions @((& $ses 'Game Two' 40)) -Machine $machine -Gpu 'X' -RamGB 16
    $row=(ConvertTo-YumCommunityText -Payload $ok | ConvertFrom-Json).Games[0]
    Assert-That ((Test-YumGameSessionRow -Game $row) -eq '') 'One good game passes the one-game check.'
    $row.CareLevel='Max'; Assert-That ((Test-YumGameSessionRow -Game $row) -eq 'bad CPU care level') 'The one-game check refuses what the whole check refuses.'
    Assert-That ((Test-YumGameSessionRow -Game $null) -ne '') 'An empty game is refused.'

    # ---- 4: sent without layout spaces, the same content; 40 games (the most one send carries) fit the 16 KB limit
    $s40=@(1..40 | ForEach-Object { & $ses ('A Long Game Name For The Size Check {0:00}' -f $_) 30 })
    $p40=New-YumGameSessionsPayload -Sessions $s40 -Machine $machine -Gpu 'NVIDIA GeForce RTX 3060 Laptop GPU' -RamGB 16
    $p20=New-YumGameSessionsPayload -Sessions @($s40 | Select-Object -First 20) -Machine $machine -Gpu 'NVIDIA GeForce RTX 3060 Laptop GPU' -RamGB 16
    $u8={ param($s) [Text.Encoding]::UTF8.GetByteCount([string]$s) }
    Assert-That ((& $u8 (ConvertTo-YumCommunityText -Payload $p20)) -gt 16384) 'Before: 20 games with layout spaces were over the results server''s 16 KB.'
    Assert-That (@($p40.Games).Count -eq 40 -and (& $u8 (ConvertTo-YumCommunitySendText -Payload $p40)) -lt $script:YumCommunityMaxBytes) ('Now 40 games fit: {0} bytes.' -f (& $u8 (ConvertTo-YumCommunitySendText -Payload $p40)))
    Assert-That ((ConvertTo-Json -InputObject ((ConvertTo-YumCommunitySendText -Payload $p40) | ConvertFrom-Json) -Depth 6) -eq (ConvertTo-Json -InputObject ((ConvertTo-YumCommunityText -Payload $p40) | ConvertFrom-Json) -Depth 6)) 'The sent text holds exactly what is shown.'
    $wk=[IO.File]::ReadAllText((Join-Path $repo 'Server\community-worker.js'))
    Assert-That ($wk -match ('const MAX_BYTES = {0};' -f $script:YumCommunityMaxBytes)) 'The app''s size limit is the results server''s.'
    $script:Yum.Config['CommunityEndpoint']='https://results.example.test'
    $script:Posted=@()
    $r=Send-YumCommunityResults -Payload $p40 -Poster { param($u,$b) $script:Posted+=,$b; '{"ok":true}' }
    Assert-That ($r.Success -and $script:Posted.Count -eq 1 -and $script:Posted[0] -eq (ConvertTo-YumCommunitySendText -Payload $p40)) 'Send posts the compact text.'
    $keepMax=$script:YumCommunityMaxBytes; $script:YumCommunityMaxBytes=100
    $script:Posted=@(); $r=Send-YumCommunityResults -Payload $p40 -Poster { param($u,$b) $script:Posted+=,$b; '{"ok":true}' }
    $script:YumCommunityMaxBytes=$keepMax
    Assert-That (-not $r.Success -and $script:Posted.Count -eq 0 -and $r.Reason -match '^Not sent: too much for one send') ('Over the limit: not sent, and said why: {0}' -f $r.Reason)

    # ---- 4b (QA): too much for one send is trimmed to fit - the oldest sessions go, the rest waits and is never marked
    $t0=[datetime]::UtcNow.AddDays(-2)
    $s45=@(1..45 | ForEach-Object { & $ses ('Trim Game {0:00}' -f $_) 30 @{Started=$t0.AddMinutes($_*10).ToString('o')} })
    $pk=Select-YumGameSessionsToSend -Sessions $s45 -Machine $machine -Gpu 'X' -RamGB 16
    Assert-That (@($pk.Payload.Games).Count -eq 40 -and @($pk.Sessions).Count -eq 40 -and $pk.Left -eq 5 -and $pk.Sessions[39].Name -eq 'Trim Game 40') ('45 games: the oldest 40 go, 5 wait ({0} games, {1} left)' -f @($pk.Payload.Games).Count,$pk.Left)
    $pk=Select-YumGameSessionsToSend -Sessions $s45 -Machine $machine -Gpu 'X' -RamGB 16 -MaxBytes 5000
    $pkBytes=& $u8 (ConvertTo-YumCommunitySendText -Payload $pk.Payload)
    Assert-That ($pkBytes -le 5000 -and $pk.Left -gt 0 -and @($pk.Sessions).Count -eq (45-$pk.Left) -and $pk.Sessions[0].Name -eq 'Trim Game 01' -and @($pk.Payload.Games).Count -eq @($pk.Sessions).Count) ('Over the byte limit: what fits ({0} bytes, {1} left)' -f $pkBytes,$pk.Left)
    $pk=Select-YumGameSessionsToSend -Sessions @($s45 | Select-Object -First 3) -Machine $machine -Gpu 'X' -RamGB 16
    Assert-That ($pk.Left -eq 0 -and @($pk.Sessions).Count -eq 3) 'Within the limits: everything goes.'
    Assert-That ($null -eq (Select-YumGameSessionsToSend -Sessions @() -Machine $machine -Gpu 'X' -RamGB 16).Payload) 'Nothing: nothing to send.'
    # QA's widest case at the real limit: 60-character names, every value at its widest, a long CPU name
    $wideM=[pscustomobject]@{Cpu=('W'*120);CpuKey=('w'*120);Cores=256;Threads=512;Hybrid=$true;Laptop=$true;Windows='Windows 11 build 26300.12345'}
    $wide=@(1..44 | ForEach-Object { & $ses (('Wide Game Name {0:00} ' -f $_)+('x'*42)) 99999 @{Started=$t0.AddMinutes($_).ToString('o');StartAvailableGB=4095.5;MinAvailableGB=4095.9;TopUps=99999;FreedGB=99999.9;CpuAvg=99.4;CpuMax=100;GpuMax=100;MaxTempC=124;GpuState='Integrated';PowerMode='Best power efficiency';VramPeakPct=100;CommitPeakPct=100;Priority='Raised';OnBattery=$true} })
    $pk=Select-YumGameSessionsToSend -Sessions $wide -Machine $wideM -Gpu ('G'*120) -RamGB 4096
    $full=& $u8 (ConvertTo-YumCommunitySendText -Payload (New-YumGameSessionsPayload -Sessions $wide -Machine $wideM -Gpu ('G'*120) -RamGB 4096 -AllGames))
    $sent=& $u8 (ConvertTo-YumCommunitySendText -Payload $pk.Payload)
    Assert-That ($sent -le 16384 -and $pk.Left -gt 0 -and (Test-YumGameSessionsPayload -Payload ((ConvertTo-YumCommunitySendText -Payload $pk.Payload) | ConvertFrom-Json) -PersonalWords @()) -eq '') ('Widest case: {0} bytes in all, {1} sent, {2} sessions wait' -f $full,$sent,$pk.Left)
    # through the send step: several sends take every game exactly once; nothing is marked shared before it was sent
    $c0=$script:Yum.Config
    foreach($k in 'CommunityGamesSentThrough','CommunityShareFrom','CommunitySendDay','CommunitySendCount','CommunityLastProblem','CommunityLastProblemAt'){ $c0[$k]=$null }
    $c0['CommunityShareResults']=$true; $c0['CommunityShareAsked']=$true; $c0['CommunityFirstSendNotice']=$true; $c0['CommunityGamesListVersion']=$script:YumGamesShareListVersion; $c0['CommunityEndpoint']='https://results.example.test'
    ConvertTo-Json -InputObject $s45 -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8
    function Get-YumCommunityMachine { $machine }
    function Get-YumCommunityGpuName { 'X' }
    function Get-YumCommunityRamGB { 16 }
    $keepSendR=${function:Send-YumCommunityResults}
    $script:Sends=New-Object System.Collections.Generic.List[object]
    function Send-YumCommunityResults { param($Payload,$Poster) $script:Sends.Add(((ConvertTo-YumCommunitySendText -Payload $Payload) | ConvertFrom-Json)); [pscustomobject]@{Success=$true;Reason='ok'} }
    $keepMax=$script:YumCommunityMaxBytes; $script:YumCommunityMaxBytes=5000; $script:Logged.Clear()
    try{
        for($i=0; $i -lt 30; $i++){ $c0['CommunitySendDay']=''; $c0['CommunityLastGamesSendAt']=$null; $r=Send-YumCommunityGamesNow; if(-not $r.Tried){ break } }   # each try is a later game (5.29.1: 10-minute gap)
    }finally{ $script:YumCommunityMaxBytes=$keepMax; ${function:Send-YumCommunityResults}=$keepSendR }
    $names=@($script:Sends | ForEach-Object { @($_.Games) | ForEach-Object { [string]$_.Game } })
    Assert-That ($script:Sends.Count -gt 1 -and $names.Count -eq 45 -and @($names | Sort-Object -Unique).Count -eq 45) ('Every game sent exactly once over {0} sends ({1} rows)' -f $script:Sends.Count,$names.Count)
    Assert-That (@($script:Sends | Where-Object { (& $u8 (ConvertTo-Json -InputObject $_ -Depth 6 -Compress)) -gt 5000 }).Count -eq 0) 'Each send fits.'
    Assert-That (@($script:Logged | Where-Object { $_ -match '^Community: \d+ newer game sessions wait for the next send' }).Count -ge 1) 'The log says what waits.'
    Assert-That ([string]$c0['CommunityGamesSentThrough'] -eq [string]$s45[44].Started) 'Shared through the newest session - only after it was sent.'
    $c0['CommunityGamesSentThrough']=$null; $c0['CommunitySendDay']=''

    # ---- 3: the results server's own reason
    $resp={ param([int]$code,[string]$body) $o=[pscustomobject]@{StatusCode=$code}; $o | Add-Member ScriptMethod GetResponseStream ([scriptblock]::Create("New-Object IO.MemoryStream (,[Text.Encoding]::UTF8.GetBytes('$body'))")); $o }
    Assert-That ((Get-YumServerRefusal -Exception ([pscustomobject]@{Response=(& $resp 413 '{"ok":false,"error":"too large"}');InnerException=$null})) -eq '413: too large') 'A refusal with the server''s word.'
    $outer=[pscustomobject]@{InnerException=[pscustomobject]@{Response=(& $resp 400 '{"ok":false,"error":"care"}');InnerException=$null}}
    Assert-That ((Get-YumServerRefusal -Exception $outer) -eq '400: care') 'Found inside the error PowerShell wraps around it.'
    Assert-That ((Get-YumServerRefusal -Exception ([pscustomobject]@{Response=(& $resp 404 'not json');InnerException=$null})) -eq '404') 'A refusal without the server''s word: the code alone.'
    Assert-That ((Get-YumServerRefusal -Exception (New-Object Net.WebException 'offline')) -eq '' -and (Get-YumServerRefusal -Exception (New-Object Exception 'x')) -eq '' -and (Get-YumServerRefusal -Exception $null) -eq '') 'No answer from a server (offline): nothing made up.'
    $r=Send-YumCommunityResults -Payload $ok -Poster { param($u,$b) throw (New-Object Net.WebException 'The remote name could not be resolved') }
    Assert-That (-not $r.Success -and $r.Reason -match '^Could not reach the YUMRAM results server: .*could not be resolved') ('Offline: "could not reach": {0}' -f $r.Reason)
    $keepRef=${function:Get-YumServerRefusal}
    function Get-YumServerRefusal { param($Exception) '413: too large' }
    $r=Send-YumCommunityResults -Payload $ok -Poster { param($u,$b) throw 'refused' }
    ${function:Get-YumServerRefusal}=$keepRef
    Assert-That (-not $r.Success -and $r.Reason -eq 'The YUMRAM results server refused it (413: too large). Nothing was marked as shared.') ('Refused: the server''s reason is in the message: {0}' -f $r.Reason)

    # ---- 2: a failed send is shown in Settings and once a day as a notice
    $c=$script:Yum.Config
    foreach($k in 'CommunityLastSharedAt','CommunityLastSharedWhat','CommunityLastProblem','CommunityLastProblemAt','CommunityProblemToastDay'){ $c[$k]=$null }
    $c['CommunityShareResults']=$true; $c['CommunityGamesListVersion']=$script:YumGamesShareListVersion
    Assert-That ((Get-YumCommunityShareStatusText) -eq 'Nothing shared yet.') ('Nothing tried yet: {0}' -f (Get-YumCommunityShareStatusText))
    $script:Toasts.Clear()
    Set-YumCommunityProblem -Reason 'Could not reach the YUMRAM results server: offline'
    Set-YumCommunityProblem -Reason 'Could not reach the YUMRAM results server: offline again'
    Assert-That ((Get-YumCommunityShareStatusText) -match '^Nothing shared yet\. Last try did not work \(.+\): Could not reach the YUMRAM results server: offline again$') ('Settings shows the last try: {0}' -f (Get-YumCommunityShareStatusText))
    Assert-That ($script:Toasts.Count -eq 1 -and $script:Toasts[0] -match 'could not be shared this time: Could not reach the YUMRAM results server: offline\. YUMRAM tries again after your next game\.') ('One notice a day, in plain words: {0}' -f ($script:Toasts -join ' | '))
    $c['CommunityProblemToastDay']=[datetime]::UtcNow.AddDays(-1).ToString('yyyy-MM-dd'); Set-YumCommunityProblem -Reason 'x'
    Assert-That ($script:Toasts.Count -eq 2) 'The next day: one notice again.'
    Set-YumCommunityProblem -Reason 'benchmark' -NoToast; Assert-That ($script:Toasts.Count -eq 2) '-NoToast: Settings only.'
    Set-YumCommunityLastShared -What 'games:2'
    Assert-That ((Get-YumCommunityShareStatusText) -match '^Last shared: .+, 2 games\.$' -and [string]$c['CommunityLastProblem'] -eq '') ('A send that worked clears it: {0}' -f (Get-YumCommunityShareStatusText))
    $c['CommunityLastProblem']='old'; $c['CommunityLastProblemAt']=[datetime]::UtcNow.AddDays(-2).ToString('o')
    Assert-That ((Get-YumCommunityShareStatusText) -notmatch 'Last try') 'A problem older than the last send is not shown.'
    $long='x'*500; Set-YumCommunityProblem -Reason $long -NoToast; Assert-That (([string]$c['CommunityLastProblem']).Length -eq 200) 'The saved reason is kept short.'

    # ---- the send step records the reason; a game kept on this PC is named in the log once
    foreach($k in 'CommunityLastSharedAt','CommunityLastSharedWhat','CommunityLastProblem','CommunityLastProblemAt','CommunityProblemToastDay','CommunityGamesSentThrough','CommunityShareFrom','CommunitySendDay','CommunitySendCount'){ $c[$k]=$null }
    function Get-YumCommunityMachine { $machine }
    function Get-YumCommunityGpuName { 'X' }
    function Get-YumCommunityRamGB { 16 }
    $sessions=@((& $ses 'Game Two' 40),(& $ses 'My Own Tool' 25 @{Local=$true}))
    ConvertTo-Json -InputObject $sessions -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8
    $kept=@(Get-YumGameSessionsKeptHere)
    Assert-That ($kept.Count -eq 1 -and $kept[0].Name -eq 'My Own Tool' -and @(Get-YumGameSessionsKeptHere -Since (Get-Date).AddMinutes(5).ToUniversalTime().ToString('o')).Count -eq 0) 'Kept on this PC: only the local game, and only after -Since.'
    $keepSend=${function:Send-YumCommunityResults}
    function Send-YumCommunityResults { param($Payload,$Poster) [pscustomobject]@{Success=$false;Reason='The YUMRAM results server refused it (400: care). Nothing was marked as shared.'} }
    $script:Logged.Clear(); $script:Toasts.Clear()
    $r1=Send-YumCommunityGamesNow; $r2=Send-YumCommunityGamesNow
    Assert-That ($r1.Tried -and -not $r1.Success) 'The send was tried and did not work.'
    Assert-That (@($script:Logged | Where-Object { $_ -eq 'Community: game results not shared this time - The YUMRAM results server refused it (400: care). Nothing was marked as shared.' }).Count -eq 2) ('Each try is logged with the reason: {0}' -f ($script:Logged -join ' | '))
    Assert-That (@($script:Logged | Where-Object { $_ -match '^Community: My Own Tool stays on this PC - ' }).Count -eq 1) ('A game kept on this PC is named once: {0}' -f ($script:Logged -join ' | '))
    Assert-That (@($script:Logged | Where-Object { $_ -match 'Game Two stays' }).Count -eq 0) 'A shared game is never called "kept".'
    Assert-That ((Get-YumCommunityShareStatusText) -match 'Last try did not work .+400: care' -and $script:Toasts.Count -eq 1) ('Settings and one notice: {0}' -f (Get-YumCommunityShareStatusText))
    Assert-That ([string]$c['CommunityGamesSentThrough'] -eq '') 'Nothing was marked as sent.'
    ${function:Send-YumCommunityResults}=$keepSend

    # ---- 1: the one-time question waits for the window, from the start - and Settings says so
    $c['CommunityGamesListVersion']=$null; $c['CommunityShareResults']=$true; $c['CommunityEndpoint']='https://results.example.test'
    $script:Yum['CommunityReAskQueued']=$null; $script:Yum['CommunityReAskLogged']=$null; $script:Yum['CommunityGamesPending']=$false; $c['CommunityLastGamesSendAt']=$null
    # 5.29.1 (owner via CEO, "never stop sending"): nothing waits on the question - stand-in sender, nothing goes online
    $script:SentPayloads=New-Object System.Collections.Generic.List[object]
    function Send-YumCommunityResults { param($Payload,$Poster) $script:SentPayloads.Add($Payload); [pscustomobject]@{Success=$true;Reason='ok'} }
    Assert-That (Test-YumShareReAskWaiting) 'Sharing on, the new list not agreed: the new numbers wait for an OK.'
    Assert-That ((Get-YumCommunityShareStatusText) -match '^On: your game results go out after each game\. A few new numbers are added after YUMRAM has shown them to you once - press "Show what is new" to see them now\. ') ('Settings says it is on, and what waits: {0}' -f (Get-YumCommunityShareStatusText))
    $script:Logged.Clear()
    Assert-That ((Request-YumShareReAskAtStart) -and [bool]$script:Yum['CommunityGamesPending']) 'At start: the question is queued (no new game needed).'
    Assert-That (-not (Request-YumShareReAskAtStart)) 'Once per start.'
    Assert-That (@($script:Logged | Where-Object { $_ -match '^Community: game results go out after each game; YUMRAM shows the few new numbers once' }).Count -eq 1) 'The log says what is sent and what waits.'
    $script:Asked=0
    function Show-YumCommunityShareDialog { param($Reason,$Games,$Bench,[switch]$ViewOnly,[switch]$ReAsk) if($ReAsk){ $script:Asked++ }; return $false }
    $script:Yum.Window=$null; $script:Logged.Clear()
    Assert-That (-not (Invoke-YumCommunityAfterGame) -and -not (Invoke-YumCommunityAfterGame) -and $script:Asked -eq 0) 'Window hidden (tray): asked later.'
    $sk=@(Get-YumFieldNames @($script:SentPayloads[0].Games)[0])
    Assert-That ($script:SentPayloads.Count -eq 1 -and @($sk | Where-Object { $_ -notin $script:YumGamesOldListGameFields }).Count -eq 0 -and ($sk -contains 'Minutes')) ('Tray only: the game still went out, with only the numbers agreed to before: {0}' -f ($sk -join ','))
    Assert-That (@($script:Logged | Where-Object { $_ -match '^Community: game results not shared' }).Count -eq 0) ('Nothing says "not shared": {0}' -f ($script:Logged -join ' | '))
    $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}; $script:Yum.GameSession=$null
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Asked -eq 1) 'Window on screen: asked.'
    $c['CommunityGamesListVersion']=$script:YumGamesShareListVersion
    Assert-That (-not (Test-YumShareReAskWaiting) -and (Get-YumCommunityShareStatusText) -notmatch 'shown them to you once') 'Agreed: nothing waits.'
    $script:Yum['CommunityReAskQueued']=$null; Assert-That (-not (Request-YumShareReAskAtStart)) 'Nothing waiting at start: nothing queued.'
    $c['CommunityShareResults']=$false; $c['CommunityGamesListVersion']=$null
    Assert-That (-not (Test-YumShareReAskWaiting)) 'Sharing off: never "paused".'
    $c['CommunityShareResults']=$true; $c['CommunityEndpoint']=''
    Assert-That (-not (Test-YumShareReAskWaiting)) 'No results server: never "paused".'

    # ---- the friends' path (CEO): both 5.28.9 migration cases, a tray-only user, a game saved, YUMRAM restarted, the
    # window opened later. Driven by the main window's own two lines (Update-YumNoticesUi), not a copy of them.
    $mw=[IO.File]::ReadAllText((Join-Path $repo 'UI\MainWindow.ps1'))
    $l1=[regex]::Match($mw,'(?m)^\s*try\{ \[void\]\(Request-YumShareReAskAtStart\) \}catch\{\}\s*$').Value
    $l2=[regex]::Match($mw,'(?m)^\s*try\{ if\(\[bool\]\$script:Yum\[''CommunityGamesPending''\].*$').Value
    Assert-That ($l1 -and $l2 -and $mw.IndexOf($l1) -lt $mw.IndexOf($l2)) 'The main window queues the question at start, before the retry line.'
    $tick=[scriptblock]::Create($l1+"`r`n"+$l2)
    $restart={ foreach($k in 'CommunityReAskQueued','CommunityReAskLogged','CommunityReAskOffered','CommunityGamesPending','CommunityGamesNextTry'){ $script:Yum[$k]=$null }; $script:Yum['CommunityGamesPending']=$false; $script:Yum.Window=$null; $script:Yum.GameSession=$null }
    $script:Dlg=New-Object System.Collections.Generic.List[object]
    function Show-YumCommunityShareDialog { param($Reason,$Games,$Bench,[switch]$ViewOnly,[switch]$ReAsk) $script:Dlg.Add([pscustomobject]@{ReAsk=[bool]$ReAsk;Reason=$Reason;Games=$Games}); if($ReAsk){ [void](Set-YumShareNoticeShown) }; return $false }   # the real notice marks itself on ContentRendered
    $hidden={ $script:Yum.Window=$null }
    $shown={ $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal} }
    $later={ $script:Yum['CommunityGamesNextTry']=[datetime]::UtcNow.AddMinutes(-1) }   # a minute went by
    $fresh={ param([hashtable]$old) foreach($k in @($c.Keys | Where-Object { $_ -like 'Community*' })){ $c.Remove($k) }; foreach($k in $old.Keys){ $c[$k]=$old[$k] }; $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityFirstSendNotice']=$true; Convert-YumShareSwitches -Config $c }
    $game=@((& $ses 'Game Two' 40 @{Started=[datetime]::UtcNow.AddMinutes(-30).ToString('o')}))
    ConvertTo-Json -InputObject $game -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8
    foreach($case in @(
        @{Name='(a) both old switches on';Old=@{CommunityShareEnabled=$true;CommunityGamesShareEnabled=$true;CommunityAsked=$true;CommunityGamesAsked=$true};ReAsk=$true;Line='^On: your game results go out after each game\. A few new numbers are added after YUMRAM has shown them to you once'},
        @{Name='(b) only the games switch on';Old=@{CommunityShareEnabled=$false;CommunityGamesShareEnabled=$true;CommunityGamesAsked=$true};ReAsk=$false;Line='^Off: the 5\.28\.9 update turned it off until you look at the new list of what is shared - press "Review what is shared"\.'},
        @{Name='(b) only the benchmark switch on';Old=@{CommunityShareEnabled=$true;CommunityGamesShareEnabled=$false;CommunityAsked=$true};ReAsk=$false;Line='^Off: the 5\.28\.9 update'})){
        & $fresh $case.Old
        Assert-That ($case.ReAsk -eq [bool]$c['CommunityShareResults']) ('{0}: 5.28.9 left sharing {1}' -f $case.Name,$(if($case.ReAsk){'on'}else{'off'}))
        if(-not $case.ReAsk){ $game=@((& $ses 'Game Two' 40 @{Started=[datetime]::UtcNow.AddMinutes(1).ToString('o')})); ConvertTo-Json -InputObject $game -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8 }
        # the friend played (game saved), kept YUMRAM in the tray, restarted the PC
        & $restart; $script:Dlg.Clear(); $script:Logged.Clear()
        Assert-That ((Get-YumCommunityShareStatusText) -match $case.Line) ('{0}: Settings says why from startup: {1}' -f $case.Name,(Get-YumCommunityShareStatusText))
        & $tick; & $later; & $tick; & $later; & $tick
        Assert-That ($script:Dlg.Count -eq 0 -and [bool]$script:Yum['CommunityGamesPending']) ('{0}: tray only - nothing asked, still waiting' -f $case.Name)
        Assert-That (@($script:Logged | Where-Object { $_ -match '^Community: game results (are off - |go out after each game; )' }).Count -eq 1) ('{0}: the log says it once at start: {1}' -f $case.Name,($script:Logged -join ' | '))
        Assert-That (@($script:Logged | Where-Object { $_ -match '^Community: game results not shared' }).Count -eq $(if($case.ReAsk){0}else{1})) ('{0}: (b) says once that it waits for the window; (a) sends meanwhile, so nothing to say' -f $case.Name)
        # QA: the window is shown while a game runs - no question in the middle of a game; asked once the game is over
        & $shown; $script:Yum.GameSession=[pscustomobject]@{Name='Running Game'}; & $later; & $tick; & $later; & $tick
        Assert-That ($script:Dlg.Count -eq 0 -and [bool]$script:Yum['CommunityGamesPending']) ('{0}: a game is running - not asked, still waiting' -f $case.Name)
        $script:Yum.GameSession=$null; & $later; & $tick
        Assert-That ($script:Dlg.Count -eq 1 -and $script:Dlg[0].ReAsk -eq $case.ReAsk -and $null -ne $script:Dlg[0].Games -and -not [bool]$script:Yum['CommunityGamesPending']) ('{0}: first window show - asked once, with the games it would share' -f $case.Name)
        & $later; & $tick; Assert-That ($script:Dlg.Count -eq 1) ('{0}: asked once per start' -f $case.Name)
        Assert-That ($(if($case.ReAsk){ (Test-YumGamesShareListAgreed) -and [bool]$c['CommunityShareResults'] }else{ -not (Test-YumGamesShareListAgreed) -and -not [bool]$c['CommunityShareResults'] })) ('{0}: (a) shares the new numbers once the notice was on screen; (b) stays off without its own yes' -f $case.Name)
        # Settings' button: the same question window, with what will be shared; nothing changes without the answer
        if($case.ReAsk){
            # 5.29.1 ("either optin or no"): (a) got the notice at the first window show - done, the new numbers go now
            Assert-That ((Test-YumGamesShareListAgreed) -and -not (Test-YumShareReAskWaiting)) '(a): once the notice was on screen, nothing waits'
            $script:Dlg.Clear(); Assert-That (-not (Invoke-YumShareReview) -and $script:Dlg.Count -eq 0) '(a): Review then opens nothing'
        }else{
            $script:Dlg.Clear(); Assert-That (-not (Invoke-YumShareReview) -and $script:Dlg.Count -eq 1 -and -not $script:Dlg[0].ReAsk -and $null -ne $script:Dlg[0].Games) ('{0}: "Review" opens the same question with the games' -f $case.Name)
            Assert-That ((Test-YumShareOffByUpdate) -and -not [bool]$c['CommunityShareResults']) ('{0}: still off after only looking' -f $case.Name)
        }
    }
    # the answer ends it either way: Yes -> on and agreed; No -> off, never asked again, Settings stops saying "turned off"
    $keepSend=${function:Send-YumCommunityResults}; function Send-YumCommunityResults { param($Payload,$Poster) [pscustomobject]@{Success=$true;Reason='ok'} }
    & $fresh @{CommunityShareEnabled=$false;CommunityGamesShareEnabled=$true}
    Set-YumCommunityChoice -On $true
    Assert-That ([bool]$c['CommunityShareResults'] -and (Test-YumGamesShareListAgreed) -and -not (Test-YumShareOffByUpdate) -and (Get-YumCommunityShareStatusText) -notmatch '^(Off|Paused)') '(b) Yes: on and agreed.'
    & $fresh @{CommunityShareEnabled=$true;CommunityGamesShareEnabled=$false}
    Set-YumCommunityChoice -On $false
    Assert-That (-not [bool]$c['CommunityShareResults'] -and -not (Test-YumShareOffByUpdate) -and (Get-YumCommunityShareStatusText) -notmatch '^Off: the 5\.28\.9') '(b) No thanks: off, and no longer "turned off by the update".'
    & $restart; & $tick; Assert-That (-not [bool]$script:Yum['CommunityGamesPending']) '(b) answered: nothing queued at the next start.'
    ${function:Send-YumCommunityResults}=$keepSend
    & $fresh @{}
    Assert-That (-not (Test-YumShareOffByUpdate) -and -not (Test-YumShareReAskWaiting)) 'Never had sharing on: neither case (asked after 3 games, as before).'
    & $fresh @{CommunityShareEnabled=$false;CommunityGamesShareEnabled=$true}; $c['CommunityEndpoint']=''
    Assert-That (-not (Test-YumShareOffByUpdate)) 'No results server: nothing to ask.'
    $script:Dlg.Clear(); Assert-That (-not (Invoke-YumShareReview) -and $script:Dlg.Count -eq 0) 'Nothing waiting: "Review" opens nothing.'

    # ---- Settings' row: the button shows only while a question waits, with its own words
    $btn=[pscustomobject]@{Content='';Visibility='Collapsed'}; $tb=[pscustomobject]@{Text=''}; $sw=[pscustomobject]@{IsChecked=$true}
    & $fresh @{CommunityShareEnabled=$false;CommunityGamesShareEnabled=$true}
    Update-YumShareSettingsRow -Last $tb -Button $btn -Switch $sw
    Assert-That ($btn.Visibility -eq 'Visible' -and $btn.Content -eq 'Review what is shared…' -and $tb.Text -match '^Off: the 5\.28\.9' -and -not $sw.IsChecked) ('(b) row: {0} / {1}' -f $btn.Content,$tb.Text)
    & $fresh @{CommunityShareEnabled=$true;CommunityGamesShareEnabled=$true}
    Update-YumShareSettingsRow -Last $tb -Button $btn -Switch $sw
    Assert-That ($btn.Visibility -eq 'Visible' -and $btn.Content -eq 'Show what is new…' -and $tb.Text -match '^On: your game results go out' -and $sw.IsChecked) ('(a) row: {0} / {1}' -f $btn.Content,$tb.Text)
    $c['CommunityGamesListVersion']=$script:YumGamesShareListVersion
    Update-YumShareSettingsRow -Last $tb -Button $btn; Assert-That ($btn.Visibility -eq 'Collapsed' -and $tb.Text -notmatch 'shown them to you once') 'Agreed: no button.'

    # ---- the wiring: Settings button and its row
    $x=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Settings.xaml')); $d=[IO.File]::ReadAllText((Join-Path $repo 'UI\Dialogs.ps1'))
    Assert-That ($x.Contains('x:Name="CommunityReAsk" Content="Show what is new…"') -and $x.Contains('Visibility="Collapsed"')) 'Settings has the button, hidden unless it applies.'
    Assert-That ($d.Contains("'CommunityReAsk'") -and $d.Contains('$ui.CommunityReAsk.Add_Click(') -and $d.Contains('[void](Invoke-YumShareReview)') -and $d.Contains('Update-YumShareSettingsRow -Last $ui.CommunityLastShared -Button $ui.CommunityReAsk')) 'Settings shows the status line and wires the button.'
    Write-Host 'SharingReasonsTest passed.'
}finally{
    $script:Yum.ConfigDirectory=$savedDir
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
