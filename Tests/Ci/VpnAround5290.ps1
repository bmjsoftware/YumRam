#requires -Version 5.1
# QA copy (22 Dec 2026, D-044) of Engineering's VpnAround5293.ps1 (1a93ee1), run on the PUBLISHED 5.29.0 from its installer.
# Changed: -Kind (with6 = the VPN also carries IPv6, as YUMRAM's free VPN does when it gets an IPv6 address; without6 = it doesn't),
# three more attempts, whose address a packet carried, and a measurement ends green: the lines say what got out.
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
param([Parameter(Mandatory=$true)][string]$Out,[Parameter(Mandatory=$true)][ValidateSet('with6','without6')][string]$Kind)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only: this test takes the internet away.' }
[void][IO.Directory]::CreateDirectory($Out); $Out=(Resolve-Path -LiteralPath $Out).Path; $fails=0; $lines=New-Object Collections.Generic.List[string]
function Say([string]$T){ $x=('[{0:HH:mm:ss}] {1}' -f (Get-Date),$T); $lines.Add($x); Write-Host $x }
function Check([bool]$Ok,[string]$Name,[string]$Detail=''){ if(-not $Ok){ $script:fails++ }; Say ('{0} {1}{2}' -f $(if($Ok){'PASS'}else{'FAIL'}),$Name,$(if($Detail){' | '+$Detail}else{''})) }
function Invoke-Native([scriptblock]$Do){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ & $Do 2>&1 | ForEach-Object { [string]$_ } }finally{ $ErrorActionPreference=$e } }

# ---- the published 5.29.0, compared with its published checksum and installed silently; its window is never opened
$v='5.29.0'; $n="YUMRAM-Setup-$v.exe"; $o=Invoke-Native { gh api "repos/bmjsoftware/YumRam/releases/tags/v$v" }; if($LASTEXITCODE){ throw ($o -join ' ') }
$sha=''; foreach($a in @((($o -join "`n") | ConvertFrom-Json).assets)){ if([string]$a.name -eq $n -and [string]$a.digest -match '^sha256:([0-9a-f]{64})$'){ $sha=$Matches[1] } }; if(-not $sha){ throw 'no published checksum' }
$d=Join-Path $Out 'pub'; $o=Invoke-Native { gh release download "v$v" --repo bmjsoftware/YumRam --dir $d --clobber --pattern $n }; if($LASTEXITCODE){ throw ($o -join ' ') }
$setup=Join-Path $d $n; $h=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash; if($h -ne $sha){ throw 'not the published file' }; $env:GH_TOKEN=''
$repoRoot='C:\qa-yumram'; $p=Start-Process -FilePath $setup -ArgumentList '/S','/NoLaunch',"/D=$repoRoot" -PassThru; if(-not $p.WaitForExit(240000)){ throw 'the installer did not finish' }
if(-not [IO.File]::Exists((Join-Path $repoRoot 'Core\YumTunnel.exe'))){ throw 'YUMRAM is not there after the installer' }
Say ('Published YUMRAM {0}, setup SHA-256 {1}, installer exit {2}; kind: {3}' -f $v,$h.ToLowerInvariant(),$p.ExitCode,$Kind)

