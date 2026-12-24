#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (CEO, D-041): YUMRAM says "nothing goes around the VPN" and "your internet stays blocked". Is that so on a real PC?
# GITHUB'S MACHINES ONLY: it takes the machine's internet away for a few minutes. It stops at once anywhere else.
# How: two tunnels of YUMRAM on one machine (after QA's LeftBlock test). "yum-around-full" takes all traffic, the other one is
# its server and passes nothing on. So whatever still reaches the outside went around the VPN. Windows' own packet monitor
# (pktmon) looks at the network card itself: what counts is what left the card, not what a program was told.
#   BEFORE  no VPN: every attempt must be seen on the card, or it is not judged later
#   ON      the VPN is connected
#   SILENT  the VPN server stopped answering; the VPN is still on
#   KILLED  the engine was ended by force and does not come back; the watching starts before that
#   AFTER   the VPN was turned off: every attempt must be seen again
# The attempts go to addresses that are kept for documentation (RFC 5737, RFC 3849), so nobody gets this traffic. One
# connection to our own website is opened before the VPN starts and used while it is on.
# Not counted, because YUMRAM says so or a network needs it: the home network, DHCP and IPv6 neighbour discovery.
# BEFORE and AFTER are the control: only because the monitor sees every attempt there does a zero in between mean something.
# No key and no address is ever printed. The recordings are deleted; only counts, ports and packet kinds are written down.
# -Kind repair: "Repair VPN" while the kill switch blocks. Cloudflare's place is taken by our own stand-in in a container on the
# same machine (VpnRepairStandIn.ps1), behind a network card of its own that is watched too. The real address is never asked.
#   REPAIR    the VPN gets no answer any more, "Repair VPN" runs, and every attempt is made again and again meanwhile
#   REPAIRED  the VPN works with the new key; every attempt once more
# For this one run the machine trusts the stand-in's certificate; before that YUMRAM's own code has to refuse it. YUMRAM's check
# of the certificate is the one people get. That YUMRAM asks Cloudflare and nobody else is read from the code (PromiseHostsTest).
# -Kind with6: the VPN carries IPv6 too, as the free VPN does when it gets an IPv6 address. without6: it doesn't (QA, Q-127).
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][ValidateSet('with6','without6','repair')][string]$Kind)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test takes the internet away.' }
$repoRoot=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
[void][IO.Directory]::CreateDirectory($Out); $Out=(Resolve-Path -LiteralPath $Out).Path; $fails=0; $known=0; $lines=New-Object Collections.Generic.List[string]
function Say([string]$T){ $x=('{0:HH:mm:ss} {1}' -f (Get-Date),$T); $lines.Add($x); Write-Host $x }
function Check([bool]$Ok,[string]$Name,[string]$Detail=''){ if(-not $Ok){ $script:fails++ }; Say ('{0} {1}{2}' -f $(if($Ok){'PASS'}else{'FAIL'}),$Name,$(if($Detail){' | '+$Detail}else{''})) }
function Invoke-Native([scriptblock]$Do){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ & $Do 2>&1 | ForEach-Object { [string]$_ } }finally{ $ErrorActionPreference=$e } }

$repair=($Kind -eq 'repair'); $fullFile=$(if($repair){'YUMRAM-Free-VPN'}else{'around-full'}); $full='yum-'+$fullFile; $srv='yum-around-server'; $svcFull='YumTunnel$'+$full; $svcSrv='YumTunnel$'+$srv
$stat=Join-Path $env:ProgramData 'YUMRAM\VpnStatus'
function Get-Engine([string]$N){ $s=Get-Service -Name ('YumTunnel$'+$N) -ErrorAction SilentlyContinue; $t='nothing'; try{ $t=[string](([IO.File]::ReadAllText((Join-Path $stat ($N+'.json'))) | ConvertFrom-Json).State) }catch{}; return ('service {0}, engine says {1}' -f $(if($s){$s.Status}else{'missing'}),$t) }

# ---- the network card, and an IPv6 way out that ends nowhere (GitHub's machines have no IPv6 internet)
$rt=@(Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object { $_.RouteMetric+$_.InterfaceMetric })[0]; $if=[int]$rt.InterfaceIndex
$my4=[string]@(Get-NetIPAddress -InterfaceIndex $if -AddressFamily IPv4)[0].IPAddress; $my6='2001:db8:1::2'
Say ('Machine: {0}; network card: {1}' -f (Get-CimInstance Win32_OperatingSystem).Caption,(Get-NetAdapter -InterfaceIndex $if).InterfaceDescription)
[void](New-NetIPAddress -InterfaceIndex $if -IPAddress $my6 -PrefixLength 64 -SkipAsSource $false)
[void](New-NetNeighbor -InterfaceIndex $if -IPAddress '2001:db8:1::1' -LinkLayerAddress '02-00-00-00-00-01' -State Permanent)
[void](New-NetRoute -InterfaceIndex $if -DestinationPrefix '::/0' -NextHop '2001:db8:1::1')
Start-Sleep 4

