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
        Share=[bool](& $get 'CommunityShareEnabled' $false)
        GamesShare=[bool](& $get 'CommunityGamesShareEnabled' $false)   # 5.28.7 (#53): game results have their own switch
        UseShared=[bool](& $get 'CommunityUseShared' $true)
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

# ---------------------------------------------------------------- 5.28.7: real games people play (opt-in)
# Only what helps tune games per kind of PC (the user's rule: collect the necessary, nothing else).
# Per game: its name, how many sessions and minutes, CPU and graphics load, lowest free RAM, RAM top-ups, the hottest
# reading and the CPU care level in use. Per PC: CPU, graphics card, RAM size, laptop or desktop, Windows build and
# YUMRAM version. Never: paths, user or PC names, other programs, IDs, addresses or times of day.
$script:YumCareLevels=@('Off','Gentle','Balanced','Strong')

function ConvertTo-YumCommunityGameName {
    # A game's process name, cleaned: letters, digits, space . _ + - only, at most 60 characters.
    param([string]$Name)
    $n=(([string]$Name) -replace '\.exe$','' -replace '[^A-Za-z0-9 ._+\-]','').Trim()
    if($n.Length -gt 60){ $n=$n.Substring(0,60) }
    return $n
}

function Get-YumCommunityGpuName {
    # The graphics card games run on: the fast (NVIDIA / AMD / Intel Arc) one when there are two.
    try{
        $g=@(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object { [string]$_.Name -and [string]$_.Name -notmatch '(?i)basic display|remote|virtual|parsec|meta|idd|mirror' } | ForEach-Object { [string]$_.Name })
        $fast=@($g | Where-Object { $_ -match '(?i)nvidia|geforce|rtx|gtx|radeon|arc a|arc b' })
        $n=if($fast.Count){ $fast[0] }elseif($g.Count){ $g[0] }else{ '' }
        $n=($n -replace '\((R|TM|C)\)','' -replace '\s+',' ').Trim(); if($n.Length -gt 120){ $n=$n.Substring(0,120) }
        return $n
    }catch{ return '' }
}

function Get-YumCommunityRamGB {
    try{ return [int][math]::Round([double](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).TotalPhysicalMemory/1GB,0) }catch{ return 0 }
}

function Get-YumGameSessionsForSharing {
    # Game sessions on this PC (game-sessions.json, the last 20 of at least a minute) started after -Since.
    param([string]$Since='')
    $list=@()
    try{ $p=Get-YumGameSessionPath; if(Test-Path -LiteralPath $p){ $list=@(Read-YumJsonList -Path $p) } }catch{ $list=@() }
    $after=[datetime]::MinValue; if($Since){ try{ $after=[datetime]::Parse($Since,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind) }catch{} }
    return @($list | Where-Object { $null -ne $_ -and [double]$_.Minutes -ge 1 -and $(try{ [datetime]::Parse([string]$_.Started,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind) -gt $after }catch{ $false }) })
}

