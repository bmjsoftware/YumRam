#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.6: YUMRAM's own VPN engine (Core\VpnTunnel.cs, Core\YumVpn.ps1) without a driver, a server or administrator:
# the native layouts match wireguard.h / netioapi.h / fwpmtypes.h byte for byte, configs parse (and commands are
# refused), the driver blob is right, and the administrator scripts are valid PowerShell.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig

$src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\VpnTunnel.cs'))
if(-not ('YumVpn.Blob' -as [type])){ Add-Type -TypeDefinition $src -ReferencedAssemblies System.ServiceProcess }
$layout=[YumVpn.Blob]::Layout()
if([IntPtr]::Size -eq 8){
    foreach($want in 'if=80','peer=136','aip=24','peer.Endpoint=76','peer.Tx=104','peer.AllowedIPsCount=128','if.PeersCount=72','aip.Cidr=18','aip.Flags=20','uni=80','fwd=104','ipif=168','filter=200','cond=40','session=72','sublayer=72','provider=64','filter.SubLayer=80','filter.Flags=32','sublayer.Flags=32','provider.Flags=32','failure=40','scaction=8'){
        Assert-That ($layout -match ('(^| )'+[regex]::Escape($want)+'( |$)')) ("Native layout {0} (got: {1})" -f $want,$layout)
    }
}

