#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-014): a friend shared, played, and nothing arrived, without a word why.
#  1  Epic games in any folder: found through Epic's own install records, with the store's title, never the folder's name
#  2  a game that is still running when YUMRAM or the PC closes is kept
#  3  Settings says in plain words why the last game wasn't shared
#  4  what waited is sent at the next start
# Made-up records and games in a temp folder; nothing is sent, no real launcher folder is read.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; $script:Yum.Config['CommunityEndpoint']=''
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-notshared-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$savedDir=$script:Yum.ConfigDirectory; $utf8=New-Object Text.UTF8Encoding $false
try{
    $script:Yum.ConfigDirectory=$tmp; $y=$script:Yum; $c=$y.Config
    $script:Logs=New-Object System.Collections.Generic.List[string]
    function Write-YumLog { param([string]$Message) $script:Logs.Add($Message) }
    function Write-YumLogException { param([string]$Context,$Exception) $script:Logs.Add(('ERROR {0}: {1}' -f $Context,$Exception.Message)) }
    function Update-YumConfigValue { param($Name,$Value) $script:Yum.Config[$Name]=$Value }

    # ---- 1: Epic (the worker's own functions, as they are in the product)
    $src=[IO.File]::ReadAllText((Join-Path $repo 'Core\TelemetryWorker.ps1')); $ast=[Management.Automation.Language.Parser]::ParseInput($src,[ref]$null,[ref]$null)
    $want='Get-YumEpicGameFolders','Get-YumEpicGame','Get-GameVerdict','Test-GameFolderPath','Test-UnrealGameName','Get-GameTitleFromPath'
    $fns=@($ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in $want },$true)); Assert-That ($fns.Count -eq $want.Count) 'The worker has the functions.'
    . ([scriptblock]::Create(($fns | ForEach-Object { $_.Extent.Text }) -join "`n"))
    $script:YumEpicFolders=$null; $script:YumEpicStamp=''; $script:YumEpicNext=[datetime]::MinValue
    $m=Join-Path $tmp 'Manifests'; New-Item -ItemType Directory -Path $m | Out-Null
    $put={ param($File,$Folder,$Title,[string[]]$Cat) [IO.File]::WriteAllText((Join-Path $m $File),(ConvertTo-Json -InputObject @{InstallLocation=$Folder;DisplayName=$Title;AppCategories=$Cat;LaunchExecutable='x.exe'}),$utf8) }
    & $put 'a.item' 'D:\Spiele\Private Folder' 'Hades II' @('public','games','applications')
    & $put 'b.item' 'E:/Epic Games/Celeste' 'Celeste (store name)' @('public','games')
    & $put 'c.item' 'C:\Users\Jane\Stuff\Control' "Control$([char]0x00AE) Ultimate Edition" @('games')
    & $put 'd.item' 'D:\Dev\UE_5.7' 'Unreal Engine' @('public','engines','engines/ue')
    & $put 'e.item' 'D:\Dev\Plug' 'A plug-in' @('games','plugins/engine')
    & $put 'f.item' 'D:\Dev\Addon' 'An add-on' @('games','addons')
    & $put 'g.item' 'D:\' 'A whole drive' @('games')
    [IO.File]::WriteAllText((Join-Path $m 'h.item'),'{ half a rec',$utf8); [IO.File]::WriteAllText((Join-Path $m 'i.item'),'',$utf8)
    $f=@(Get-YumEpicGameFolders -Path $m -Fresh)
    Assert-That ((@($f | ForEach-Object Title | Sort-Object) -join '|') -eq ((@('Celeste (store name)',"Control$([char]0x00AE) Ultimate Edition",'Hades II') | Sort-Object) -join '|')) ('Games only; no engine, plug-in, add-on, whole drive or broken record ({0}).' -f (@($f | ForEach-Object Title) -join ', '))
    $v=Get-GameVerdict -Name 'Hades2' -Path 'D:\Spiele\Private Folder\Ship\Hades2.exe' -EpicFolders $f; Assert-That ($v.IsGame -and $v.Title -ceq 'Hades II') ('Any folder: a game, with the store''s title ({0}).' -f $v.Title)
    $v=Get-GameVerdict -Name 'Control_DX12' -Path 'c:\users\jane\stuff\CONTROL\Control_DX12.exe' -EpicFolders $f; Assert-That ($v.IsGame -and $v.Title -ceq 'Control Ultimate Edition') 'Below C:\Users too: only the store''s title, no folder name, no trademark sign.'
    $v=Get-GameVerdict -Name 'Celeste' -Path 'E:\Epic Games\Celeste\Celeste.exe' -EpicFolders $f; Assert-That ($v.IsGame -and $v.Title -ceq 'Celeste') 'In an "Epic Games" folder the name stays what it was, so older results still match.'
    foreach($n in 'EpicGamesLauncher','EasyAntiCheat_EOS_Setup','CrashReportClient','UnityCrashHandler64'){ Assert-That (-not (Get-GameVerdict -Name $n -Path ('D:\Spiele\Private Folder\{0}.exe' -f $n) -EpicFolders $f).IsGame) ('{0} is not the game.' -f $n) }
    foreach($p in 'D:\Spiele\Private Folder 2\tool.exe','D:\Spiele\other.exe','D:\Dev\Plug\x.exe'){ $v=Get-GameVerdict -Name ([IO.Path]::GetFileNameWithoutExtension($p)) -Path $p -EpicFolders $f; Assert-That (-not $v.IsGame -and $v.Title -eq '') ('Not a game: {0}' -f $p) }
    $v=Get-GameVerdict -Name 'Secret-Win64-Shipping' -Path 'D:\Jane\Secret\Secret-Win64-Shipping.exe' -EpicFolders @(); Assert-That ($v.IsGame -and $v.Title -eq '') 'No store knows it: noticed, but without a name to share (#78).'
    Assert-That ($null -eq (Get-YumEpicGame -Path '' -Folders $f) -and $null -eq (Get-YumEpicGame -Path 'D:\x.exe' -Folders @())) 'No path, no records: nothing.'
    Assert-That (@(Get-YumEpicGameFolders -Path (Join-Path $tmp 'none') -Fresh).Count -eq 0) 'No Epic launcher: no error.'
    [void](Get-YumEpicGameFolders -Path $m -Fresh); & $put 'j.item' 'D:\New\Alan Wake 2' 'Alan Wake 2' @('games')
    Assert-That (@(Get-YumEpicGameFolders -Path $m).Count -eq 3 -and @(Get-YumEpicGameFolders -Path $m -Fresh).Count -eq 4) 'Read at most once a minute, and again when something was installed.'
    Assert-That ($src -match '\$v=Get-GameVerdict -Name \$p\.ProcessName -Path \$ip') 'The worker asks it for every new program.'

    # ---- 2: still running when YUMRAM closes
    $c.AutoDetectGames=$true; $t0=(Get-Date).AddMinutes(-12)
    $new={ param([double]$MinutesAgo=12,[bool]$Local=$false,[string]$Name='Test Game')
        $snap=[pscustomobject]@{Timestamp=(Get-Date);Memory=[pscustomobject]@{TotalGB=16.0;AvailableGB=5.0};CPU=10.0;GPU3D=0.0;Game=[pscustomobject]@{ProcessId=$PID;ProcessName='testgame';Title=$Name;Detected=$true}}
        Start-YumGameSession -Snapshot $snap -Name $Name -Now ((Get-Date).AddMinutes(-$MinutesAgo)); $s=$y.GameSession; $s['Confirmed']=$true; $s['Local']=$Local; $s['LastSeen']=Get-Date; $s['MissingSince']=$null; $s['CareOff']=$true }
    $run=Get-YumRunningGamePath; $all=Get-YumGameSessionPath
    & $new; $y['CommunityGamesPending']=$false
    Assert-That ((Save-YumRunningGame) -and (Test-Path -LiteralPath $run) -and -not (Test-Path -LiteralPath $all)) 'While it runs it is written down apart from the finished ones.'
    Assert-That (-not (Save-YumRunningGame) -and (Save-YumRunningGame -Now (Get-Date).AddSeconds(61))) 'Once a minute, not every second.'
    $y.GameSession=$null; $y.GameSessionLast=$null   # the PC is switched off here
    Assert-That (Restore-YumRunningGame) 'The next start saves it.'
    $l=@(Read-YumJsonList -Path $all); Assert-That ($l.Count -eq 1 -and $l[0].Name -eq 'Test Game' -and [double]$l[0].Minutes -ge 11.9 -and -not (Test-Path -LiteralPath $run) -and [bool]$y['CommunityGamesPending']) 'With its length, once, and the window hears about it.'
    Assert-That (@(Get-YumGameSessionsForSharing).Count -eq 1) 'It can be shared like any other.'
    Assert-That (-not (Restore-YumRunningGame) -and @(Read-YumJsonList -Path $all).Count -eq 1) 'Not saved twice.'
    & $new; [void](Save-YumRunningGame); Close-YumGameSessionState
    Assert-That (@(Read-YumJsonList -Path $all).Count -eq 2 -and -not (Test-Path -LiteralPath $run) -and -not (Restore-YumRunningGame)) 'A normal end, or closing YUMRAM: saved once, nothing left behind.'
    & $new -MinutesAgo 3 -Name 'Made Up'; $one=New-YumGameSessionRecord -Session $y.GameSession; $y.GameSession=$null; $y.GameSessionLast=$null
    Add-YumGameSessionRecord -Record $one -NotLast; Assert-That ($one.Name -eq 'Made Up' -and [double]$one.Minutes -ge 2.9 -and $null -eq $y.GameSessionLast -and @(Read-YumJsonList -Path $all | Where-Object Name -eq 'Made Up').Count -eq 1) 'One from before the start is kept, but is not "the game just played".'
    Add-YumGameSessionRecord -Record $one; Assert-That ($y.GameSessionLast -eq $one -and @(Read-YumJsonList -Path $all | Where-Object Name -eq 'Made Up').Count -eq 1) 'The same session twice is one entry.'
    & $new -Local $true; [void](Save-YumRunningGame); $y.GameSession=$null; [void](Restore-YumRunningGame)
    Assert-That (@(Get-YumGameSessionsForSharing).Count -eq 3 -and @(Get-YumGameSessionsKeptHere).Count -eq 1) 'A game that is never shared stays that way.'
    # D-041: "Your last 20 game sessions are kept on this PC, even when you don't share results."
    $shareWas=$c['CommunityShareResults']; $c['CommunityShareResults']=$false; [void](Remove-YumGameSessions)
    foreach($i in 1..25){ $g=$one.PSObject.Copy(); $g.Name='Game '+$i; $g.Started=(Get-Date).AddDays(-40+$i).ToString('o'); Add-YumGameSessionRecord -Record $g }
    $l=@(Read-YumJsonList -Path $all | ForEach-Object { [string]$_.Name }); Assert-That (($l -join ',') -eq ((6..25 | ForEach-Object { 'Game '+$_ }) -join ',') -and -not (Get-YumCommunityConfig).ShareResults) ('With sharing off the last 20 game sessions are kept on this PC ({0}).' -f $l.Count)
    $c['CommunityShareResults']=$shareWas
    & $new; [void](Save-YumRunningGame); Assert-That ([bool](Remove-YumGameSessions).Success -and -not (Test-Path -LiteralPath $run) -and -not (Test-Path -LiteralPath $all)) '"Delete saved game sessions" takes it too.'
    $y.GameSession['NextKeep']=$null; [void](Save-YumRunningGame); $c.AutoDetectGames=$false
    Assert-That (-not (Save-YumRunningGame -Now (Get-Date).AddMinutes(5))) 'Detecting off: nothing more is written.'
    $y.GameSession=$null; Assert-That (-not (Restore-YumRunningGame) -and -not (Test-Path -LiteralPath $run) -and -not (Test-Path -LiteralPath $all)) 'Detecting off at the next start: it is thrown away, not saved.'
    $c.AutoDetectGames=$true; & $new; [void](Save-YumRunningGame); $c.AutoDetectGames=$false
    Update-YumGameState -Snapshot ([pscustomobject]@{Memory=[pscustomobject]@{TotalGB=16.0;AvailableGB=5.0};CPU=1.0;GPU3D=0.0;Game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Title='';Detected=$false}})
    Assert-That ($null -eq $y.GameSession -and -not (Test-Path -LiteralPath $run)) 'Turned off during a game: the written-down part goes at once.'
    $c.AutoDetectGames=$true
    & $new -MinutesAgo 0.6; Assert-That (-not (Save-YumRunningGame)) 'Under a minute: nothing to keep.'; $y.GameSession=$null
    & $new; $y.GameSession['Confirmed']=$false; Assert-That (-not (Save-YumRunningGame)) 'Not yet counted as a game: nothing is written.'; $y.GameSession=$null
    foreach($bad in '{ half','[]','{"Name":"","Minutes":5,"Started":"2026-12-22T10:00:00Z"}','{"Name":"X","Minutes":5,"Started":"yesterday"}'){ [IO.File]::WriteAllText($run,$bad,$utf8); Assert-That (-not (Restore-YumRunningGame) -and -not (Test-Path -LiteralPath $run) -and -not (Test-Path -LiteralPath $all)) ('A damaged record is dropped: {0}' -f $bad) }
    Remove-YumRunningGame
    $mw=[IO.File]::ReadAllText((Join-Path $repo 'UI\MainWindow.ps1'))
    Assert-That ($mw.IndexOf('Restore-YumRunningGame') -gt 0 -and $mw.IndexOf('Restore-YumRunningGame') -lt $mw.IndexOf('try{Start-YumControllerWorker}catch{')) 'At the start it is picked up before a new game can begin.'
    Assert-That ($mw -match 'Restore-YumGameCpuProfiles -Reason ''YUMRAM closed''\)\}catch\{\};try\{Close-YumGameSessionState\}catch\{\}') 'Closing the window ends the session once nothing else works on it.'

    # ---- 3: the reason, in plain words
    $now=[datetime]::UtcNow; $rec=New-Object psobject -Property @{Name='Test Game';Started=$now.AddMinutes(-30).ToString('o');Minutes=20.0;Local=$false}
    $reset={ foreach($k in 'CommunityGamesSentThrough','CommunityShareFrom','CommunitySendDay','CommunitySendCount','CommunityLastGamesSendAt','CommunityLastSharedAt','CommunityLastSharedWhat','CommunityLastProblem','CommunityLastProblemAt'){ $c[$k]=$null }
        $c['CommunityShareResults']=$true; $c['CommunityEndpoint']='https://example.invalid/x'; $c['CommunityFirstSendNotice']=$true; $c['CommunityGamesListVersion']=99; $rec.Name='Test Game'; $rec.Minutes=20.0; $rec.Local=$false; $y.GameSessionLast=$rec }
    $code={ (Get-YumGameWaitCode -Session $rec -Now $now).Code }
    & $reset; Assert-That ((& $code) -eq 'next') 'Ready to go.'
    & $reset; $c['CommunityShareResults']=$false; Assert-That ((& $code) -eq '') 'Sharing off: the switch says it, nothing else does.'
    & $reset; $c['CommunityGamesSentThrough']=$rec.Started; Assert-That ((& $code) -eq '') 'Already shared: nothing to say.'
    & $reset; $c['CommunityShareFrom']=$now.ToString('o'); Assert-That ((& $code) -eq 'before') 'Played before sharing was on.'
    & $reset; $rec.Minutes=0.7; Assert-That ((& $code) -eq 'short') 'Under a minute.'
    & $reset; $rec.Local=$true; Assert-That ((& $code) -eq 'unknown') 'Not from a store, not known.'
    & $reset; $rec.Name=('Game of '+(@(Get-YumPersonalWords)+@('users') | Select-Object -First 1)); Assert-That ((& $code) -eq 'personal') 'The name holds the Windows or PC name.'
    & $reset; $c['CommunityFirstSendNotice']=$false; Assert-That ((& $code) -eq 'notice') 'The first-send notice comes first.'
    & $reset; $c['CommunitySendDay']=$now.ToString('yyyy-MM-dd'); $c['CommunitySendCount']=$script:YumCommunityDailySends; Assert-That ((& $code) -eq 'daily') 'Enough for today.'
    & $reset; $c['CommunityLastGamesSendAt']=$now.AddMinutes(-2).ToString('o'); Assert-That ((& $code) -eq 'gap') 'The 10 minutes between two sends.'
    foreach($k in 'before','short','unknown','personal','daily','gap'){ $t=Get-YumGameWaitText -Code $k -Name 'Test Game'; Assert-That ($t.Length -gt 20 -and $t -match '\.$' -and $t -notmatch '(?i)session|payload|server|null|error|library title') ('A plain sentence for "{0}": {1}' -f $k,$t) }
    Assert-That ((Get-YumGameWaitText -Code 'personal' -Name 'Secret') -notmatch 'Secret' -and (Get-YumGameWaitText -Code '') -eq '' -and (Get-YumGameWaitText -Code 'next' -Name 'X') -eq '' -and (Get-YumGameWaitText -Code 'notice' -Name 'X') -eq '' -and (Get-YumGameWaitText -Code 'short') -like 'Your last game*') 'A personal name is not repeated; nothing to say stays empty.'
    & $reset; $rec.Local=$true; Assert-That ((Get-YumCommunityShareStatusText) -match '"Test Game" stays on this PC') 'Settings shows it under the switch.'
    $c.AutoDetectGames=$false; Assert-That ((Get-YumCommunityShareStatusText) -notmatch 'Test Game') 'Detecting off: Settings gives that reason, and names no game.'; $c.AutoDetectGames=$true

    # ---- 4: what waited goes out at the next start, not only after the next game
    & $reset; $rec.Started=[datetime]::UtcNow.AddMinutes(-30).ToString('o'); [IO.File]::WriteAllText($all,(ConvertTo-Json -InputObject @($rec) -Depth 4),$utf8)
    $y['CommunityGamesPending']=$false; $y['CommunityGamesNextTry']=[datetime]::MinValue
    Assert-That ((Request-YumWaitingGamesAtStart) -and [bool]$y['CommunityGamesPending'] -and ([datetime]$y['CommunityGamesNextTry']) -gt [datetime]::UtcNow.AddSeconds(90)) 'A saved, unsent game is sent soon after the start.'
    $y['CommunityGamesPending']=$false; $c['CommunityShareResults']=$false; Assert-That (-not (Request-YumWaitingGamesAtStart) -and -not [bool]$y['CommunityGamesPending']) 'Sharing off or never answered: nothing is sent and nobody is asked at the start.'
    & $reset; $c['CommunityGamesSentThrough']=$rec.Started; Assert-That (-not (Request-YumWaitingGamesAtStart)) 'Already shared: not sent again.'
    & $reset; $c['CommunityShareFrom']=[datetime]::UtcNow.ToString('o'); Assert-That (-not (Request-YumWaitingGamesAtStart)) 'Played before sharing was turned on: never sent.'
    & $reset; $rec.Local=$true; [IO.File]::WriteAllText($all,(ConvertTo-Json -InputObject @($rec) -Depth 4),$utf8); Assert-That (-not (Request-YumWaitingGamesAtStart)) 'A game that stays on this PC is not waiting.'
    Assert-That ($mw.IndexOf('Request-YumWaitingGamesAtStart') -gt $mw.IndexOf('Restore-YumRunningGame')) 'The start looks after the interrupted game was saved.'
    $e=@($script:Logs | Where-Object { $_ -like 'ERROR *' -and $_ -notlike '*could not be read*' }); Assert-That ($e.Count -eq 0) ('No errors in the log: {0}' -f ($e -join ' | '))
}finally{ $script:Yum.GameSession=$null; $script:Yum.GameSessionLast=$null; $script:Yum.ConfigDirectory=$savedDir; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'GameNotSharedTest passed: Epic games in any folder, no session lost on closing, and a reason in plain words.'
