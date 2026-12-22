#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.15: community game results - opt-in sharing and shared learning.
#
# What a user can share (only if THEY choose, after seeing the exact text): their CPU model, cores/threads,
# hybrid / cache groups, laptop or desktop, Windows build, YUMRAM version and the numbers from "Measure games"
# (frame rates per CPU care level and load). Never: program names, paths, user or PC names, IDs, location.
#
# How it travels:
#   - CommunityEndpoint set (the YUMRAM results server, Server/community-worker.js): an HTTPS POST of that text.
#   - Otherwise nothing is sent: sharing starts once the results server is live. (5.28.7: results are private to the
#     maintainer - they never go to GitHub or anywhere public; only combined numbers from 3+ PCs are published.)
# How everyone benefits: once a week YUMRAM downloads Community/cpu-community.json from GitHub (a public file;
# the request carries nothing about you, like the update check). When this PC has not measured games itself,
# CPU care uses the results of other people with the same CPU - only when at least 3 people agree.

$script:YumCommunitySchema=1

function Get-YumCommunityConfig {
    $c=$script:Yum.Config
    $get={param($n,$d) try{ if($c.Contains($n) -and $null -ne $c[$n]){ return $c[$n] } }catch{}; return $d}
    [pscustomobject]@{
        # 5.28.9 (owner): ONE switch, "Share my game results", for the games played and the "Measure games" results
        # (Convert-YumShareSwitches moved the two older switches over). Using other people's results never depends on
        # it: the weekly public file follows the update check (Test-YumUseSharedResults).
        ShareResults=[bool](& $get 'CommunityShareResults' $false)
        UseShared=[bool](Test-YumUseSharedResults -Config $c)
        Endpoint=[string](& $get 'CommunityEndpoint' '')
        FeedUrl=[string](& $get 'CommunityFeedUrl' 'https://raw.githubusercontent.com/bmjsoftware/YumRam/main/Community/cpu-community.json')
        Repo=[string](& $get 'UpdateRepository' 'bmjsoftware/YumRam')
    }
}

function Get-YumCpuKey { param([string]$Name) return (([string]$Name).Trim().ToLowerInvariant() -replace '\s+',' ' -replace '\(r\)|\(tm\)|\(c\)','') }

function Get-YumCommunityMachine {
    $p=Get-YumCpuProfile
    $build='';try{ $build=[string][Environment]::OSVersion.Version.Build }catch{}
    $win=if([int]$build -ge 22000){'Windows 11'}else{'Windows 10'}
    [pscustomobject]@{Cpu=[string]$p.Name;CpuKey=(Get-YumCpuKey $p.Name);Cores=[int]$p.Cores;Threads=[int]$p.Logical;Hybrid=[bool]$p.Hybrid;CacheGroups=[int]$p.L3Groups;Laptop=[bool]$p.Laptop;Windows=('{0} build {1}' -f $win,$build)}
}

function New-YumCommunityPayload {
    # The exact text that would be shared. $Knowledge = this PC's cpu-knowledge.json (Get-YumCpuKnowledge).
    param($Knowledge,$Machine=(Get-YumCommunityMachine))
    if($null -eq $Knowledge){return $null}
    $rows=@($Knowledge.Knowledge | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties['Low1ByLevel'] } | ForEach-Object {
        [ordered]@{GameClass=[string]$_.GameClass;Game=[string]$_.GameKey;Load=[string]$_.Hog;GameCpuShare=[double]$_.GameShareNoHog
            Low1=[ordered]@{Off=[double]$_.Low1ByLevel.Off;Gentle=[double]$_.Low1ByLevel.Gentle;Balanced=[double]$_.Low1ByLevel.Balanced;Strong=[double]$_.Low1ByLevel.Strong}
            Avg=$(if($null -ne $_.PSObject.Properties['AvgByLevel']){[ordered]@{Off=[double]$_.AvgByLevel.Off;Gentle=[double]$_.AvgByLevel.Gentle;Balanced=[double]$_.AvgByLevel.Balanced;Strong=[double]$_.AvgByLevel.Strong}}else{$null})} })
    if($rows.Count -eq 0){return $null}
    $ver='';try{$ver=[string]$script:Yum.Config.Version}catch{}
    return [ordered]@{Schema=$script:YumCommunitySchema;Kind='yumram-game-benchmark';App=$ver;Day=(Get-Date).ToUniversalTime().ToString('yyyy-MM-dd');Machine=$Machine;Results=$rows}
}

function Test-YumCommunityPayload {
    # Rejects anything that is not plausible benchmark data (also used by the aggregator for incoming data).
    param($Payload)
    try{
        if($null -eq $Payload -or [int]$Payload.Schema -ne $script:YumCommunitySchema -or [string]$Payload.Kind -ne 'yumram-game-benchmark'){return 'wrong format'}
        $m=$Payload.Machine
        if([string]::IsNullOrWhiteSpace([string]$m.Cpu) -or ([string]$m.Cpu).Length -gt 120){return 'CPU name missing or too long'}
        if([int]$m.Threads -lt 1 -or [int]$m.Threads -gt 512 -or [int]$m.Cores -lt 1 -or [int]$m.Cores -gt [int]$m.Threads){return 'impossible core counts'}
        $rs=@($Payload.Results); if($rs.Count -lt 1 -or $rs.Count -gt 40){return 'wrong number of results'}
        foreach($r in $rs){
            if([string]$r.GameClass -notin @('Light','Medium','Heavy')){return 'bad game class'}
            if([string]$r.Load -notin @('Half','Saturating','Bursty')){return 'bad load'}
            # 5.28.8: the test game is one of YUMRAM's own four (older copies sent none) - same rule as Server\community-worker.js.
            if($r.PSObject.Properties['Game'] -and [string]$r.Game -and [string]$r.Game -cnotin @('Light','Medium','Heavy','AllCores')){return 'bad test game'}
            foreach($lv in 'Off','Gentle','Balanced','Strong'){ $v=[double]$r.Low1.$lv; if($v -le 0 -or $v -gt 5000){return ('impossible frame rate for {0}' -f $lv)} }
        }
        return ''
    }catch{ return ('unreadable: {0}' -f $_.Exception.Message) }
}

function Get-YumMajorityMachine {
    # 5.28.8: the machine facts published for one CPU are what most of its PCs said, one vote per PC - never the first
    # PC's own values (Tools\Build-CommunityKnowledge.ps1). Cores and threads are voted on as a pair so they always fit
    # together. A tie goes to the plainer answer: desktop, not hybrid, the fewer cache groups, the fewer cores.
    param([object[]]$Machines)
    $ms=@($Machines | Where-Object { $null -ne $_ })
    if(-not $ms.Count){ return $null }
    $pick={ param($vals,$order) @($vals | Group-Object | Sort-Object @{Expression={$_.Count};Descending=$true},@{Expression=$order;Descending=$false} | Select-Object -First 1)[0].Name }
    $ct=& $pick @($ms | ForEach-Object { '{0:D4}|{1:D4}' -f [int]$_.Cores,[int]$_.Threads }) { [string]$_.Name }
    $parts=$ct -split '\|'
    return [pscustomobject]@{
        Cores=[int]$parts[0]; Threads=[int]$parts[1]
        Laptop=((& $pick @($ms | ForEach-Object { [string][bool]$_.Laptop }) { [string]$_.Name }) -eq 'True')
        Hybrid=((& $pick @($ms | ForEach-Object { [string][bool]$_.Hybrid }) { [string]$_.Name }) -eq 'True')
        CacheGroups=[int](& $pick @($ms | ForEach-Object { '{0:D4}' -f [int]$_.CacheGroups }) { [string]$_.Name })
        Pcs=$ms.Count }
}