$k=[Convert]::ToBase64String([byte[]](1..32)); $k2=[Convert]::ToBase64String([byte[]](33..64))
$conf="[Interface]`nPrivateKey = $k`nAddress = 10.2.0.2/32, fd00::2/128`nDNS = 10.2.0.1, example.lan`nMTU = 1380`n[Peer]`nPublicKey = $k2`nPresharedKey = $k`nAllowedIPs = 0.0.0.0/0, ::/0`nEndpoint = 1.2.3.4:51820`nPersistentKeepalive = 25"
$c=[YumVpn.WgConfig]::Parse($conf)
Assert-That ($c.Peers.Count -eq 1 -and $c.FullTunnel4 -and $c.FullTunnel6 -and $c.Mtu -eq 1380 -and $c.Dns.Count -eq 1 -and $c.DnsSearch.Count -eq 1 -and $c.Addresses.Count -eq 2) 'A full-tunnel config parses (addresses, DNS, search domain, MTU).'
# 5.28.8 (audit): "full" (and so the kill switch) when the AllowedIPs together cover every address, not only an exact /0.
$cases=[ordered]@{'0.0.0.0/1, 128.0.0.0/1'=@($true,$false);'128.0.0.0/1, 0.0.0.0/2, 64.0.0.0/2'=@($true,$false);'0.0.0.0/1'=@($false,$false);'10.0.0.0/8, 192.168.0.0/16'=@($false,$false);'::/1, 8000::/1'=@($false,$true);'0.0.0.0/0'=@($true,$false)}
foreach($ai in $cases.Keys){
    $cc=[YumVpn.WgConfig]::Parse(($conf -replace 'AllowedIPs = .*',('AllowedIPs = '+$ai)))
    Assert-That ($cc.FullTunnel4 -eq $cases[$ai][0] -and $cc.FullTunnel6 -eq $cases[$ai][1]) ('AllowedIPs {0}: full IPv4 {1}, IPv6 {2} (got {3}, {4}).' -f $ai,$cases[$ai][0],$cases[$ai][1],$cc.FullTunnel4,$cc.FullTunnel6)
    $ps=ConvertFrom-YumWireGuardConfig -Text ($conf -replace 'AllowedIPs = .*',('AllowedIPs = '+$ai))
    Assert-That ([bool]$ps.FullTunnel -eq ($cases[$ai][0] -or $cases[$ai][1])) ('The window''s check agrees for {0}.' -f $ai)
}
$two=$conf -replace 'AllowedIPs = .*','AllowedIPs = 0.0.0.0/1'; $two+="`n[Peer]`nPublicKey = $k`nAllowedIPs = 128.0.0.0/1`nEndpoint = 5.6.7.8:51820"
Assert-That ([YumVpn.WgConfig]::Parse($two).FullTunnel4) 'Two peers that cover half each are a full tunnel together.'
Assert-That ((Test-YumAllowedIpsFull -Allowed @('0.0.0.0/1','128.0.0.0/1','bad','300.1.1.1/1') -Family 4) -and -not (Test-YumAllowedIpsFull -Allowed @('0.0.0.0/1','128.0.0.0/33') -Family 4) -and -not (Test-YumAllowedIpsFull -Allowed @() -Family 6)) 'The window''s check skips entries it cannot read and never calls an empty list full.'
$zc=ConvertFrom-YumWireGuardConfig -Text ($conf -replace 'AllowedIPs = .*','AllowedIPs = 0.0.0.0/1, 128.0.0.0/1')
if((Get-YumVpnEngine) -ne 'YUMRAM'){ Assert-That (-not $zc.KillSwitch) 'With WireGuard''s own app the kill switch still needs an exact /0 (its own rule).' }
$ep=[YumVpn.Tunnel]::Resolve('1.2.3.4:51820'); Assert-That ($ep.Port -eq 51820 -and $ep.Address.ToString() -eq '1.2.3.4') 'An IPv4 endpoint resolves.'
$ep6=[YumVpn.Tunnel]::Resolve('[2001:db8::1]:443'); Assert-That ($ep6.Port -eq 443 -and $ep6.Address.ToString() -eq '2001:db8::1') 'An IPv6 endpoint in brackets resolves.'
$b=[YumVpn.Blob]::Build($c,@($ep))
Assert-That ($b.Length -eq 80+136+2*24) 'The driver blob is interface + peer + two allowed IPs.'
Assert-That ([BitConverter]::ToUInt32($b,0) -band 2) 'The interface carries the private key flag.'
Assert-That (@(Compare-Object ([byte[]]$b[6..37]) ([byte[]](1..32))).Count -eq 0) 'The private key sits at offset 6.'
Assert-That ([BitConverter]::ToUInt32($b,72) -eq 1) 'One peer.'
Assert-That ([BitConverter]::ToUInt32($b,80) -eq (1+2+4+8+32)) 'Peer flags: public key, preshared key, keepalive, endpoint, replace allowed IPs.'
Assert-That ([BitConverter]::ToUInt16($b,80+72) -eq 25) 'Keepalive 25.'
Assert-That ([BitConverter]::ToUInt16($b,80+76) -eq 2 -and $b[80+78] -eq 0xCA -and $b[80+79] -eq 0x6C -and $b[80+80] -eq 1 -and $b[80+83] -eq 4) 'Endpoint: AF_INET, port 51820 in network order, 1.2.3.4.'
Assert-That ([BitConverter]::ToUInt16($b,216+16) -eq 2 -and $b[216+18] -eq 0 -and [BitConverter]::ToUInt16($b,240+16) -eq 23 -and $b[240+18] -eq 0) 'Allowed IPs 0.0.0.0/0 and ::/0.'
foreach($bad in @("[Interface]`nPrivateKey = $k`nAddress = 10.0.0.2/32`nPostUp = calc.exe`n[Peer]`nPublicKey = $k2","[Interface]`nAddress = 10.0.0.2/32`n[Peer]`nPublicKey = $k2","[Interface]`nPrivateKey = abc`nAddress = 10.0.0.2/32`n[Peer]`nPublicKey = $k2")){
    $threw=$false; try{ [void][YumVpn.WgConfig]::Parse($bad) }catch{ $threw=$true }
    Assert-That $threw 'Configs that run commands, lack a key or have a broken key are refused.'
}
# 5.28.8 (QA probe58): WARP's other ports, an endpoint-only update, the engine's own no-answer limit, the server permit.
Assert-That ((@([YumVpn.Tunnel]::PortOrder(2408,0)) -join ',') -eq '2408,500,1701,4500' -and (@([YumVpn.Tunnel]::PortOrder(2408,1701)) -join ',') -eq '1701,2408,500,4500' -and (@([YumVpn.Tunnel]::PortOrder(2408,9999)) -join ',') -eq '2408,500,1701,4500') 'A WARP endpoint tries 2408, 500, 1701, 4500 - the port that answered last time first.'
Assert-That ((@([YumVpn.Tunnel]::PortOrder(51820,500)) -join ',') -eq '51820') 'Any other server keeps only the port in its config.'
$eb=[YumVpn.Blob]::EndpointOnly([byte[]](1..32),[YumVpn.Tunnel]::Resolve('162.159.192.1:500'))
Assert-That ($eb.Length -eq 80+136 -and [BitConverter]::ToUInt32($eb,0) -eq 0 -and [BitConverter]::ToUInt32($eb,72) -eq 1 -and [BitConverter]::ToUInt32($eb,80) -eq (1+8) -and @($eb[6..37] | Where-Object { $_ -ne 0 }).Count -eq 0) 'Switching the port sends only the peer''s key and endpoint: no private key, no peer or allowed-IP replacement.'
Assert-That (@(Compare-Object ([byte[]]$eb[88..119]) ([byte[]](1..32))).Count -eq 0 -and [BitConverter]::ToUInt16($eb,80+76) -eq 2 -and $eb[80+78] -eq 0x01 -and $eb[80+79] -eq 0xF4 -and $eb[80+80] -eq 162 -and $eb[80+83] -eq 1 -and [BitConverter]::ToUInt32($eb,80+128) -eq 0) 'The new endpoint: AF_INET, port 500 in network order, 162.159.192.1, no allowed IPs.'
Assert-That ([YumVpn.Tunnel]::NoAnswerSeconds -eq 22 -and ([YumVpn.Tunnel]::FirstTrySeconds+3*[YumVpn.Tunnel]::NextTrySeconds) -lt [YumVpn.Tunnel]::NoAnswerSeconds -and [YumVpn.Tunnel]::NoAnswerText -match 'give your internet back') 'Every port gets its try before the engine gives the internet back at 22 s (about 30 s for the user).'
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That (([regex]::Matches($sp,'Wait-YumWireGuardTraffic -Seconds 30 ')).Count -ge 2 -and $sp -notmatch 'Wait-YumWireGuardTraffic -Seconds 20 ') 'The page waits past the engine''s own limit (30 s), on Connect and on open Wi-Fi.'
Assert-That ($src -notmatch 'udpOnly' -and $src -match 'fresh\.Add\(AddDynamic\("Permit the VPN server''s address and port \(out\)", v4 \? L_CONNECT4 : L_CONNECT6, 15, PERMIT, udp, addr, port, own\)\)' -and $src -match 'var own = Cond\(C_LOCAL_PORT, M_EQUAL, T_UINT16, \(IntPtr\)localPort\)' -and $src -match 'waited >= 3 && listenPort > 0\)' -and ([regex]::Matches($src,'PermitServerOnly\([^;]*, listenPort\)')).Count -eq 4 -and $src -match '!f\.ServerOnlyOn && lastTx == 0' -and $src -match 'throw new Exception\(NoAnswerText\)' -and $src -match 'dll\.SetLogger\(loggerKeep\)') 'Kill switch: the server''s address and port only, UDP only, and only when nothing could leave; the engine ends a silent tunnel; the driver''s messages go to the log.'
# 5.28.9 (TODO 319): the fallback permit is only FROM the tunnel's own UDP port (above), so no other program matches it.
# DNS permit (CEO): DNS to the tunnel's servers is port 53 inside the tunnel only - not the address alone - and with no
# adapter (--block) there is none.
$dnsBlock=[regex]::Match($src,'(?s)// 15/14: DNS only.*?foreach \(byte proto').Value
$dnsRx='Permit DNS to the tunnel''s server", 15, PERMIT, Cond\(C_REMOTE_ADDR[^;]*, dnsPort, inTunnel\)'
Assert-That ($dnsBlock -match 'if \(luid != 0\)' -and ([regex]::Matches($dnsBlock,$dnsRx)).Count -eq 2 -and $dnsBlock -match 'var dnsPort = Cond\(C_REMOTE_PORT, M_EQUAL, T_UINT16, \(IntPtr\)53\); var inTunnel = Cond\(C_LOCAL_IF, M_EQUAL, T_UINT64, U64\(luid\)\)') 'DNS permit: the tunnel''s DNS servers, port 53, inside the tunnel only (IPv4 and IPv6); none without the adapter.'
# 5.29.3 (D-044): an IPv6 ping went past the kill switch, because every ICMPv6 message was allowed. Only the five kinds of
# neighbour discovery are, each with its type; the real packets are checked by Tests\Ci\VpnAround5293.ps1 on GitHub.
$nd=@([regex]::Matches($src,'(?m)^.*\bIcmp6\("[^"]+", L_\w+, \d+.*$') | ForEach-Object Value) -join "`n"
$kinds=@([regex]::Matches($nd,'Icmp6\("[^"]+", (L_\w+), (\d+)') | ForEach-Object { $_.Groups[2].Value+' '+$_.Groups[1].Value }) -join ', '
Assert-That ($kinds -eq '133 L_CONNECT6, 134 L_ACCEPT6, 135 L_CONNECT6, 135 L_ACCEPT6, 136 L_CONNECT6, 136 L_ACCEPT6, 137 L_ACCEPT6') ('Kill switch, ICMPv6: only neighbour discovery passes, no ping: {0}' -f $kinds)
Assert-That (([regex]::Matches($src,'\(IntPtr\)58\)')).Count -eq 1 -and $src -match '\(IntPtr\)58\), Cond\(C_LOCAL_PORT, M_EQUAL, T_UINT16, \(IntPtr\)type\), Cond\(C_REMOTE_PORT, M_EQUAL, T_UINT16, \(IntPtr\)0\)') 'Kill switch, ICMPv6: no permit without the message''s type and code.'
Assert-That ($nd -match '133, Cond\(C_REMOTE_ADDR, M_EQUAL, T_ARRAY16, V6\("ff02::2"\)\)' -and $nd -match '134, nearby\)' -and $nd -match '137, nearby\)' -and $src -match 'nearby = Cond\(C_REMOTE_ADDR, M_EQUAL, T_V6MASK, V6Mask\("fe80::", 10\)\)') 'Kill switch, ICMPv6: routers only from the own network.'
Assert-That ([YumVpn.Tunnel]::AdapterGuid('a') -eq [YumVpn.Tunnel]::AdapterGuid('a') -and [YumVpn.Tunnel]::AdapterGuid('a') -ne [YumVpn.Tunnel]::AdapterGuid('b')) 'Each tunnel keeps one adapter GUID (one Windows network profile, not a new one per connect).'

