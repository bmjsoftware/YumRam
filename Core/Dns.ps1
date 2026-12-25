#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.26.0 (user: "see which functions lack compared to competitors - make it stronger, better, faster"; GRC DNS Benchmark,
# Wise Care's network optimizer, NextDNS): every new website starts with a DNS lookup. YUMRAM measures how fast your
# current DNS answers compared with well-known public ones (some also block malware), and switches the network you use
# with one click - Windows asks for administrator permission, and Undo puts back exactly what you had.

$script:YumDnsChoices=@(
    [pscustomobject]@{Name='Cloudflare';Primary='1.1.1.1';Secondary='1.0.0.1';Blocks='';Note='Fast and private (no logs of your address kept beyond 25 hours).'}
    [pscustomobject]@{Name='Cloudflare (blocks malware)';Primary='1.1.1.2';Secondary='1.0.0.2';Blocks='malware';Note='Cloudflare that also refuses to look up known malware and phishing sites.'}
    [pscustomobject]@{Name='Quad9 (blocks malware)';Primary='9.9.9.9';Secondary='149.112.112.112';Blocks='malware';Note='Swiss non-profit; blocks known malware and phishing sites; does not keep your address.'}
    [pscustomobject]@{Name='Google';Primary='8.8.8.8';Secondary='8.8.4.4';Blocks='';Note='Fast and reliable; Google keeps short-term logs.'}
    [pscustomobject]@{Name='AdGuard (blocks ads)';Primary='94.140.14.14';Secondary='94.140.15.15';Blocks='ads';Note='Blocks known ad and tracking sites; some ads still show, and some sites may break.'}
)
$script:YumDnsTestNames=@('google.com','youtube.com','microsoft.com','amazon.com','wikipedia.org','reddit.com','discord.com','steampowered.com','netflix.com','github.com')

function Test-YumIpAddress { param([string]$Text) $ip=$null; return [System.Net.IPAddress]::TryParse([string]$Text,[ref]$ip) }

function Get-YumDnsAdapter {
    # The network actually used for the internet (default route with the lowest metric) - not a VPN tunnel.
    try{
        $routes=@(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Sort-Object { [int]$_.RouteMetric + [int]$_.InterfaceMetric })
        foreach($r in $routes){
            $a=Get-NetAdapter -InterfaceIndex $r.InterfaceIndex -ErrorAction SilentlyContinue
            if($null -eq $a -or [string]$a.Status -ne 'Up'){ continue }
            if([string]$a.InterfaceDescription -match '(?i)wireguard|wintun|tap-|tun|vpn|openvpn|nordlynx|proton|mullvad|virtual|hyper-v|vmware|virtualbox'){ continue }
            $servers=@((Get-DnsClientServerAddress -InterfaceIndex $r.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses | Where-Object { $_ })
            $static=$false
            try{ $k="HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($a.InterfaceGuid)"; $ns=[string](Get-ItemProperty -LiteralPath $k -ErrorAction Stop).NameServer; $static=-not [string]::IsNullOrWhiteSpace($ns) }catch{}
            return [pscustomobject]@{Index=[int]$r.InterfaceIndex;Alias=[string]$a.Name;Guid=[string]$a.InterfaceGuid;Description=[string]$a.InterfaceDescription;Servers=$servers;Static=$static}
        }
    }catch{}
    return $null
}

function Measure-YumDnsServer {
    # Median time (ms) for real lookups straight to this server (Windows' own cache is skipped). -1 = no answer.
    param([Parameter(Mandatory=$true)][string]$Server,[int]$Rounds=2)
    if(-not (Test-YumIpAddress $Server)){ return -1 }
    $t=New-Object System.Collections.Generic.List[double]; $fail=0
    foreach($round in 1..$Rounds){
        foreach($n in $script:YumDnsTestNames){
            $sw=[Diagnostics.Stopwatch]::StartNew()
            try{ $null=Resolve-DnsName -Name $n -Server $Server -Type A -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop; $t.Add($sw.Elapsed.TotalMilliseconds) }catch{ $fail++ }
        }
    }
    if($t.Count -lt [math]::Ceiling($script:YumDnsTestNames.Count*$Rounds/2)){ return -1 }   # mostly unanswered
    $s=@($t | Sort-Object); return [math]::Round($s[[int]([math]::Floor($s.Count/2))],0)
}

function Get-YumDnsBenchmark {
    # ~5-15 s. Your current DNS servers first, then the public choices. Read-only.
    $ad=Get-YumDnsAdapter
    $rows=@()
    $current=@(); if($ad){ $current=@($ad.Servers) }
    foreach($s in ($current | Select-Object -First 2)){
        $known=$script:YumDnsChoices | Where-Object { $_.Primary -eq $s -or $_.Secondary -eq $s } | Select-Object -First 1
        $rows+=[pscustomobject]@{Name=$(if($known){$known.Name+' (yours now)'}elseif($s -match '^(192\.168|10\.|172\.(1[6-9]|2\d|3[01])\.)'){'Your router ({0})' -f $s}else{'Yours now ({0})' -f $s});Server=$s;Ms=(Measure-YumDnsServer -Server $s);Current=$true;Choice=$known}
    }
    foreach($c in $script:YumDnsChoices){
        if($current -contains $c.Primary){ continue }
        $rows+=[pscustomobject]@{Name=$c.Name;Server=$c.Primary;Ms=(Measure-YumDnsServer -Server $c.Primary);Current=$false;Choice=$c}
    }
    $vpn=$false; try{ if(Get-Command Get-YumVpnTunnels -ErrorAction SilentlyContinue){ $vpn=(@(Get-YumVpnTunnels).Count -gt 0) } }catch{}
    return [pscustomobject]@{Adapter=$ad;Results=@($rows | Sort-Object @{Expression={ if([int]$_.Ms -lt 0){99999}else{[int]$_.Ms} }});Vpn=$vpn;Checked=(Get-Date)}
}

function Get-YumDnsUndoPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'dns-undo.json') }
function Get-YumDnsUndoMorePath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'dns-undo-more.json') }



