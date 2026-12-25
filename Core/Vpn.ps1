#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.19.2: VPN check (user: "what are we doing about VPN?"). YUMRAM checks your VPN (its own or any other) protects you:
#  * what websites see (your public address's country and network owner) and who answers your name lookups (DNS) -
#    YUMRAM's own check (5.28.7, user: "do it itself ... not rely on other programs"), only when you press the button;
#  * a leak: VPN connected but websites still see your own internet provider (remembered from a check without VPN),
#    IPv6 going around the VPN, or your lookups still going to the DNS servers you use without the VPN;
#  * the network you are on: open Wi-Fi (no password) without a VPN gets a warning, once per network.

# Your address and country: Cloudflare's plain trace page (the same company as the free VPN and the speed test),
# asked over IPv4 and IPv6 separately. The owner of an address: the internet registries' own lookup (RDAP; ARIN sends
# other regions' addresses on to their registry). Who does your DNS lookups: Akamai's and Google's "who am I" names,
# whose answer is the address of the DNS server that asked - looked up through Windows' own DNS, as every app does.
$script:YumVpnTraceV4='https://1.1.1.1/cdn-cgi/trace'
$script:YumVpnTraceV6='https://[2606:4700:4700::1111]/cdn-cgi/trace'
$script:YumVpnTraceAny='https://www.cloudflare.com/cdn-cgi/trace'
$script:YumRdapIpUrl='https://rdap.arin.net/registry/ip/{0}'

function Get-YumVpnStatePath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'vpn-state.json') }

function Get-YumVpnState {
    try{
        $p=Get-YumVpnStatePath
        if([IO.File]::Exists($p)){
            $s=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
            # 5.28.7: HomeDns is new; older files lack it (and strict mode would stop on a missing field).
            $f={ param($n) if($s.PSObject.Properties[$n]){ @($s.$n | Where-Object { $_ }) }else{ @() } }
            return [pscustomobject]@{HomeOrgs=(& $f 'HomeOrgs');HomeDns=(& $f 'HomeDns');WarnedWifi=(& $f 'WarnedWifi')}
        }
    }catch{}
    return [pscustomobject]@{HomeOrgs=@();HomeDns=@();WarnedWifi=@()}
}

function Save-YumVpnState {
    param($State)
    try{ ($State | ConvertTo-Json -Depth 3) | Set-Content -LiteralPath (Get-YumVpnStatePath) -Encoding UTF8 }catch{}
}

function Get-YumVpnTunnels {
    # Connected VPN adapters (any brand), same rule as the Security check.
    $up=@()
    try{
        foreach($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){
            if($n.OperationalStatus -ne 'Up'){continue}
            $t=('{0} {1}' -f $n.Name,$n.Description)
            if($t -match '(?i)\b(tailscale|zerotier)\b'){ continue }   # 5.28.6 (GitHub #38): a private network, not a VPN (Get-YumVpnAdapterKind)
            if($n.NetworkInterfaceType -eq 'Ppp' -or $t -match '(?i)\b(vpn|yumram|wireguard|wintun|openvpn|tap-windows|proton|nordlynx|mullvad|expressvpn|surfshark|windscribe)\b'){ $up+=[string]$n.Description }
        }
    }catch{}
    return @($up | Select-Object -Unique)
}

function ConvertFrom-YumWlanInterfaces {
    # "netsh wlan show interfaces" text -> @{Ssid;Authentication;Connected}. Pure text, used by the tests.
    param([string[]]$Lines)
    $o=[ordered]@{Ssid='';Authentication='';Connected=$false}
    foreach($l in $Lines){
        if($l -match '^\s*SSID\s*:\s*(.*)$'){ $o.Ssid=$Matches[1].Trim() }
        elseif($l -match '^\s*Authentication\s*:\s*(.*)$'){ $o.Authentication=$Matches[1].Trim() }
        elseif($l -match '^\s*State\s*:\s*(.*)$'){ $o.Connected=($Matches[1].Trim() -match '^(?i)connected') }
    }
    return [pscustomobject]$o
}

function Test-YumWifiNoAnswer {
    # 5.29.3 (line 233). Pure (tested): a Wi-Fi adapter is connected, and what Windows said about it could not be read
    # (Windows in another language, or it shows no details). Then "open Wi-Fi" can't be ruled out.
    param($Wlan,[bool]$WifiAdapterUp)
    return ($WifiAdapterUp -and -not ($null -ne $Wlan -and [bool]$Wlan.Connected))
}