# 5.28.9 (GitHub #61): the kill switch outlives a crash or kill of the engine (persistent filters, removed on Disconnect).
$ks=[YumVpn.KillSwitch]
Assert-That ($ks::FilterFlags($true) -eq 9 -and $ks::FilterFlags($false) -eq 1 -and $ks::ProviderFlags -eq 1 -and $ks::SublayerFlags -eq 1) 'Kill switch filters, sublayer and provider are persistent; permits also clear the action right (9).'
# 5.28.9 (CEO + QA, MUST): the fallback server rule is NOT persistent - it sits on its own dynamic session, so a crash,
# kill or restart of the engine takes it away and leaves only the blocks. Older engines' persistent copies are in the same
# sublayer, so a clean start (RemoveAll) and the next Firewall() remove them.
$psoBody=[regex]::Match($src,'(?s)public void PermitServerOnly\(.*?public bool ServerOnlyOn').Value
Assert-That ($ks::ServerPermitFlags -eq 8 -and ($ks::ServerPermitFlags -band $ks::FilterPersistent) -eq 0 -and $ks::SessionDynamic -eq 1) 'The server rule''s filters are not persistent (only CLEAR_ACTION_RIGHT); its session is dynamic.'
Assert-That ($psoBody -match 'IntPtr dyn = DynamicEngine\(\);' -and $psoBody -notmatch '\bAdd\("' -and $psoBody -notmatch '\(engine\b' -and ([regex]::Matches($psoBody,'fresh\.Add\(AddDynamic\(')).Count -eq 2 -and $psoBody -match 'serverPermit\.Clear\(\); serverPermit\.AddRange\(fresh\);') 'PermitServerOnly adds and moves the rule only on the dynamic session; an aborted move keeps the old ids.'
Assert-That ($src -match 'AddDynamic\(string name[^\n]*AddTo\(DynamicEngine\(\), KillSwitch\.ServerPermitFlags' -and $src -match 's\.Flags = dynamic \? KillSwitch\.SessionDynamic : 0;' -and $src -match 'try \{ CloseDynamic\(\); if \(engine != IntPtr\.Zero\) Remove\(engine, sublayer\); \}' -and $src -match 'void Close\(\)\s*\{\s*CloseDynamic\(\);') 'The dynamic session opens with FWPM_SESSION_FLAG_DYNAMIC and closes first on a clean stop and on Keep/Close.'
Assert-That (([regex]::Matches($src,'AddDynamic\(')).Count -eq 3 -and $src -match 'static List<Guid> Ours\(IntPtr engine, Guid sublayer\)' -and $src -match 'public static int RemoveAll\(string name\)\s*\{\s*IntPtr e = OpenEngine\(\);\s*try \{ return Remove\(e, KillSwitch\.SublayerKey\(name\)\); \}') 'Only the server rule is dynamic; a clean start removes every filter in the tunnel''s sublayer, old persistent server rules included.'
Assert-That ($src -match 'filter ids " \+ f\.ServerPermitIds') 'The log names the server rule''s filter ids (QA matches them in a capture).'Assert-That ($ks::Provider -eq [guid]'e5d5446e-3811-49a0-a680-3d2a6d9918f5' -and $src -notmatch 'ProviderKey\(') 'One fixed YUMRAM provider for every tunnel.'
Assert-That ($ks::SublayerKey('a') -eq $ks::SublayerKey('a') -and $ks::SublayerKey('a') -ne $ks::SublayerKey('b') -and $ks::SublayerKey('a') -ne $ks::Provider -and $ks::SublayerKey('a').ToString()[14] -eq '5') 'Each tunnel has its own sublayer, the same key on every run (a name-based GUID).'
foreach($n in 'Proton-US-FREE-1','YUMRAM_Free','a.b+c=d'){ Assert-That ($ks::ValidName($n)) ("Tunnel name {0} is allowed." -f $n) }
foreach($n in '','a b','a\b','..\x','a"b',('x'*33),"a`nb"){ Assert-That (-not $ks::ValidName($n)) ("Tunnel name [{0}] is refused." -f $n) }
Assert-That ($ks::ServiceSid('TrustedInstaller') -eq 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464') 'The service SID of a service name matches Windows (TrustedInstaller).'
Assert-That ($ks::ServiceSddl('S-1-5-80-1') -eq 'O:SYG:SYD:(A;;CC;;;S-1-5-80-1)') 'The service permits match that SID only.'
Assert-That ([YumVpn.WfpLock]::NameOf('x') -eq 'Global\YUMRAM-VPN-WFP-x' -and [YumVpn.WfpLock]::WaitMs -eq 10000 -and [YumVpn.WfpLock]::Sddl -eq 'O:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)') 'One lock per tunnel, only SYSTEM and administrators, never waited on for more than 10 s.'
Assert-That ([YumVpn.WfpLock]::Trusted('O:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)') -and [YumVpn.WfpLock]::Trusted('O:SYD:(A;;GA;;;SY)') -and -not [YumVpn.WfpLock]::Trusted('O:BAD:(A;;GA;;;SY)(A;;GA;;;WD)') -and -not [YumVpn.WfpLock]::Trusted('O:S-1-5-21-1-2-3-1001D:(A;;GA;;;SY)') -and -not [YumVpn.WfpLock]::Trusted('O:BAD:(A;;GA;;;S-1-5-21-1-2-3-1001)') -and -not [YumVpn.WfpLock]::Trusted('O:BA') -and -not [YumVpn.WfpLock]::Trusted('junk')) 'A lock made by anyone else (other owner, other rights, no rights list) is not trusted.'
Assert-That ($src -match 'catch \(AbandonedMutexException\) \{ got = true; \}' -and $src -match 'if \(!created\)' -and $src -notmatch 'WaitOne\(\)') 'An abandoned lock counts as taken; a foreign one is never waited on; no wait without a time limit.'
Assert-That ([YumVpn.ServiceControl]::Auto -eq 2 -and [YumVpn.ServiceControl]::Demand -eq 3 -and [YumVpn.ServiceControl]::ResetSeconds -eq 86400 -and (@([YumVpn.ServiceControl]::RestartDelaysMs) -join ',') -eq '2000,5000,15000' -and $src -notmatch 'FAILURE_ACTIONS_FLAG') 'A crashed engine restarts after 2, 5 and 15 s (count reset after a day), only after a crash (no non-crash flag).'
Assert-That ([YumVpn.ServiceControl]::ProgramOf('"C:\Program Files\YUMRAM\YumTunnel.exe" Proton') -eq 'C:\Program Files\YUMRAM\YumTunnel.exe' -and [YumVpn.ServiceControl]::ProgramOf('C:\V\YumTunnel.exe Proton') -eq 'C:\V\YumTunnel.exe' -and [YumVpn.ServiceControl]::ProgramOf('') -eq '' -and [YumVpn.ServiceControl]::ProgramOf('"broken') -eq '') '--block permits the program the tunnel service runs.'
Assert-That ([YumVpn.ServiceControl]::IsStopped('YumTunnel$no-such-tunnel-' + [guid]::NewGuid().ToString('N'))) 'A tunnel service that does not exist counts as stopped (YumTunnelUnblock).'
# 5.28.9 (QA): a failed update's mark never makes a fresh Connect protected - YumTunnelUnblock removes it, and a start by you ignores it.
Assert-That ($src -match 'if \(protect == 1 && UserStart\) \{ protect = 2;' -and $src -match '(?s)internal static void UnblockedOne.*?tunnel \+ "\.protect"\);.*?tunnel \+ "\.session"\)') 'A failed update''s mark is ignored on your Connect and removed by Turn VPN off: a fresh Connect still gives up.'
$fv=[regex]::Match($src,'AssemblyFileVersion\("([^"]+)"\)').Groups[1].Value; $exeV=(Get-Item (Join-Path $repoRoot 'Core\YumTunnel.exe')).VersionInfo.FileVersion
Assert-That ($fv -eq [YumVpn.Tunnel]::EngineBuild -and $exeV -eq [YumVpn.Tunnel]::EngineBuild) ('File Properties show the engine build (source {0}, exe {1}, build {2}).' -f $fv,$exeV,[YumVpn.Tunnel]::EngineBuild)
Assert-That ([YumVpn.Tunnel]::StopKeepBlockCommand -eq 129 -and $src -match 'if \(MarkerBoot\(ProtectFile\) != 1\) \{ Log\("control 129 ignored' -and $src -match 'if \(!keepOnStop\) Status\(' -and $src -match 'if \(keepOnStop\)\s*\{[^}]*fw\.Keep\(\)') 'Control 129 stops for an update keeping the block - only while the update''s mark of this Windows start is there.'
Assert-That ([YumVpn.Tunnel]::OffFileOf('x').EndsWith('x.off') -and $src -match 'Array\.IndexOf\(args, "connect"\) >= 0' -and $src -match 'if \(!UserStart\)' -and $src -match 'internal static void UnblockedOne' -and $src -match 'Program\.UnblockedOne\(tunnel\)') 'After Turn VPN off a pending crash restart stays off; a start by you ("connect") goes on.'
Assert-That ($src -match 'File\.Replace\(tmp, f, null\); else File\.Move\(tmp, f\)' -and $src -match 'if \(i >= 9\) return 2; Thread\.Sleep\(500\)' -and $src -match 'if \(protectedSession && MarkerBoot\(MarkerFile\) == 1\) Log\("session marker of this Windows start kept"\)') 'The marker is written whole, read again when held, and never rewritten under a block.'
Assert-That ($src -match '(?s)holdOnFailure = protectedSession;.*?c = WgConfig\.Parse\(ConfText\(confBytes\)\)' -and $src -match 'Firewall\.CountOurs\(name\) != 0 && !stop\.WaitOne\(0\)') 'A protected session holds the block from its first step, and a Disconnect meanwhile wins.'
Assert-That ($src -match 'ServiceControl\.StartType\(ServiceName\) != ServiceControl\.Demand\) \{ Log\("service: not confirmed back to start on demand' -and ([regex]::Matches($src,'CultureInfo\.InvariantCulture')).Count -ge 2 -and $src -match 'if \(proc > from\) from = proc;' -and $src -match 'filters were added meanwhile' -and $src -match 'if \(args\.Length != 1 \|\| !KillSwitch\.ValidName\(args\[0\]\)\) return 2;') 'Engine review: marker kept until start on demand is confirmed, culture-free times, boot events after this process only, a recount after removing, service names checked.'
Assert-That ($src -match 'sc\.Status == ServiceControllerStatus\.Stopped' -and $src -match 'NativeErrorCode == 1060') 'Only SERVICE_STOPPED counts as stopped; starting, stopping, paused and running count as running.'
Assert-That ([YumVpn.Tunnel]::ReconnectCommand -eq 128 -and [YumVpn.Tunnel]::IsReconnect(128) -and -not [YumVpn.Tunnel]::IsReconnect(129) -and -not [YumVpn.Tunnel]::IsReconnect(127) -and -not [YumVpn.Tunnel]::IsReconnect(15) -and [YumVpn.TunnelService]::PreshutdownControl -eq 15) 'Reconnect in place is service control 128 and nothing else.'
# Markers: the Windows start (BootId) decides; the uptime pair only when BootId cannot be read.
$now=[datetime]::UtcNow; $T=[YumVpn.Tunnel]
$m=$T::MarkerText(249,$now,600000)
Assert-That ($m -match '^bootid=249 time=\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ boot=\d+ up=600000$') ('Marker format (got {0}).' -f $m)
Assert-That ($T::MarkerAge($m,249,$now.AddMinutes(5),900000) -eq 1 -and $T::MarkerAge($m,250,$now.AddMinutes(5),900000) -eq 2 -and $T::MarkerAge($m,249,$now.AddDays(3),5000) -eq 1) 'Same BootId = this Windows start (even with Fast Startup uptime); another BootId = an earlier start.'
Assert-That ($T::MarkerAge('bootid=249',249,$now,1000) -eq 1 -and $T::MarkerAge('bootid=7',249,$now,1000) -eq 2) 'A protect file holding only the BootId works.'
$old=$T::MarkerText(-1,$now,600000)
Assert-That ($T::MarkerAge($old,-1,$now.AddMinutes(1),660000) -eq 1 -and $T::MarkerAge($old,-1,$now.AddMinutes(1),1000) -eq 2 -and $T::MarkerAge($m,-1,$now.AddMinutes(1),660000) -eq 1) 'Without a BootId the Windows start time decides (uptime that went back = a new start).'
Assert-That ($T::MarkerAge('',249,$now,1) -eq 2 -and $T::MarkerAge('junk',249,$now,1) -eq 2 -and $T::MarkerAge('bootid=x',249,$now,1) -eq 2) 'An unreadable marker counts as an earlier start (the kill switch is removed, never kept by mistake).'
Assert-That ($T::CurrentBootId() -gt 0) 'This PC''s BootId can be read without administrator.'
Assert-That ($T::NewBootAfterResume(249,250,$false,-1) -and $T::NewBootAfterResume(249,249,$true,0) -and $T::NewBootAfterResume(249,249,$true,1) -and -not $T::NewBootAfterResume(249,249,$true,2) -and -not $T::NewBootAfterResume(249,249,$false,-1) -and -not $T::NewBootAfterResume(-1,-1,$false,-1)) 'After a resume: a new BootId or a cold / Fast Startup boot event = a new Windows start; hibernate (0x2), Modern Standby and sleep = the same.'
Assert-That ($src -match 'ReverseDirection = true' -and $src -match 'th\.Join\(5000\)' -and $src -match 'EventID=27' -and $src -match 'TimeCreated\[@SystemTime>=' -and $src -match 'i < 3') 'The boot event read is bounded (time filter, newest first, 3 records, 5 s) and off the control thread.'
Assert-That ($src -match 'CanHandlePowerEvent = true' -and $src -match '\| 0x100' -and $src -match 'control: preshutdown') 'The engine hears sleep / resume and preshutdown.'
# Tools: one tunnel name and nothing else.
$TL=[YumVpn.Tools]
Assert-That ($null -eq $TL::ArgsProblem(@('--unblock','Proton-US-1')) -and $null -eq $TL::ArgsProblem(@('--block','a')) -and $null -eq $TL::ArgsProblem(@('--boot-cleanup','a'))) 'The tools take one tunnel name.'
foreach($bad in @(@('--unblock'),@('--unblock','a','b'),@('--unblock','a b'),@('--unblock','..\x'),@('--boot-cleanup',''),@('--remove','a'),@())){ Assert-That ($null -ne $TL::ArgsProblem([string[]]$bad)) ('Refused: {0}' -f ($bad -join ' ')) }
Assert-That ($TL::Done -eq 0 -and $TL::Failed -eq 1 -and $TL::NothingToDo -eq 2 -and $TL::TaskName('a') -eq '\YUMRAM VPN boot cleanup a' -and $TL::UnblockServiceName -eq 'YumTunnelUnblock') 'Exit codes 0 done, 1 failed or busy, 2 nothing to do; the boot-cleanup task''s name.'
Assert-That ($src -match '(?s)finally\s*\{\s*//[^\r\n]*\s*foreach \(string task in [^\r\n]*\s*\{\s*try\s*\{\s*var psi = new System\.Diagnostics\.ProcessStartInfo\(Path\.Combine\(Environment\.SystemDirectory, "schtasks\.exe"\)') 'The boot-cleanup task is deleted in a finally block, by the system schtasks.exe.'
# 5.28.9.2 (probe65): the no-prompt start is a task named \YUMRAM, so a task under a \YUMRAM\ folder cannot be made.
Assert-That (-not $TL::TaskName('a').StartsWith('\YUMRAM\') -and $TL::OldTaskName('a') -eq '\YUMRAM\VPN boot cleanup a' -and ([regex]::Matches($src,'\\YUMRAM\\VPN boot')).Count -eq 1 -and $src -match 'foreach \(string task in new\[\] \{ TaskName\(name\), OldTaskName\(name\) \}\)') 'The boot-cleanup task is not under a \YUMRAM\ folder (the no-prompt start is the task \YUMRAM); the engine also deletes the 5.28.9.1 name.'
# Marker order: written before any filter; deleted only after the filters are gone.
$iArm=$src.IndexOf('Arm(); fw = new Firewall('); $iMk=$src.IndexOf('Tunnel.WriteMarkerFor(name);'); $iBlk=$src.IndexOf('var fw = new Firewall(name, luid, exe, null')
Assert-That ($iArm -gt 0 -and $iMk -gt 0 -and $iBlk -gt $iMk -and $src -match 'throw new Exception\("the session marker could not be written') 'The marker is written before the filters (connect and --block); no marker = no kill switch.'
Assert-That ($src -match 'if \(!removed\) \{ Log\(' -and $src -match 'removed = true;' -and $src -match '(?s)int n = Firewall\.RemoveAll\(name\);\s*DeleteMarker\(name\);' -and $src -match '(?s)DeleteOurs\(e, keys, s\.Key\); Ok\(FwpmTransactionCommit0\(e\), "commit"\); \}.*?removed\(s\.Value\);') 'The marker goes only after the filters are gone.'
Assert-That ($src -notmatch 'UnblockServiceName\)\.Start|"YumTunnelUnblock"\)\.Start') 'Nothing in the engine starts YumTunnelUnblock.'
# X25519 key pairs (free built-in VPN) against RFC 7748's test vectors.
Initialize-YumX25519
function ConvertFrom-TestHex([string]$Hex){ [byte[]]($Hex -split '(..)' | Where-Object { $_ } | ForEach-Object { [Convert]::ToByte($_,16) }) }
function ConvertTo-TestHex([byte[]]$Bytes){ -join ($Bytes | ForEach-Object { $_.ToString('x2') }) }
$aliceK=ConvertFrom-TestHex '77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a'; $bobK=ConvertFrom-TestHex '5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb'
Assert-That ((ConvertTo-TestHex ([YumVpnKeys.X25519]::PublicKey($aliceK))) -eq '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a') 'X25519: RFC 7748 public key (Alice).'
Assert-That ((ConvertTo-TestHex ([YumVpnKeys.X25519]::PublicKey($bobK))) -eq 'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f') 'X25519: RFC 7748 public key (Bob).'
Assert-That ((ConvertTo-TestHex ([YumVpnKeys.X25519]::ScalarMult($aliceK,[YumVpnKeys.X25519]::PublicKey($bobK)))) -eq '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742') 'X25519: RFC 7748 shared secret.'
Assert-That ((ConvertTo-TestHex ([YumVpnKeys.X25519]::ScalarMult((ConvertFrom-TestHex 'a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4'),(ConvertFrom-TestHex 'e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c')))) -eq 'c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552') 'X25519: RFC 7748 section 5.2 vector.'
$kp=New-YumWgKeyPair; $kp2=New-YumWgKeyPair
Assert-That ($kp.Private -ne $kp2.Private -and [Convert]::FromBase64String($kp.Public).Length -eq 32 -and (ConvertTo-TestHex ([YumVpnKeys.X25519]::PublicKey([Convert]::FromBase64String($kp.Private)))) -eq (ConvertTo-TestHex ([Convert]::FromBase64String($kp.Public)))) 'New key pairs are random and consistent.'

# Free built-in VPN: Cloudflare's registration answer becomes a valid config with a kill switch (no network here).
$fakeReg=[pscustomobject]@{id='t-1';token='tok';config=[pscustomobject]@{peers=@([pscustomobject]@{public_key=$k2;endpoint=[pscustomobject]@{host='engage.cloudflareclient.com:2408'}});interface=[pscustomobject]@{addresses=[pscustomobject]@{v4='172.16.0.2';v6='2606:4700:110:8a36::1'}}}}
$wv=ConvertFrom-YumWarpRegistration -Reg $fakeReg
$wtext=New-YumWarpConfigText -PrivateKey $kp.Private -Warp $wv
$wi=ConvertFrom-YumWireGuardConfig -Text $wtext; $wc=[YumVpn.WgConfig]::Parse($wtext)
Assert-That ($wi.Valid -and $wi.KillSwitch -and $wi.Provider -match 'Cloudflare WARP' -and $wc.FullTunnel4 -and $wc.FullTunnel6 -and $wc.Mtu -eq 1280 -and $wc.Dns.Count -eq 3) 'The free VPN config is valid, full tunnel, kill switch, MTU 1280, Cloudflare DNS.'
Assert-That (Test-YumWarpTunnel ([pscustomobject]@{Name=(Get-YumWireGuardTunnelName -FileName 'YUMRAM-Free-VPN.conf')})) 'The free VPN tunnel is recognised.'
if((Get-YumVpnEngine) -eq 'YUMRAM' -and -not @(Get-YumWireGuardTunnels | Where-Object { Test-YumWarpTunnel $_ }).Count){
    Assert-That (@(New-YumWireGuardRows | Where-Object { $_.Action -eq 'warpon' }).Count -eq 1) 'Security offers the one-click free VPN.'
}
$spw=Get-Content (Join-Path $repoRoot 'UI\SecurityPage.ps1') -Raw
Assert-That ($spw -match "'warpon' \{" -and $spw -match 'YumWarpTermsUrl' -and $spw -match 'Remove-YumWarpRegistration') 'Free VPN: terms shown before turning on; the Cloudflare device is removed with the tunnel.'
$threw=$false; try{ [void](ConvertFrom-YumWarpRegistration -Reg ([pscustomobject]@{id='x';token='y';config=[pscustomobject]@{peers=@();interface=$null}})) }catch{ $threw=$true }
Assert-That $threw 'A broken Cloudflare answer is refused.'

# 5.28.4 (GitHub #14): the administrator work is the fixed helper Core\Admin\VpnAdmin.ps1 (Tests\VpnAdminSafetyTest.ps1
# covers it in depth). It is valid PowerShell and does what the page promises.
$add=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\VpnAdmin.ps1'))
$e=$null; [void][Management.Automation.Language.Parser]::ParseInput($add,[ref]$null,[ref]$e)
Assert-That (@($e).Count -eq 0) ('The VPN administrator helper parses: {0}' -f (@($e) -join '; '))
Assert-That ($add -match 'Get-AuthenticodeSignature' -and $add -match 'WireGuard LLC') 'The driver is used only with WireGuard LLC''s valid signature.'
# 5.27.8 (audit): the exact name and organisation, not "subject contains WireGuard LLC".
Assert-That ($add -match "SimpleName,\`$false\) -ceq 'WireGuard LLC'" -and $add -match 'O=WireGuard LLC' -and $add -notmatch "Subject -match 'WireGuard LLC'") 'The driver signer must be matched exactly (CN and O).'
Assert-That ($add -match 'Protect-VpnFolder -Path \$script:VpnRoot\r?\n' -and $add -notmatch 'Protect-VpnFolder -Path \$script:VpnRoot -UsersRead') 'The engine folder (keys, YumTunnel.exe) is for SYSTEM and administrators only.'
Assert-That ($add -match 'Install-VpnEngine -Source' -and $add -notmatch 'Add-Type -TypeDefinition' -and $add -notmatch 'OutputAssembly') 'YumTunnel.exe comes from the release (hash-checked), never compiled as administrator.'
Assert-That ($add -match 'function Remove-VpnTunnel' -and $add -match "'YumTunnel\`$'\+\`$Name" -and $add -match 'uninstalltunnelservice') 'Remove handles both engines.'
Assert-That ((Get-YumTunnelServiceName ([pscustomobject]@{Name='x';Engine='YUMRAM'})) -eq 'YumTunnel$x' -and (Get-YumTunnelServiceName ([pscustomobject]@{Name='x'})) -eq 'WireGuardTunnel$x') 'Service names per engine (older tunnels stay on the WireGuard app).'
Assert-That ((Get-YumVpnEngine) -eq 'YUMRAM') 'New tunnels always use YUMRAM''s own engine (5.28.8: never the WireGuard app).'
Assert-That ($sp -notmatch "'wginstall'|'wgget'|account\.protonvpn\.com|wireguard\.com/install") 'No WireGuard-app install and no Proton sign-in left on the Security page.'
# Games: YUMRAM never switches the VPN by itself while a game runs (a new IP drops online games).
$oldGs=$script:Yum['GameSession']; try{
    $script:Yum['GameSession']=@{Name='Phasmophobia'}
    Assert-That (Test-YumVpnGameRunning) 'A running game is seen.'
    Assert-That ($null -eq (Invoke-YumWireGuardAutoConnect)) 'No automatic VPN connect during a game.'
} finally { $script:Yum['GameSession']=$oldGs }
$sp=Get-Content (Join-Path $repoRoot 'UI\SecurityPage.ps1') -Raw
Assert-That ($sp -match 'Test-YumVpnGameRunning') 'Connect / Disconnect asks first while a game runs.'

# One-step config: "Get a free config" watches Downloads and offers the new .conf (already-added ones are skipped).
# 5.27.9: the "Get a free config (Proton VPN)" button is gone (the free VPN is the one to use); adding your own file stays.
Assert-That ($sp -notmatch "'wgadd'{'wgget'}") 'No Proton config button.'
$ast=[Management.Automation.Language.Parser]::ParseInput($sp,[ref]$null,[ref]$null)
$fn=$ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Find-YumNewVpnConfigs' },$true)
Invoke-Expression $fn.Extent.Text
$fake=Join-Path $env:TEMP ('yumvpn-'+[guid]::NewGuid().ToString('N').Substring(0,8)); $realProfile=$env:USERPROFILE
try{
    [void][IO.Directory]::CreateDirectory((Join-Path $fake 'Downloads')); $env:USERPROFILE=$fake
    $since=(Get-Date).AddMinutes(-1)
    $old=Join-Path $fake 'Downloads\old.conf'; [IO.File]::WriteAllText($old,'x'); [IO.File]::SetLastWriteTime($old,(Get-Date).AddDays(-3))
    [IO.File]::WriteAllText((Join-Path $fake 'Downloads\Proton-US-FREE-1.conf'),'x'); [IO.File]::WriteAllText((Join-Path $fake 'Downloads\notes.txt'),'x')
    $found=@(Find-YumNewVpnConfigs -Since $since)
    Assert-That ($found.Count -eq 1 -and $found[0].Name -eq 'Proton-US-FREE-1.conf') 'Only a new .conf in Downloads is offered.'
} finally { $env:USERPROFILE=$realProfile; Remove-Item -LiteralPath $fake -Recurse -Force -ErrorAction SilentlyContinue }
# 5.28.8 (QA): the status names the UDP port WireGuard listens on; the leftover-adapter look happens before the driver's
# messages are on, so a clean start no longer logs "driver ERROR: Failed to find matching adapter name".
if($src -notmatch 'listenPort = itf\.ListenPort;' -or $src -notmatch '\\"ListenPort\\":\{13\}' -or $src -notmatch 'keyId, EngineBuild, listenPort\);'){ throw 'The engine status does not report the listen port.' }
$iOpen=$src.IndexOf('adapter = dll.Open("YUMRAM " + name);'); $iLog=$src.IndexOf('dll.SetLogger(loggerKeep)')
if($iOpen -lt 0 -or $iLog -lt 0 -or $iOpen -gt $iLog){ throw 'The leftover-adapter check runs after the driver log is on (a normal clean start would log a driver ERROR).' }
# 5.28.9 (CEO, GitHub #61): a protected session with the kill switch on never opens the internet when the engine itself
# fails - it ends like a crash (filters kept, Windows restarts it).
$iHold=$src.IndexOf('if (holdOnFailure && Firewall.CountOurs(name) != 0 && !stop.WaitOne(0))'); $iClean=$src.IndexOf('failure = e.Message; Status("Failed", e.Message); Cleanup();')
Assert-That ($iHold -gt 0 -and $iClean -gt $iHold -and $src.Substring($iHold,$iClean-$iHold).Contains('Environment.Exit(3)') -and $src.Contains('if (waiting) { waiting = false; answered = true; if (killSwitch) holdOnFailure = true;') -and $src.Contains('holdOnFailure = keepTrying;')) 'A protected engine that fails keeps the block and ends like a crash.'

Write-Host ('VpnEngineTest passed ({0}).' -f $layout)
