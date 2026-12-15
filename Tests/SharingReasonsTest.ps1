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
    $script:Yum['CommunityReAskQueued']=$null; $script:Yum['CommunityReAskLogged']=$null; $script:Yum['CommunityGamesPending']=$false
    Assert-That (Test-YumShareReAskWaiting) 'Sharing on, the new list not agreed: waiting.'
    Assert-That ((Get-YumCommunityShareStatusText) -match '^Paused: nothing is sent until you look at the few new numbers YUMRAM shares - press "Review and keep sharing"\. ') ('Settings says it is paused: {0}' -f (Get-YumCommunityShareStatusText))
    $script:Logged.Clear()
    Assert-That ((Request-YumShareReAskAtStart) -and [bool]$script:Yum['CommunityGamesPending']) 'At start: the question is queued (no new game needed).'
    Assert-That (-not (Request-YumShareReAskAtStart)) 'Once per start.'
    Assert-That (@($script:Logged | Where-Object { $_ -match '^Community: game results are paused - ' }).Count -eq 1) 'The log says it is paused.'
    $script:Asked=0
    function Show-YumCommunityShareDialog { param($Reason,$Games,$Bench,[switch]$ViewOnly,[switch]$ReAsk) if($ReAsk){ $script:Asked++ }; return $false }
    $script:Yum.Window=$null; $script:Logged.Clear()
    Assert-That (-not (Invoke-YumCommunityAfterGame) -and -not (Invoke-YumCommunityAfterGame) -and $script:Asked -eq 0) 'Window hidden (tray): asked later.'
    Assert-That (@($script:Logged | Where-Object { $_ -match '^Community: game results not shared this time - waiting for your answer' }).Count -eq 1) ('Said once in the log: {0}' -f ($script:Logged -join ' | '))
    $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}; $script:Yum.GameSession=$null
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Asked -eq 1) 'Window on screen: asked.'
    $c['CommunityGamesListVersion']=$script:YumGamesShareListVersion
    Assert-That (-not (Test-YumShareReAskWaiting) -and (Get-YumCommunityShareStatusText) -notmatch 'Paused') 'Agreed: not paused.'
    $script:Yum['CommunityReAskQueued']=$null; Assert-That (-not (Request-YumShareReAskAtStart)) 'Nothing waiting at start: nothing queued.'
    $c['CommunityShareResults']=$false; $c['CommunityGamesListVersion']=$null
    Assert-That (-not (Test-YumShareReAskWaiting)) 'Sharing off: never "paused".'
    $c['CommunityShareResults']=$true; $c['CommunityEndpoint']=''
    Assert-That (-not (Test-YumShareReAskWaiting)) 'No results server: never "paused".'

    # ---- the wiring: Settings button and the start hook
    $x=[IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Settings.xaml')); $d=[IO.File]::ReadAllText((Join-Path $repo 'UI\Dialogs.ps1')); $mw=[IO.File]::ReadAllText((Join-Path $repo 'UI\MainWindow.ps1'))
    Assert-That ($x.Contains('x:Name="CommunityReAsk" Content="Review and keep sharing…"') -and $x.Contains('Visibility="Collapsed"')) 'Settings has the button, hidden unless it applies.'
    Assert-That ($d.Contains("'CommunityReAsk'") -and $d.Contains('$ui.CommunityReAsk.Add_Click(') -and $d.Contains('Show-YumCommunityShareDialog -ReAsk') -and $d.Contains('$ui.CommunityLastShared.Text=(Get-YumCommunityShareStatusText)')) 'Settings shows the status line and wires the button.'
    Assert-That ($mw.Contains('try{ [void](Request-YumShareReAskAtStart) }catch{}')) 'The main window queues the question at start.'
    Write-Host 'SharingReasonsTest passed.'
}finally{
    $script:Yum.ConfigDirectory=$savedDir
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
