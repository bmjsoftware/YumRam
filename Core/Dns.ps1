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
    [pscustomobject]@{Name='AdGuard (blocks ads)';Primary='94.140.14.14';Secondary='94.140.15.15';Blocks='ads';Note='Blocks ads and trackers in every app and browser; some sites may break.'}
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
            return [pscustomobject]@{Index=[int]$r.InterfaceIndex;Alias=[string]$a.Name;Description=[string]$a.InterfaceDescription;Servers=$servers;Static=$static}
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
    param($Adapter)
    try{ $p=Get-YumDnsUndoPath; if([IO.File]::Exists($p)){ return }; ([pscustomobject]@{Index=$Adapter.Index;Alias=$Adapter.Alias;Static=[bool]$Adapter.Static;Servers=@($Adapter.Servers);Saved=(Get-Date).ToString('o')} | ConvertTo-Json) | Set-Content -LiteralPath $p -Encoding UTF8 }catch{}
}
function Get-YumDnsUndo { try{ $p=Get-YumDnsUndoPath; if([IO.File]::Exists($p)){ return (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json) } }catch{}; return $null }
function Clear-YumDnsUndo { try{ Remove-Item -LiteralPath (Get-YumDnsUndoPath) -Force -ErrorAction SilentlyContinue }catch{} }

function New-YumDnsRow {
    # The Security › Network line: before a test, after a test, and after a change.
    param($Bench=$null,$Adapter=$null)
    $undo=Get-YumDnsUndo
    if($null -eq $Bench){
        $ad=if($Adapter){$Adapter}else{Get-YumDnsAdapter}
        $now=if($ad -and @($ad.Servers).Count){ ($ad.Servers -join ', ') }else{'unknown'}
        return New-YumSecurityRow -Area 'Network' -Name 'DNS speed: not tested yet' -State 'Info' -Text ('Your PC looks up websites with {0}{1}.' -f $now,$(if($ad -and -not $ad.Static){' (automatic, from your router)'}else{''})) -Advice 'Every new website starts with a DNS lookup. The test (about 10 seconds, nothing changes) compares your DNS with Cloudflare, Google, Quad9 and AdGuard - some of them also block malware or ads.' -Action 'dnstest' -ActionText 'Test DNS speed' -Data ([pscustomobject]@{Undo=$undo}) -StateText 'Not tested'
    }
    $res=@($Bench.Results | Where-Object { [int]$_.Ms -ge 0 })
    $cur=$res | Where-Object { $_.Current } | Select-Object -First 1
    $best=$res | Select-Object -First 1
    $bestSafe=$res | Where-Object { $_.Choice -and $_.Choice.Blocks -eq 'malware' } | Select-Object -First 1
    $list=(@($Bench.Results | ForEach-Object { '{0} - {1}' -f $_.Name,$(if([int]$_.Ms -lt 0){'no answer'}else{'{0} ms' -f $_.Ms}) }) -join "`n")
    $vpnNote=if($Bench.Vpn){"`n`nA VPN is connected: while it is on, the VPN answers your lookups (that is good for privacy). A change here applies to {0} - used whenever the VPN is off." -f $(if($Bench.Adapter){$Bench.Adapter.Alias}else{'your network'})}else{''}
    if($null -eq $cur -or $null -eq $best){
        return New-YumSecurityRow -Area 'Network' -Name 'DNS speed: could not test' -State 'Info' -Text 'Your DNS did not answer the test lookups (offline, or a firewall blocks direct lookups).' -Advice ($list+$vpnNote) -Action 'dnstest' -ActionText 'Test again' -Data ([pscustomobject]@{Bench=$Bench;Undo=$undo})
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