function New-YumGameSessionsPayload {
    # The exact text that would be shared about the games played on this PC, or $null when there is nothing.
    param([object[]]$Sessions,$Machine=(Get-YumCommunityMachine),[string]$Gpu=(Get-YumCommunityGpuName),[int]$RamGB=(Get-YumCommunityRamGB))
    $rows=New-Object System.Collections.Generic.List[object]
    $groups=@($Sessions | Where-Object { $null -ne $_ } | Group-Object -Property { '{0}|{1}' -f (ConvertTo-YumCommunityGameName ([string]$_.Name)),$(if([string]$_.CareLevel -in $script:YumCareLevels){[string]$_.CareLevel}else{'Balanced'}) })
    foreach($g in $groups){
        $name,$care=$g.Name -split '\|',2
        if(-not $name){ continue }
        $s=@($g.Group)
        $num={ param($prop) @($s | ForEach-Object { $_.$prop } | Where-Object { $null -ne $_ -and "$_" -ne '' } | ForEach-Object { [double]$_ }) }
        $cpuAvg=@(& $num 'CpuAvg'); $cpuMax=@(& $num 'CpuMax'); $gpuMax=@(& $num 'GpuMax'); $low=@(& $num 'MinAvailableGB'); $hot=@(& $num 'MaxTempC')   # @(): one value comes back bare
        $rows.Add([ordered]@{
            Game=$name; CareLevel=$care; Sessions=$s.Count
            Minutes=[int][math]::Round((@($s | ForEach-Object { [double]$_.Minutes }) | Measure-Object -Sum).Sum,0,[MidpointRounding]::AwayFromZero)
            CpuAvg=$(if($cpuAvg.Count){[int][math]::Round(($cpuAvg | Measure-Object -Average).Average,0)}else{$null})
            CpuMax=$(if($cpuMax.Count){[int]($cpuMax | Measure-Object -Maximum).Maximum}else{$null})
            GpuMax=$(if($gpuMax.Count){[int]($gpuMax | Measure-Object -Maximum).Maximum}else{$null})
            LowestFreeGB=$(if($low.Count){[math]::Round(($low | Measure-Object -Minimum).Minimum,1)}else{$null})
            TopUps=[int](@($s | ForEach-Object { [int]$_.TopUps }) | Measure-Object -Sum).Sum
            HottestC=$(if($hot.Count){[int]($hot | Measure-Object -Maximum).Maximum}else{$null})
            OnBattery=[bool]@($s | Where-Object { [bool]$_.OnBattery }).Count })
    }
    if($rows.Count -eq 0){ return $null }
    $ver='';try{$ver=[string]$script:Yum.Config.Version}catch{}
    $m=[ordered]@{Cpu=[string]$Machine.Cpu;CpuKey=[string]$Machine.CpuKey;Cores=[int]$Machine.Cores;Threads=[int]$Machine.Threads;Hybrid=[bool]$Machine.Hybrid;Laptop=[bool]$Machine.Laptop;Windows=[string]$Machine.Windows;Gpu=$Gpu;RamGB=$RamGB}
    return [ordered]@{Schema=$script:YumCommunitySchema;Kind='yumram-game-sessions';App=$ver;Day=(Get-Date).ToUniversalTime().ToString('yyyy-MM-dd');Machine=$m;Games=@($rows.ToArray() | Select-Object -First 40)}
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
        $pc=if($author){ 'gh:'+$author }else{ '{0}|{1}|{2}|{3}' -f [string]$m.CpuKey,[string]$m.Gpu,[int]$m.RamGB,[bool]$m.Laptop }
        $band=Get-YumRamBand -TotalGB ([double]$m.RamGB)
        foreach($g in @($s.Games)){ if($band){ $flat.Add([pscustomobject]@{Key=('{0}|{1}' -f ([string]$g.Game).ToLowerInvariant(),$band);Game=[string]$g.Game;Band=$band;Pc=$pc;Laptop=[bool]$m.Laptop;G=$g}) } }
    }
    $med={ param($v) $x=@($v | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ } | Sort-Object); if($x.Count -eq 0){ return $null }; $i=[int][math]::Floor($x.Count/2); if($x.Count % 2){ return $x[$i] }; return ($x[$i-1]+$x[$i])/2 }
    $rows=@()
    foreach($grp in @($flat | Group-Object Key)){
        $pcs=@($grp.Group | Select-Object -ExpandProperty Pc -Unique); if($pcs.Count -lt $MinPcs){ continue }
        $mins=(@($grp.Group | ForEach-Object { [double]$_.G.Minutes }) | Measure-Object -Sum).Sum
        $tops=(@($grp.Group | ForEach-Object { [double]$_.G.TopUps }) | Measure-Object -Sum).Sum
        # per PC: its lowest free memory and hottest reading (so a PC that shared often counts once)
        $perPc=@($grp.Group | Group-Object Pc | ForEach-Object {
            $lows=@($_.Group | ForEach-Object { $_.G.LowestFreeGB } | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
            $hots=@($_.Group | ForEach-Object { $_.G.HottestC } | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
            [pscustomobject]@{Laptop=[bool]$_.Group[0].Laptop;Low=$(if($lows.Count){($lows | Measure-Object -Minimum).Minimum}else{$null});Hot=$(if($hots.Count){($hots | Measure-Object -Maximum).Maximum}else{$null})} })
        $lap=@($perPc | Where-Object { $_.Laptop -and $null -ne $_.Hot }); $desk=@($perPc | Where-Object { -not $_.Laptop -and $null -ne $_.Hot })
        $rows+=[ordered]@{Game=$grp.Group[0].Game;RamBand=$grp.Group[0].Band;Pcs=$pcs.Count;Hours=[math]::Round($mins/60,1)
            LowFreeGB=$(if($null -ne ($v=& $med @($perPc | ForEach-Object { $_.Low }))){[math]::Round($v,1)}else{$null})
            TopUpsPerHour=$(if($mins -gt 0){[math]::Round($tops/($mins/60),2)}else{0})
            HotLaptopShare=$(if($lap.Count){[math]::Round(@($lap | Where-Object { $_.Hot -ge 95 }).Count/$lap.Count,2)}else{0})
            HotDesktopShare=$(if($desk.Count){[math]::Round(@($desk | Where-Object { $_.Hot -ge 90 }).Count/$desk.Count,2)}else{0})}
    }
    return @($rows | Sort-Object { -[int]$_.Pcs },{ [string]$_.Game })
}

function Test-YumGameSessionsPayload {
    # Rejects anything that is not plausible game-session data, or carries more than it should.
    param($Payload)
    try{
        if($null -eq $Payload -or [int]$Payload.Schema -ne $script:YumCommunitySchema -or [string]$Payload.Kind -ne 'yumram-game-sessions'){return 'wrong format'}
        $m=$Payload.Machine
        if([string]::IsNullOrWhiteSpace([string]$m.Cpu) -or ([string]$m.Cpu).Length -gt 120){return 'CPU name missing or too long'}
        if([int]$m.Threads -lt 1 -or [int]$m.Threads -gt 512 -or [int]$m.Cores -lt 1 -or [int]$m.Cores -gt [int]$m.Threads){return 'impossible core counts'}
        if(([string]$m.Gpu).Length -gt 120){return 'graphics name too long'}
        if([int]$m.RamGB -lt 0 -or [int]$m.RamGB -gt 4096){return 'impossible RAM size'}
        $gs=@($Payload.Games); if($gs.Count -lt 1 -or $gs.Count -gt 40){return 'wrong number of games'}
        foreach($g in $gs){
            if([string]$g.Game -notmatch '^[A-Za-z0-9 ._+\-]{1,60}$'){return 'bad game name'}
            if([string]$g.CareLevel -notin $script:YumCareLevels){return 'bad CPU care level'}
            if([int]$g.Sessions -lt 1 -or [int]$g.Sessions -gt 1000){return 'bad session count'}
            if([int]$g.Minutes -lt 1 -or [int]$g.Minutes -gt 100000){return 'bad minutes'}
            foreach($k in 'CpuAvg','CpuMax','GpuMax'){ $v=$g.$k; if($null -ne $v -and ([double]$v -lt 0 -or [double]$v -gt 100)){return ('bad {0}' -f $k)} }
            if($null -ne $g.HottestC -and ([double]$g.HottestC -lt 5 -or [double]$g.HottestC -gt 125)){return 'bad temperature'}
            if($null -ne $g.LowestFreeGB -and ([double]$g.LowestFreeGB -lt 0 -or [double]$g.LowestFreeGB -gt 4096)){return 'bad free RAM'}
        }
        return ''
    }catch{ return ('unreadable: {0}' -f $_.Exception.Message) }
}

function Send-YumCommunityResults {
    # Sends only what Test-YumCommunityPayload accepts, only to the YUMRAM results server. Returns @{Success;Reason}.
    param([Parameter(Mandatory)]$Payload,[scriptblock]$Poster)
    $games=([string]$Payload.Kind -eq 'yumram-game-sessions')   # 5.28.7
    $bad=if($games){ Test-YumGameSessionsPayload -Payload $Payload }else{ Test-YumCommunityPayload -Payload $Payload }
    if($bad){ return [pscustomobject]@{Success=$false;Reason=('Not sent: {0}.' -f $bad)} }
    $cfg=Get-YumCommunityConfig
    $text=ConvertTo-YumCommunityText -Payload $Payload
    if($cfg.Endpoint -match '^https://'){
        if($null -eq $Poster){ $Poster={ param($url,$body)
            [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $wc=New-Object System.Net.WebClient; try{ $wc.Headers['User-Agent']='YUMRAM-Community'; $wc.Headers['Content-Type']='application/json'; return $wc.UploadString($url,'POST',$body) }finally{$wc.Dispose()} } }
        try{ $resp=[string](& $Poster ($cfg.Endpoint.TrimEnd('/')+'/submit') $text)
            # Only the YUMRAM results server's own answer counts as shared (a placeholder page answers anything).
            if($resp -notmatch '"ok"\s*:\s*true'){ return [pscustomobject]@{Success=$false;Reason='The YUMRAM results server did not confirm it. Nothing was marked as shared.'} }
            try{Write-YumLog ('Community: shared {0} ({1}, {2} rows).' -f $(if($games){'game results'}else{'game benchmark results'}),$Payload.Machine.Cpu,@($(if($games){$Payload.Games}else{$Payload.Results})).Count)}catch{}; return [pscustomobject]@{Success=$true;Reason='Thank you - your results were shared. Everyone with a similar CPU benefits from the next community update.'} }
        catch{ return [pscustomobject]@{Success=$false;Reason=('Could not reach the YUMRAM results server: {0}' -f $_.Exception.Message)} }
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