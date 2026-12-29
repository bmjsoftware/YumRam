#requires -Version 5.1
# QA, 29 Dec 2026: the steps of a text about settings that weren't kept, followed on a screen, on the published 5.29.2.
# GITHUB'S MACHINES ONLY. It stops at once anywhere else. No app code is built or changed. NOTHING IS SENT: no game runs here, and this copy has
# no address of a results server in its settings (checked again before and after).
#   W0  control: "About" says that update checks and sharing are on, as in the settings file
#   W1  both are switched off while another program has the settings file open: the page says it is saved. (A click on the sharing box saves at once,
#       so the file is open before that. The boxes are switched by Windows' own way for programs, not by a mouse click.)
#   W2  step 1: "Exit YUMRAM" from the icon next to the clock
#   W3  steps 2 and 3: YUMRAM is opened again, "About", "ON THIS PC NOW": the lines say that both are on again
#   P1  answer by the published program's own functions, called by this test: which games would it pick for sending now? One made-up game,
#       started after the switch was set to off in W1. It is in a file of this test only; YUMRAM doesn't see it there.
#   W4  set again in Settings, "Apply", nothing in the way
#   W5  steps 1 to 3 once more: the lines say that both are off
#   P2  control: after a save that worked, the same made-up game is not picked
#   S1  for our page about shared results: with sharing off, the made-up game is put into YUMRAM's own list, YUMRAM is started, Settings > Privacy and data,
#       "See what is shared...": the window shows the processor, the graphics card and the game; "Show the exact text that is sent", "Copy": the
#       same is in the copied text. This window can only be closed; it has no way to send. A fault here doesn't touch the rows above.
param([Parameter(Mandatory=$true)][string]$Out,[string]$Tag='v5.29.2')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
$Out=(Resolve-Path -LiteralPath $Out).Path; $Part='SettingsWalk'
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0; $script:Notes=0; $script:Pids=@(); $script:Hold=$null
function Import-From([string]$File,[string[]]$Names,[switch]$Types){
    $f=Join-Path $PSScriptRoot $File; $tk=$null; $er=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$tk,[ref]$er); if($er.Count){ throw "$File does not parse" }
    $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
    foreach($n in $Names){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in $File" }; $x.Extent.Text }
    if($Types){ foreach($l in [IO.File]::ReadAllLines($f)){ if($l -match '^Add-Type '){ $l } } }
}
foreach($t in @(Import-From 'GuardStatus5290.ps1' @('Say','Result','Invoke-Native','Read-LogShared','Get-WindowAnswer','Find-All','Move-Pointer','Move-PointerToTaskbar','Find-SecurityButton') -Types)){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SecurityPage5293.ps1' @('Note','Finish','Set-Config','Stop-Yum','Start-Yum','Invoke-El'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'IdentifyServices.ps1' @('Get-El','Install-Qa','Get-Text'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'PagesA.ps1' @('New-Cond','Save-Screen','Select-Row'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SettingsSteps5290.ps1' @('Get-YumProcs'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'SettingsKept5292.ps1' @('Push-Apply','Block-File','Free-File'))){ . ([scriptblock]::Create($t)) }
foreach($t in @(Import-From 'StartHunt.ps1' @('Clean','Wide','Exit-ByTray'))){ . ([scriptblock]::Create($t)) }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$pics=Join-Path $Out 'pictures'; New-Item -ItemType Directory -Path $pics -Force | Out-Null
$AE=[Windows.Automation.AutomationElement]; $TS=[Windows.Automation.TreeScope]; $CT=[Windows.Automation.ControlType]
$dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $copy='BMJ Software\YUMRAM NoPrompt'; $cfg=Join-Path $dir 'config.json'
function Get-Saved([string]$Name){
    $fs=New-Object IO.FileStream($cfg,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]'ReadWrite, Delete')); try{ $c=(New-Object IO.StreamReader($fs)).ReadToEnd() | ConvertFrom-Json }finally{ $fs.Dispose() }
    if($null -eq $c.PSObject.Properties[$Name]){ return '(not there)' }; return $(if([bool]$c.$Name){ 'on' }else{ 'off' })
}
# Settings, then the page with that name in the list on the left; a heading on it has to be there.
function Open-Part([string]$Name,[string]$Heading){
    $g=$null
    foreach($type in $CT::ListItem,$CT::TabItem){ if(-not $g){ $g=$script:Win.FindFirst($TS::Descendants,(New-Object Windows.Automation.AndCondition((New-Cond $AE::NameProperty $Name),(New-Cond $AE::ControlTypeProperty $type)))) } }
    if(-not $g){ throw "no '$Name' in Settings" }; Select-Row $g; Start-Sleep 3
    if(-not $script:Win.FindFirst($TS::Descendants,(New-Cond $AE::NameProperty $Heading))){ throw "the page '$Name' has no '$Heading'" }; Say ('on the page "{0}": "{1}"' -f $Name,$Heading)
}
function Set-Off([string]$Id,[string]$Reads){
    $b=Get-El $Id; if(-not $b){ throw "no box $Id" }; if([string]$b.Current.Name -notlike ($Reads+'*')){ throw ('the box reads "{0}"' -f $b.Current.Name) }
    $p=[Windows.Automation.TogglePattern]$b.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern); if([string]$p.Current.ToggleState -eq 'On'){ $p.Toggle(); Start-Sleep 2 }
    $p=[Windows.Automation.TogglePattern](Get-El $Id).GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern); if([string]$p.Current.ToggleState -ne 'Off'){ throw "the box $Id is not off" }; Say ('box "{0}" is off' -f $Reads)
}
function Set-BothOff{
    Invoke-El (Get-El 'Settings'); Start-Sleep 8
    Open-Part 'Privacy and data' 'Game results'; Set-Off 'CommunityShareResults' 'Share my game results'
    Open-Part 'General' 'Updates'; Set-Off 'UpdateCheckEnabled' 'Check GitHub for a new YUMRAM'
}
# The published program's own choice of games, with the settings file as it is now and one made-up game.
function Get-Picked([datetime]$Started){
    $own=Join-Path $Out 'pick'; New-Item -ItemType Directory -Path $own -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $own 'game-sessions.json'),('[{{"Name":"QA made-up game","Started":"{0}","Minutes":30,"Local":false}}]' -f $Started.ToString('o')))
    $c=@{}; foreach($p in ([IO.File]::ReadAllText($cfg) | ConvertFrom-Json).PSObject.Properties){ $c[$p.Name]=$p.Value }
    $script:Yum=@{Config=$c;ConfigDirectory=$own}
    $need=@{'Core\Community.ps1'=@('Get-YumGamesShareSince','Get-YumGameSessionsForSharing','Test-YumGameSessionShareable','Test-YumHasField','Get-YumFieldNames');'Core\Games.ps1'=@('Get-YumGameSessionPath','Read-YumJsonList')}
    foreach($k in $need.Keys){
        $tk=$null; $er=$null; $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $dir $k),[ref]$tk,[ref]$er); $have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
        foreach($n in $need[$k]){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n in the published $k" }; . ([scriptblock]::Create($x.Extent.Text)) }
    }
    $since=[string](Get-YumGamesShareSince); $n=@(Get-YumGameSessionsForSharing -Since $since).Count
    Say ('the published functions: games count from "{0}", games picked: {1}' -f $since,$n); return $n
}
# The window that shows what is shared (it hangs under YUMRAM's window or under the desktop).
function Find-ShareWindow{
    $c=New-Cond $AE::NameProperty 'YUMRAM - Help make games run better'
    foreach($p in $script:Pids){ foreach($w in @($AE::RootElement.FindAll($TS::Children,(New-Cond $AE::ProcessIdProperty ([int]$p))))){ if([string]$w.Current.Name -ceq 'YUMRAM - Help make games run better'){ return $w }; $q=$w.FindFirst($TS::Descendants,$c); if($q){ return $q } } }
    return $null
}
function Test-WhatIsShared{
    if((Get-Saved 'CommunityShareResults') -ne 'off' -or -not (Test-NoServer)){ throw 'sharing is not off, or there is the address of a server' }
    Stop-Yum
    $one=[ordered]@{Name='QA made-up game';Started=(Get-Date).AddHours(-1).ToString('o');Minutes=30;StartAvailableGB=8;MinAvailableGB=6;TopUps=1;FreedGB=1;CpuAvg=20;CpuMax=50;GpuMax=60;PowerMode='Balanced';OnBattery=$false;CareLevel='Balanced';Local=$false}
    [IO.File]::WriteAllText((Join-Path $dir 'game-sessions.json'),('['+($one | ConvertTo-Json -Compress)+']'))
    Start-Yum; Invoke-El (Get-El 'Settings'); Start-Sleep 8; Open-Part 'Privacy and data' 'Game results'
    $b=Get-El 'CommunityShareNow'; if(-not $b){ throw 'no button for what is shared' }; Say ('the button reads "{0}"' -f $b.Current.Name); Invoke-El $b; Start-Sleep 6
    $w=Find-ShareWindow; if(-not $w){ throw 'the window did not open' }; Save-Screen '4-what-is-shared'
    $names=@(foreach($e in @($w.FindAll($TS::Descendants,(New-Cond $AE::ControlTypeProperty $CT::Text)))){ ([string]$e.Current.Name) -replace '^: ','' }); $cpu=''; $gpu=''
    for($i=0;$i -lt $names.Count-1;$i++){ if($names[$i] -ceq 'CPU' -and -not $cpu){ $cpu=$names[$i+1] }; if($names[$i] -ceq 'Graphics card' -and -not $gpu){ $gpu=$names[$i+1] } }
    $game=[bool]@($names | Where-Object { $_ -like '*QA made-up game*' }).Count; Say ('the window shows: CPU "{0}", Graphics card "{1}", the game: {2}' -f $cpu,$gpu,$game)
    $x=$w.FindFirst($TS::Descendants,(New-Cond $AE::AutomationIdProperty 'ExactBox')); if(-not $x){ throw 'no "Show the exact text that is sent"' }
    ([Windows.Automation.ExpandCollapsePattern]$x.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern)).Expand(); Start-Sleep 2
    $k=$w.FindFirst($TS::Descendants,(New-Cond $AE::AutomationIdProperty 'CopyExact')); if(-not $k){ throw 'no "Copy"' }
    [Windows.Forms.Clipboard]::Clear(); Invoke-El $k; Start-Sleep 2; $copied=[string][Windows.Forms.Clipboard]::GetText(); Save-Screen '5-exact-text'
    $in=($cpu -and $copied.Contains($cpu) -and $copied.Contains('QA made-up game') -and (-not $gpu -or $copied.Contains($gpu)))
    Result 'S1' ([bool]$cpu -and [bool]$gpu -and $game -and $in) ('the window shows processor: {0}, graphics card: {1}, game: {2}; copied text: {3} characters, holds the same: {4}' -f [bool]$cpu,[bool]$gpu,$game,$copied.Length,[bool]$in)
}
function Test-NoServer{ $c=[IO.File]::ReadAllText($cfg) | ConvertFrom-Json; return [string]::IsNullOrWhiteSpace([string]$c.CommunityEndpoint) }
# "About": the heading, and the line below it.
function Read-Now{
    $b=Get-El 'About'; if(-not $b){ throw 'no "About"' }; Say ('the button reads "{0}"' -f $b.Current.Name); Invoke-El $b; Start-Sleep 6
    $h=$script:Win.FindFirst($TS::Descendants,(New-Cond $AE::NameProperty 'ON THIS PC NOW')); if(-not $h){ throw 'the page has no "ON THIS PC NOW"' }
    foreach($w in 'Privacy','ON THIS PC NOW'){ $x=$script:Win.FindFirst($TS::Descendants,(New-Cond $AE::NameProperty $w)); Say ('"{0}": {1}' -f $w,$(if(-not $x){ 'not found' }elseif($x.Current.IsOffscreen){ 'on the page, but only after scrolling down' }else{ 'on the screen without scrolling' })) }
    $raw=Get-Text 'PrivacyState'; $t=Wide $raw; Say ('below it, {0} line(s): "{1}"' -f @($raw -split "\r?\n").Count,($raw -replace "\r?\n",' / ')); return $t
}
function Test-Line([string]$Text,[string]$Want){ return ($Text -match ('update checks {0}\b' -f $Want) -and $Text -match ('sharing your game results {0}\b' -f $Want)) }
function Step-One([string]$Id){ $said=Exit-ByTray ([int[]]$script:Pids); Result $Id ($said -like 'PASS*') ('step 1: {0}' -f $said); if($said -notlike 'PASS*'){ throw 'NO RESULT: step 1 was not followed' } }
try{
    $os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}; published {2}' -f $os.Caption,$os.BuildNumber,$Tag)
    $v=$Tag.TrimStart('v'); $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/$Tag" }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
    $d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download $Tag --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
    $file=Join-Path $d $n; if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $sha){ throw 'not the published file' }
    Say ('DOWNLOADS: 1 installer of {0} by this job' -f $v)
    Install-Qa $file; Set-Config @{UpdateCheckEnabled=$true;CommunityShareResults=$true;CommunityShareAsked=$true;CommunityGamesListVersion=2;CommunityEndpoint='';CommunityEndpoint5287=$true;Logging=$true}; Start-Yum
    if(-not (Test-NoServer)){ throw 'NO RESULT: the settings hold the address of a server' }
    $t=Read-Now; Result 'W0' (Test-Line $t 'on') ('at first: file: update check {0}, sharing {1}; the line: "{2}"' -f (Get-Saved 'UpdateCheckEnabled'),(Get-Saved 'CommunityShareResults'),$t)
    if(-not (Test-Line $t 'on')){ throw 'NO RESULT: both were not on at first' }

    Block-File; Set-BothOff; $said=Push-Apply; Save-Screen '1-said-saved'
    Result 'W1' ($said -match 'saved' -and (Get-Saved 'UpdateCheckEnabled') -eq 'on' -and (Get-Saved 'CommunityShareResults') -eq 'on') ('the page says "{0}"; in the file: update check {1}, sharing {2}' -f $said,(Get-Saved 'UpdateCheckEnabled'),(Get-Saved 'CommunityShareResults'))
    $game=Get-Date; Start-Sleep 5
    Step-One 'W2'; Free-File
    Start-Yum; $t=Read-Now; Save-Screen '2-about'; Result 'W3' (Test-Line $t 'on') ('steps 2 and 3: the line shows that both are on again: "{0}"' -f $t)
    $n=Get-Picked $game; Result 'P1' ((Get-Saved 'CommunityShareResults') -eq 'on' -and $n -eq 1) ('sharing is {0} in the file, and of 1 game played after it was switched off, {1} would be picked for sending' -f (Get-Saved 'CommunityShareResults'),$n)

    Set-BothOff; $said=Push-Apply; Result 'W4' ($said -match 'saved' -and (Get-Saved 'UpdateCheckEnabled') -eq 'off' -and (Get-Saved 'CommunityShareResults') -eq 'off') ('set again: the page says "{0}"; in the file: update check {1}, sharing {2}' -f $said,(Get-Saved 'UpdateCheckEnabled'),(Get-Saved 'CommunityShareResults'))
    $n=Get-Picked $game; Result 'P2' ((Get-Saved 'CommunityShareResults') -eq 'off' -and $n -eq 0) ('after a save that worked: sharing is {0} in the file, games picked: {1}' -f (Get-Saved 'CommunityShareResults'),$n)
    Step-One 'W5-1'; Start-Yum; $t=Read-Now; Save-Screen '3-about-again'; Result 'W5' (Test-Line $t 'off') ('steps 1 to 3 once more: "{0}"' -f $t); Say ('no address of a server in the settings at the end: {0}' -f (Test-NoServer))
    try{ Test-WhatIsShared }catch{ Result 'S1' $false ('not followed: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error-s1' }
}catch{ Result 'WHOLE' $false ('error: {0} (line {1})' -f $_.Exception.Message,$_.InvocationInfo.ScriptLineNumber); Save-Screen 'error' }finally{ Free-File }
$ran=@($script:Rows).Count; Result 'END' ($ran -eq 10) ('rows run / rows planned: {0} / 10' -f $ran)
Say ('pictures: {0}, not looked at yet' -f @(Get-ChildItem $pics).Count); Stop-Yum; Finish