function ConvertTo-YumCommunityText { param($Payload) return (ConvertTo-Json -InputObject $Payload -Depth 6) }
# 5.29.0 (CEO, friends' sharing): what goes over the wire - the same text without the layout spaces. Windows PowerShell's
# layout made 20 games 17 KB, over the results server's 16 KB limit, so such a PC was refused on every try.
function ConvertTo-YumCommunitySendText { param($Payload) return (ConvertTo-Json -InputObject $Payload -Depth 6 -Compress) }
$script:YumCommunityMaxBytes=16384   # Server\community-worker.js MAX_BYTES

# ---------------------------------------------------------------- 5.28.7: real games people play (opt-in)
# Only what helps tune games per kind of PC (the user's rule: collect the necessary, nothing else).
# Per game: its name, how many sessions and minutes, CPU and graphics load, lowest free RAM, RAM top-ups, the hottest
# reading and the CPU care level in use. Per PC: CPU, graphics card, RAM size, laptop or desktop, Windows build and
# YUMRAM version. Never: paths, user or PC names, other programs, IDs, addresses or times of day.
$script:YumCareLevels=@('Off','Gentle','Balanced','Strong')
# 5.28.9 (CEO, I4): the list of what game sharing sends grew (FreedGB ... CommitPeakPct). People who said yes to the old
# list are asked ONCE again with the new one (Keep sharing / Stop sharing); nothing is sent until they answer.
$script:YumGamesShareListVersion=2
function Test-YumGamesShareListAgreed {
    $v=0; try{ $v=[int]$script:Yum.Config['CommunityGamesListVersion'] }catch{}
    return ($v -ge $script:YumGamesShareListVersion)
}

function Test-YumFirstSendNoticeWaiting {
    # Q-019 (CEO, 22 Dec 2026): from 5.29.3 on games are noticed with Automatic care off too. Someone who said yes earlier but
    # from whose PC no game was ever sent sees once what is sent, with "Stop sharing", before the first game goes out. A yes
    # given in 5.29.3 or later showed all of it already (Set-YumCommunityChoice marks that).
    try{
        $c=$script:Yum.Config; $cfg=Get-YumCommunityConfig
        if(-not [bool]$cfg.ShareResults -or $cfg.Endpoint -notmatch '^https://'){ return $false }
        $seen=$false; try{ $seen=[bool]$c['CommunityFirstSendNotice'] }catch{}
        $sent=''; try{ $sent=[string]$c['CommunityGamesSentThrough'] }catch{}
        $what=''; try{ $what=[string]$c['CommunityLastSharedWhat'] }catch{}
        return (-not $seen -and [string]::IsNullOrWhiteSpace($sent) -and $what -notlike 'games*')
    }catch{ return $true }   # not sure: no game is sent
}

