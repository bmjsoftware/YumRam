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
    foreach($want in 'if=80','peer=136','aip=24','peer.Endpoint=76','peer.Tx=104','peer.AllowedIPsCount=128','if.PeersCount=72','aip.Cidr=18','aip.Flags=20','uni=80','fwd=104','ipif=168','filter=200','cond=40','session=72','sublayer=72','provider=64'){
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
Assert-That (([regex]::Matches($sp,'Wait-YumWireGuardTraffic -Seconds 30 ')).Count -eq 2 -and $sp -notmatch 'Wait-YumWireGuardTraffic -Seconds 20 ') 'The page waits past the engine''s own limit (30 s), on Connect and on open Wi-Fi.'
Assert-That ($src -notmatch 'udpOnly' -and $src -match 'serverPermit\.Add\(Add\("Permit the VPN server''s address and port \(out\)", v4 \? L_CONNECT4 : L_CONNECT6, 15, PERMIT, udp, addr, port\)\)' -and $src -match '!fw\.ServerOnlyOn && lastTx == 0' -and $src -match 'throw new Exception\(NoAnswerText\)' -and $src -match 'dll\.SetLogger\(loggerKeep\)') 'Kill switch: the server''s address and port only, UDP only, and only when nothing could leave; the engine ends a silent tunnel; the driver''s messages go to the log.'Assert-That ([YumVpn.Tunnel]::AdapterGuid('a') -eq [YumVpn.Tunnel]::AdapterGuid('a') -and [YumVpn.Tunnel]::AdapterGuid('a') -ne [YumVpn.Tunnel]::AdapterGuid('b')) 'Each tunnel keeps one adapter GUID (one Windows network profile, not a new one per connect).'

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
Write-Host ('VpnEngineTest passed ({0}).' -f $layout)