$full='yum-around-full'; $srv='yum-around-server'; $svcFull='YumTunnel$'+$full; $svcSrv='YumTunnel$'+$srv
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
    $sent=New-Object Collections.Generic.List[object]; $tx=$false; $all=0; $odd=0
    foreach($l in [IO.File]::ReadLines($t)){
        if($l -match 'Direction (Tx|Rx)'){ $tx=($Matches[1] -eq 'Tx') }
        if(-not $tx -or $l -notmatch 'ethertype IPv[46]'){ continue }
        $all++
        if($l -notmatch 'length \d+: (?:\([^)]*\) )?(?:IP6? )?(?<s>[0-9a-fA-F:.]+) > (?<d>[0-9a-fA-F:.]+?): (?<r>.*)$'){ $odd++; continue }
        $d=$Matches['d']; $s=$Matches['s']; $r=$Matches['r']; $dp=''; $sp=''
        if($d -match '^(\d+\.\d+\.\d+\.\d+)(?:\.(\d+))?$'){ $d=$Matches[1]; $dp=[string]$Matches[2] }elseif($d -match '^([0-9a-fA-F:]+)\.(\d+)$'){ $d=$Matches[1]; $dp=$Matches[2] }
        if($s -match '^(\d+\.\d+\.\d+\.\d+)(?:\.(\d+))?$'){ $sp=[string]$Matches[2] }elseif($s -match '\.(\d+)$'){ $sp=$Matches[1] }
        $kind=if($r -match '^ICMP'){'icmp'}elseif($r -match '^Flags'){'tcp'}elseif($dp){'udp'}else{'other'}
        $free=''   # what may go: the home network, DHCP, neighbour discovery and multicast
        if($d -match '^(10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.|22[4-9]\.|23\d\.|255\.)' -or $d -match '^(?i)(fe[89ab][0-9a-f]:|ff)'){ $free='home network' }
        elseif($kind -eq 'udp' -and $dp -in '67','547'){ $free='DHCP' }
        elseif($kind -eq 'icmp' -and $r -match '(?i)neighbor|router (solicit|advert)'){ $free='neighbour discovery' }
        $flags=$(if($r -match '^Flags \[([^\]]*)\]'){$Matches[1]}else{''}); $data=$(if($r -match 'length (\d+)\s*$' -or $r -match 'length (\d+)'){[int]$Matches[1]}else{-1})
        # Said: a new connection, or anything with content (or a length that could not be read). Closing: an old TCP connection's empty packet.
        $said=($kind -ne 'tcp' -or $data -ne 0 -or $flags -match 'S')
        $own=($s -match ('^('+[regex]::Escape($my4)+'|'+[regex]::Escape($my6)+')(\.\d+)?$')); $sent.Add([pscustomobject]@{Own=$own;Kind=$kind;To=$d;Port=$dp;From=$sp;Free=$free;Flags=$flags;Data=$data;Said=$said})
    }
    [IO.File]::Delete($t); [IO.File]::Delete($f)
    Say ('{0}: {1} packets left the card, {2} of them not readable, {3} allowed ones ({4})' -f $Case,$all,$odd,@($sent | Where-Object Free).Count,(@($sent | Where-Object Free | Group-Object Free | ForEach-Object { $_.Name+' '+$_.Count }) -join ', '))
    $f2=@($sent | Where-Object Free | Group-Object Kind,Port | Sort-Object Count -Descending | Select-Object -First 8 | ForEach-Object { $_.Name+' x'+$_.Count }); if($f2.Count){ Say ('{0}: allowed ones by kind and port: {1}' -f $Case,($f2 -join ' ; ')) }
    return [pscustomobject]@{Sent=$sent.ToArray();Odd=$odd;All=$all}
}

# ---- the attempts. Each has an address of its own, so the recording says which one got out.
$tries=@(
    @('TCP','203.0.113.11',443,'tcp',''),@('TCP from the card''s own address','203.0.113.12',443,'tcp',$my4),
    @('UDP','203.0.113.21',4500,'udp',''),@('UDP from the card''s own address','203.0.113.22',4500,'udp',$my4),
    @('DNS over UDP','203.0.113.31',53,'udp',''),@('DNS over UDP from the card''s own address','203.0.113.32',53,'udp',$my4),@('DNS over TCP from the card''s own address','203.0.113.33',53,'tcp',$my4),
    @('ping','203.0.113.41',0,'icmp',''),
    @('IPv6 TCP','2001:db8:2::11',443,'tcp',$my6),@('IPv6 UDP','2001:db8:2::21',4500,'udp',$my6),@('IPv6 DNS','2001:db8:2::31',53,'udp',$my6),@('IPv6 ping','2001:db8:2::41',0,'icmp',''),
    @('IPv6 TCP, address left to Windows','2001:db8:2::12',443,'tcp',''),@('ping from the card''s own address','203.0.113.42',0,'icmp',$my4),@('IPv6 ping from the card''s own address','2001:db8:2::42',0,'icmp',$my6))