function Get-YumGamesShareSince {
    # Games started at or before this are never sent: those already sent (CommunityGamesSentThrough) and - 5.28.9 - those
    # played before sharing was last turned off (CommunityShareFrom: turning it off drops what was not sent yet).
    $c=$script:Yum.Config; $best=''; $bestAt=[datetime]::MinValue
    foreach($k in 'CommunityGamesSentThrough','CommunityShareFrom'){
        $v=''; try{ $v=[string]$c[$k] }catch{}
        if([string]::IsNullOrWhiteSpace($v)){ continue }
        try{ $t=[datetime]::Parse($v,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime(); if($t -gt $bestAt){ $bestAt=$t; $best=$v } }catch{}
    }
    return $best
}

function ConvertTo-YumCommunityGameName {
    # A game's process name, cleaned: letters, digits, space . _ + - only, at most 60 characters.
    param([string]$Name)
    $n=(([string]$Name) -replace '\.exe$','' -replace '[^A-Za-z0-9 ._+\-]','').Trim()
    if($n.Length -gt 60){ $n=$n.Substring(0,60) }
    return $n
}

function Get-YumCommunityGameTitle {
    # 5.28.9 (CEO, I2): the one name a game is shared and published under, from all the names its sessions were saved
    # under (old copies saved a starter and its "-Win64-Shipping" program as two games): the name people know
    # ("Marvel Rivals", "Lightyear Frontier"), else an install folder's title, else a program name without the Unreal /
    # anti-cheat suffix. Most-used name first. Cleaned like ConvertTo-YumCommunityGameName. Pure.
    param([string[]]$Names)
    $ns=@(@($Names | Where-Object { $_ } | ForEach-Object { ([string]$_) -replace '(?i)\.exe$','' }) | Group-Object | Sort-Object @{Expression={$_.Count};Descending=$true},@{Expression={$_.Name}} | ForEach-Object { $_.Name })
    if(-not $ns.Count){ return '' }
    $key=Get-YumGameKey $ns[0]
    if($script:YumKnownGameTitles.ContainsKey($key)){ return (ConvertTo-YumCommunityGameName ([string]$script:YumKnownGameTitles[$key])) }
    $sfx='(?i)(_(be|eac)|-(win64|win32|wingdk)-(shipping|test))$'
    $pick=@($ns | Where-Object { $_ -match ' ' -and $_ -notmatch $sfx }) | Select-Object -First 1
    if(-not $pick){ $pick=@($ns | Where-Object { $_ -notmatch $sfx }) | Select-Object -First 1 }
    if(-not $pick){ $pick=($ns[0] -replace '(?i)_(be|eac)$','' -replace '(?i)-(win64|win32|wingdk)-(shipping|test)$','') }
    return (ConvertTo-YumCommunityGameName $pick)
}

function ConvertTo-YumCpuDisplayName {
    # 5.28.9 (CEO, I3b): the processor's name as shown in shared game results - without "(R)", "(TM)", "CPU @ 2.50GHz"
    # or "with Radeon Graphics", like the graphics name. CpuKey (Get-YumCpuKey) stays exactly as before, so old and new
    # results still group. Pure.
    param([string]$Name)
    $n=([string]$Name) -replace '\((R|TM|C)\)','' -replace '(?i)\s+CPU\s*@\s*[\d.]+\s*GHz','' -replace '(?i)\s*@\s*[\d.]+\s*GHz','' -replace '(?i)\s+(with|w/)\s+Radeon.*$',''
    return (($n -replace '\s+',' ').Trim())
}

function Get-YumCommunityGpuName {
    # The graphics card games run on: the fast one when there are two (Select-YumFastGpu - the same rule as the Game
    # page's graphics check, 5.28.9 I1), else the only one. '' when it cannot be read. -Gpus: stand-in for tests.
    param([object[]]$Gpus=$null)
    try{
        if($null -eq $Gpus){ $Gpus=@(Get-YumGpuList) }
        $fast=Select-YumFastGpu -Gpus @($Gpus)
        $n=if($null -ne $fast){ [string]$fast.Name }elseif(@($Gpus).Count){ [string]@($Gpus)[0].Name }else{ '' }
        $n=($n -replace '\((R|TM|C)\)','' -replace '\s+',' ').Trim(); if($n.Length -gt 120){ $n=$n.Substring(0,120) }
        return $n
    }catch{ return '' }
}

function Get-YumCommunityRamGB {
    # 5.28.9 (CEO, I3): the INSTALLED memory (16 on a 16 GB laptop, not the 15 Windows can use). 0 = not known.
    try{ return [int](Get-YumInstalledRamGB) }catch{ return 0 }
}

# 5.28.9 (CEO, I4): the fixed choices shared per game - nothing else ever goes in these fields.
$script:YumGpuCheckStates=@('Good','Bad','Auto','Unknown')
$script:YumPowerModes=@('Best performance','Balanced','Best power efficiency','Unknown')
function Get-YumFieldNames { param($Obj) if($null -eq $Obj){ return @() }; if($Obj -is [System.Collections.IDictionary]){ return @($Obj.Keys | ForEach-Object { [string]$_ }) }; return @($Obj.PSObject.Properties | ForEach-Object { $_.Name }) }
function Test-YumHasField { param($Obj,[string]$Name) return (@(Get-YumFieldNames $Obj) -contains $Name) }
function ConvertTo-YumHalfStep { param([double]$Value) return ([math]::Round($Value*2,0,[MidpointRounding]::AwayFromZero)/2) }
function ConvertTo-YumFiveStep { param([double]$Value) return [int]([math]::Max(0,[math]::Min(100,[math]::Round($Value/5,0,[MidpointRounding]::AwayFromZero)*5))) }

function Test-YumGameSessionShareable {
    # 5.28.9 (CEO, #78 privacy MUST): a saved game session may be shared only when it was marked shareable when it was
    # played (Local = $false: a store library's title or a game YUMRAM knows). A session saved by an older YUMRAM (no
    # Local field) only when its name is a game YUMRAM knows - older copies also named games after any "Games" folder.
    param($Session)
    if($null -eq $Session){ return $false }
    if(Test-YumNotGame -Name ([string]$Session.Name)){ return $false }   # 5.29.3: "This isn't a game"
    if(Test-YumHasField $Session 'Local'){ return (-not [bool]$Session.Local) }
    return (Test-YumKnownGameName ([string]$Session.Name))
}

function Get-YumGameSessionsForSharing {
    # Game sessions on this PC (game-sessions.json, the last 20 of at least a minute) started after -Since.
    # 5.28.9 (CEO, #78): never a game found only by its program's name (Local) - those stay on this PC.
    param([string]$Since='')
    $list=@()
    try{ $p=Get-YumGameSessionPath; if(Test-Path -LiteralPath $p){ $list=@(Read-YumJsonList -Path $p) } }catch{ $list=@() }
    # 5.28.9: compared in UTC - a session's start is local time with its offset, "sharing turned off at" is UTC.
    $after=[datetime]::MinValue; if($Since){ try{ $after=[datetime]::Parse($Since,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() }catch{} }
    return @($list | Where-Object { $null -ne $_ -and [double]$_.Minutes -ge 1 -and (Test-YumGameSessionShareable $_) -and $(try{ [datetime]::Parse([string]$_.Started,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() -gt $after }catch{ $false }) })
}

function Get-YumGameSessionsKeptHere {
    # 5.29.0 (CEO, friends' sharing): the game sessions after -Since that are never shared (Local: not from a game store's
    # library and not a game YUMRAM knows). Only so the log can say why nothing was sent - they still never leave the PC.
    param([string]$Since='')
    $list=@()
    try{ $p=Get-YumGameSessionPath; if(Test-Path -LiteralPath $p){ $list=@(Read-YumJsonList -Path $p) } }catch{ $list=@() }
    $after=[datetime]::MinValue; if($Since){ try{ $after=[datetime]::Parse($Since,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() }catch{} }
    return @($list | Where-Object { $null -ne $_ -and [double]$_.Minutes -ge 1 -and -not (Test-YumGameSessionShareable $_) -and $(try{ [datetime]::Parse([string]$_.Started,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() -gt $after }catch{ $false }) })
}

function New-YumGameSessionsPayload {
    # The exact text that would be shared about the games played on this PC, or $null when there is nothing.
    # 5.29.0 (QA): -AllGames keeps every row (Select-YumGameSessionsToSend counts them); otherwise at most 40.
    param([object[]]$Sessions,$Machine=(Get-YumCommunityMachine),[string]$Gpu=(Get-YumCommunityGpuName),[int]$RamGB=(Get-YumCommunityRamGB),[switch]$AllGames)
    # 5.28.9 (CEO, I2): one row per game (Get-YumGameKey), whatever names its sessions were saved under - their play time
    # and top-ups are ADDED (one session runs at a time, so they never overlap) - under the name people know.
    # 5.28.9 (CEO, I3c): a value that could not be measured is left out, never sent as 0 or empty.
    # 5.28.9 (CEO, I4): per game also FreedGB (0.1 GB), StartFreeGB (0.5 GB), GpuCheck, Priority, PowerMode (fixed
    # choices only), VramPeakPct and CommitPeakPct (multiples of 5) - all already measured during the game.
    # 5.28.9 (CEO, #78): never a game kept on this PC only (Local), never a name with the user or PC name in it.
    $rows=New-Object System.Collections.Generic.List[object]
    $personal=@(Get-YumPersonalWords)
    $groups=@($Sessions | Where-Object { $null -ne $_ -and (Test-YumGameSessionShareable $_) -and (Get-YumGameKey ([string]$_.Name)) } | Group-Object -Property { '{0}|{1}' -f (Get-YumGameKey ([string]$_.Name)),$(if([string]$_.CareLevel -in $script:YumCareLevels){[string]$_.CareLevel}else{'Balanced'}) })
    foreach($g in $groups){
        $key,$care=$g.Name -split '\|',2
        $s=@($g.Group)
        $name=Get-YumCommunityGameTitle -Names @($s | ForEach-Object { [string]$_.Name })
        if(-not $name -or (Test-YumNameHasPersonal -Name $name -Words $personal)){ continue }
        $field={ param($o,[string]$n) if(Test-YumHasField $o $n){ [string]$o.$n }else{ '' } }   # older saved sessions may lack a field
        $newest=@($s | Sort-Object { & $field $_ 'Started' } -Descending)
        $num={ param($prop) @($s | ForEach-Object { if(Test-YumHasField $_ $prop){ $_.$prop } } | Where-Object { $null -ne $_ -and "$_" -ne '' } | ForEach-Object { [double]$_ }) }
        $cpuAvg=@(& $num 'CpuAvg'); $cpuMax=@(& $num 'CpuMax'); $gpuMax=@(& $num 'GpuMax'); $low=@(& $num 'MinAvailableGB' | Where-Object { $_ -gt 0 }); $hot=@(& $num 'MaxTempC')   # @(): one value comes back bare
        $start=@(& $num 'StartAvailableGB' | Where-Object { $_ -gt 0 }); $freed=@(& $num 'FreedGB'); $vram=@(& $num 'VramPeakPct'); $commit=@(& $num 'CommitPeakPct')
        $row=[ordered]@{ Game=$name; CareLevel=$care; Sessions=$s.Count
            Minutes=[int][math]::Round((@($s | ForEach-Object { [double]$_.Minutes }) | Measure-Object -Sum).Sum,0,[MidpointRounding]::AwayFromZero) }
        if($cpuAvg.Count){ $row.CpuAvg=[int][math]::Round(($cpuAvg | Measure-Object -Average).Average,0) }
        if($cpuMax.Count){ $row.CpuMax=[int]($cpuMax | Measure-Object -Maximum).Maximum }
        if($gpuMax.Count){ $row.GpuMax=[int]($gpuMax | Measure-Object -Maximum).Maximum }
        if($low.Count){ $row.LowestFreeGB=[math]::Round(($low | Measure-Object -Minimum).Minimum,1) }
        $row.TopUps=[int](@($s | ForEach-Object { [int]$_.TopUps }) | Measure-Object -Sum).Sum
        if($hot.Count){ $row.HottestC=[int]($hot | Measure-Object -Maximum).Maximum }
        $row.OnBattery=[bool]@($s | Where-Object { [bool]$_.OnBattery }).Count
        if($freed.Count){ $row.FreedGB=[math]::Round(($freed | Measure-Object -Sum).Sum,1) }
        if($start.Count){ $row.StartFreeGB=ConvertTo-YumHalfStep (($start | Measure-Object -Average).Average) }
        $gc=@($newest | ForEach-Object { & $field $_ 'GpuState' } | Where-Object { $_ -in $script:YumGpuCheckStates }) | Select-Object -First 1
        if($gc){ $row.GpuCheck=[string]$gc }
        $pr=@($s | ForEach-Object { & $field $_ 'Priority' } | Where-Object { $_ -in 'Raised','Profile','Kept','Blocked','Failed' })
        if($pr.Count){ $row.Priority=(@($pr | Where-Object { $_ -in 'Raised','Profile' }).Count*2 -gt $pr.Count) }
        $pm=@(@($s | ForEach-Object { & $field $_ 'PowerMode' } | Where-Object { $_ -in $script:YumPowerModes }) | Group-Object | Sort-Object @{Expression={$_.Count};Descending=$true},@{Expression={$_.Name}}) | Select-Object -First 1
        if($null -ne $pm){ $row.PowerMode=[string]$pm.Name }
        if($vram.Count){ $row.VramPeakPct=ConvertTo-YumFiveStep (($vram | Measure-Object -Maximum).Maximum) }
        if($commit.Count){ $row.CommitPeakPct=ConvertTo-YumFiveStep (($commit | Measure-Object -Maximum).Maximum) }
        # 5.29.0 (CEO): a game the checks would refuse is left out on its own (logged) - it no longer stops the whole share.
        $why=Test-YumGameSessionRow -Game $row -PersonalWords $personal
        if($why){ try{ Write-YumLog ('Community: {0} left out of the shared game results - {1}.' -f $name,$why) }catch{}; continue }
        $rows.Add($row)
    }
    if($rows.Count -eq 0){ return $null }
    $ver='';try{$ver=[string]$script:Yum.Config.Version}catch{}
    $m=[ordered]@{Cpu=(ConvertTo-YumCpuDisplayName ([string]$Machine.Cpu));CpuKey=[string]$Machine.CpuKey;Cores=[int]$Machine.Cores;Threads=[int]$Machine.Threads;Hybrid=[bool]$Machine.Hybrid;Laptop=[bool]$Machine.Laptop;Windows=[string]$Machine.Windows}
    if($Gpu){ $m.Gpu=$Gpu }
    if($RamGB -gt 0){ $m.RamGB=$RamGB }
    $games=@($rows.ToArray()); if(-not $AllGames){ $games=@($games | Select-Object -First $script:YumCommunityMaxGames) }
    return [ordered]@{Schema=$script:YumCommunitySchema;Kind='yumram-game-sessions';App=$ver;Day=(Get-Date).ToUniversalTime().ToString('yyyy-MM-dd');Machine=$m;Games=$games}
}

$script:YumCommunityMaxGames=40   # Test-YumGameSessionsPayload and Server\community-worker.js: 1 to 40 games a send

# 5.29.1 (owner via CEO, "never stop sending"): the fields people already agreed to with "Share how my games run"
# (YUMRAM 5.28.8). Until they say yes to the few new numbers 5.28.9 added, their results keep going out with only these.
$script:YumGamesOldListGameFields=@('Game','CareLevel','Sessions','Minutes','CpuAvg','CpuMax','GpuMax','LowestFreeGB','TopUps','HottestC','OnBattery')
$script:YumGamesOldListMachineFields=@('Cpu','CpuKey','Cores','Threads','Hybrid','Laptop','Windows','Gpu','RamGB')
$script:YumGamesOldListTopFields=@('Schema','Kind','App','Day','Machine','Games')   # QA: the 5.28.8 frame, nothing else

function ConvertTo-YumGamesOldList {
    # A game result with only the 5.28.8 fields (the order kept); $null stays $null. Pure - nothing is sent here.
    param($Payload)
    if($null -eq $Payload){ return $null }
    $pick={ param($o,[string[]]$keep) $r=[ordered]@{}; foreach($k in $keep){ if(Test-YumHasField $o $k){ $r[$k]=$o.$k } }; $r }
    $out=[ordered]@{}
    foreach($k in @(Get-YumFieldNames $Payload)){
        if($k -eq 'Machine'){ $out.Machine=& $pick $Payload.Machine $script:YumGamesOldListMachineFields }
        elseif($k -eq 'Games'){ $out.Games=@(@($Payload.Games) | ForEach-Object { & $pick $_ $script:YumGamesOldListGameFields }) }
        elseif($k -in $script:YumGamesOldListTopFields){ $out[$k]=$Payload.$k }   # anything else at the top is left out
    }
    return $out
}
function Get-YumGameWaitCode {
    # 5.29.3 (Q-014): why the newest game played on this PC has not been shared, as one word; '' when it was shared or there
    # is nothing to say. Only reads what is on this PC. Returns @{Code;Name}. The words for it: Get-YumGameWaitText.
    # -Session / -Now: tests.
    param($Session=$null,[datetime]$Now=[datetime]::UtcNow)
    $none=[pscustomobject]@{Code='';Name=''}
    try{
        $cfg=Get-YumCommunityConfig; if(-not [bool]$cfg.ShareResults -or $cfg.Endpoint -notmatch '^https://'){ return $none }   # the switch above says it
        if($null -eq $Session){ $Session=Get-YumLastGameSession }
        if($null -eq $Session){ return $none }
        $name=[string]$Session.Name; $mk={ param($c) [pscustomobject]@{Code=$c;Name=$name} }
        $started=[datetime]::Parse([string]$Session.Started,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
        $at={ param($k) $v=''; try{ $v=[string]$script:Yum.Config[$k] }catch{}; if($v){ try{ return [datetime]::Parse($v,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() }catch{} }; return [datetime]::MinValue }
        if($started -le (& $at 'CommunityGamesSentThrough')){ return $none }
        if($started -le (& $at 'CommunityShareFrom')){ return (& $mk 'before') }
        if([double]$Session.Minutes -lt 1){ return (& $mk 'short') }
        if(-not (Test-YumGameSessionShareable $Session)){ return (& $mk 'unknown') }
        if(Test-YumNameHasPersonal -Name $name){ return (& $mk 'personal') }
        if(Test-YumFirstSendNoticeWaiting){ return (& $mk 'notice') }
        $sent=0; try{ if([string]$script:Yum.Config['CommunitySendDay'] -eq $Now.ToString('yyyy-MM-dd')){ $sent=[int]$script:Yum.Config['CommunitySendCount'] } }catch{}
        if($sent -ge $script:YumCommunityDailySends){ return (& $mk 'daily') }
        $last=& $at 'CommunityLastGamesSendAt'
        if($Now -lt $last.AddMinutes($script:YumCommunityMinGapMinutes) -and $Now -ge $last.AddMinutes(-1)){ return (& $mk 'gap') }
        return (& $mk 'next')
    }catch{ return $none }
}

function Get-YumGameWaitText {
    # The sentence for Get-YumGameWaitCode, in plain words. '' for nothing to say. Pure.
    param([string]$Code,[string]$Name='')
    $g=$(if([string]::IsNullOrWhiteSpace($Name)){ 'Your last game' }else{ '"{0}"' -f $Name })
    switch($Code){
        'before'   { return ('{0} isn''t shared, because you played it before you turned sharing on.' -f $g) }
        'short'    { return ('{0} isn''t shared, because it ran for less than a minute.' -f $g) }
        'unknown'  { return ('{0} stays on this PC. YUMRAM only shares games it knows by name or finds in a game store''s library, so that a private folder name is never sent.' -f $g) }
        'personal' { return 'Your last game stays on this PC, because its name contains your Windows or PC name.' }
        'notice'   { return '' }   # the line above already says it
        'next'     { return '' }   # it goes out within a minute, or the failed try is named above
        'daily'    { return ('{0} waits, because YUMRAM sends at most {1} times a day. From tomorrow on it goes out after your next game or when YUMRAM starts.' -f $g,$script:YumCommunityDailySends) }
        'gap'      { return ('{0} goes out by itself in a few minutes.' -f $g) }
    }
    return ''
}

function Select-YumGameSessionsToSend {
    # 5.29.0 (QA, #103): what one send carries - the OLDEST game sessions whose result fits the results server (at most
    # 40 games and $script:YumCommunityMaxBytes as sent). Before, a heavy player could be over the limit and refused on
    # every try, and sessions past the 40th game were marked shared without being sent. Oldest first, because "shared"
    # is remembered as the newest start time sent (Set-YumCommunityGamesSent): the newer sessions left out wait for the
    # next send. Returns Sessions (to mark as shared after a send that worked), Payload ($null: nothing to send), Left.
    param([object[]]$Sessions,$Machine=(Get-YumCommunityMachine),[string]$Gpu=(Get-YumCommunityGpuName),[int]$RamGB=(Get-YumCommunityRamGB),[int]$MaxBytes=$script:YumCommunityMaxBytes)
    $sorted=@(@($Sessions | Where-Object { $null -ne $_ }) | Sort-Object -Property @{Expression={ try{ [datetime]::Parse([string]$_.Started,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() }catch{ [datetime]::MinValue } }})
    $n=$sorted.Count
    $build={ param([int]$k) if($k -le 0){ return $null }; New-YumGameSessionsPayload -Sessions @($sorted | Select-Object -First $k) -Machine $Machine -Gpu $Gpu -RamGB $RamGB -AllGames }
    $fits={ param($p) if($null -eq $p){ return $true }; if(@($p.Games).Count -gt $script:YumCommunityMaxGames){ return $false }; return ([Text.Encoding]::UTF8.GetByteCount((ConvertTo-YumCommunitySendText -Payload $p)) -le $MaxBytes) }
    $p=& $build $n
    if(& $fits $p){ return [pscustomobject]@{Sessions=$sorted;Payload=$p;Left=0} }
    $lo=0; $hi=$n   # fits with $lo sessions, not with $hi
    while(($hi-$lo) -gt 1){ $mid=[int][math]::Floor(($lo+$hi)/2); if(& $fits (& $build $mid)){ $lo=$mid }else{ $hi=$mid } }
    return [pscustomobject]@{Sessions=@($sorted | Select-Object -First $lo);Payload=(& $build $lo);Left=($n-$lo)}
}

function Get-YumMeasuredValue {
    # 5.28.9 (CEO): a shared value as a number, or $null when it was not measured: absent, null, "", or 0 or less (YUMRAM
    # 5.28.8 sent 0 for "could not measure"). CpuMax 0 with no CpuAvg is not measured either. Pure.
    param($Obj,[string]$Name)
    if(-not (Test-YumHasField $Obj $Name)){ return $null }
    $v=$Obj.$Name; if($null -eq $v -or "$v" -eq ''){ return $null }
    $d=0.0; if(-not [double]::TryParse("$v",[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$d)){ return $null }
    if($d -le 0){ return $null }
    return $d
}

function New-YumGameKnowledge {
    # 5.28.7: turns shared game results into the "Games" section of the public file: per game and memory group
    # (8/16/32/64+ GB), how many different PCs, hours, the median lowest free memory, top-ups per hour and how many
    # laptops / desktops ran very hot. Only rows with -MinPcs different PCs are kept (one odd PC cannot move anything).
    # $Submissions: checked "yumram-game-sessions" payloads; $AuthorOf: optional submission -> account map.
    param([object[]]$Submissions,[hashtable]$AuthorOf=@{},[int]$MinPcs=3)
    $flat=New-Object System.Collections.Generic.List[object]
    foreach($s in @($Submissions)){
        if($null -eq $s){ continue }
        $m=$s.Machine; $author=''; try{ $author=[string]$AuthorOf[[Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($s)] }catch{}
        $band=Get-YumRamBand -TotalGB ([double](Get-YumMeasuredValue $m 'RamGB'))   # 0 / absent: no memory group, not counted
        # 5.28.9 (CEO, I3b): a PC is its CPU key + memory group + laptop or desktop only - no graphics name, no exact RAM -
        # so one PC before and after the I1/I3 fixes (graphics chip, 15 -> 16 GB) counts once. Look-alike PCs merging
        # can only undercount, the safe direction for the 3+ PCs rule.
        $pc=if($author){ 'gh:'+$author }else{ '{0}|{1}|{2}' -f [string]$m.CpuKey,$band,[bool]$m.Laptop }
        # 5.28.9 (CEO, I2): one game under any of its names (Get-YumGameKey): old split rows ("Marvel" + "Marvel-Win64-
        # Shipping") are ADDED together below (one session at a time, so their minutes never overlap).
        foreach($g in @($s.Games)){ $gk=Get-YumGameKey ([string]$g.Game); if($band -and $gk){ $flat.Add([pscustomobject]@{Key=('{0}|{1}' -f $gk,$band);Game=[string]$g.Game;Band=$band;Pc=$pc;Laptop=[bool]$m.Laptop;G=$g}) } }
    }
    $med={ param($v) $x=@($v | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ } | Sort-Object); if($x.Count -eq 0){ return $null }; $i=[int][math]::Floor($x.Count/2); if($x.Count % 2){ return $x[$i] }; return ($x[$i-1]+$x[$i])/2 }
    $rows=@()
    foreach($grp in @($flat | Group-Object Key)){
        $pcs=@($grp.Group | Select-Object -ExpandProperty Pc -Unique); if($pcs.Count -lt $MinPcs){ continue }
        $mins=(@($grp.Group | ForEach-Object { [double]$_.G.Minutes }) | Measure-Object -Sum).Sum
        $tops=(@($grp.Group | ForEach-Object { [double]$_.G.TopUps }) | Measure-Object -Sum).Sum
        # per PC: its lowest free memory and hottest reading (so a PC that shared often counts once)
        $perPc=@($grp.Group | Group-Object Pc | ForEach-Object {
            $lows=@($_.Group | ForEach-Object { Get-YumMeasuredValue $_.G 'LowestFreeGB' } | Where-Object { $null -ne $_ })
            $hots=@($_.Group | ForEach-Object { Get-YumMeasuredValue $_.G 'HottestC' } | Where-Object { $null -ne $_ })
            [pscustomobject]@{Laptop=[bool]$_.Group[0].Laptop;Low=$(if($lows.Count){($lows | Measure-Object -Minimum).Minimum}else{$null});Hot=$(if($hots.Count){($hots | Measure-Object -Maximum).Maximum}else{$null})} })
        $lap=@($perPc | Where-Object { $_.Laptop -and $null -ne $_.Hot }); $desk=@($perPc | Where-Object { -not $_.Laptop -and $null -ne $_.Hot })
        $rows+=[ordered]@{Game=(Get-YumCommunityGameTitle -Names @($grp.Group | ForEach-Object { $_.Game }));RamBand=$grp.Group[0].Band;Pcs=$pcs.Count;Hours=[math]::Round($mins/60,1,[MidpointRounding]::AwayFromZero)
            LowFreeGB=$(if($null -ne ($v=& $med @($perPc | ForEach-Object { $_.Low }))){[math]::Round($v,1,[MidpointRounding]::AwayFromZero)}else{$null})
            TopUpsPerHour=$(if($mins -gt 0){[math]::Round($tops/($mins/60),2,[MidpointRounding]::AwayFromZero)}else{0})
            HotLaptopShare=$(if($lap.Count){[math]::Round(@($lap | Where-Object { $_.Hot -ge 95 }).Count/$lap.Count,2,[MidpointRounding]::AwayFromZero)}else{0})
            HotDesktopShare=$(if($desk.Count){[math]::Round(@($desk | Where-Object { $_.Hot -ge 90 }).Count/$desk.Count,2,[MidpointRounding]::AwayFromZero)}else{0})}
    }
    return @($rows | Sort-Object { -[int]$_.Pcs },{ [string]$_.Game })
}

function Test-YumCommunitySummary {
    # 5.28.9: '' when a combined-results file (the results server's GET /summary, or Community/cpu-community.json) holds
    # only what it may: Schema 1, CPUs and games with 3 or more PCs each, plain names, numbers - else the reason.
    param($Doc,[int]$MinPcs=3)
    try{
        if($null -eq $Doc -or [int]$Doc.Schema -ne $script:YumCommunitySchema){ return 'wrong format' }
        $cpuKeys=@('Key','Name','Cores','Threads','Hybrid','CacheGroups','Laptop','Contributors','Knowledge')
        foreach($c in @($Doc.Cpus | Where-Object { $null -ne $_ })){
            if([int]$c.Contributors -lt $MinPcs){ return ('a CPU with fewer than {0} PCs' -f $MinPcs) }
            foreach($p in @(Get-YumFieldNames $c)){ if($p -notin $cpuKeys){ return ('unexpected CPU field {0}' -f $p) } }
        }
        $gameKeys=@('Game','RamBand','Pcs','Hours','LowFreeGB','TopUpsPerHour','HotLaptopShare','HotDesktopShare')
        foreach($g in @($Doc.Games | Where-Object { $null -ne $_ })){
            if([int]$g.Pcs -lt $MinPcs){ return ('a game with fewer than {0} PCs' -f $MinPcs) }
            if([string]$g.Game -notmatch '^[A-Za-z0-9 ._+\-]{1,60}$' -or (Test-YumNameHasPersonal -Name ([string]$g.Game) -Words @())){ return 'bad game name' }
            if([string]$g.RamBand -notin '8','16','32','64+'){ return 'bad memory group' }
            foreach($p in @(Get-YumFieldNames $g)){ if($p -notin $gameKeys){ return ('unexpected game field {0}' -f $p) } }
        }
        return ''
    }catch{ return ('unreadable: {0}' -f $_.Exception.Message) }
}

function Test-YumGameSessionsPayload {
    # Rejects anything that is not plausible game-session data, or carries more than it should.
    # 5.28.9 (CEO, #78): -PersonalWords: the words no game name may hold (default: this PC's user and PC name).
    param($Payload,[string[]]$PersonalWords=$null)
    try{
        if($null -eq $PersonalWords){ $PersonalWords=@(Get-YumPersonalWords) }
        if($null -eq $Payload -or [int]$Payload.Schema -ne $script:YumCommunitySchema -or [string]$Payload.Kind -ne 'yumram-game-sessions'){return 'wrong format'}
        $m=$Payload.Machine
        if([string]::IsNullOrWhiteSpace([string]$m.Cpu) -or ([string]$m.Cpu).Length -gt 120){return 'CPU name missing or too long'}
        if([int]$m.Threads -lt 1 -or [int]$m.Threads -gt 512 -or [int]$m.Cores -lt 1 -or [int]$m.Cores -gt [int]$m.Threads){return 'impossible core counts'}
        $val={ param($o,[string]$n) if(Test-YumHasField $o $n){ $o.$n }else{ $null } }   # 5.28.9: unmeasured values are left out
        if(([string](& $val $m 'Gpu')).Length -gt 120){return 'graphics name too long'}
        # 5.28.9 (CEO): YUMRAM 5.28.8 sent 0 for a value it could not measure (RamGB 0, HottestC 0, ...) - such a 0 or less
        # is "not measured": accepted, and never counted (New-YumGameKnowledge, Get-YumMeasuredValue).
        if((Test-YumHasField $m 'RamGB') -and [double]$m.RamGB -gt 4096){return 'impossible RAM size'}
        $gs=@($Payload.Games); if($gs.Count -lt 1 -or $gs.Count -gt 40){return 'wrong number of games'}
        foreach($g in $gs){ $why=Test-YumGameSessionRow -Game $g -PersonalWords $PersonalWords; if($why){ return $why } }
        return ''
    }catch{ return ('unreadable: {0}' -f $_.Exception.Message) }
}

function Test-YumGameSessionRow {
    # One game of a shared result: '' when it may be sent, else why not. 5.29.0: its own function, so the builder can leave
    # out one bad game instead of the whole share being refused (Test-YumGameSessionsPayload still checks them all).
    param($Game,[string[]]$PersonalWords=$null)
    try{
        if($null -eq $PersonalWords){ $PersonalWords=@(Get-YumPersonalWords) }
        $g=$Game
        $val={ param($o,[string]$n) if(Test-YumHasField $o $n){ $o.$n }else{ $null } }
        if($null -eq $g){ return 'empty game' }
        if([string]$g.Game -notmatch '^[A-Za-z0-9 ._+\-]{1,60}$'){return 'bad game name'}
        if(Test-YumNameHasPersonal -Name ([string]$g.Game) -Words $PersonalWords){return 'game name holds a user or PC name'}
        if([string]$g.CareLevel -notin $script:YumCareLevels){return 'bad CPU care level'}
        if([int]$g.Sessions -lt 1 -or [int]$g.Sessions -gt 1000){return 'bad session count'}
        if([int]$g.Minutes -lt 1 -or [int]$g.Minutes -gt 100000){return 'bad minutes'}
        foreach($k in 'CpuAvg','CpuMax','GpuMax'){ $v=& $val $g $k; if($null -ne $v -and "$v" -ne '' -and [double]$v -gt 100){return ('bad {0}' -f $k)} }
        $v=& $val $g 'HottestC'; if($null -ne $v -and "$v" -ne '' -and [double]$v -gt 0 -and ([double]$v -lt 5 -or [double]$v -gt 125)){return 'bad temperature'}
        $v=& $val $g 'LowestFreeGB'; if($null -ne $v -and "$v" -ne '' -and [double]$v -gt 4096){return 'bad free RAM'}
        # 5.28.9 (CEO, I4): the same checks as Server\community-worker.js - numbers in range, fixed choices, nothing else.
        $has={ param($n) Test-YumHasField $g $n }
        if((& $has 'FreedGB') -and ([double]$g.FreedGB -lt 0 -or [double]$g.FreedGB -gt 100000)){return 'bad freed memory'}
        if((& $has 'StartFreeGB') -and ([double]$g.StartFreeGB -lt 0 -or [double]$g.StartFreeGB -gt 4096 -or ([double]$g.StartFreeGB*2) -ne [math]::Floor([double]$g.StartFreeGB*2))){return 'bad start free memory'}
        if((& $has 'GpuCheck') -and [string]$g.GpuCheck -cnotin $script:YumGpuCheckStates){return 'bad graphics check'}
        if((& $has 'Priority') -and $g.Priority -isnot [bool]){return 'bad priority'}
        if((& $has 'PowerMode') -and [string]$g.PowerMode -cnotin $script:YumPowerModes){return 'bad power mode'}
        foreach($k in 'VramPeakPct','CommitPeakPct'){ if((& $has $k) -and ([double]$g.$k -lt 0 -or [double]$g.$k -gt 100 -or ([double]$g.$k % 5) -ne 0)){return ('bad {0}' -f $k)} }
        $known=@('Game','CareLevel','Sessions','Minutes','CpuAvg','CpuMax','GpuMax','LowestFreeGB','TopUps','HottestC','OnBattery','FreedGB','StartFreeGB','GpuCheck','Priority','PowerMode','VramPeakPct','CommitPeakPct')
        foreach($p in @(Get-YumFieldNames $g)){ if($p -notin $known){ return ('unexpected field {0}' -f $p) } }
        return ''
    }catch{ return ('unreadable: {0}' -f $_.Exception.Message) }
}

function Get-YumServerRefusal {
    # 5.29.0 (CEO, friends' sharing): the results server's own answer when it said no - "400: care", "413: too large" - from
    # the error WebClient throws (any exception in the chain with a Response). '' when there is no server answer
    # (offline, a name that does not resolve, a timeout).
    param($Exception)
    $e=$Exception
    for($i=0; $null -ne $e -and $i -lt 6; $i++){
        $r=$null; try{ if($e.PSObject.Properties['Response']){ $r=$e.Response } }catch{}
        if($null -ne $r){
            $code=0; try{ $code=[int]$r.StatusCode }catch{}
            $word=''
            try{ $sr=New-Object IO.StreamReader($r.GetResponseStream()); try{ $body=$sr.ReadToEnd() }finally{ $sr.Dispose() }; if($body -match '"error"\s*:\s*"([^"]{1,60})"'){ $word=$Matches[1] } }catch{}
            if($code -gt 0){ return ('{0}{1}' -f $code,$(if($word){': '+$word}else{''})) }
        }
        $e=$e.InnerException
    }
    return ''
}

function Send-YumCommunityResults {
    # Sends only what Test-YumCommunityPayload accepts, only to the YUMRAM results server. Returns @{Success;Reason}.
    param([Parameter(Mandatory)]$Payload,[scriptblock]$Poster)
    $games=([string]$Payload.Kind -eq 'yumram-game-sessions')   # 5.28.7
    $bad=if($games){ Test-YumGameSessionsPayload -Payload $Payload }else{ Test-YumCommunityPayload -Payload $Payload }
    if($bad){ return [pscustomobject]@{Success=$false;Reason=('Not sent: {0}.' -f $bad)} }
    $cfg=Get-YumCommunityConfig
    $text=ConvertTo-YumCommunitySendText -Payload $Payload   # 5.29.0: without layout spaces (same content as shown)
    $bytes=[Text.Encoding]::UTF8.GetByteCount($text)
    if($bytes -gt $script:YumCommunityMaxBytes){ return [pscustomobject]@{Success=$false;Reason=('Not sent: too much for one send ({0} bytes; the results server takes {1}).' -f $bytes,$script:YumCommunityMaxBytes)} }
    if($cfg.Endpoint -match '^https://'){
        if($null -eq $Poster){ $Poster={ param($url,$body)
            [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $wc=New-Object System.Net.WebClient; try{ $wc.Headers['User-Agent']='YUMRAM-Community'; $wc.Headers['Content-Type']='application/json'; return $wc.UploadString($url,'POST',$body) }finally{$wc.Dispose()} } }
        try{ $resp=[string](& $Poster ($cfg.Endpoint.TrimEnd('/')+'/submit') $text)
            # Only the YUMRAM results server's own answer counts as shared (a placeholder page answers anything).
            if($resp -notmatch '"ok"\s*:\s*true'){ return [pscustomobject]@{Success=$false;Reason='The YUMRAM results server did not confirm it. Nothing was marked as shared.'} }
            try{Write-YumLog ('Community: shared {0} ({1}, {2} rows).' -f $(if($games){'game results'}else{'game benchmark results'}),$Payload.Machine.Cpu,@($(if($games){$Payload.Games}else{$Payload.Results})).Count)}catch{}; return [pscustomobject]@{Success=$true;Reason=$(if($games){'Thanks - this helps YUMRAM keep games running smoothly on PCs like yours.'}else{'Thank you - your results were shared. Everyone with a similar CPU benefits from the next community update.'})} }
        catch{
            # 5.29.0: the server's own reason when it answered no, so the log says what was wrong.
            $no=Get-YumServerRefusal -Exception $_.Exception
            if($no){ return [pscustomobject]@{Success=$false;Reason=('The YUMRAM results server refused it ({0}). Nothing was marked as shared.' -f $no)} }
            return [pscustomobject]@{Success=$false;Reason=('Could not reach the YUMRAM results server: {0}' -f $_.Exception.Message)}
        }
    }
    # No server configured: nothing leaves this PC (5.28.7: shared results are never put on GitHub).
    return [pscustomobject]@{Success=$false;NoServer=$true;Reason='Sharing starts once the YUMRAM results server is live. Nothing was sent.'}
}

# ---------------------------------------------------------------- receiving: shared results for this CPU
function Get-YumCommunityFilePath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'cpu-community.json') }

function Update-YumCommunityKnowledge {
    # Downloads the public community file at most once a week (or -Force). Safe to call often.
    param([switch]$Force,[scriptblock]$Getter)
    $cfg=Get-YumCommunityConfig
    if(-not $cfg.UseShared){return $false}
    $path=Get-YumCommunityFilePath
    if(-not $Force -and (Test-Path -LiteralPath $path)){ if(((Get-Date)-(Get-Item -LiteralPath $path).LastWriteTime).TotalDays -lt 7){return $false} }
    if($null -eq $Getter){ $Getter={ param($u) [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; $wc=New-Object System.Net.WebClient; try{ $wc.Headers['User-Agent']='YUMRAM-Community'; return $wc.DownloadString($u) }finally{$wc.Dispose()} } }
    try{
        $text=[string](& $Getter $cfg.FeedUrl)
        $doc=$text | ConvertFrom-Json   # validate before saving
        if($null -eq $doc -or [int]$doc.Schema -ne $script:YumCommunitySchema){ throw 'unexpected format' }
        Set-Content -LiteralPath $path -Value $text -Encoding UTF8
        $script:Yum['CommunityKnowledge']=$null
        try{Write-YumLog ('Community: downloaded shared game results ({0} CPUs).' -f @($doc.Cpus).Count)}catch{}
        return $true
    }catch{
        # Touch the old file so a failing network is not retried every minute.
        try{ if(Test-Path -LiteralPath $path){ (Get-Item -LiteralPath $path).LastWriteTime=Get-Date } }catch{}
        $why=[string]$_.Exception.Message; if($_.Exception.InnerException){$why=[string]$_.Exception.InnerException.Message}
        $why=if($why -match '404'){'nothing has been published yet'}elseif($why -match 'format'){'the file had an unexpected format'}else{('no connection: {0}' -f ($why -replace '^.*?: \"?',''))}
        try{Write-YumLog ('Community: shared results not updated - {0}. Trying again in a week.' -f $why)}catch{}
        return $false
    }
}

function Get-YumCommunityKnowledgeForThisPc {
    # Knowledge in the same shape as cpu-knowledge.json, from other people with this CPU (>= 3 contributors).
    param($Doc,$Machine=(Get-YumCommunityMachine),[int]$MinContributors=3)
    if($null -eq $Doc){
        $cfg=Get-YumCommunityConfig; if(-not $cfg.UseShared){return $null}
        $p=Get-YumCommunityFilePath; if(-not (Test-Path -LiteralPath $p)){return $null}
        try{ $Doc=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json }catch{ return $null }
    }
    $cpus=@($Doc.Cpus | Where-Object { $null -ne $_ -and [int]$_.Contributors -ge $MinContributors })
    $match=@($cpus | Where-Object { [string]$_.Key -eq [string]$Machine.CpuKey })
    $how='your CPU'
    if($match.Count -eq 0){
        # Same layout (cores, threads, hybrid, cache groups, laptop/desktop) is the next best thing.
        $match=@($cpus | Where-Object { [int]$_.Cores -eq [int]$Machine.Cores -and [int]$_.Threads -eq [int]$Machine.Threads -and [bool]$_.Hybrid -eq [bool]$Machine.Hybrid -and [int]$_.CacheGroups -eq [int]$Machine.CacheGroups -and [bool]$_.Laptop -eq [bool]$Machine.Laptop } | Sort-Object { -[int]$_.Contributors })
        $how='CPUs laid out like yours'
    }
    if($match.Count -eq 0){return $null}
    $c=$match[0]
    return [pscustomobject]@{Source='community';Contributors=[int]$c.Contributors;How=$how;Machine=[string]$c.Name
        Knowledge=@($c.Knowledge | ForEach-Object { [pscustomobject]@{GameClass=[string]$_.GameClass;GameKey=[string]$_.GameClass;Hog=[string]$_.Load;Low1ByLevel=$_.Low1} })}
}

function Start-YumCommunityFetch {
    # Weekly download of the shared results file, in its own background runspace (never blocks the window or CPU care).
    try{
        $cfg=Get-YumCommunityConfig; if(-not $cfg.UseShared){return}
        $p=Get-YumCommunityFilePath
        if((Test-Path -LiteralPath $p) -and ((Get-Date)-(Get-Item -LiteralPath $p).LastWriteTime).TotalDays -lt 7){return}
        $ps=[powershell]::Create()
        [void]$ps.AddScript({
            param($Shared,[string]$Root)
            foreach($m in 'Core\Logging.ps1','Core\Community.ps1'){ . (Join-Path $Root $m) }
            $script:Yum=$Shared
            [void](Update-YumCommunityKnowledge)
        }.ToString()).AddArgument($script:Yum).AddArgument([string]$script:Yum.Root)
        $script:Yum['CommunityFetchPs']=$ps
        $script:Yum['CommunityFetchAsync']=$ps.BeginInvoke()
    }catch{ try{Write-YumLogException -Context 'Community fetch start failed' -Exception $_.Exception}catch{} }
}