function Get-YumOpenWifiSwitchNote {
    # 5.29.3 (line 233). Pure (tested): the line under "Connect by itself on open Wi-Fi", only while the switch is on and
    # Windows gave no answer about this Wi-Fi. '' = no line.
    param($Rows,[bool]$On)
    if(-not $On){ return '' }
    $r=@(@($Rows) | Where-Object { $null -ne $_ -and [string]$_.Name -eq 'This network' } | Select-Object -First 1)
    if($r.Count -and [string]$r[0].StateText -eq 'Not checked'){ return 'YUMRAM can''t tell on this Wi-Fi, so it won''t connect by itself here.' }
    return ''
}

function Get-YumNetworkPlace {
    # The network you are on now: Wi-Fi name, whether it needs a password, Public/Private in Windows.
    $prof=$null; try{ $prof=Get-NetConnectionProfile -ErrorAction Stop | Where-Object { $_.IPv4Connectivity -eq 'Internet' -or $_.IPv6Connectivity -eq 'Internet' } | Select-Object -First 1 }catch{}
    $w=[pscustomobject]@{Ssid='';Authentication='';Connected=$false}; $wifiName=''
    try{ $out=@(& netsh.exe wlan show interfaces 2>$null); if($LASTEXITCODE -eq 0 -or $out.Count){ $w=ConvertFrom-YumWlanInterfaces -Lines $out } }catch{}
    # Windows 11 hides live Wi-Fi details unless Location is on. The saved profile of the connected network says the
    # same (password or open) without Location, so use it then.
    if(-not $w.Connected){
        try{
            $wifiIf=@([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object { $_.OperationalStatus -eq 'Up' -and $_.NetworkInterfaceType -eq 'Wireless80211' } | ForEach-Object { $_.Name })
            $wp=$null; try{ $wp=Get-NetConnectionProfile -ErrorAction Stop | Where-Object { $wifiIf -contains $_.InterfaceAlias } | Select-Object -First 1 }catch{}
            if($wp){ $wifiName=[string]$wp.Name }
            if($wp -and [string]$wp.Name -and [string]$wp.Name -notmatch '"'){
                $lines=@(& netsh.exe wlan show profile ('name="{0}"' -f $wp.Name) 2>$null)
                $auths=@($lines | Where-Object { $_ -match '^\s*Authentication\s*:\s*(.+)$' } | ForEach-Object { ($_ -split ':',2)[1].Trim() })
                if($auths.Count){ $w=[pscustomobject]@{Ssid=[string]$wp.Name;Authentication=$(if(@($auths | Where-Object { $_ -notmatch '^(?i)open$' }).Count){$auths[0]}else{'Open'});Connected=$true}; $prof=$wp }
            }
        }catch{}
    }
    $open=($w.Connected -and $w.Authentication -match '^(?i)open$')
    # 5.29.3 (line 233): on Wi-Fi without an answer the row says "Not checked", never "wired" or "Good" (the Health check's rule).
    $air=$false; try{ $air=(@([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object { $_.OperationalStatus -eq 'Up' -and $_.NetworkInterfaceType -eq 'Wireless80211' -and $_.GetIPProperties().GatewayAddresses.Count }).Count -gt 0) }catch{}
    $none=Test-YumWifiNoAnswer -Wlan $w -WifiAdapterUp $air
    return [pscustomobject]@{Name=$(if($w.Connected -and $w.Ssid){$w.Ssid}elseif($none){$wifiName}elseif($prof){[string]$prof.Name}else{''});Wifi=[bool]$w.Connected;Open=$open;Authentication=[string]$w.Authentication;Category=$(if($prof){[string]$prof.NetworkCategory}else{''});Online=($null -ne $prof);NoAnswer=$none}
}

function ConvertFrom-YumTraceText {
    # Cloudflare's trace page ("ip=..." / "loc=CA" lines) -> @{Ip;Country (two-letter code)}. Pure (tested).
    param([string]$Text)
    $h=@{}; foreach($l in ($Text -split "`r?`n")){ if($l -match '^(\w+)=(.*)$'){ $h[$Matches[1]]=$Matches[2].Trim() } }
    $ip=[string]$h['ip']; $parsed=$null; $ok=($ip -and [Net.IPAddress]::TryParse($ip,[ref]$parsed))
    return [pscustomobject]@{Ip=$(if($ok){$ip}else{''});Country=[string]$h['loc']}
}

function Get-YumCountryName {
    param([string]$Code)
    if($Code -notmatch '^[A-Za-z]{2}$'){ return '' }
    try{ return (New-Object Globalization.RegionInfo($Code.ToUpperInvariant())).EnglishName }catch{ return $Code.ToUpperInvariant() }
}

function ConvertFrom-YumRdapOwner {
    # An RDAP answer -> the network owner's name. Pure (tested): the registrant, else the first name that is not an
    # abuse / NOC / technical contact, else the network's own name.
    param($Data)
    $skip='(?i)abuse|\bnoc\b|contact|\birt\b|-mnt\b|\bmnt\b|hostmaster|technical'
    $ents=New-Object Collections.Generic.List[object]
    $todo=New-Object Collections.Generic.Queue[object]
    if($null -ne $Data -and $Data.PSObject.Properties['entities']){ foreach($e in @($Data.entities)){ if($null -ne $e){ $todo.Enqueue($e) } } }
    while($todo.Count -and $ents.Count -lt 50){ $e=$todo.Dequeue(); [void]$ents.Add($e); if($e.PSObject.Properties['entities']){ foreach($s in @($e.entities)){ if($null -ne $s){ $todo.Enqueue($s) } } } }
    $name={ param($e) try{ foreach($v in @($e.vcardArray[1])){ if([string]$v[0] -eq 'fn'){ return ([string]$v[3]).Trim() } } }catch{}; return '' }
    foreach($e in $ents){ $roles=$(if($e.PSObject.Properties['roles']){@($e.roles)}else{@()}); if($roles -contains 'registrant'){ $n=& $name $e; if($n -and $n -notmatch $skip){ return $n } } }
    foreach($e in $ents){ $n=& $name $e; if($n -and $n -notmatch $skip){ return $n } }
    if($null -ne $Data -and $Data.PSObject.Properties['name']){ return [string]$Data.name }
    return ''
}

function Get-YumIpOwner {
    # Who owns the network an address belongs to (RDAP). '' when the registry does not answer.
    param([string]$Ip)
    if(-not $Ip){ return '' }
    if($null -eq (Get-Variable -Name YumIpOwnerCache -Scope Script -ValueOnly -ErrorAction SilentlyContinue)){ $script:YumIpOwnerCache=@{} }
    if($script:YumIpOwnerCache.ContainsKey($Ip)){ return [string]$script:YumIpOwnerCache[$Ip] }
    $o=''
    # GitHub #47: a registry that does not answer is asked once per check (5 s), not once per address.
    if($script:YumIpOwnerCache.ContainsKey('*down*')){ return '' }
    try{ $d=Invoke-RestMethod -Uri ($script:YumRdapIpUrl -f $Ip) -Headers @{'User-Agent'='YUMRAM-PC-care'} -TimeoutSec 5; $o=ConvertFrom-YumRdapOwner -Data $d }
    catch{ if($_.Exception -is [Net.WebException] -and $_.Exception.Status -ne [Net.WebExceptionStatus]::ProtocolError){ $script:YumIpOwnerCache['*down*']='' } }
    $script:YumIpOwnerCache[$Ip]=$o
    return $o
}

function Get-YumDnsResolverIps {
    # The DNS servers that really do this PC's lookups (their outside addresses), up to 4.
    $ips=New-Object Collections.Generic.List[string]
    try{ foreach($r in @(Resolve-DnsName -Name 'whoami.akamai.net' -Type A -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop)){ if($r.PSObject.Properties['IPAddress'] -and [string]$r.IPAddress -and -not $ips.Contains([string]$r.IPAddress)){ [void]$ips.Add([string]$r.IPAddress) } } }catch{}
    try{
        foreach($r in @(Resolve-DnsName -Name 'o-o.myaddr.l.google.com' -Type TXT -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop)){
            if(-not $r.PSObject.Properties['Strings']){ continue }
            foreach($s in @($r.Strings)){ $x=$null; if([Net.IPAddress]::TryParse([string]$s,[ref]$x) -and -not $ips.Contains([string]$s)){ [void]$ips.Add([string]$s) } }
        }
    }catch{}
    return @($ips | Select-Object -First 4)
}

function Get-YumConnValue {
    # A field of a connection check, '' / @() when an older check does not have it (strict mode).
    param($Conn,[string]$Name)
    if($null -ne $Conn -and $Conn.PSObject.Properties[$Name]){ return $Conn.$Name }
    return $(if($Name -eq 'Dns'){ ,@() }else{ '' })
}

function Get-YumPublicConnection {
    # What websites see and who answers your lookups (DNS). Only on request; YUMRAM's own check (see the top).
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $ProgressPreference='SilentlyContinue'
    $script:YumIpOwnerCache=@{}   # fresh owners for every check (a registry that was down may answer now)
    $get={ param([string]$Url,[int]$Seconds) [string](Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $Seconds -Headers @{'User-Agent'='YUMRAM-PC-care'}).Content }
    try{
        $t4=$null; try{ $t4=ConvertFrom-YumTraceText -Text (& $get $script:YumVpnTraceV4 10) }catch{}
        if($null -eq $t4 -or -not $t4.Ip){ $t4=ConvertFrom-YumTraceText -Text (& $get $script:YumVpnTraceAny 15) }   # offline: throws
        if(-not $t4.Ip){ throw 'The answer had no address in it.' }
        $ip6=''; try{ $t6=ConvertFrom-YumTraceText -Text (& $get $script:YumVpnTraceV6 5); if($t6.Ip -match ':'){ $ip6=$t6.Ip } }catch{}   # no IPv6 on this network: fine
        $dns=@(foreach($d in @(Get-YumDnsResolverIps)){ [pscustomobject]@{Ip=$d;Org=(Get-YumIpOwner -Ip $d)} })
        return [pscustomobject]@{Ok=$true;Ip=$t4.Ip;Country=(Get-YumCountryName -Code $t4.Country);City='';Org=(Get-YumIpOwner -Ip $t4.Ip);Ip6=$ip6;Org6=$(if($ip6){Get-YumIpOwner -Ip $ip6}else{''});Dns=$dns;Message=''}
    }catch{
        # 5.28.6 (GitHub #38): plain words, not .NET text (ConvertTo-YumPlainError, Core\ClamAv.ps1).
        $why=[string]$_.Exception.Message; try{ $why=ConvertTo-YumPlainError $_ }catch{}
        return [pscustomobject]@{Ok=$false;Ip='';Country='';City='';Org='';Ip6='';Org6='';Dns=@();Message=('The connection check did not answer. {0}' -f $why)}
    }
}

# 5.27.8 (user: "an all in one program for the computer"): an internet speed test, so nobody needs a separate speed-test
# app. Uses Cloudflare's public speed-test endpoints (the ones speed.cloudflare.com itself uses; no account, no ads):
# plain downloads of random bytes and uploads of zeros - nothing about the PC is sent. Only when you press the button.
$script:YumSpeedBase='https://speed.cloudflare.com'

function Get-YumMedian { param([double[]]$Values) $s=@($Values | Sort-Object); if(-not $s.Count){ return 0 }; $m=[int][math]::Floor($s.Count/2); if($s.Count % 2){ return $s[$m] }; return ($s[$m-1]+$s[$m])/2 }

function Get-YumPingStats {
    # Median ping and jitter (mean change between neighbouring pings). One stalled request (a Wi-Fi hiccup, a 7 s
    # retry seen on a real PC) must not turn jitter into seconds, so pings over 3x the median (and +200 ms) are dropped.
    param([double[]]$Values)
    $med=Get-YumMedian -Values $Values
    $keep=@($Values | Where-Object { $_ -le [math]::Max(3*$med,$med+200) })
    $jit=0.0; for($i=1;$i -lt $keep.Count;$i++){ $jit+=[math]::Abs($keep[$i]-$keep[$i-1]) }; if($keep.Count -gt 1){ $jit=$jit/($keep.Count-1) }
    return [pscustomobject]@{Ping=$med;Jitter=$jit}
}

function Get-YumSpeedColo {
    # The Cloudflare site that answered (airport code like YYZ): the 'colo' header, else the end of CF-RAY. Only this
    # is kept - the other location headers Cloudflare echoes back are ignored.
    param($Headers)
    foreach($h in 'colo','cf-meta-colo'){ try{ $v=[string](@($Headers.GetValues($h))[0]); if($v -match '^[A-Z]{3}$'){ return $v } }catch{} }
    try{ $r=[string](@($Headers.GetValues('CF-RAY'))[0]); if($r -match '-([A-Z]{3})$'){ return $Matches[1] } }catch{}
    return ''
}

function Measure-YumInternetSpeed {
    # @{Ok;DownMbps;UpMbps;PingMs;JitterMs;Colo;MB;Message}. About 8-15 s; sizes adapt so a slow line is not flooded
    # (a 20 Mbps line uses ~25 MB, a 500 Mbps line ~300 MB at most).
    param([int]$Streams=4,[double]$SecondsPerPhase=4)
    try{
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        # .NET Framework allows only 2 connections per host by default - the parallel streams need their own.
        if([Net.ServicePointManager]::DefaultConnectionLimit -lt ($Streams+2)){ [Net.ServicePointManager]::DefaultConnectionLimit=$Streams+2 }
        Add-Type -AssemblyName System.Net.Http
        $hc=New-Object Net.Http.HttpClient; $hc.Timeout=[TimeSpan]::FromSeconds(40); [void]$hc.DefaultRequestHeaders.UserAgent.ParseAdd('YUMRAM-PC-care')
        try{
            # Latency: tiny requests on a warm connection (the first one also opens it).
            $pings=New-Object Collections.Generic.List[double]; $colo=''
            for($i=0;$i -lt 9;$i++){
                $sw=[Diagnostics.Stopwatch]::StartNew(); $resp=$hc.GetAsync($script:YumSpeedBase+'/__down?bytes=0').Result; [void]$resp.Content.ReadAsByteArrayAsync().Result; $sw.Stop()
                if($i -eq 0){ $colo=Get-YumSpeedColo -Headers $resp.Headers } else { $pings.Add($sw.Elapsed.TotalMilliseconds) }
                $resp.Dispose()
            }
            $pj=Get-YumPingStats -Values $pings.ToArray(); $ping=$pj.Ping; $jit=$pj.Jitter
            $total=0L
            # Download: a 2 MB probe, then $Streams parallel downloads sized to take about $SecondsPerPhase.
            $sw=[Diagnostics.Stopwatch]::StartNew(); $probe=$hc.GetByteArrayAsync($script:YumSpeedBase+'/__down?bytes=2000000').Result; $sw.Stop(); $total+=$probe.Length
            $bps=[math]::Max(50000,$probe.Length/[math]::Max(0.05,$sw.Elapsed.TotalSeconds-$ping/1000))
            $each=[long][math]::Min(60MB,[math]::Max(1MB,$bps*$SecondsPerPhase*1.5/$Streams))
            $sw=[Diagnostics.Stopwatch]::StartNew()
            $tasks=@(1..$Streams | ForEach-Object { $hc.GetByteArrayAsync(('{0}/__down?bytes={1}' -f $script:YumSpeedBase,$each)) })
            [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$tasks); $sw.Stop()
            $got=0L; foreach($t in $tasks){ $got+=$t.Result.Length }; $total+=$got
            $down=($got*8/1e6)/$sw.Elapsed.TotalSeconds
            # Upload: a 1 MB probe, then parallel uploads (zeros) sized the same way.
            $buf=New-Object byte[] 1000000
            $sw=[Diagnostics.Stopwatch]::StartNew(); $u=$hc.PostAsync($script:YumSpeedBase+'/__up',(New-Object Net.Http.ByteArrayContent(,$buf))).Result; $u.Dispose(); $sw.Stop(); $total+=$buf.Length
            $ubps=[math]::Max(50000,$buf.Length/[math]::Max(0.05,$sw.Elapsed.TotalSeconds-$ping/1000))
            $ueach=[int][math]::Min(25MB,[math]::Max(500KB,$ubps*$SecondsPerPhase*1.5/$Streams))
            $ub=New-Object byte[] $ueach
            $sw=[Diagnostics.Stopwatch]::StartNew()
            $ut=@(1..$Streams | ForEach-Object { $hc.PostAsync($script:YumSpeedBase+'/__up',(New-Object Net.Http.ByteArrayContent(,$ub))) })
            [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$ut); $sw.Stop()
            foreach($t in $ut){ try{ $t.Result.Dispose() }catch{} }
            $total+=[long]$ueach*$Streams
            $up=([long]$ueach*$Streams*8/1e6)/$sw.Elapsed.TotalSeconds
            return [pscustomobject]@{Ok=$true;DownMbps=[math]::Round($down,1);UpMbps=[math]::Round($up,1);PingMs=[math]::Round($ping);JitterMs=[math]::Round($jit,1);Colo=$colo;MB=[math]::Round($total/1MB);Message=''}
        } finally { $hc.Dispose() }
    }catch{
        # 5.28.6 (GitHub #38): plain words, not .NET text (ConvertTo-YumPlainError, Core\ClamAv.ps1).
        $m=$_.Exception; while($m.InnerException){ $m=$m.InnerException }
        $why=[string]$m.Message; try{ $why=ConvertTo-YumPlainError $_ }catch{}
        return [pscustomobject]@{Ok=$false;DownMbps=0;UpMbps=0;PingMs=0;JitterMs=0;Colo='';MB=0;Message=('The speed test did not finish. {0}' -f $why)}
    }
}

function Get-YumSpeedVerdict {
    # Pure logic (tested): what the measured speed is good for, in plain words.
    param($Result,[bool]$VpnOn=$false)
    if(-not $Result.Ok){ return [pscustomobject]@{State='Info';StateText='No result';Text=[string]$Result.Message} }
    $d=[double]$Result.DownMbps; $u=[double]$Result.UpMbps; $p=[double]$Result.PingMs
    $good=@(); $not=@()
    if($d -ge 25){ $good+='4K video' } elseif($d -ge 5){ $good+='HD video'; $not+='4K video (needs 25 Mbps)' } else { $not+='HD video (needs 5 Mbps)' }
    if($d -ge 3 -and $u -ge 3){ $good+='video calls' } else { $not+='smooth video calls (needs 3 Mbps both ways)' }
    if($p -le 50 -and [double]$Result.JitterMs -le 15){ $good+='online games' } elseif($p -le 100){ $good+='most online games' } else { $not+=('fast online games (ping {0} ms)' -f $p) }
    if($u -ge 10){ $good+='streaming yourself' }
    $state=if($d -lt 5 -or $p -gt 150){'Warning'}else{'Good'}
    $txt=('Download {0:N1} Mbps, upload {1:N1} Mbps, ping {2:N0} ms (jitter {3:N1} ms){4}.' -f $d,$u,$p,[double]$Result.JitterMs,$(if($Result.Colo){' via Cloudflare '+$Result.Colo}else{''}))
    if($good.Count){ $txt+=' Good for '+($good -join ', ')+'.' }
    if($not.Count){ $txt+=' Not enough for '+($not -join ', ')+'.' }
    if($VpnOn){ $txt+=' Measured through your VPN - turn it off to see your line''s own speed.' }
    $txt+=(' Used about {0:N0} MB.' -f [double]$Result.MB)
    return [pscustomobject]@{State=$state;StateText=('{0:N0} Mbps' -f $d);Text=$txt}
}

function New-YumSpeedRow {
    param($Result=$null,[bool]$VpnOn=$false)
    if($null -eq $Result){ return (New-YumSecurityRow -Area 'Network' -Name 'Internet speed' -State 'Info' -Text 'Press "Test my speed" to measure download, upload and ping (about 15 seconds; uses Cloudflare''s public speed test).' -Advice 'Measures your connection the way speed-test sites do - download, upload, ping and jitter - and says what it is good enough for (4K video, video calls, online games). Nothing about your PC is sent; it only downloads and uploads test data. Uses roughly 25-300 MB depending on your speed.' -Action 'speedtest' -ActionText 'Test my speed' -StateText 'Not tested') }
    $v=Get-YumSpeedVerdict -Result $Result -VpnOn $VpnOn
    return (New-YumSecurityRow -Area 'Network' -Name 'Internet speed' -State $v.State -Text $v.Text -Advice 'Speeds vary through the day and over Wi-Fi; a cable or 5 GHz Wi-Fi close to the router gives the truest number. Test again any time.' -Action 'speedtest' -ActionText 'Test again' -StateText $v.StateText -Data $Result)
}

function Test-YumPublicDnsOwner {
    # GitHub #47: public DNS services (Google, Cloudflare, Quad9 ...) answer for home and VPN alike, so seeing one says
    # nothing about a leak - only your own provider's (or network's) DNS does. Pure (tested).
    param([string]$Owner)
    return ($Owner -match '(?i)\b(google(?! fiber)|cloudflare|quad9|cisco|opendns|adguard|nextdns|cleanbrowsing|control ?d|dns\.?watch|comodo|neustar|ultradns|vercara|yandex|alibaba|tencent|dnspod|mullvad|apnic|level ?3|lumen)\b')
}

function Get-YumConnDnsOwners {
    # The owners of the DNS servers a check found (never throws on an odd entry).
    param($Conn)
    return @(@(Get-YumConnValue $Conn 'Dns') | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Org'] -and [string]$_.Org } | ForEach-Object { [string]$_.Org } | Select-Object -Unique)
}

function Get-YumVpnVerdict {
    # Pure logic (tested): turns a connection check into a row state and a sentence. HomeOrgs: the network owners
    # websites saw without a VPN (IPv4 and IPv6); HomeDns: the owners of your own provider's DNS seen without a VPN.
    # GitHub #47: registries often name one company differently for its IPv4 and IPv6 addresses ("Cloudflare, Inc." /
    # "CLOUDFLAREWARP"), so IPv6 only counts as a leak when it is your own provider's; public DNS never counts.
    # 5.29.3 (Q-046): "VPN working" was the answer whenever no leak was recognised, also when there was nothing to compare with.
    # It needs proof now: -Reach 'All' (Get-YumVpnWebReach: Windows sends websites through the VPN), or -HomeKnown (this same
    # network was checked without the VPN, and websites saw someone else then).
    param($Conn,[string[]]$Tunnels,[string[]]$HomeOrgs,[string[]]$HomeDns=@(),[string]$Reach='',[bool]$HomeKnown=$false)
    if(-not $Conn.Ok){ return [pscustomobject]@{State='Info';StateText='No answer';Text=$Conn.Message;Leak=$false} }
    # QA #47: names stay whole ("SpaceX Services, Inc."); a sentence that ends with one does not add a second dot.
    $end={ param($s) $s=([string]$s).Trim(); if($s.EndsWith('.')){ $s }else{ $s+'.' } }
    $where=(@((Get-YumConnValue $Conn 'City'),$Conn.Country) | Where-Object { $_ }) -join ', '
    $seen=& $end ('Websites see you in {0}, on the network of {1}' -f $(if($where){$where}else{'an unknown place'}),$(if($Conn.Org){[string]$Conn.Org}else{'an unknown provider'}))
    $dnsOrgs=@(Get-YumConnDnsOwners $Conn)
    $dnsText=$(if($dnsOrgs.Count){' Name lookups (DNS) are answered by '+(& $end ($dnsOrgs -join ', '))}else{''})
    $org6=[string](Get-YumConnValue $Conn 'Org6'); $ip6=[string](Get-YumConnValue $Conn 'Ip6')
    if(@($Tunnels).Count){
        # First: a VPN that carries no or not all websites (work, school). That websites see your own provider then is no leak (QA).
        if($Reach -eq 'None'){ return [pscustomobject]@{State='Info';StateText='Not for websites';Text=('Your VPN is connected, but websites do not go through it. {0} That is usual for a work or school VPN.{1}' -f $seen,$dnsText);Leak=$false} }
        if($Reach -eq 'Part'){ return [pscustomobject]@{State='Info';StateText='Part of traffic';Text=('Your VPN carries only part of your traffic, so other websites may see something else. {0}{1}' -f $seen,$dnsText);Leak=$false} }
        if($Conn.Org -and @($HomeOrgs) -contains $Conn.Org){ return [pscustomobject]@{State='Bad';StateText='Leaking';Text=('Your VPN is connected, but websites still see your own internet provider ({0}). Your traffic is not going through the VPN.' -f [string]$Conn.Org);Leak=$true} }
        if($ip6 -and $org6 -and $org6 -ne $Conn.Org -and @($HomeOrgs) -contains $org6){
            return [pscustomobject]@{State='Bad';StateText='IPv6 leak';Text=('Your VPN is connected, but IPv6 traffic goes around it: websites that use IPv6 see your address on the network of '+(& $end $org6));Leak=$true}
        }
        $dnsLeak=@($dnsOrgs | Where-Object { $_ -ne $Conn.Org -and ((@($HomeOrgs) -contains $_) -or (-not (Test-YumPublicDnsOwner $_) -and @($HomeDns) -contains $_)) })
        if($dnsLeak.Count){ return [pscustomobject]@{State='Bad';StateText='DNS leak';Text=('Your VPN is connected, but your name lookups (DNS) still go to {0}, the same as without the VPN - so it can see which websites you visit.' -f ($dnsLeak -join ', '));Leak=$true} }
        $compared=($HomeKnown -and [string]$Conn.Org)
        if($Reach -eq 'AllButIPv6' -and $ip6 -and $org6 -ne [string]$Conn.Org -and -not ($compared -and $org6)){
            return [pscustomobject]@{State='Warning';StateText='Check IPv6';Text=('Your VPN is connected, but IPv6 has its own way out beside it: websites that use IPv6 see you on the network of {0} {1}' -f (& $end $(if($org6){$org6}else{'an unknown provider'})),$seen);Leak=$false}
        }
        if($Reach -in 'All','AllButIPv6' -or $compared){ return [pscustomobject]@{State='Good';StateText='Protected';Text=('VPN working. {0}{1}' -f $seen,$dnsText);Leak=$false} }
        return [pscustomobject]@{State='Info';StateText='Not sure yet';Text=('Your VPN is connected. {0} YUMRAM cannot tell yet whether that is your VPN or your own provider.{1}' -f $seen,$dnsText);Leak=$false}
    }
    return [pscustomobject]@{State='Info';StateText='Not hidden';Text=('No VPN: {0} That is your real connection.{1}' -f $seen,$dnsText);Leak=$false}
}

# YUMRAM's own VPN blocks everything beside it, so another VPN can stop working meanwhile: said before you press Connect (QA).
$script:YumOtherVpnNote='While YUMRAM''s VPN is on, your other VPN may not work.'

function New-YumVpnRows {
    # Rows for the Security page's Network area (besides the VPN row from Get-YumVpnStatus).
    # 5.29.3 (Q-109): -Reach (Get-YumVpnWebReach): on open Wi-Fi a VPN that doesn't carry websites is no protection.
    param($Place,[string[]]$Tunnels,$Conn=$null,[string[]]$HomeOrgs=@(),[string[]]$HomeDns=@(),[string]$Reach='',[bool]$HomeKnown=$false)
    $rows=@()
    # 5.29.3 (line 233): Wi-Fi, and Windows gave no answer about it: neither green nor yellow, and no "wired".
    $none=($Place -and $null -ne $Place.PSObject.Properties['NoAnswer'] -and [bool]$Place.NoAnswer)
    if($none){
        $rows+=New-YumSecurityRow -Area 'Network' -Name 'This network' -State 'Info' -StateText 'Not checked' -Text ('{0}: Wi-Fi. Windows did not tell YUMRAM whether it has a password.' -f $(if($Place.Name){$Place.Name}else{'This network'})) -Advice 'If you joined it without a password, connect your VPN.' -NotMade
    }
    elseif($Place -and $Place.Online){
        $kind=if($Place.Wifi){ if($Place.Open){'open Wi-Fi - no password'}else{'Wi-Fi with a password'} }else{'wired / other network'}
        $st=if($Place.Open -and (-not @($Tunnels).Count -or $Reach -in 'Part','None')){'Warning'}else{'Good'}
        $txt=('{0}: {1}{2}' -f $(if($Place.Name){$Place.Name}else{'This network'}),$kind,$(if($Place.Category -eq 'Public'){' • Windows treats it as public'}else{''}))
        $adv=if($st -eq 'Warning' -and @($Tunnels).Count){'Anyone nearby can read traffic on an open Wi-Fi, and the VPN that is on does not carry all of yours. Connect one that does before you sign in anywhere. '+$script:YumOtherVpnNote}elseif($st -eq 'Warning'){'Anyone nearby can read traffic on an open Wi-Fi. Connect your VPN before you sign in anywhere.'}else{'Fine. On cafés, hotels and airports'' Wi-Fi, connect your VPN.'}
        # 5.28.9 (TODO 170): the open Wi-Fi warning has its fix right on it - the same as the big VPN button (connects the
        # chosen location, or sets up the free VPN once).
        $rows+=New-YumSecurityRow -Area 'Network' -Name 'This network' -State $st -Text $txt -Advice $adv -StateText $(if($st -eq 'Warning'){'Open Wi-Fi'}else{'Good'}) -Action $(if($st -eq 'Warning'){'vpnpower'}else{''}) -ActionText $(if($st -eq 'Warning'){'Connect the VPN'}else{''})
    }
    if($null -eq $Conn){
        $rows+=New-YumSecurityRow -Area 'Network' -Name 'What websites see' -State 'Info' -Text 'Press "Check my connection" to see the country and provider websites see, who answers your name lookups (DNS) - and whether your VPN leaks.' -Advice ('YUMRAM checks it itself, only when you press the button: your address and country (Cloudflare''s trace page), who owns that network (the internet registries'' lookup) and which DNS servers do your lookups. Nothing is kept except the names of your own provider and DNS, to spot a leak later.') -Action 'vpncheck' -ActionText 'Check my connection' -StateText 'Not checked'
    } else {
        $v=Get-YumVpnVerdict -Conn $Conn -Tunnels $Tunnels -HomeOrgs $HomeOrgs -HomeDns $HomeDns -Reach $Reach -HomeKnown $HomeKnown
        $adv=if($v.Leak){'Disconnect and connect the VPN again, and turn on its Kill switch if it has one. Then check again.'}elseif($v.State -eq 'Good'){'Check again after you change networks - a VPN can stop protecting you when Wi-Fi changes or the PC wakes from sleep.'}elseif($v.StateText -eq 'Not sure yet'){'To find out: disconnect the VPN and press Check again, then connect it and press Check again. YUMRAM then knows what your own connection looks like and compares.'}elseif($v.StateText -eq 'Check IPv6'){'Look for IPv6 or leak protection in your VPN app''s settings and turn it on. Then check again.'}elseif($v.StateText -in 'Not for websites','Part of traffic'){'That is usual for a work or school VPN. To hide everything from your provider and the Wi-Fi owner, use a VPN that carries all of your traffic.'}else{'Connect your VPN and check again to compare.'}
        $rows+=New-YumSecurityRow -Area 'Network' -Name 'What websites see' -State $v.State -Text $v.Text -Advice $adv -Action 'vpncheck' -ActionText 'Check again' -StateText $v.StateText -Data $Conn
    }
    return $rows
}
