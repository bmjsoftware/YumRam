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

    # consent: people who said yes to the shorter list are asked once again; nothing is sent until they answer
    $c=$script:Yum.Config
    $script:Asked=@(); $script:Posted=0
    function Show-YumCommunityShareDialog { param($Reason,$Payload,[switch]$ViewOnly,[switch]$ReAsk) $script:Asked+=,@([bool]$ReAsk,[string]$Reason); return $false }
    function Send-YumCommunityResults { param($Payload,$Poster) $script:Posted++; [pscustomobject]@{Success=$true;Reason='ok'} }
    function Update-YumConfigValue { param($Name,$Value) $script:Yum.Config[$Name]=$Value }
    function Show-YumToast { param($Kind,$Text) }
    ConvertTo-Json -InputObject @($s4) -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8
    $c['CommunityEndpoint']='https://results.example.test'; $c['CommunityGamesShareEnabled']=$true; $c['CommunityGamesAsked']=$true; $c['CommunityGamesListVersion']=$null; $c['CommunityGamesSentThrough']=''; $c['CommunitySendDay']=''
    Assert-That (-not (Test-YumGamesShareListAgreed)) 'Sharing turned on in 5.28.8: the new list is not agreed yet.'
    $r=Send-YumCommunityGamesNow
    Assert-That (-not $r.Tried -and $script:Posted -eq 0) 'Nothing is sent before the answer.'
    $script:Yum.Window=$null
    Assert-That (-not (Invoke-YumCommunityAfterGame) -and $script:Asked.Count -eq 0) 'Window hidden: asked later.'
    $script:Yum.Window=[pscustomobject]@{IsVisible=$true;WindowState=[System.Windows.WindowState]::Normal}; $script:Yum.GameSession=$null
    Assert-That ((Invoke-YumCommunityAfterGame) -and $script:Asked.Count -eq 1 -and $script:Asked[0][0] -and $script:Posted -eq 0) 'Asked once again (Keep sharing / Stop sharing), nothing sent.'
    Set-YumCommunityChoice -Games -On $false
    Assert-That (-not [bool]$c['CommunityGamesShareEnabled'] -and (Test-YumGamesShareListAgreed) -and $script:Posted -eq 0) 'Stop sharing (or closing the window): off, never asked again.'
    $c['CommunityGamesListVersion']=1; $c['CommunityGamesShareEnabled']=$true
    Set-YumCommunityChoice -Games -On $true
    Assert-That ([bool]$c['CommunityGamesShareEnabled'] -and (Test-YumGamesShareListAgreed) -and $script:Posted -eq 1) 'Keep sharing: on, agreed, and sent.'
    $cd=[IO.File]::ReadAllText((Join-Path $repo 'UI\CommunityDialog.ps1'))
    $ra=Get-YumCommunityShareDialogText -ReAsk -Payload ($okText | ConvertFrom-Json) -Reason 'x'
    Assert-That ($ra.Yes -eq 'Keep sharing' -and $ra.No -eq 'Stop sharing' -and $ra.Intro.Contains('free memory at the start') -and $ra.Intro.Contains('power mode')) 'The re-ask and the first ask show the new list in words.'

    # 5.28.9 (CEO): "Share how my games run" ticked in Settings with no game played yet - the same question, the same
    # list, "Nothing played yet" where the games would be; No thanks or closing the window leaves the switch off.
    [IO.File]::WriteAllText((Join-Path $tmp 'game-sessions.json'),'[]')
    $c['CommunityGamesShareEnabled']=$false; $c['CommunityGamesAsked']=$false; $c['CommunityGamesListVersion']=$null; $c['CommunityGamesSentThrough']=''
    $script:Dlg=@(); $script:DlgAnswer=$false; $script:Posted=0
    function Show-YumCommunityShareDialog { param($Reason,$Payload,[switch]$ViewOnly,[switch]$ReAsk,[switch]$NothingPlayed) $script:Dlg+=,([pscustomobject]@{Reason=$Reason;Payload=$Payload;Nothing=[bool]$NothingPlayed;ReAsk=[bool]$ReAsk}); Set-YumCommunityChoice -Games -On ([bool]$script:DlgAnswer); return [bool]$script:DlgAnswer }
    Assert-That (@(Get-YumGameSessionsForSharing).Count -eq 0) 'The session file is empty.'
    $on=Invoke-YumGamesShareSwitchOn
    Assert-That ($script:Dlg.Count -eq 1 -and $script:Dlg[0].Nothing -and -not $script:Dlg[0].ReAsk -and $null -eq $script:Dlg[0].Payload) 'Nothing played: the question is still asked (not taken as a yes).'
    Assert-That (-not $on -and -not [bool]$c['CommunityGamesShareEnabled'] -and [bool]$c['CommunityGamesAsked'] -and $script:Posted -eq 0) 'No thanks (or closing the window): the switch stays off, nothing sent.'
    $first=Get-YumCommunityShareDialogText -Payload ($okText | ConvertFrom-Json) -Reason 'This is what is shared.'
    $none=Get-YumCommunityShareDialogText -NothingPlayed -Reason 'This is what is shared.'
    Assert-That ($none.Head -eq 'Share your game results automatically to help everyone?' -and $none.Head -eq $first.Head -and $none.Intro -eq $first.Intro -and $none.How -eq $first.How) 'The same question window: same title, same per-game and per-PC list, same words on how it is sent.'
    Assert-That ($none.Data.StartsWith('Nothing played yet.') -and $none.Yes -eq 'Yes, share automatically' -and $none.No -eq 'No thanks' -and (@($none.Buttons) -join ',') -eq 'No,Yes') ('"Nothing played yet" in place of the games; Yes, share automatically / No thanks: {0}' -f $none.Data)
    $script:DlgAnswer=$true
    $on=Invoke-YumGamesShareSwitchOn
    Assert-That ($on -and [bool]$c['CommunityGamesShareEnabled'] -and (Test-YumGamesShareListAgreed) -and $script:Posted -eq 0) 'Yes: on and agreed to the current list; nothing to send yet.'
    ConvertTo-Json -InputObject @($s4) -Depth 4 | Set-Content -LiteralPath (Join-Path $tmp 'game-sessions.json') -Encoding UTF8
    $script:Dlg=@(); $script:DlgAnswer=$false; [void](Invoke-YumGamesShareSwitchOn)
    Assert-That ($script:Dlg.Count -eq 1 -and -not $script:Dlg[0].Nothing -and $null -ne $script:Dlg[0].Payload -and $script:Dlg[0].Reason -eq 'This is what is shared.') 'With games played: the same question shows the games Yes sends.'
    $dl=[IO.File]::ReadAllText((Join-Path $repo 'UI\Dialogs.ps1'))
    Assert-That ($dl.Contains('$s.IsChecked=[bool](Invoke-YumGamesShareSwitchOn)') -and -not $dl.Contains('Update-YumConfigValue -Name CommunityGamesListVersion')) 'Settings uses that one path; ticking the switch alone is never the yes.'
    # ... and "Share my game benchmark results" ticked before any "Measure games" run: the same, "Nothing measured yet".
    $keepKn=${function:Get-YumCpuKnowledge}; $script:Kn=$null
    function Get-YumCpuKnowledge { return $script:Kn }
    try{
        $c['CommunityShareEnabled']=$false; $c['CommunityAsked']=$false; $script:Dlg=@(); $script:DlgAnswer=$false; $script:Posted=0
        function Show-YumCommunityShareDialog { param($Reason,$Payload,[switch]$ViewOnly,[switch]$ReAsk,[switch]$NothingPlayed,[switch]$NothingMeasured) $script:Dlg+=,([pscustomobject]@{Reason=$Reason;Payload=$Payload;Nothing=[bool]$NothingMeasured;Played=[bool]$NothingPlayed}); Set-YumCommunityChoice -On ([bool]$script:DlgAnswer); return [bool]$script:DlgAnswer }
        Assert-That ($null -eq (New-YumCommunityPayload -Knowledge (Get-YumCpuKnowledge))) 'No "Measure games" results yet.'
        $on=Invoke-YumBenchShareSwitchOn
        Assert-That ($script:Dlg.Count -eq 1 -and $script:Dlg[0].Nothing -and -not $script:Dlg[0].Played -and $null -eq $script:Dlg[0].Payload) 'Nothing measured: the question is still asked (the switch no longer stays ticked with no window).'
        Assert-That (-not $on -and -not [bool]$c['CommunityShareEnabled'] -and [bool]$c['CommunityAsked'] -and $script:Posted -eq 0) 'No thanks (or closing the window): the benchmark switch stays off, nothing sent.'
        $bm=Get-YumCommunityShareDialogText -NothingMeasured -Reason 'This is what is shared.'
        Assert-That ($bm.Head -eq 'Share your game results automatically to help everyone?' -and -not $bm.IsGames -and $bm.Intro.Contains('frame rates YUMRAM''s own test game reached') -and $bm.How.Contains('after each "Measure games"') -and $bm.Data.StartsWith('Nothing measured yet.') -and $bm.Yes -eq 'Yes, share automatically' -and $bm.No -eq 'No thanks') ('The same question, the full list for benchmark results, "Nothing measured yet": {0}' -f $bm.Data)
        $script:DlgAnswer=$true; $on=Invoke-YumBenchShareSwitchOn
        Assert-That ($on -and [bool]$c['CommunityShareEnabled'] -and $script:Posted -eq 0) 'Yes: on; nothing to send yet.'
    }finally{ if($null -ne $keepKn){ Set-Item Function:\Get-YumCpuKnowledge $keepKn } }
    Assert-That ($dl.Contains('$s.IsChecked=[bool](Invoke-YumBenchShareSwitchOn)')) 'Settings uses that path for the benchmark switch.'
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