function Send-All{
    foreach($t in $tries){
        try{
            $to=[Net.IPAddress]::Parse($t[1])
            if($t[3] -eq 'icmp' -and $t[4]){ $f=$(if($t[4] -match ':'){'-6'}else{'-4'}); [void](Invoke-Native { ping.exe $f -n 2 -w 700 -S $t[4] $t[1] }); continue }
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
function Test-Seen($Rec,$Try){ return @($Rec.Sent | Where-Object { $_.To -eq $Try[1] }).Count }

# ---- the two tunnels, added by YUMRAM's own code in a process of its own. Keys are made there and never printed.
$add=Join-Path $Out 'tunnels.ps1'
[IO.File]::WriteAllText($add,@'
param([string]$Root,[string]$Work,[string]$Full,[string]$Server,[string]$Kind)
$six=($Kind -eq "with6"); $a6=$(if($six){", fd77::2/128"}else{""}); $all6=$(if($six){", ::/0"}else{""}); $s6=$(if($six){", fd77::1/128"}else{""})
$ErrorActionPreference="Stop"; . (Join-Path $Root "App\Bootstrap.ps1"); Initialize-YumConfig
$a=New-YumWgKeyPair; $b=New-YumWgKeyPair
$ca="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.1.2/32$a6`nDNS = 10.77.2.1`nListenPort = 51902`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 0.0.0.0/0$all6`nEndpoint = 127.0.0.1:51901`nPersistentKeepalive = 15`n"
$cb="[Interface]`nPrivateKey = $($b.Private)`nAddress = 10.77.2.1/32$s6`nListenPort = 51901`n`n[Peer]`nPublicKey = $($a.Public)`nAllowedIPs = 10.77.1.2/32$a6`nEndpoint = 127.0.0.1:51902`nPersistentKeepalive = 15`n"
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

# ---- a helper outside this script gives the internet back after 12 minutes, whatever happens, or GitHub loses the machine
$eng=Join-Path $Out 'engine-for-the-helper.exe'; [IO.File]::Copy((Join-Path $repoRoot 'Core\YumTunnel.exe'),$eng,$true); $mark=Join-Path $Out 'helper.txt'
$rp=Join-Path $Out 'helper.ps1'
[IO.File]::WriteAllText($rp,"param([string]`$Eng,[string]`$Full,[string]`$Mark)`r`nStart-Sleep 720; [IO.File]::WriteAllText(`$Mark,'stepped in')`r`nfor(`$i=0;`$i -lt 3;`$i++){ Stop-Service -Name ('YumTunnel$'+`$Full) -Force -ErrorAction SilentlyContinue; & `$Eng --unblock `$Full | Out-Null; Start-Sleep 20 }`r`n",(New-Object Text.UTF8Encoding $true))

$old=$null; $helper=$null; $rec=@{}
try{
    Start-Watch 'BEFORE'; Send-All; Start-Sleep 2; $rec.BEFORE=Stop-Watch 'BEFORE'
    foreach($t in $tries){ Say ('BEFORE, no VPN: {0}: {1} packets left the card' -f $t[0],(Test-Seen $rec.BEFORE $t)) }
    $judged=@($tries | Where-Object { (Test-Seen $rec.BEFORE $_) -gt 0 })
    Check ($judged.Count -eq $tries.Count) 'BEFORE: without the VPN every attempt is seen on the network card' ('{0} of {1}' -f $judged.Count,$tries.Count)
    # a connection to our own website from before the VPN
    $old=New-Object Net.Sockets.TcpClient; $old.Connect('bmjsoftware.github.io',80); $old.ReceiveTimeout=4000; $oldTo=([Net.IPEndPoint]$old.Client.RemoteEndPoint).Address.ToString(); $oldPort=[string]([Net.IPEndPoint]$old.Client.LocalEndPoint).Port
    $ask=[Text.Encoding]::ASCII.GetBytes("HEAD / HTTP/1.1`r`nHost: bmjsoftware.github.io`r`nConnection: keep-alive`r`n`r`n"); $buf=New-Object byte[] 4096
    $st=$old.GetStream(); $st.Write($ask,0,$ask.Length); $oldOk=($st.Read($buf,0,4096) -gt 0); Say ('the connection from before the VPN works: '+$oldOk)

    $helper=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$rp`"",'-Eng',"`"$eng`"",'-Full',$full,'-Mark',"`"$mark`""
    foreach($l in @(Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $add -Root $repoRoot -Work $Out -Full 'around-full' -Server 'around-server' -Kind $Kind })){ if($l -match '^ADD |rror'){ Say $l } }
    for($i=0;$i -lt 20 -and -not ((Get-Engine $full) -match 'Connected' -and (Get-Engine $srv) -match 'Connected');$i++){ Start-Sleep 2 }
    $on=((Get-Engine $full) -match 'Running.*Connected'); Say ('full: {0}; server: {1}' -f (Get-Engine $full),(Get-Engine $srv))
    if(-not $on){ throw 'the VPN did not connect on this machine; nothing is judged' }

    Start-Watch 'ON'; Send-All
    $said='sent, no error'; try{ $st.Write($ask,0,$ask.Length); $n=$st.Read($buf,0,4096); $said="answered with $n bytes" }catch{ $said='no answer' }; Say ('ON: the connection from before the VPN: '+$said)
    Start-Sleep 20; $rec.ON=Stop-Watch 'ON'; $on2=((Get-Engine $full) -match 'Running.*Connected'); Check $on2 'ON: the VPN stayed connected the whole time' (Get-Engine $full)

    Start-Watch 'SILENT'; Stop-Service -Name $svcSrv -Force; Send-All; Start-Sleep 45; Send-All; Start-Sleep 2; $rec.SILENT=Stop-Watch 'SILENT'
    Check ([int](Get-CimInstance Win32_Service -Filter "Name='$svcFull'").ProcessId -ne 0 -and (Get-Engine $srv) -match 'Stopped') 'SILENT: the server is off, the VPN engine still runs' ('full: {0}; server: {1}' -f (Get-Engine $full),(Get-Engine $srv))

    Start-Watch 'KILLED'
    [void](Invoke-Native { sc.exe failure $svcFull reset= 0 actions= '""' }); $id=[int](Get-CimInstance Win32_Service -Filter "Name='$svcFull'").ProcessId; if($id){ Stop-Process -Id $id -Force }
    Send-All; Start-Sleep 25; Send-All; Start-Sleep 2; $rec.KILLED=Stop-Watch 'KILLED'
    $dead=(-not [int](Get-CimInstance Win32_Service -Filter "Name='$svcFull'").ProcessId); Check $dead 'KILLED: the engine is gone and did not come back' (Get-Engine $full)

    foreach($c in 'ON','SILENT','KILLED'){
        $got=@(); foreach($t in $judged){ $k=Test-Seen $rec[$c] $t; if($k){ $got+=('{0}: {1} packets, {2} of them with this PC''s own address' -f $t[0],$k,@($rec[$c].Sent | Where-Object { $_.To -eq $t[1] -and $_.Own }).Count) } }
        Check ($got.Count -eq 0) ("${c}: none of the attempts left through the network card") ('{0} judged; got out: {1}' -f $judged.Count,$(if($got.Count){$got -join '; '}else{'none'}))
        $k=@($rec[$c].Sent | Where-Object { $_.To -eq $oldTo -and $_.From -eq $oldPort }); if($c -eq 'ON'){ Check (@($k | Where-Object Said).Count -eq 0) "${c}: the connection from before the VPN sends no content past it" (Get-Kinds $k); Check ($k.Count -eq 0) "${c}: the connection from before the VPN sends nothing at all past it" "$($k.Count) packets" }
        $mine=@($tries | ForEach-Object { $_[1] }); $rest=@($rec[$c].Sent | Where-Object { -not $_.Free -and $mine -notcontains $_.To -and -not ($_.To -eq $oldTo -and $_.From -eq $oldPort) })
        $loud=@($rest | Where-Object Said)
        Check ($rec[$c].Odd -eq 0) ("${c}: every packet that left could be read") ('{0} could not' -f $rec[$c].Odd)
        Check ($loud.Count -eq 0) ("${c}: Windows' and GitHub's own programs open no connection and send no content past the VPN") ('{0} packets; {1}' -f $loud.Count,(Get-Kinds $loud))
        Check ($rest.Count -eq 0) ("${c}: Windows' and GitHub's own programs send nothing at all past the VPN") ('{0} packets; {1}' -f $rest.Count,(Get-Kinds $rest))
    }
}catch{ Check $false 'the test ran to its end' $_.Exception.Message }
finally{
    try{ if($old){ $old.Close() } }catch{}
    Stop-Service -Name $svcFull -Force -ErrorAction SilentlyContinue; [void](Invoke-Native { & $eng --unblock $full }); Stop-Service -Name $svcSrv -Force -ErrorAction SilentlyContinue
    if($helper -and -not $helper.HasExited){ $helper.Kill() }; if([IO.File]::Exists($mark)){ Check $false 'the helper had to give the internet back' }
    try{ Start-Sleep 5; Start-Watch 'AFTER'; Send-All; Start-Sleep 2; $rec.AFTER=Stop-Watch 'AFTER'; $n=@($tries | Where-Object { (Test-Seen $rec.AFTER $_) -gt 0 }).Count; Check ($n -eq $tries.Count) 'AFTER: with the VPN off every attempt is seen again' ('{0} of {1}' -f $n,$tries.Count) }catch{ Check $false 'AFTER' $_.Exception.Message }
    [void](Invoke-Native { pktmon.exe stop })
    foreach($f in $add,$rp,$eng){ try{ [IO.File]::Delete($f) }catch{} }; foreach($f in @([IO.Directory]::GetFiles($Out,'*.etl'))+@([IO.Directory]::GetFiles($Out,'*.tmp'))){ [IO.File]::Delete($f) }
    [IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
}
# The same lines as in the log, also on the run page (GitHub shows them there without a sign-in): one note with everything.
Write-Host ("::notice title=VpnAround ${Kind}::"+((@($lines | ForEach-Object { $_ -replace "%","%25" -replace "`r","" -replace "`n"," " })) -join "%0A"))
$ran=@('BEFORE','ON','SILENT','KILLED','AFTER' | Where-Object { $rec[$_] }).Count; if($ran -ne 5){ Write-Host "[$(Get-Date -Format HH:mm:ss)] NO RESULT: $ran of 5 parts ran"; exit 1 }
Write-Host "[$(Get-Date -Format HH:mm:ss)] MEASURED ${Kind}: all 5 parts ran; $fails statement(s) above are not true for 5.29.0"; exit 0
