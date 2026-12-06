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
Assert-That ([YumVpn.Tunnel]::AdapterGuid('a') -eq [YumVpn.Tunnel]::AdapterGuid('a') -and [YumVpn.Tunnel]::AdapterGuid('a') -ne [YumVpn.Tunnel]::AdapterGuid('b')) 'Each tunnel keeps one adapter GUID (one Windows network profile, not a new one per connect).'

# The administrator scripts are valid PowerShell and do what the page promises.
foreach($pair in @(@('add',(New-YumVpnAddScript)),@('remove',(New-YumWireGuardRemoveScript)))){
    $e=$null; [void][Management.Automation.Language.Parser]::ParseInput([string]$pair[1],[ref]$null,[ref]$e)
    Assert-That (@($e).Count -eq 0) ("The {0} script parses: {1}" -f $pair[0],(@($e) -join '; '))
}
$add=New-YumVpnAddScript
Assert-That ($add -match 'Get-AuthenticodeSignature' -and $add -match 'WireGuard LLC') 'The driver is used only with WireGuard LLC''s valid signature.'
Assert-That ($add -match "icacls\.exe \`$root /inheritance:r" -and $add -notmatch '\$root[^\r\n]*S-1-5-32-545') 'The engine folder (keys, YumTunnel.exe) is for SYSTEM and administrators only.'
Assert-That ($add -match 'YumTunnel\.sha256') 'YumTunnel.exe is rebuilt when YUMRAM''s engine source changes.'
Assert-That ((New-YumWireGuardRemoveScript) -match 'YumTunnel\$' -and (New-YumWireGuardRemoveScript) -match 'uninstalltunnelservice') 'Remove handles both engines.'
Assert-That ((Get-YumTunnelServiceName ([pscustomobject]@{Name='x';Engine='YUMRAM'})) -eq 'YumTunnel$x' -and (Get-YumTunnelServiceName ([pscustomobject]@{Name='x'})) -eq 'WireGuardTunnel$x') 'Service names per engine (older tunnels stay on the WireGuard app).'
Assert-That ((Get-YumVpnEngine) -in 'YUMRAM','WireGuard') 'An engine is chosen.'
# Games: YUMRAM never switches the VPN by itself while a game runs (a new IP drops online games).
$oldGs=$script:Yum['GameSession']; try{
    $script:Yum['GameSession']=@{Name='Phasmophobia'}
    Assert-That (Test-YumVpnGameRunning) 'A running game is seen.'
    Assert-That ($null -eq (Invoke-YumWireGuardAutoConnect)) 'No automatic VPN connect during a game.'
} finally { $script:Yum['GameSession']=$oldGs }
$sp=Get-Content (Join-Path $repoRoot 'UI\SecurityPage.ps1') -Raw
Assert-That ($sp -match 'Test-YumVpnGameRunning') 'Connect / Disconnect asks first while a game runs.'

# One-step config: "Get a free config" watches Downloads and offers the new .conf (already-added ones are skipped).
Assert-That ($sp -match "'wgadd'\{'wgget'\}" -and $sp -match "'wgget' \{" -and (Get-Content (Join-Path $repoRoot 'UI\MainWindow.ps1') -Raw) -match 'Invoke-YumVpnConfigWatch') 'Get a free config starts the Downloads watch from the window timer.'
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
Write-Host ('VpnEngineTest passed ({0}).' -f $layout)
