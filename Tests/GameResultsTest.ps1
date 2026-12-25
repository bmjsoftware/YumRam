#requires -Version 5.1
# 5.28.9 (CEO, group I1-I4, release blockers): shared game results are professional and safe.
#  I1  the graphics chip games run on: one rule (Select-YumFastGpu) for the Game page and shared results.
#  I2  one game under one name: a starter and its "-Win64-Shipping" program are one row, minutes ADDED, here and when
#      old split results are combined.
#  I3  installed memory (16, not 15); the CPU's display name cleaned (CpuKey unchanged); unmeasured values left out;
#      a PC = CPU key + memory group + laptop, so one PC before and after these fixes counts once.
#  I4  the new values: rounded numbers and fixed choices only; the app's and the server's checks; asked once again.
# Stand-ins only: nothing is sent, no file outside a temp folder.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false; $script:Yum.Config['CommunityEndpoint']=''
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-gameresults-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$savedDir=$script:Yum.ConfigDirectory
try{
    $script:Yum.ConfigDirectory=$tmp
    # ---- I1: this PC's two chips, in the order Windows lists them (QA)
    $pc=@([pscustomobject]@{Name='AMD Radeon(TM) Graphics';MemoryBytes=512MB},[pscustomobject]@{Name='NVIDIA GeForce RTX 3060 Laptop GPU';MemoryBytes=4GB})
    Assert-That ((Select-YumFastGpu -Gpus $pc).Name -eq 'NVIDIA GeForce RTX 3060 Laptop GPU') 'A laptop: the NVIDIA chip, not the built-in Radeon listed first.'
    Assert-That ((Get-YumCommunityGpuName -Gpus $pc) -eq 'NVIDIA GeForce RTX 3060 Laptop GPU') 'Shared results name the same chip.'
    $chk=Get-YumGameGpuCheck -ExePath '' -Gpus $pc
    Assert-That ($null -ne $chk -and $chk.Gpu -eq 'NVIDIA GeForce RTX 3060 Laptop GPU' -and $chk.State -eq 'Unknown') 'The Game page''s graphics check uses the same chip.'
    $mk={ param([string[]]$n) @($n | ForEach-Object { [pscustomobject]@{Name=$_;MemoryBytes=0} }) }
    Assert-That ((Select-YumFastGpu -Gpus (& $mk 'AMD Radeon 780M Graphics','AMD Radeon RX 7600M XT')).Name -eq 'AMD Radeon RX 7600M XT') 'AMD: only a Radeon RX / Pro counts.'
    Assert-That ((Select-YumFastGpu -Gpus (& $mk 'Intel(R) UHD Graphics','Intel(R) Arc(TM) A770 Graphics')).Name -eq 'Intel(R) Arc(TM) A770 Graphics') 'Intel Arc A-series counts.'
    Assert-That ($null -eq (Select-YumFastGpu -Gpus (& $mk 'AMD Radeon(TM) Graphics','Intel(R) Iris(R) Xe Graphics','AMD Radeon Vega 8 Graphics','Intel(R) Arc(TM) 140V GPU'))) 'Built-in chips never count.'
    Assert-That ((Select-YumFastGpu -Gpus @([pscustomobject]@{Name='NVIDIA GeForce GTX 1650';MemoryBytes=4GB},[pscustomobject]@{Name='NVIDIA GeForce RTX 4090';MemoryBytes=24GB})).Name -eq 'NVIDIA GeForce RTX 4090') 'Ties: the most dedicated memory.'
    Assert-That ((Get-YumCommunityGpuName -Gpus (& $mk 'Intel(R) UHD Graphics 620')) -eq 'Intel UHD Graphics 620') 'A PC with one built-in chip shares that one.'
    Assert-That (@(Get-YumGpuList).Count -ge 1) 'The graphics list reads this PC.'

    # ---- I2: the three real pairs, plus anti-cheat suffixes
    $ses={ param($name,$mins,[hashtable]$x=@{}) $o=[ordered]@{Name=$name;Local=$false;Started=(Get-Date).AddHours(-1).ToString('o');Minutes=$mins;StartAvailableGB=8.2;MinAvailableGB=3.1;TopUps=1;FreedGB=0.4;CpuAvg=30;CpuMax=70;GpuMax=90;MaxTempC=80;Priority='Raised';OnBattery=$false;GpuState='Good';CareLevel='Balanced'}; foreach($k in $x.Keys){ $o[$k]=$x[$k] }; [pscustomobject]$o }
    $machine=[pscustomobject]@{Cpu='AMD Ryzen 7 5800H with Radeon Graphics';CpuKey=(Get-YumCpuKey 'AMD Ryzen 7 5800H with Radeon Graphics');Cores=8;Threads=16;Hybrid=$false;Laptop=$true;Windows='Windows 11 build 26300'}
    $pairs=@(@('Marvel','Marvel-Win64-Shipping','Marvel Rivals'),@('Dreadmoor','Dreadmoor-Win64-Shipping','Dreadmoor'),@('LightyearFrontier','FarMech-Win64-Shipping','Lightyear Frontier'),@('SomeGame','SomeGame_BE','SomeGame'),@('Other','Other_EAC','Other'))
    foreach($p in $pairs){
        $pl=New-YumGameSessionsPayload -Sessions @((& $ses $p[0] 11),(& $ses $p[1] 7),(& $ses $p[1] 5)) -Machine $machine -Gpu 'X' -RamGB 16
        $g=@($pl.Games)
        Assert-That ($g.Count -eq 1 -and $g[0].Game -eq $p[2] -and $g[0].Sessions -eq 3 -and $g[0].Minutes -eq 23) ('{0} + {1} = one game "{2}", minutes added ({3})' -f $p[0],$p[1],$p[2],(ConvertTo-Json $g -Compress))
    }
    Assert-That ((Get-YumGameShownName -ProcessName 'Marvel') -eq 'Marvel Rivals' -and (Get-YumGameShownName -ProcessName 'Marvel-Win64-Shipping' -Title 'MarvelRivals') -eq 'Marvel Rivals') 'The Game page shows the same name as shared results (Marvel Rivals).'
    # old split results merge when combined, minutes ADDED
    $sub={ param($cpu,$games,[int]$ram=16,$gpu='G',[bool]$lap=$true) [pscustomobject]@{Schema=1;Kind='yumram-game-sessions';App='5.28.8';Day='2026-12-12';Machine=[pscustomobject]@{Cpu=$cpu;CpuKey=$cpu.ToLower();Cores=8;Threads=16;Hybrid=$false;Laptop=$lap;Windows='Windows 11 build 26100';Gpu=$gpu;RamGB=$ram};Games=@($games)} }
    $row={ param($n,$m) [pscustomobject]@{Game=$n;CareLevel='Balanced';Sessions=1;Minutes=$m;CpuAvg=40;CpuMax=80;GpuMax=99;LowestFreeGB=2.0;TopUps=1;HottestC=80;OnBattery=$false} }
    $subs=@((& $sub 'CPU A' @((& $row 'Marvel' 60),(& $row 'Marvel-Win64-Shipping' 30))),(& $sub 'CPU B' @((& $row 'Marvel-Win64-Shipping' 60))),(& $sub 'CPU C' @((& $row 'Marvel' 30))))
    $kn=@(New-YumGameKnowledge -Submissions $subs)
    Assert-That ($kn.Count -eq 1 -and $kn[0].Game -eq 'Marvel Rivals' -and [int]$kn[0].Pcs -eq 3 -and [double]$kn[0].Hours -eq 3.0 -and [double]$kn[0].TopUpsPerHour -eq 1.33) ('Old split rows merge, minutes and top-ups added: {0}' -f (ConvertTo-Json $kn -Compress))
    Assert-That ($null -ne (Get-YumCommunityGameInfo -Game 'Marvel-Win64-Shipping' -TotalGB 15.4 -Doc ([pscustomobject]@{Schema=1;Games=@($kn | ForEach-Object { [pscustomobject]$_ })}))) 'The combined row is found under either name.'

    # ---- I3: installed memory, the CPU's name, nothing unmeasured, one PC
    Assert-That ((Get-YumInstalledRamGB -Modules @(8GB,8GB)) -eq 16 -and (Get-YumInstalledRamGB -Modules @() -Visible (15.42*1GB)) -eq 15 -and (Get-YumInstalledRamGB -Modules @() -Visible 0) -eq 0) 'Installed memory: the modules (16), else the usable amount, else 0.'
    Assert-That ((Get-YumInstalledRamGB) -ge 1) 'Installed memory reads this PC.'
    Assert-That ((ConvertTo-YumCpuDisplayName 'AMD Ryzen 7 5800H with Radeon Graphics') -eq 'AMD Ryzen 7 5800H' -and (ConvertTo-YumCpuDisplayName 'Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz') -eq 'Intel Core i7-9750H' -and (ConvertTo-YumCpuDisplayName 'AMD Ryzen 5 3600 6-Core Processor') -eq 'AMD Ryzen 5 3600 6-Core Processor') 'The CPU''s shown name is cleaned like the graphics name.'
    $pl=New-YumGameSessionsPayload -Sessions @((& $ses 'Game1' 20 @{MinAvailableGB=0;StartAvailableGB=0;CpuMax=$null;MaxTempC=$null})) -Machine $machine -Gpu '' -RamGB 0
    $j=(ConvertTo-YumCommunityText -Payload $pl) | ConvertFrom-Json
    Assert-That ($j.Machine.Cpu -eq 'AMD Ryzen 7 5800H' -and $j.Machine.CpuKey -eq 'amd ryzen 7 5800h with radeon graphics') 'Cpu is cleaned, CpuKey stays exactly as before (old and new results group).'
    $mn=@($j.Machine.PSObject.Properties.Name); $gn=@($j.Games[0].PSObject.Properties.Name)
    Assert-That (-not ($mn -contains 'Gpu') -and -not ($mn -contains 'RamGB')) 'A graphics name or memory size that could not be read is left out, not sent as "" or 0.'
    Assert-That (-not ($gn -contains 'LowestFreeGB') -and -not ($gn -contains 'StartFreeGB') -and -not ($gn -contains 'CpuMax') -and -not ($gn -contains 'HottestC')) ('Unmeasured game values are left out: {0}' -f ($gn -join ','))
    Assert-That ((Test-YumGameSessionsPayload -Payload $pl) -eq '') 'A result with values left out passes the check.'
    $before=& $sub 'CPU A' @((& $row 'Dreadmoor' 60)) 15 'AMD Radeon Graphics'
    $after=& $sub 'CPU A' @((& $row 'Dreadmoor' 60)) 16 'NVIDIA GeForce RTX 3060 Laptop GPU'
    Assert-That (@(New-YumGameKnowledge -Submissions @($before,$after,(& $sub 'CPU B' @((& $row 'Dreadmoor' 60))))).Count -eq 0) 'This PC before and after the I1/I3 fixes is one PC: 2 PCs never make a row.'
    Assert-That (@(New-YumGameKnowledge -Submissions @($before,$after,(& $sub 'CPU B' @((& $row 'Dreadmoor' 60))),(& $sub 'CPU C' @((& $row 'Dreadmoor' 60))))).Count -eq 1) 'A third different PC makes the row.'

    # ---- I4: the new values
    Assert-That ((ConvertTo-YumHalfStep 9.24) -eq 9.0 -and (ConvertTo-YumHalfStep 9.25) -eq 9.5 -and (ConvertTo-YumFiveStep 87.4) -eq 85 -and (ConvertTo-YumFiveStep 87.5) -eq 90 -and (ConvertTo-YumFiveStep 130) -eq 100) 'Rounding steps: 0.5 GB and 5 %.'
    Assert-That ((Test-YumHasField ([ordered]@{A=1}) 'A') -and (Test-YumHasField ([pscustomobject]@{B=$null}) 'B') -and -not (Test-YumHasField ([pscustomobject]@{B=1}) 'C') -and @(Get-YumFieldNames $null).Count -eq 0 -and (@(Get-YumFieldNames ([ordered]@{X=1;Y=2})) -join ',') -eq 'X,Y') 'Field checks work on saved (JSON) and built results alike.'
    Assert-That ((Get-YumCommunityGameTitle -Names @('helldivers2','helldivers2')) -eq 'helldivers2' -and (Get-YumCommunityGameTitle -Names @('Proj-Win64-Shipping','Proj Game')) -eq 'Proj Game' -and (Get-YumCommunityGameTitle -Names @('Proj-Win64-Shipping')) -eq 'Proj' -and (Get-YumCommunityGameTitle -Names @()) -eq '') 'Get-YumCommunityGameTitle: the known name, a folder title, else the program name without its suffix.'
    $now=Get-Date
    $s4=@((& $ses 'Game4' 30 @{Started=$now.AddHours(-3).ToString('o');FreedGB=0.44;StartAvailableGB=8.2;GpuState='Auto';Priority='Raised';PowerMode='Balanced';VramPeakPct=81.2;CommitPeakPct=57.4}),
          (& $ses 'Game4' 30 @{Started=$now.AddHours(-2).ToString('o');FreedGB=0.91;StartAvailableGB=9.1;GpuState='Good';Priority='Raised';PowerMode='Balanced';VramPeakPct=88.9;CommitPeakPct=62.6}),
          (& $ses 'Game4' 30 @{Started=$now.AddHours(-1).ToString('o');FreedGB=0;StartAvailableGB=9.0;GpuState='';Priority='Blocked';PowerMode='Best performance';VramPeakPct=$null;CommitPeakPct=$null}))
    $g4=@((New-YumGameSessionsPayload -Sessions $s4 -Machine $machine -Gpu 'X' -RamGB 16).Games)[0]
    Assert-That ([double]$g4.FreedGB -eq 1.4 -and [double]$g4.StartFreeGB -eq 9.0 -and $g4.GpuCheck -eq 'Good' -and $g4.Priority -eq $true -and $g4.PowerMode -eq 'Balanced' -and $g4.VramPeakPct -eq 90 -and $g4.CommitPeakPct -eq 65) ('Rounded and fixed values: {0}' -f (ConvertTo-Json $g4 -Compress))
    $okText=ConvertTo-YumCommunityText -Payload (New-YumGameSessionsPayload -Sessions $s4 -Machine $machine -Gpu 'X' -RamGB 16)
    Assert-That ((Test-YumGameSessionsPayload -Payload ($okText | ConvertFrom-Json)) -eq '') 'The new values pass the check.'
    $bad=@(@{StartFreeGB=9.3},@{VramPeakPct=42},@{CommitPeakPct=105},@{GpuCheck='C:\Games\x.exe'},@{PowerMode='My power plan'},@{Priority='yes'},@{FreedGB=-1},@{Path='C:\x'})
    foreach($b in $bad){ $t=$okText | ConvertFrom-Json; foreach($k in $b.Keys){ if(@($t.Games[0].PSObject.Properties.Name) -contains $k){ $t.Games[0].$k=$b[$k] }else{ $t.Games[0] | Add-Member NoteProperty $k $b[$k] } }; Assert-That ((Test-YumGameSessionsPayload -Payload $t) -ne '') ('Rejected: {0}' -f (ConvertTo-Json $b -Compress)) }
    $gm=@{ 'ded574b5-45a0-4f42-8737-46345c09c238'='Best performance'; '00000000-0000-0000-0000-000000000000'='Balanced'; '961cc777-2547-4f9d-8174-7d86181b8a7a'='Best power efficiency'; '12345678-0000-0000-0000-000000000000'='Unknown' }
    foreach($k in $gm.Keys){ $kk=$k; Assert-That ((Get-YumPowerModeName -Read ([scriptblock]::Create("'$kk'"))) -eq $gm[$k]) ('Power mode {0} = {1}' -f $k,$gm[$k]) }
    Assert-That ((Get-YumPowerModeName -Read { throw 'no' }) -eq 'Unknown' -and (Get-YumPowerModeName) -in $script:YumPowerModes) 'Power mode: only Windows'' fixed names, Unknown when it cannot be read.'
    $cp=Get-YumCommitPercent; Assert-That ($null -ne $cp -and $cp -gt 0 -and $cp -le 100) ('Committed memory reads this PC ({0} %).' -f $cp)
    $games=[IO.File]::ReadAllText((Join-Path $repo 'Core\Games.ps1'))
    Assert-That ($games.Contains("`$lv=`$script:Yum['LiveSampler'].Shared['Gpu']") -and $games.Contains('$s.PowerMode=Get-YumPowerModeName') -and $games.Contains('$cp=Get-YumCommitPercent')) 'The session keeps the peaks from readings it already takes.'

    # consent: people who said yes to the shorter list are asked once again; no game is sent until they answer
    $c=$script:Yum.Config
    $keepKn=${function:Get-YumCpuKnowledge}; $script:Kn=$null
    function Get-YumCpuKnowledge { return $script:Kn }   # no "Measure games" results here: only game sends are counted
    $script:Asked=@(); $script:Posted=0
    function Show-YumCommunityShareDialog { param($Reason,$Games,$Bench,[switch]$ViewOnly,[switch]$ReAsk) $script:Asked+=,@([bool]$ReAsk,[string]$Reason); return $false }
    function Send-YumCommunityResults { param($Payload,$Poster) $script:Posted++; [pscustomobject]@{Success=$true;Reason='ok'} }
    function Update-YumConfigValue { param($Name,$Value) $script:Yum.Config[$Name]=$Value }
    function Show-YumToast { param($Kind,$Text) }
    ConvertTo-Json -InputObject @($s4) -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8
    $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityShareResults']=$true; $c['CommunityShareAsked']=$true; $c['CommunityFirstSendNotice']=$true; $c['CommunityGamesListVersion']=$null; $c['CommunityGamesSentThrough']=''; $c['CommunityShareFrom']=''; $c['CommunitySendDay']=''
    Assert-That (-not (Test-YumGamesShareListAgreed)) 'Sharing turned on in 5.28.8: the new list is not agreed yet.'
    # 5.29.1 (owner via CEO, "never stop sending"): nothing waits on the answer - the results go out with only the
    # numbers agreed to in 5.28.8; the few new ones are added after a yes.
    function Send-YumCommunityResults { param($Payload,$Poster) $script:Posted++; $script:LastSent=$Payload; [pscustomobject]@{Success=$true;Reason='ok'} }
    $r=Send-YumCommunityGamesNow
    $sent=(ConvertTo-YumCommunityText -Payload $script:LastSent) | ConvertFrom-Json
    $gf=@($sent.Games[0].PSObject.Properties.Name); $mf=@($sent.Machine.PSObject.Properties.Name)
    Assert-That ($r.Tried -and $r.Success -and $script:Posted -eq 1) 'Sent before any answer (the numbers agreed to before).'
    Assert-That (@($gf | Where-Object { $_ -notin $script:YumGamesOldListGameFields }).Count -eq 0 -and @($mf | Where-Object { $_ -notin $script:YumGamesOldListMachineFields }).Count -eq 0) ('Only the 5.28.8 fields: {0} / {1}' -f ($gf -join ','),($mf -join ','))
    Assert-That (-not ($gf -contains 'FreedGB') -and -not ($gf -contains 'PowerMode') -and -not ($gf -contains 'VramPeakPct') -and ($gf -contains 'Minutes') -and ($gf -contains 'HottestC')) 'None of the new numbers; the old ones are there.'
    $script:Yum.Window=$null
    Assert-That (-not (Invoke-YumCommunityAfterGame) -and $script:Asked.Count -eq 0 -and $script:Posted -eq 1) 'Window hidden: the question waits; nothing new to send.'
    $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}; $script:Yum.GameSession=$null
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Asked.Count -eq 1 -and $script:Asked[0][0] -and [bool]$c['CommunityShareResults']) 'Window on screen: the question about the new numbers is offered once; sharing stays on.'
    Set-YumCommunityChoice -On $false
    Assert-That (-not [bool]$c['CommunityShareResults'] -and [bool]$c['CommunityShareAsked']) 'An explicit "off" (the plain question''s No thanks, or Settings) still turns it off.'
    Assert-That (@(Get-YumGameSessionsForSharing -Since (Get-YumGamesShareSince)).Count -eq 0) 'Off drops the games not sent yet - none of them is ever sent.'
    $c['CommunityGamesListVersion']=1; $c['CommunityShareResults']=$true; $c['CommunityShareFrom']=''; $c['CommunityGamesSentThrough']=''; $c['CommunityLastGamesSendAt']=$null
    Set-YumCommunityChoice -On $true
    $sent=(ConvertTo-YumCommunityText -Payload $script:LastSent) | ConvertFrom-Json
    Assert-That ([bool]$c['CommunityShareResults'] -and (Test-YumGamesShareListAgreed) -and $script:Posted -eq 2 -and @($sent.Games[0].PSObject.Properties.Name) -contains 'PowerMode') 'Add the new numbers: on, agreed, and sent with them.'
    $ra=Get-YumCommunityShareDialogText -ReAsk -Games ($okText | ConvertFrom-Json) -Reason 'x'
    Assert-That ($ra.Yes -eq 'OK' -and $ra.No -eq 'Turn off sharing' -and $ra.ViewText.Contains('free memory at the start') -and $ra.ViewText.Contains('power mode')) 'The re-ask and the first ask show the new list in words.'

    # 5.28.9 (owner, CEO): "Share my game results" ticked in Settings with nothing played or measured yet - the same
    # question, the list of both kinds, "Nothing played yet" / "Nothing measured yet"; No thanks or closing leaves it off.
    [IO.File]::WriteAllText((Join-Path $tmp 'game-sessions.json'),'[]')
    $c['CommunityShareResults']=$false; $c['CommunityShareAsked']=$false; $c['CommunityGamesListVersion']=$null; $c['CommunityGamesSentThrough']=''; $c['CommunityShareFrom']=''
    $script:Dlg=@(); $script:DlgAnswer=$false; $script:Posted=0
    function Show-YumCommunityShareDialog { param($Reason,$Games,$Bench,[switch]$ViewOnly,[switch]$ReAsk) $script:Dlg+=,([pscustomobject]@{Reason=$Reason;Games=$Games;Bench=$Bench;ReAsk=[bool]$ReAsk}); Set-YumCommunityChoice -On ([bool]$script:DlgAnswer); return [bool]$script:DlgAnswer }
    Assert-That (@(Get-YumGameSessionsForSharing).Count -eq 0) 'The session file is empty.'
    Assert-That ($null -eq (New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge))) 'No "Measure games" results yet.'
    $on=Invoke-YumShareResultsSwitchOn
    Assert-That ($script:Dlg.Count -eq 1 -and -not $script:Dlg[0].ReAsk -and $null -eq $script:Dlg[0].Games -and $null -eq $script:Dlg[0].Bench) 'Nothing played or measured: the question is still asked (not taken as a yes).'
    Assert-That (-not $on -and -not [bool]$c['CommunityShareResults'] -and [bool]$c['CommunityShareAsked'] -and $script:Posted -eq 0) 'No thanks (or closing the window): the switch stays off, nothing sent.'
    $first=Get-YumCommunityShareDialogText -Games ($okText | ConvertFrom-Json) -Reason 'This is what is shared.'
    $none=Get-YumCommunityShareDialogText -Reason 'This is what is shared.'
    Assert-That ($none.Head -eq 'Share your game results automatically to help everyone?' -and $none.Head -eq $first.Head -and $none.Intro -eq $first.Intro -and $none.How -eq $first.How) 'The same question window: same title, same list of both kinds, same words on how it is sent.'
    Assert-That ($none.Data.Contains('Nothing played yet.') -and $none.Data.Contains('Nothing measured yet.') -and -not $first.Data.Contains('Nothing played yet.') -and $first.Data.Contains('Nothing measured yet.') -and $none.Yes -eq 'Yes, share automatically' -and $none.No -eq 'No thanks' -and (@($none.Buttons) -join ',') -eq 'No,Yes') ('"Nothing played yet" / "Nothing measured yet" where a kind has nothing; Yes, share automatically / No thanks: {0}' -f $none.Data)
    Assert-That ($none.ViewText.Contains('frame rates YUMRAM''s own test game reached') -and $none.ViewText.Contains('free memory at the start') -and $none.ViewText.Contains('power mode') -and $none.How.Contains('after each game you play and after each "Measure games"') -and $none.How.Contains('Nothing already sent can be linked to you (no ID)')) 'Both kinds in words, sent after each game and each "Measure games"; nothing sent can be linked to you.'
    $script:DlgAnswer=$true
    $on=Invoke-YumShareResultsSwitchOn
    Assert-That ($on -and [bool]$c['CommunityShareResults'] -and (Test-YumGamesShareListAgreed) -and $script:Posted -eq 0) 'Yes: on and agreed to the current list; nothing to send yet.'
    ConvertTo-Json -InputObject @($s4) -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8
    $script:Dlg=@(); $script:DlgAnswer=$false; [void](Invoke-YumShareResultsSwitchOn)
    Assert-That ($script:Dlg.Count -eq 1 -and $null -ne $script:Dlg[0].Games -and $script:Dlg[0].Reason -eq 'This is what is shared.') 'With games played: the same question shows the games Yes sends.'
    if($null -ne $keepKn){ Set-Item Function:\Get-YumCpuKnowledge $keepKn }
    $dl=[IO.File]::ReadAllText((Join-Path $repo 'UI\Dialogs.ps1'))
    Assert-That ($dl.Contains('$s.IsChecked=[bool](Invoke-YumShareResultsSwitchOn)') -and -not $dl.Contains('Update-YumConfigValue -Name CommunityGamesListVersion') -and -not $dl.Contains('CommunityGamesShareEnabled') -and -not $dl.Contains('CommunityShareEnabled')) 'Settings uses that one path for the one switch; ticking it alone is never the yes.'
    # the thank-you after a games share does not talk about CPUs
    Remove-Item Function:\Send-YumCommunityResults
    . ([scriptblock]::Create([regex]::Match([IO.File]::ReadAllText((Join-Path $repo 'Core\Community.ps1')),'(?ms)^function Send-YumCommunityResults \{.*?^\}').Value))
    $rr=Send-YumCommunityResults -Payload ($okText | ConvertFrom-Json) -Poster { param($u,$b) '{"ok":true}' }
    Assert-That ($rr.Success -and $rr.Reason -eq 'Thanks - this helps YUMRAM keep games running smoothly on PCs like yours.') ('Games thank-you: {0}' -f $rr.Reason)

    # the results server accepts the new values, checks them and keeps nothing else (Node.js, when there)
    $node=Get-Command node -ErrorAction SilentlyContinue
    if($node){
        Copy-Item (Join-Path $repo 'Server\community-worker.js') (Join-Path $tmp 'worker.mjs')
        $good=$okText | ConvertFrom-Json; $good.Machine.PSObject.Properties.Remove('RamGB'); $good.Games[0] | Add-Member NoteProperty Secret 'C:\x'
        $badS=$okText | ConvertFrom-Json; $badS.Games[0].StartFreeGB=9.3
        $badV=$okText | ConvertFrom-Json; $badV.Games[0].VramPeakPct=42
        $badP=$okText | ConvertFrom-Json; $badP.Games[0].PowerMode='My plan'
        $i=0; foreach($o in $good,$badS,$badV,$badP){ [IO.File]::WriteAllText((Join-Path $tmp "in$i.json"),(ConvertTo-Json $o -Depth 6)); $i++ }
        [IO.File]::WriteAllText((Join-Path $tmp 'run.mjs'),@'
import w from "./worker.mjs"; import fs from "fs";
const store = new Map(); const env = { RESULTS: { get: async k => store.get(k) ?? null, put: async (k, v) => { store.set(k, v); }, list: async ({ prefix }) => ({ keys: [...store.keys()].filter(k => k.startsWith(prefix)).map(name => ({ name })), list_complete: true }) } };
const st = [];
for (let i = 0; i < 4; i++) { const r = await w.fetch(new Request("https://x/submit", { method: "POST", body: fs.readFileSync(`in${i}.json`, "utf8") }), env); st.push(r.status); }
const ex = [...store.entries()].filter(([k]) => k.startsWith("sub:")).map(([, v]) => JSON.parse(v));   // 5.28.9: no export - read the store
console.log(JSON.stringify({ st, ex }));
'@)
        Push-Location $tmp; try{ $out=& $node.Source (Join-Path $tmp 'run.mjs') 2>&1 | Out-String }finally{ Pop-Location }
        $res=$out | ConvertFrom-Json
        Assert-That (($res.st -join ',') -eq '200,400,400,400') ('Server: accepts the new values, rejects off-step and unknown ones: {0}' -f $out)
        $g=$res.ex[0].Games[0]; $mn=@($res.ex[0].Machine.PSObject.Properties.Name)
        Assert-That ([double]$g.FreedGB -eq 1.4 -and [double]$g.StartFreeGB -eq 9 -and $g.GpuCheck -eq 'Good' -and $g.Priority -eq $true -and $g.PowerMode -eq 'Balanced' -and $g.VramPeakPct -eq 90 -and $g.CommitPeakPct -eq 65) ('Server keeps the new values: {0}' -f $out)
        Assert-That (-not ($mn -contains 'RamGB') -and -not $out.Contains('Secret')) ('Server: a missing value stays missing, unknown fields are dropped: {0}' -f $out)
        'Results server check: ran with Node.js'
    }else{ 'Results server check: skipped (no Node.js)' }
} finally { $script:Yum.ConfigDirectory=$savedDir; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'GameResultsTest passed.'