function Start-YumDnsChange {
    # Returns @{Proc;ResultFile}. $Servers: two addresses, or 'reset' (back to automatic from the router).
    # 5.28.4 (#16): runs the fixed, hash-checked Core\Admin\SystemAdmin.ps1 (Dns), which checks the addresses again.
    param([Parameter(Mandatory=$true)][int]$Index,[Parameter(Mandatory=$true)][string[]]$Servers)
    $arg=if(@($Servers).Count -eq 1 -and $Servers[0] -eq 'reset'){ 'reset' }else{ $ok=@($Servers | Where-Object { Test-YumIpAddress $_ }); if(-not $ok.Count){ throw 'No valid DNS server.' }; $ok -join ',' }
    if($Index -lt 1){ throw 'Not a network adapter.' }
    return (Start-YumSystemAdmin -Action Dns -Parameters @{Index=[string]$Index;Servers=$arg})
}

function Save-YumDnsUndo {
    # What the adapter had before YUMRAM's first change (kept until Undo).
    # 5.29.3 (Q-048): one record per adapter. Only the first adapter was noted before, so after a change on Wi-Fi and one on
    # the cable, Undo put back Wi-Fi only.
    # 5.28.5: returns $true only when this call made the record, so a failed change removes only a record it made itself -
    # never the original one from an earlier change (Undo could not restore your own DNS after a declined second change).
    param($Adapter)
    try{
        if($null -ne (Get-YumDnsUndo -Adapter $Adapter -Exact)){ return $false }
        $guid=''; if($Adapter.PSObject.Properties['Guid']){ $guid=[string]$Adapter.Guid }
        $new=[pscustomobject]@{Index=$Adapter.Index;Alias=$Adapter.Alias;Guid=$guid;Static=[bool]$Adapter.Static;Servers=@($Adapter.Servers);Saved=(Get-Date).ToString('o')}
        Save-YumDnsUndoList -Records @(@(Get-YumDnsUndoList)+$new)
        return $true
    }catch{ return $false }
}
function Save-YumDnsUndoList {
    # The oldest record stays alone in dns-undo.json, as before 5.29.3: after "Go back to version ..." the older YUMRAM can
    # still undo it (a list there gave it two adapter numbers, and its Undo did nothing). The others are in a file of their own,
    # which an older YUMRAM leaves alone. Throws when a file can't be written.
    param([object[]]$Records)
    $all=@($Records | Where-Object { $null -ne $_ }); $first=Get-YumDnsUndoPath; $more=Get-YumDnsUndoMorePath
    if($all.Count){ ConvertTo-Json -InputObject $all[0] -Depth 3 | Set-Content -LiteralPath $first -Encoding UTF8 -ErrorAction Stop }
    elseif([IO.File]::Exists($first)){ [IO.File]::Delete($first) }
    if($all.Count -gt 1){ ConvertTo-Json -InputObject @($all[1..($all.Count-1)]) -Depth 3 | Set-Content -LiteralPath $more -Encoding UTF8 -ErrorAction Stop }
    elseif([IO.File]::Exists($more)){ [IO.File]::Delete($more) }
}
function Get-YumDnsUndoList {
    # Oldest first: what an older YUMRAM noted after going back doesn't come before what was there at first.
    $all=@()
    foreach($p in (Get-YumDnsUndoPath),(Get-YumDnsUndoMorePath)){
        try{ if([IO.File]::Exists($p)){ $all+=@((Get-Content -LiteralPath $p -Raw -ErrorAction Stop | ConvertFrom-Json) | ForEach-Object { $_ } | Where-Object { $null -ne $_ }) } }catch{}
    }
    return @($all | Sort-Object { $at=[datetimeoffset]::MinValue; if($_.PSObject.Properties['Saved']){ [void][datetimeoffset]::TryParse([string]$_.Saved,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$at) }; $at.UtcTicks })
}
function Test-YumDnsUndoFor {
    # Is this record about this adapter? By Windows' own id for it; records from before 5.29.3 only have its name.
    param($Record,$Adapter)
    if($null -eq $Record -or $null -eq $Adapter){ return $false }
    $a=''; if($Record.PSObject.Properties['Guid']){ $a=[string]$Record.Guid }; $b=''; if($Adapter.PSObject.Properties['Guid']){ $b=[string]$Adapter.Guid }
    if($a -and $b){ return ($a -eq $b) }
    return ([string]$Record.Alias -eq [string]$Adapter.Alias)
}
function Get-YumDnsUndo {
    # The record for this adapter; without one the newest for another adapter (so every change can be undone, one after the
    # other). -Exact: only this adapter's. $null when there is none.
    param($Adapter=$null,[switch]$Exact)
    $all=@(Get-YumDnsUndoList)
    $own=@($all | Where-Object { Test-YumDnsUndoFor -Record $_ -Adapter $Adapter })
    if($own.Count){ return $own[0] }
    if($Exact -or -not $all.Count){ return $null }
    return $all[-1]
}
function Test-YumDnsLeftByYumram {
    # Does this adapter use exactly the two DNS servers of one of YUMRAM's choices, in that order? The choices are the same in every
    # version so far. A server somebody set on their own is not enough (QA). -Servers is for tests (else what Windows has now).
    param([string]$Guid,[string]$Servers)
    try{
        if(-not $PSBoundParameters.ContainsKey('Servers')){ $Servers=[string](Get-ItemProperty -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\{0}' -f $Guid) -ErrorAction Stop).NameServer }
        $now=@($Servers -split '[,\s]+' | Where-Object { $_ }) -join ','
        return (@($script:YumDnsChoices | Where-Object { ('{0},{1}' -f $_.Primary,$_.Secondary) -eq $now }).Count -gt 0)
    }catch{ return $false }
}
function Get-YumDnsUndoIndex {
    # The adapter's number in Windows now (it can change after a restart or when an adapter is plugged in again); 0 = not here.
    param($Record)
    try{
        foreach($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){
            if(-not (Test-YumDnsUndoFor -Record $Record -Adapter ([pscustomobject]@{Guid=[string]$n.Id;Alias=[string]$n.Name}))){ continue }
            return [int]$n.GetIPProperties().GetIPv4Properties().Index
        }
        # A record from before 5.29.3 has only the name and the number. After a rename the number still finds the adapter, but after a
        # restart it can belong to another one. So it counts only while YUMRAM's own two servers are set there, and nothing else was
        # noted for that adapter.
        if([string]$Record.PSObject.Properties['Guid'] -eq '' -and [int]$Record.Index -gt 0){
            foreach($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){
                $ix=0; try{ $ix=[int]$n.GetIPProperties().GetIPv4Properties().Index }catch{}
                if($ix -ne [int]$Record.Index){ continue }
                if($null -ne (Get-YumDnsUndo -Adapter ([pscustomobject]@{Guid=[string]$n.Id;Alias=[string]$n.Name}) -Exact)){ return 0 }
                return $(if(Test-YumDnsLeftByYumram -Guid ([string]$n.Id)){ $ix }else{ 0 })
            }
        }
    }catch{}
    return 0
}
function Clear-YumDnsUndo {
    # Forgets this adapter's record; the other adapters' stay.
    param($Record)
    try{
        Save-YumDnsUndoList -Records @(Get-YumDnsUndoList | Where-Object { -not (Test-YumDnsUndoFor -Record $_ -Adapter $Record) })
    }catch{}
}

function New-YumDnsRow {
    # The Security › Network line: before a test, after a test, and after a change.
    param($Bench=$null,$Adapter=$null)
    if($null -eq $Bench){
        $ad=if($Adapter){$Adapter}else{Get-YumDnsAdapter}; $undo=Get-YumDnsUndo -Adapter $ad
        $now=if($ad -and @($ad.Servers).Count){ ($ad.Servers -join ', ') }else{'unknown'}
        return New-YumSecurityRow -Area 'Network' -Name 'DNS speed: not tested yet' -State 'Info' -Text ('Your PC looks up websites with {0}{1}.' -f $now,$(if($ad -and -not $ad.Static){' (automatic, from your router)'}else{''})) -Advice 'Every new website starts with a DNS lookup. The test (about 10 seconds, nothing changes) compares your DNS with Cloudflare, Google, Quad9 and AdGuard - some of them also block malware or ads.' -Action 'dnstest' -ActionText 'Test DNS speed' -Data ([pscustomobject]@{Undo=$undo}) -StateText 'Not tested'
    }
    $undo=$null; if($Bench.PSObject.Properties['Adapter']){ $undo=Get-YumDnsUndo -Adapter $Bench.Adapter }else{ $undo=Get-YumDnsUndo }
    $res=@($Bench.Results | Where-Object { [int]$_.Ms -ge 0 })
    $cur=$res | Where-Object { $_.Current } | Select-Object -First 1
    $best=$res | Select-Object -First 1
    $bestSafe=$res | Where-Object { $_.Choice -and $_.Choice.Blocks -eq 'malware' } | Select-Object -First 1
    $list=(@($Bench.Results | ForEach-Object { '{0} - {1}' -f $_.Name,$(if([int]$_.Ms -lt 0){'no answer'}else{'{0} ms' -f $_.Ms}) }) -join "`n")
    $vpnNote=if($Bench.Vpn){"`n`nA VPN is connected: while it is on, the VPN answers your lookups (that is good for privacy). A change here applies to {0} - used whenever the VPN is off." -f $(if($Bench.Adapter){$Bench.Adapter.Alias}else{'your network'})}else{''}
    if($null -eq $cur -or $null -eq $best){
        return New-YumSecurityRow -NotMade -Area 'Network' -Name 'DNS speed: could not test' -State 'Info' -Text 'Your DNS did not answer the test lookups (offline, or a firewall blocks direct lookups).' -Advice ($list+$vpnNote) -Action 'dnstest' -ActionText 'Test again' -Data ([pscustomobject]@{Bench=$Bench;Undo=$undo})
    }
    $faster=(-not $best.Current) -and ([int]$cur.Ms -ge 1.25*[int]$best.Ms) -and (([int]$cur.Ms-[int]$best.Ms) -ge 15)
    $name=if($faster){ 'DNS: {0} answers in {1} ms - {2} takes {3} ms' -f $cur.Name,$cur.Ms,$best.Name,$best.Ms }else{ 'DNS is fast: {0} answers in {1} ms' -f $cur.Name,$cur.Ms }
    $adv=('Median time per lookup (lower is faster):{0}{1}{0}{0}' -f "`n",$list)
    $adv+=if($faster){ 'Switching makes every new website start a little sooner. Windows asks for administrator permission; Undo puts back exactly what you had.' }else{ 'Nothing to gain from switching for speed.' }
    if($bestSafe -and -not $bestSafe.Current){ $adv+=(' {0} answers in {1} ms and also blocks known malware and phishing sites.' -f $bestSafe.Name,$bestSafe.Ms) }
    $adv+=$vpnNote
    $target=if($faster){$best}elseif($bestSafe -and -not $bestSafe.Current){$bestSafe}else{$null}
    return New-YumSecurityRow -Area 'Network' -Name $name -State $(if($faster){'Warning'}else{'Good'}) -Text $(if($faster){'{0:N1}x faster lookups available.' -f ([double]$cur.Ms/[math]::Max(1,[double]$best.Ms))}else{'Tested {0:t}.' -f $Bench.Checked}) -Advice $adv -Action $(if($target){'dnsset'}else{'dnstest'}) -ActionText $(if($target){'Use {0} ›' -f $target.Name}else{'Test again'}) -Data ([pscustomobject]@{Bench=$Bench;Target=$target;Safe=$bestSafe;Undo=$undo}) -StateText $(if($faster){'Faster possible'}else{'Fast'})
}

# ------------------------------------------------------------------ 5.28.4: ad and tracker blocking (hosts file)
# AdGuard, Wise Care 365's privacy tools and hosts-file blockers (HostsMan, StevenBlack) block ads and trackers for
# the whole PC by sending their sites nowhere. YUMRAM uses two compact, hand-checked lists (Peter Lowe's and
# AdAway, about 10,000 sites in ~300 KB; very large lists slow down Windows' DNS Client service). Writing the hosts
# file needs administrator rights: Core\Admin\SystemAdmin.ps1 (Hosts) downloads and checks the lists itself.
$script:YumHostsBlockStart='# >>> YUMRAM ad and tracker blocking - start'
$script:YumHostsBlockStaleDays=45
function Get-YumHostsPath { return (Join-Path ([Environment]::SystemDirectory) 'drivers\etc\hosts') }

function Get-YumHostsBlockState {
    # @{On;Count;Added} from YUMRAM's block in the hosts file (readable without administrator rights).
    param([string]$Path=(Get-YumHostsPath))
    $s=[pscustomobject]@{On=$false;Count=0;Added=$null}
    try{
        if(-not [IO.File]::Exists($Path)){ return $s }
        $in=$false
        foreach($l in [IO.File]::ReadAllLines($Path,[Text.Encoding]::GetEncoding(28591))){
            if($l.StartsWith($script:YumHostsBlockStart)){ $in=$true; $s.On=$true; continue }
            if(-not $in){ continue }
            if($l.StartsWith('# <<< YUMRAM')){ break }
            if($l.StartsWith('0.0.0.0 ')){ $s.Count++ }
            elseif($l -match '^# Added by YUMRAM on (\d{4}-\d\d-\d\d)'){ try{ $s.Added=[datetime]::ParseExact($Matches[1],'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture) }catch{} }
        }
    }catch{}
    return $s
}

function Start-YumHostsBlockChange {
    # Returns @{Proc;ResultFile}; throws when Windows' permission prompt is refused.
    param([Parameter(Mandatory=$true)][bool]$On)
    return (Start-YumSystemAdmin -Action Hosts -Parameters @{Mode=$(if($On){'on'}else{'off'})})
}

function New-YumHostsBlockRow {
    # The VPN page's Network line.
    param($Status=(Get-YumHostsBlockState))
    $how=('How it works: YUMRAM adds about 10,000 known ad and tracking sites to Windows'' hosts file and sends them nowhere (0.0.0.0). ' +
        'Lists: Peter Lowe''s ad server list and AdAway (about 10,000 sites, kept small so lookups stay fast). Windows asks for administrator permission when it changes. ' +
        'If a website stops working, turn this off. Sites Windows, updates and YUMRAM''s VPN need are never blocked.')
    if(-not $Status.On){
        return New-YumSecurityRow -Area 'Network' -Name 'Ad and tracker blocking: off' -State 'Info' -StateText 'Off' -Text 'Block about 10,000 known ad and tracking sites on this PC. Free, no extension, no account. Some ads still show, for example video ads on YouTube and Twitch.' -Advice $how -Action 'adblockon' -ActionText 'Turn on'
    }
    $age=$(if($Status.Added){ [int]((Get-Date).Date-$Status.Added.Date).TotalDays }else{ 0 })
    $when=$(if($Status.Added){ $Status.Added.ToString('d MMM yyyy',[Globalization.CultureInfo]::InvariantCulture) }else{ 'an earlier day' })
    if($age -gt $script:YumHostsBlockStaleDays){
        return New-YumSecurityRow -Area 'Network' -Name ('Ad and tracker blocking: on ({0:N0} sites)' -f $Status.Count) -State 'Warning' -StateText 'Old list' -Text ('The block list is from {0} - new ad and tracking sites appear every week.' -f $when) -Advice $how -Action 'adblockupdate' -ActionText 'Update the list'
    }
    return New-YumSecurityRow -Area 'Network' -Name ('Ad and tracker blocking: on ({0:N0} sites)' -f $Status.Count) -State 'Good' -StateText 'On' -Text ('{0:N0} known ad and tracking sites are blocked on this PC (list from {1}). Some ads still show, for example video ads on YouTube and Twitch.' -f $Status.Count,$when) -Advice $how -Action 'adblockoff' -ActionText 'Turn off'
}