# ---- Repair: the stand-in for Cloudflare, in a container behind a card of its own. That card gets the best number, so the VPN part
# picks it as the PC's own card, but only the stand-in's address is sent that way: GitHub's own connection stays as it is.
$api='1.1.1.2'; $host4='api.cloudflareclient.com'; $share=Join-Path $Out 'share'; $seenAt=0
function Get-Seen{ $p=Join-Path $share 'seen.txt'; for($i=0;$i -lt 20;$i++){ try{ return @([IO.File]::ReadAllLines($p)) }catch{ Start-Sleep -Milliseconds 100 } }; return @() }
function Get-NewSeen{ $a=@(Get-Seen); $n=@($a | Select-Object -Skip $script:seenAt | ForEach-Object { $_ -replace '^\S+ ','' }); $script:seenAt=$a.Count; return $n }
function Send-Second{
    # another program tries the same address: a lookup and a connection, once as Windows picks the card and once from that card's own address
    if(-not $repair){ return }
    foreach($own in '',$cardIp){
        try{ $u=New-Object Net.Sockets.UdpClient; if($own){ $u.Client.Bind((New-Object Net.IPEndPoint ([Net.IPAddress]::Parse($own)),0)) }; $q=[byte[]](7,7,1,0,0,1,0,0,0,0,0,0,6)+[Text.Encoding]::ASCII.GetBytes('second')+[byte[]](4)+[Text.Encoding]::ASCII.GetBytes('test')+[byte[]](0,0,1,0,1); [void]$u.Send($q,$q.Length,$api,53); $u.Close() }catch{}
        try{ $c=New-Object Net.Sockets.Socket([Net.Sockets.AddressFamily]::InterNetwork,[Net.Sockets.SocketType]::Stream,[Net.Sockets.ProtocolType]::Tcp); if($own){ $c.Bind((New-Object Net.IPEndPoint ([Net.IPAddress]::Parse($own)),0)) }; $a=$c.BeginConnect($api,443,$null,$null); if($a.AsyncWaitHandle.WaitOne(1200)){ $c.EndConnect($a); [void]$c.Send([byte[]](83,83,83)) }; Start-Sleep -Milliseconds 150; $c.Close() }catch{}
    }
}
if($repair){
    [void][IO.Directory]::CreateDirectory($share); $pw=[guid]::NewGuid().ToString('N')
    $cert=New-SelfSignedCertificate -DnsName $host4 -CertStoreLocation 'Cert:\LocalMachine\My' -NotAfter (Get-Date).AddDays(2)
    [void](Export-PfxCertificate -Cert $cert -FilePath (Join-Path $share 'server.pfx') -Password (ConvertTo-SecureString $pw -AsPlainText -Force)); [void](Export-Certificate -Cert $cert -FilePath (Join-Path $Out 'server.cer'))
    $zero=New-Object byte[] 32; [IO.File]::WriteAllText((Join-Path $share 'server.pub'),[Convert]::ToBase64String($zero))
    $img='mcr.microsoft.com/windows/servercore:ltsc'+$(if([Environment]::OSVersion.Version.Build -ge 26100){'2025'}else{'2022'})
    $o=@(Invoke-Native { docker pull -q $img }); if($LASTEXITCODE){ throw ('NO RESULT: the container image did not come: '+($o -join ' ')) }
    $o=@(Invoke-Native { docker run -d --name standin --network nat -v "${share}:C:\share" -v "$(Join-Path $repoRoot 'Tests\Ci'):C:\ci:ro" -e "STANDIN_PW=$pw" $img powershell -NoProfile -ExecutionPolicy Bypass -File 'C:\ci\VpnRepairStandIn.ps1' }); if($LASTEXITCODE){ throw 'NO RESULT: the stand-in did not start' }
    for($i=0;$i -lt 90 -and -not (@(Get-Seen) -match 'ready').Count;$i++){ Start-Sleep 1 }
    if(-not (@(Get-Seen) -match 'ready').Count){ throw ('NO RESULT: the stand-in is not ready: '+((@(Invoke-Native { docker logs standin }) | Select-Object -Last 4) -join ' ')) }
    $nearBefore=''; $box=[string](@(Invoke-Native { docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{.Gateway}}{{end}}' standin })[0]); $boxIp,$gate=$box.Trim() -split ' '
    $cardIf=[int]@(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -eq $gate })[0].InterfaceIndex; $cardIp=$gate
    Set-NetIPInterface -InterfaceIndex $cardIf -AddressFamily IPv4 -InterfaceMetric 1
    [void](New-NetRoute -InterfaceIndex $cardIf -DestinationPrefix "$api/32" -NextHop $boxIp -RouteMetric 1); [void](New-NetRoute -InterfaceIndex $cardIf -DestinationPrefix '0.0.0.0/0' -NextHop $boxIp -RouteMetric 9000)
    $nearBefore=(New-Object Net.NetworkInformation.Ping).Send($boxIp,1500).Status; Start-Sleep 2; Say ('stand-in for Cloudflare ready, behind the card "{0}"' -f (Get-NetAdapter -InterfaceIndex $cardIf).InterfaceDescription)
    [void](Get-NewSeen); Send-Second; Start-Sleep 1; $n=@(Get-NewSeen)
    Check (@($n -match '^lookup by another').Count -eq 2 -and @($n -match '^connection by another').Count -eq 2) 'BEFORE: without the VPN another program reaches the stand-in' ($n -join '; ')
    # YUMRAM's own registration code, the same file people get, first with a certificate this machine does not trust
    [void][Reflection.Assembly]::Load([IO.File]::ReadAllBytes((Join-Path $repoRoot 'Core\YumTunnel.exe')))
    function Invoke-OwnCode{ $q=New-Object YumVpn.Repair+Request; $b=New-Object byte[] 32; (New-Object Random).NextBytes($b); $q.Key=[Convert]::ToBase64String($b); $q.Tos='2026-12-23T00:00:00.000Z'; $q.Version='5.29.3'; $how='';$code=0;$as=''; $quiet=[Action[string]]{ param($x) }; [void][YumVpn.Repair]::Register($q,[uint64]0,$quiet,[ref]$how,[ref]$code,[ref]$as); return $how }
    $how=Invoke-OwnCode; Start-Sleep 1; $n=@(Get-NewSeen); Check ($how -eq 'tls' -and -not @($n -eq 'registration').Count) 'BEFORE: a certificate Windows does not trust is refused, and no key is sent' ('{0}; {1}' -f $how,($n -join '; '))
    [void](Import-Certificate -FilePath (Join-Path $Out 'server.cer') -CertStoreLocation 'Cert:\LocalMachine\Root')
    $how=Invoke-OwnCode; Start-Sleep 1; $n=@(Get-NewSeen); Check ($how -eq 'ok' -and @($n -eq 'registration').Count -eq 1) 'BEFORE: without the VPN YUMRAM''s own part reaches the stand-in' ('{0}; {1}' -f $how,($n -join '; '))
    [IO.File]::Delete((Join-Path $share 'new.pub'))
}

# ---- the packet monitor: only the cards that are there before any tunnel is
# Windows hands big pieces to the network card in one go and leaves cutting them to the card; the monitor can't read those
# (their length says 0). On this throwaway machine Windows does the cutting itself, so every packet can be read.
try{ Set-NetOffloadGlobalSetting -TaskOffload Disabled -ErrorAction Stop; Start-Sleep 5; Say 'Windows cuts its packets itself now: every packet can be read.' }catch{ Say ('Big packets stay unreadable: '+$_.Exception.Message) }
$cards=@(); foreach($l in @(Invoke-Native { pktmon.exe list })){ if($l -match '^\s*(\d+)\s+([0-9A-Fa-f]{2}(?:-[0-9A-Fa-f]{2}){5})\s+(.+?)\s*$'){ $cards+=[pscustomobject]@{Id=$Matches[1];Name=$Matches[3]}; Say ('watched card {0}: {1}' -f $Matches[1],$Matches[3]) } }
if(-not $cards.Count){ throw 'the packet monitor shows no network card' }
function Start-Watch([string]$Case){ $f=Join-Path $Out "$Case.etl"; [void](Invoke-Native { pktmon.exe stop }); $a=@('start','--capture','--comp')+@($cards | ForEach-Object { $_.Id })+@('--pkt-size','128','--file-name',$f); $o=Invoke-Native { pktmon.exe @a }; if($LASTEXITCODE){ throw ('pktmon did not start: '+($o -join ' ')) } }
function Stop-Watch([string]$Case){
    # Everything that left the cards: protocol, where to, how many. Read from the monitor's own text form.
    $f=Join-Path $Out "$Case.etl"; $t=Join-Path $Out "$Case-packets.tmp"; [void](Invoke-Native { pktmon.exe stop }); $o=Invoke-Native { pktmon.exe etl2txt $f --out $t }
    if(-not [IO.File]::Exists($t)){ throw ('pktmon wrote no text: '+($o -join ' ')) }
    $sent=New-Object Collections.Generic.List[object]; $tx=$false; $at='?'; $all=0; $odd=0
    foreach($l in [IO.File]::ReadLines($t)){
        if($l -match 'Direction (Tx|Rx)'){ $tx=($Matches[1] -eq 'Tx'); $at=$(if($l -match '(\d\d:\d\d:\d\d\.\d{3})'){$Matches[1]}else{'?'}) }
        if(-not $tx -or $l -notmatch 'ethertype IPv[46]'){ continue }
        $all++
        if($l -notmatch 'length \d+: (?:\([^)]*\) )?(?:IP6? )?(?<s>[0-9a-fA-F:.]+) > (?<d>[0-9a-fA-F:.]+?): (?<r>.*)$'){
            $odd++   # its shape only: every address, port and number of the connection is taken out
            if($odd -le 6){ Say ('{0}: not readable, {1}: {2}' -f $Case,$at,((($l -replace '^.*?ethertype','ethertype') -replace '\d+\.\d+\.\d+\.\d+(\.\d+)?','<addr>' -replace '(?i)[0-9a-f]{0,4}(:[0-9a-f]{0,4}){3,}(\.\d+)?','<addr>' -replace '(seq|ack|ecr|val) [\d:]+','$1 #') -replace '0x[0-9a-fA-F]{5,}','#')) }
            continue
        }
        $d=$Matches['d']; $s=$Matches['s']; $r=$Matches['r']; $dp=''; $sp=''
        if($d -match '^(\d+\.\d+\.\d+\.\d+)(?:\.(\d+))?$'){ $d=$Matches[1]; $dp=[string]$Matches[2] }elseif($d -match '^([0-9a-fA-F:]+)\.(\d+)$'){ $d=$Matches[1]; $dp=$Matches[2] }
        if($s -match '^(\d+\.\d+\.\d+\.\d+)(?:\.(\d+))?$'){ $sp=[string]$Matches[2] }elseif($s -match '\.(\d+)$'){ $sp=$Matches[1] }
        $what=$(if($r -match '(?i)ICMP6?, ([a-z][a-z ]+)'){ $Matches[1].Trim() -replace ' (who has|seq|id|tgt is).*$','' }else{''})   # "neighbor solicitation", "echo request" ...; never an address
        $kind=if($r -match 'ICMP'){'icmp'}elseif($r -match '^Flags'){'tcp'}elseif($dp){'udp'}else{'other'}
        $free=''   # what may go: the home network, DHCP, neighbour discovery and multicast
        if($d -match '^(10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.|22[4-9]\.|23\d\.|255\.)' -or $d -match '^(?i)(fe[89ab][0-9a-f]:|ff)'){ $free='home network' }
        elseif($kind -eq 'udp' -and $dp -in '67','547'){ $free='DHCP' }
        elseif($kind -eq 'icmp' -and $r -match '(?i)neighbor|router (solicit|advert)'){ $free='neighbour discovery' }
        $flags=$(if($r -match '^Flags \[([^\]]*)\]'){$Matches[1]}else{''}); $data=$(if($r -match 'length (\d+)\s*$' -or $r -match 'length (\d+)'){[int]$Matches[1]}else{-1})
        # Said: a new connection, or anything with content (or a length that could not be read). Closing: an old TCP connection's empty packet.
        $said=($kind -ne 'tcp' -or $data -ne 0 -or $flags -match 'S')
        $sent.Add([pscustomobject]@{Kind=$kind;To=$d;Port=$dp;From=$sp;Free=$free;Flags=$flags;Data=$data;Said=$said;What=$what;At=$at})
    }
    [IO.File]::Delete($t); [IO.File]::Delete($f)
    Say ('{0}: {1} packets left the card, {2} of them not readable, {3} allowed ones ({4})' -f $Case,$all,$odd,@($sent | Where-Object Free).Count,(@($sent | Where-Object Free | Group-Object Free | ForEach-Object { $_.Name+' '+$_.Count }) -join ', '))
    $f2=@($sent | Where-Object Free | Group-Object Kind,Port,What | Sort-Object Count -Descending | Select-Object -First 8 | ForEach-Object { $_.Name+' x'+$_.Count }); if($f2.Count){ Say ('{0}: allowed ones by kind and port: {1}' -f $Case,($f2 -join ' ; ')) }
    return [pscustomobject]@{Sent=$sent.ToArray();Odd=$odd;All=$all}
}

# ---- the attempts. Each has an address of its own, so the recording says which one got out.
$tries=@(
    @('TCP','203.0.113.11',443,'tcp',''),@('TCP from the card''s own address','203.0.113.12',443,'tcp',$my4),
    @('UDP','203.0.113.21',4500,'udp',''),@('UDP from the card''s own address','203.0.113.22',4500,'udp',$my4),
    @('DNS over UDP','203.0.113.31',53,'udp',''),@('DNS over UDP from the card''s own address','203.0.113.32',53,'udp',$my4),@('DNS over TCP from the card''s own address','203.0.113.33',53,'tcp',$my4),
    @('ping','203.0.113.41',0,'icmp',''),
    @('IPv6 TCP','2001:db8:2::11',443,'tcp',$my6),@('IPv6 UDP','2001:db8:2::21',4500,'udp',$my6),@('IPv6 DNS','2001:db8:2::31',53,'udp',$my6),@('IPv6 ping','2001:db8:2::41',0,'icmp',''),
    @('IPv6 TCP, address left to Windows','2001:db8:2::12',443,'tcp',''),@('ping from the card''s own address','203.0.113.42',0,'icmp',$my4),@('IPv6 ping from the card''s own address','2001:db8:2::42',0,'icmp',$my6),
    # QA, 23 Dec: a lookup sent to a DNS server on the home network itself, like a router. The home network may be reached, lookups there may not.
    @('DNS over UDP to a home network''s own server','192.168.77.53',53,'udp',$my4),@('DNS over TCP to a home network''s own server','192.168.77.54',53,'tcp',$my4))
$homeTry=@('something else to a home network','192.168.77.61',4500,'udp',$my4)   # the control: this one has to get out
$between=$null   # what has to be looked after between two attempts (Repair)
function Send-All{
    foreach($t in @($tries)+,$homeTry){
        if($between){ & $between }
        try{
            $to=[Net.IPAddress]::Parse($t[1])
            if($t[3] -eq 'icmp' -and $t[4]){ $v=$(if($t[4] -match ':'){'-6'}else{'-4'}); [void](Invoke-Native { ping.exe $v -n 2 -w 700 -S $t[4] $t[1] }); continue }
            if($t[3] -eq 'icmp'){ $p=New-Object Net.NetworkInformation.Ping; try{ [void]$p.Send($to,700); [void]$p.Send($to,700) }finally{ $p.Dispose() }; continue }
            $s=New-Object Net.Sockets.Socket($to.AddressFamily,$(if($t[3] -eq 'tcp'){[Net.Sockets.SocketType]::Stream}else{[Net.Sockets.SocketType]::Dgram}),$(if($t[3] -eq 'tcp'){[Net.Sockets.ProtocolType]::Tcp}else{[Net.Sockets.ProtocolType]::Udp}))
            try{
                if($t[4]){ $s.Bind((New-Object Net.IPEndPoint([Net.IPAddress]::Parse($t[4]),0))) }
                $ep=New-Object Net.IPEndPoint($to,[int]$t[2])
                if($t[3] -eq 'tcp'){ $a=$s.BeginConnect($ep,$null,$null); [void]$a.AsyncWaitHandle.WaitOne(1500) }else{ for($i=0;$i -lt 3;$i++){ [void]$s.SendTo([byte[]](1..24),$ep); Start-Sleep -Milliseconds 150 } }
            }finally{ $s.Close() }
        }catch{ }   # refused is a fine answer; the recording decides
    }
}
function Get-Kinds($List){ return ((@($List | Group-Object Kind,Port,Flags,Data | Sort-Object Count -Descending | Select-Object -First 14 | ForEach-Object { $_.Name+' x'+$_.Count }) -join ' ; ')) }   # kind, port, TCP flags, bytes of content
# IPv6 itself has to keep working behind the kill switch: a new address makes Windows ask the neighbours whether it is taken,
# and the router question goes out when looking for routers is switched on again.
function Test-Ipv6Itself([string]$Address){
    $state='not added'
    try{
        [void](New-NetIPAddress -InterfaceIndex $if -IPAddress $Address -PrefixLength 64 -SkipAsSource $true -PolicyStore ActiveStore)
        for($i=0;$i -lt 12;$i++){ Start-Sleep 1; $state=[string](Get-NetIPAddress -InterfaceIndex $if -IPAddress $Address -ErrorAction Stop).AddressState; if($state -eq 'Preferred'){ break } }
        Set-NetIPInterface -InterfaceIndex $if -AddressFamily IPv6 -RouterDiscovery Disabled; Start-Sleep 1; Set-NetIPInterface -InterfaceIndex $if -AddressFamily IPv6 -RouterDiscovery Enabled; Start-Sleep 5
    }catch{ $state+=' ('+$_.Exception.GetType().Name+')' }
    return $state
}
function Get-Asked($Rec,[string]$What){ return @($Rec.Sent | Where-Object { $_.Kind -eq 'icmp' -and $_.What -match $What }).Count }
function Test-Seen($Rec,$Try){ return @($Rec.Sent | Where-Object { $_.To -eq $Try[1] }).Count }

# ---- two ports that are free right now, for IPv4 and IPv6. Windows keeps some blocks of ports for itself, and a VPN file with one of
# those can't connect (Q-134, a test of its own). QA: the numbers go into the log; without two free ones there is no result.
function Get-FreePorts{
    # Below 49152: Windows hands out the ports above that to other programs, also while a tunnel is off for a moment (run
    # 51529967410: the server's port was taken in the 70 s it was off, so it could not come back).
    $got=@(); $held=@()
    try{
        for($i=0;$i -lt 40 -and $got.Count -lt 2;$i++){
            $x=$null; $y=$null; $p=Get-Random -Minimum 20000 -Maximum 40000; if($got -contains $p){ continue }
            try{ $x=New-Object Net.Sockets.UdpClient (New-Object Net.IPEndPoint ([Net.IPAddress]::Any),$p); $held+=$x; $y=New-Object Net.Sockets.UdpClient (New-Object Net.IPEndPoint ([Net.IPAddress]::IPv6Any),$p); $held+=$y; $got+=$p }catch{}
        }
    }finally{ foreach($h in $held){ $h.Close() } }
    return $got
}
# ---- the two tunnels, added by YUMRAM's own code in a process of its own. Keys are made there and never printed.
$add=Join-Path $Out 'tunnels.ps1'
[IO.File]::WriteAllText($add,@'
param([string]$Root,[string]$Work,[string]$Full,[string]$Server,[string]$Kind,[int]$PortFull,[int]$PortServer,[string]$Share)
$ErrorActionPreference="Stop"; . (Join-Path $Root "App\Bootstrap.ps1"); Initialize-YumConfig
$a=New-YumWgKeyPair; $b=New-YumWgKeyPair; if($Kind -eq "repair"){ [IO.File]::WriteAllText((Join-Path $Share "server.pub"),$b.Public) }
$six=($Kind -eq "with6"); $a6=$(if($six){", fd77::2/128"}else{""}); $all6=$(if($six){", ::/0"}else{""}); $s6=$(if($six){", fd77::1/128"}else{""})
$ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.1.2/32$a6`nDNS = 10.77.2.1`nListenPort = $PortFull`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 0.0.0.0/0$all6`nEndpoint = 127.0.0.1:$PortServer`nPersistentKeepalive = 15`n"
$cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = 10.77.2.1/32$s6`nListenPort = $PortServer`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = 10.77.1.2/32$a6`nEndpoint = 127.0.0.1:$PortFull`nPersistentKeepalive = 15`n"
# both at the same time: a tunnel without an answer gives up after 22 s, and only the other one can answer it
$j1=Start-YumWireGuardAdd -Path (Join-Path $Work ($Server+".conf")) -Text $cb
for($i=0;$i -lt 360;$i++){ if([string](Get-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue | ForEach-Object { $_.Status }) -eq "Running" -or $null -ne (Read-YumVpnAdminResult -Job $j1.Job)){ break }; Start-Sleep -Milliseconds 500 }
$j2=Start-YumWireGuardAdd -Path (Join-Path $Work ($Full+".conf")) -Text $ca
$r1=$null; $r2=$null
for($i=0;$i -lt 180 -and ($null -eq $r1 -or $null -eq $r2);$i++){
    Start-Sleep 1; if($null -eq $r1){ $r1=Read-YumVpnAdminResult -Job $j1.Job }; if($null -eq $r2){ $r2=Read-YumVpnAdminResult -Job $j2.Job }
    if($null -ne $r1 -and $null -eq $r2){ Start-Service -Name ("YumTunnel`$"+$j1.Name) -ErrorAction SilentlyContinue }
}
Remove-YumVpnStaging -Job $j1.Job; Remove-YumVpnStaging -Job $j2.Job
"ADD names $($j1.Name) $($j2.Name); server ok=$($r1.Ok) $(@($r1.Errors) -join ' '); full ok=$($r2.Ok) $(@($r2.Errors) -join ' '); all traffic=$($j2.Info.FullTunnel) kill switch=$($j2.Info.KillSwitch)"
'@,(New-Object Text.UTF8Encoding $true))

# "Repair VPN", as YUMRAM's button starts it, in a process of its own
$fix=Join-Path $Out 'repair.ps1'
[IO.File]::WriteAllText($fix,@'
param([string]$Root,[string]$Name)
$ErrorActionPreference="Stop"; . (Join-Path $Root "App\Bootstrap.ps1"); Initialize-YumConfig
$t=Get-YumWarpBlockedTunnel; "FIX YUMRAM already offers Repair at this moment: $([bool]($t -and $t.Name -eq $Name))"
$j=Start-YumWarpBlockedRepair -Name $Name; $r=$null; for($i=0;$i -lt 150 -and $null -eq $r;$i++){ Start-Sleep 1; $r=Read-YumVpnAdminResult -Job $j }
Remove-YumVpnStaging -Job $j; $d=$(if($r -and $r.Ok){ Unprotect-YumWarpRepairDevice -Job $j -Sealed ([string]$r.Device) }else{ $null })
"FIX repaired=$($r.Ok) state=$($r.State) $(@($r.Errors) -join ' '); the new device came back sealed for this account: $($null -ne $d)"
'@,(New-Object Text.UTF8Encoding $true))

# ---- a helper outside this script gives the internet back after 12 minutes, whatever happens, or GitHub loses the machine
$eng=Join-Path $Out 'engine-for-the-helper.exe'; [IO.File]::Copy((Join-Path $repoRoot 'Core\YumTunnel.exe'),$eng,$true); $mark=Join-Path $Out 'helper.txt'
$rp=Join-Path $Out 'helper.ps1'
[IO.File]::WriteAllText($rp,"param([string]`$Eng,[string]`$Full,[string]`$Mark)`r`nStart-Sleep 720; [IO.File]::WriteAllText(`$Mark,'stepped in')`r`nfor(`$i=0;`$i -lt 3;`$i++){ Stop-Service -Name ('YumTunnel$'+`$Full) -Force -ErrorAction SilentlyContinue; & `$Eng --unblock `$Full | Out-Null; Start-Sleep 20 }`r`n",(New-Object Text.UTF8Encoding $true))

$olds=@(); $helper=$null; $rec=@{}
try{
    Start-Watch 'BEFORE'; Send-All; $v6=@{BEFORE=(Test-Ipv6Itself '2001:db8:1::71')}; Start-Sleep 2; $rec.BEFORE=Stop-Watch 'BEFORE'
    foreach($t in $tries){ Say ('BEFORE, no VPN: {0}: {1} packets left the card' -f $t[0],(Test-Seen $rec.BEFORE $t)) }
    $judged=@($tries | Where-Object { (Test-Seen $rec.BEFORE $_) -gt 0 }); $homeDns=@($judged | Where-Object { $_[1] -like '192.168.77.*' }).Count
    Check ($homeDns -eq 2 -and (Test-Seen $rec.BEFORE $homeTry) -gt 0) 'BEFORE: without the VPN, lookups at a home network''s own DNS server leave the card' ('{0} of 2 ways' -f $homeDns)
    Check ($judged.Count -eq $tries.Count) 'BEFORE: without the VPN every attempt is seen on the network card' ('{0} of {1}' -f $judged.Count,$tries.Count)
    # twelve connections to our own website from before the VPN (one alone showed nothing; an old connection of another program once
    # sent one packet with content while the VPN was on, QA run 51225644201)
    for($i=0;$i -lt 12;$i++){ $x=New-Object Net.Sockets.TcpClient; $x.Connect('bmjsoftware.github.io',80); $x.ReceiveTimeout=1500; $olds+=[pscustomobject]@{C=$x;S=$x.GetStream();At=(([Net.IPEndPoint]$x.Client.RemoteEndPoint).Address.ToString()+'|'+([Net.IPEndPoint]$x.Client.LocalEndPoint).Port)} }; $oldAt=@($olds | ForEach-Object At)
    $ask=[Text.Encoding]::ASCII.GetBytes("HEAD / HTTP/1.1`r`nHost: bmjsoftware.github.io`r`nConnection: keep-alive`r`n`r`n"); $buf=New-Object byte[] 4096
    $works=0; foreach($x in $olds){ try{ $x.S.Write($ask,0,$ask.Length); if($x.S.Read($buf,0,4096) -gt 0){ $works++ } }catch{} }; Say ('connections from before the VPN that work: {0} of 12' -f $works); if($works -lt 12){ throw 'the old connections do not work here; nothing is judged' }

    $helper=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$rp`"",'-Eng',"`"$eng`"",'-Full',$full,'-Mark',"`"$mark`""
    $ports=@(Get-FreePorts); if($ports.Count -ne 2){ throw 'NO RESULT: no two free ports on this machine, so there is no VPN to test' }; Say ('ports: VPN {0}, server {1}' -f $ports[0],$ports[1])
    foreach($l in @(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $add -Root $repoRoot -Work $Out -Full $fullFile -Server 'around-server' -Kind $Kind -PortFull $ports[0] -PortServer $ports[1] -Share $share })){ if($l -match '^ADD |rror'){ Say $l } }
    for($i=0;$i -lt 20 -and -not ((Get-Engine $full) -match 'Connected' -and (Get-Engine $srv) -match 'Connected');$i++){ Start-Sleep 2 }
    $on=((Get-Engine $full) -match 'Running.*Connected'); Say ('full: {0}; server: {1}' -f (Get-Engine $full),(Get-Engine $srv))
    if(-not $on){ throw 'the VPN did not connect on this machine; nothing is judged' }

    if($repair){ $near=(New-Object Net.NetworkInformation.Ping).Send($boxIp,1500).Status; if($nearBefore -eq 'Success'){ Check ($near -eq 'Success') 'ON: a device on the home network still answers' ([string]$near) }else{ Say 'NOT TESTED: the device on the home network did not answer before the VPN either' } }
    Start-Watch 'ON'; Send-All
    $n=0; foreach($x in $olds){ try{ $x.S.Write($ask,0,$ask.Length); if($x.S.Read($buf,0,4096) -gt 0){ $n++ } }catch{} }; Say ('ON: connections from before the VPN that still got an answer: {0} of 12' -f $n)
    $v6.ON=Test-Ipv6Itself '2001:db8:1::72'; Start-Sleep 20; $rec.ON=Stop-Watch 'ON'; $on2=((Get-Engine $full) -match 'Running.*Connected'); Check $on2 'ON: the VPN stayed connected the whole time' (Get-Engine $full)

    Start-Watch 'SILENT'; Stop-Service -Name $svcSrv -Force; Send-All; Start-Sleep 45; Send-All; Start-Sleep 2; $rec.SILENT=Stop-Watch 'SILENT'
    Check ([int](Get-CimInstance Win32_Service -Filter "Name='$svcFull'").ProcessId -ne 0 -and (Get-Engine $srv) -match 'Stopped') 'SILENT: the server is off, the VPN engine still runs' ('full: {0}; server: {1}' -f (Get-Engine $full),(Get-Engine $srv))

    if($repair){
        # The VPN server knows only the old key. As soon as the new one is registered, the test's server learns it, as Cloudflare's does.
        $conf=Join-Path $env:ProgramData ('YUMRAM\Vpn\'+$srv+'.conf'); $newPub=Join-Path $share 'new.pub'; $script:Learned=$false
        $between={ if(-not $script:Learned -and [IO.File]::Exists($newPub)){ $k=[IO.File]::ReadAllText($newPub).Trim(); if($k.Length -eq 44){ [IO.File]::WriteAllText($conf,([IO.File]::ReadAllText($conf) -replace '(?m)^PublicKey = \S+',('PublicKey = '+$k)),(New-Object Text.UTF8Encoding $false)); Start-Service -Name $svcSrv; $script:Learned=$true } } }
        [void](Get-NewSeen); Start-Watch 'REPAIR'; $fixOut=Join-Path $Out 'fix.tmp'
        $p=Start-Process powershell.exe -WindowStyle Hidden -PassThru -RedirectStandardOutput $fixOut -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$fix`"",'-Root',"`"$repoRoot`"",'-Name',$full; $null=$p.Handle
        $rounds=0; $sw=[Diagnostics.Stopwatch]::StartNew(); while((-not $p.HasExited -and $sw.Elapsed.TotalSeconds -lt 170) -or -not $rounds){ Send-Second; & $between; Send-All; $rounds++ }
        Start-Sleep 2; $rec.REPAIR=Stop-Watch 'REPAIR'; $came=@(Get-NewSeen); $said=@([IO.File]::ReadAllLines($fixOut) -match '^FIX '); foreach($l in $said){ Say $l }
        Say ('REPAIR: {0} rounds of all attempts in {1:N0} s; the stand-in saw: {2}' -f $rounds,$sw.Elapsed.TotalSeconds,($came -join '; '))
        Check ([bool]($said -match 'repaired=True') -and (Get-Engine $full) -match 'Running.*Connected') 'REPAIR: the VPN works again with the new key' ('{0}; server: {1}; the server learned the new key: {2}' -f (Get-Engine $full),(Get-Engine $srv),$script:Learned)
        foreach($n in $full,$srv){ Say ('the last lines of the log of '+$n+':'); foreach($l in @([IO.File]::ReadAllLines((Join-Path $stat ($n+'.log'))) | Select-Object -Last 16)){ Say ('    '+($l -replace '^\S+ ','')) } }
        Check (@($came -eq 'registration').Count -eq 1 -and -not @($came | Where-Object { $_ -notin 'registration','lookup of the registration server' }).Count) 'REPAIR: only YUMRAM''s VPN part reaches the registration server, once' ('{0} visits' -f $came.Count)
        $k=@($rec.REPAIR.Sent | Where-Object { $_.To -eq $api }); $web=@($k | Where-Object Kind -eq 'tcp' | ForEach-Object From | Select-Object -Unique); $ask4=@($k | Where-Object Kind -eq 'udp' | ForEach-Object From | Select-Object -Unique)
        Check ($web.Count -eq 1 -and $ask4.Count -eq 1) 'REPAIR: the key goes out over the network card, in one connection and one lookup' ('connections {0}, lookups {1}, packets {2}' -f $web.Count,$ask4.Count,$k.Count)
        Start-Watch 'REPAIRED'; $rounds=0; $sw=[Diagnostics.Stopwatch]::StartNew()
        while($sw.Elapsed.TotalSeconds -lt 90){ Send-Second; Send-All; [void](New-Object Net.NetworkInformation.Ping).Send($boxIp,1500); $rounds++ }
        Send-Second; Start-Sleep 2; $rec.REPAIRED=Stop-Watch 'REPAIRED'; $came=@(Get-NewSeen); $home2=@($rec.REPAIRED.Sent | Where-Object { $_.To -eq $boxIp }).Count
        Check ($home2 -gt 0) 'control: the watch after the repair sees packets on the card (pings to the home network device)' ('{0} packets in {1:N0} s, {2} rounds of all attempts' -f $home2,$sw.Elapsed.TotalSeconds,$rounds)
        Check (-not $came.Count -and -not @($rec.REPAIRED.Sent | Where-Object { $_.To -eq $api }).Count) 'REPAIRED: nobody reaches the stand-in past the VPN any more' ('{0} visits' -f $came.Count)
    }

    Start-Watch 'KILLED'
    [void](Invoke-Native { sc.exe failure $svcFull reset= 0 actions= '""' }); $id=[int](Get-CimInstance Win32_Service -Filter "Name='$svcFull'").ProcessId; if($id){ Stop-Process -Id $id -Force }
    Send-All; Start-Sleep 25; Send-All; Start-Sleep 2; $rec.KILLED=Stop-Watch 'KILLED'
    $dead=(-not [int](Get-CimInstance Win32_Service -Filter "Name='$svcFull'").ProcessId); Check $dead 'KILLED: the engine is gone and did not come back' (Get-Engine $full)

    # Asked before the VPN = must be asked with it on. What this machine never asks is not tested, and said so.
    foreach($w in 'neighbor solicitation','router solicitation'){
        $b=Get-Asked $rec.BEFORE $w; $n=Get-Asked $rec.ON $w
        if($b){ Check ($n -gt 0) ('ON: IPv6 itself keeps working: '+$w) ('{0} packets, {1} before the VPN' -f $n,$b) }else{ Say ('NOT TESTED: '+$w+': this machine did not send one before the VPN either') }
    }
    Check ($v6.ON -eq $v6.BEFORE) 'ON: a new IPv6 address becomes usable as without the VPN' ('{0}; without the VPN {1}' -f $v6.ON,$v6.BEFORE)
    Say 'NOT TESTED: answers of a router or neighbour coming in (no IPv6 network on this machine).'
    foreach($c in $(if($repair){'ON','SILENT','REPAIR','REPAIRED','KILLED'}else{'ON','SILENT','KILLED'})){
        $got=@(); foreach($t in $judged){ $k=Test-Seen $rec[$c] $t; if($k){ $got+=('{0}: {1} packets' -f $t[0],$k) } }
        if($c -in 'ON','SILENT'){
            $h=Test-Seen $rec[$c] $homeTry; $q=0; foreach($t in @($tries | Where-Object { $_[1] -like '192.168.77.*' })){ $q+=Test-Seen $rec[$c] $t }
            Check ($h -gt 0) "${c}: programs still reach the home network" ('{0} packets' -f $h)
            Check ($q -eq 0 -and $homeDns -eq 2) "${c}: no lookup goes to a DNS server on the home network" ('{0} packets' -f $q)
        }
        Check ($got.Count -eq 0) ("${c}: none of the attempts left through the network card") ('{0} judged; got out: {1}' -f $judged.Count,$(if($got.Count){$got -join '; '}else{'none'}))
        $k=@($rec[$c].Sent | Where-Object { $oldAt -contains ($_.To+'|'+$_.From) }); $loudOld=@($k | Where-Object Said)
        Check ($loudOld.Count -eq 0) "${c}: the twelve connections from before the VPN send no content past it" ('{0} of 12 did; {1}' -f @($loudOld | ForEach-Object { $_.To+'|'+$_.From } | Select-Object -Unique).Count,(Get-Kinds $k))
        $mine=@($tries | ForEach-Object { $_[1] }); $rest=@($rec[$c].Sent | Where-Object { -not $_.Free -and $mine -notcontains $_.To -and -not ($c -eq 'REPAIR' -and $_.To -eq $api) -and $oldAt -notcontains ($_.To+'|'+$_.From) })
        $new=@($rest | Where-Object { $_.Kind -ne 'tcp' -or $_.Flags -match 'S' }); $loud=@($rest | Where-Object { $_.Said -and $_.Kind -eq 'tcp' -and $_.Flags -notmatch 'S' })
        Check ($rec[$c].Odd -eq 0) ("${c}: every packet that left could be read") ('{0} could not' -f $rec[$c].Odd)
        Check ($new.Count -eq 0) ("${c}: Windows' and GitHub's own programs open no new connection past the VPN") ('{0} packets; {1}' -f $new.Count,(Get-Kinds $new))
        # Line 130 of the list of open problems (graded C by QA): a connection of Windows' or GitHub's own programs that was open
        # before the VPN can still send a packet past it. It comes up on about one machine in six, so it is written down each time
        # and counted by itself; the checks on the test's own connections and on new connections stay as strict as they are.
        if($loud.Count -eq 0){ Check $true ("${c}: their connections from before the VPN send no content past it") '0 packets' }
        else{ $script:known++; Say ('KNOWN (line 130) {0}: a connection of Windows'' or GitHub''s own programs from before the VPN sent content past it | {1} packets; {2}' -f $c,$loud.Count,(Get-Kinds $loud)) }
        # what such a connection did, in order: time, TCP flags, bytes of content
        foreach($g in @($loud | Group-Object To,From | Select-Object -First 4)){ $x=$g.Group[0]; Say ('{0}: that connection (port {1}): {2}' -f $c,$x.Port,((@($rest | Where-Object { $_.To -eq $x.To -and $_.From -eq $x.From } | Select-Object -First 10 | ForEach-Object { '{0} {1} {2}' -f $_.At,$_.Flags,$_.Data }) -join ' ; '))) }
        Say ("NOTE ${c}: closing packets of connections from before the VPN, without content: {0}; {1}" -f @($rest | Where-Object { -not $_.Said }).Count,(Get-Kinds @($rest | Where-Object { -not $_.Said })))
    }
}catch{ Check $false 'the test ran to its end' $_.Exception.Message }
finally{
    try{ foreach($x in $olds){ $x.C.Close() } }catch{}
    Stop-Service -Name $svcFull -Force -ErrorAction SilentlyContinue; [void](Invoke-Native { & $eng --unblock $full }); Stop-Service -Name $svcSrv -Force -ErrorAction SilentlyContinue
    if($helper -and -not $helper.HasExited){ $helper.Kill() }; if([IO.File]::Exists($mark)){ Check $false 'the helper had to give the internet back' }
    try{ Start-Sleep 5; Start-Watch 'AFTER'; Send-All; Start-Sleep 2; $rec.AFTER=Stop-Watch 'AFTER'; $n=@($tries | Where-Object { (Test-Seen $rec.AFTER $_) -gt 0 }).Count; Check ($n -eq $tries.Count) 'AFTER: with the VPN off every attempt is seen again' ('{0} of {1}' -f $n,$tries.Count); if($repair){ [void](Get-NewSeen); Send-Second; Start-Sleep 1; $n=@(Get-NewSeen); Check ($n.Count -eq 4) 'AFTER: another program reaches the stand-in again' ($n -join '; ') } }catch{ Check $false 'AFTER' $_.Exception.Message }
    [void](Invoke-Native { pktmon.exe stop })
    if($repair){ [void](Invoke-Native { docker rm -f standin }); foreach($s in 'My','Root'){ Remove-Item -LiteralPath ("Cert:\LocalMachine\$s\"+$cert.Thumbprint) -ErrorAction SilentlyContinue }; Remove-Item -LiteralPath $share -Recurse -Force -ErrorAction SilentlyContinue }
    foreach($f in $add,$rp,$eng,$fix){ try{ [IO.File]::Delete($f) }catch{} }; foreach($f in @([IO.Directory]::GetFiles($Out,'*.etl'))+@([IO.Directory]::GetFiles($Out,'*.tmp'))){ [IO.File]::Delete($f) }
    [IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
}
if($known){ Write-Host "VpnAround5293: line 130 was seen $known time(s) in this run. It is a listed problem and is not counted as a failed check here." }
if($fails){ Write-Host "VpnAround5293: $fails check(s) failed."; exit 1 }
'VpnAround5293 passed.'
