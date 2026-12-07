#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.6: YUMRAM's own VPN engine (user: "create our own antivirus and vpn and remove whatever we are temporarily
# using"; "better than Microsoft's"). Core\VpnTunnel.cs is built into %ProgramData%\YUMRAM\Vpn\YumTunnel.exe, a small
# Windows service per tunnel ("YumTunnel$<name>") that runs WireGuard's signed kernel driver (wireguard.dll, WireGuardNT)
# directly - no WireGuard app. It adds a kill switch and DNS leak blocking in the Windows Filtering Platform and keeps
# your local network (printers, TV) reachable unless you turn that off.
#
# Network calls (new in 5.27.6): download.wireguard.com/wireguard-nt/ - the driver zip, once, when the first tunnel is
# added (about 1 MB, HTTPS, the DLL's Authenticode signature must be WireGuard LLC's). The tunnel itself talks only to
# the VPN server in your config.
#
# Rights: adding or removing a tunnel asks for administrator once (folder, driver, service). The folder is readable only
# by SYSTEM and administrators (the config holds your private key); YumTunnel.exe can only be replaced by them. This
# Windows account gets the right to start and stop its tunnel service, so Connect / Disconnect need no prompt. The
# status folder (%ProgramData%\YUMRAM\VpnStatus) is readable by users: state, handshake time and byte counts only.
#
# The free built-in VPN (user: "should be programmed in so the user doesn't have to do something they don't know"):
# one click, no account, no file. It runs on Cloudflare WARP - free, no data limit - through the same WireGuard engine.
# YUMRAM makes the key pair on this PC (the private key never leaves it), registers the public key with Cloudflare
# once, after the user accepted Cloudflare's terms in YUMRAM, and builds the config itself.
# Network calls: api.cloudflareclient.com - POST /reg once (public key, terms-accepted time, locale; no name, no email,
# no hardware ID), PATCH to switch the device on, DELETE when the user removes the free VPN. The tunnel then talks to
# Cloudflare's WARP endpoint (engage.cloudflareclient.com:2408). WARP hides traffic from the Wi-Fi and the internet
# provider; websites still see roughly your country (for another country: a Proton VPN config).

$script:YumWgNtIndex='https://download.wireguard.com/wireguard-nt/'
$script:YumWgNtFallback='wireguard-nt-1.1.zip'
$script:YumWarpApi='https://api.cloudflareclient.com/v0a1922'
$script:YumWarpTermsUrl='https://www.cloudflare.com/application/terms/'
$script:YumWarpPrivacyUrl='https://www.cloudflare.com/application/privacypolicy/'
$script:YumWarpTunnelFile='YUMRAM-Free-VPN'

# X25519 (RFC 7748) for WireGuard key pairs - .NET Framework has none. Constant structure (Montgomery ladder with a
# conditional swap), System.Numerics only; checked against RFC 7748's test vectors by Tests\VpnEngineTest.ps1.
$script:YumX25519Source=@'
using System; using System.Numerics; using System.Security.Cryptography;
namespace YumVpnKeys {
  public static class X25519 {
    static readonly BigInteger P = BigInteger.Pow(2, 255) - 19;
    static BigInteger M(BigInteger v) { v %= P; return v.Sign < 0 ? v + P : v; }
    static BigInteger Le(byte[] b) { byte[] t = new byte[33]; Array.Copy(b, t, 32); return new BigInteger(t); }
    static byte[] ToLe(BigInteger v) { byte[] r = new byte[32]; byte[] b = v.ToByteArray(); Array.Copy(b, r, Math.Min(32, b.Length)); return r; }
    public static byte[] ScalarMult(byte[] scalar, byte[] point) {
      if (scalar.Length != 32 || point.Length != 32) throw new ArgumentException("32-byte inputs");
      byte[] k = (byte[])scalar.Clone(); k[0] &= 248; k[31] &= 127; k[31] |= 64;
      byte[] u = (byte[])point.Clone(); u[31] &= 127;
      BigInteger x1 = M(Le(u)), x2 = 1, z2 = 0, x3 = x1, z3 = 1; int swap = 0;
      for (int t = 254; t >= 0; t--) {
        int kt = (k[t >> 3] >> (t & 7)) & 1; swap ^= kt;
        if (swap == 1) { BigInteger a = x2; x2 = x3; x3 = a; a = z2; z2 = z3; z3 = a; }
        swap = kt;
        BigInteger A = M(x2 + z2), AA = M(A * A), B = M(x2 - z2), BB = M(B * B), E = M(AA - BB);
        BigInteger C = M(x3 + z3), D = M(x3 - z3), DA = M(D * A), CB = M(C * B);
        x3 = M((DA + CB) * (DA + CB)); z3 = M(x1 * M((DA - CB) * (DA - CB)));
        x2 = M(AA * BB); z2 = M(E * M(AA + 121665 * E));
      }
      if (swap == 1) { BigInteger a = x2; x2 = x3; x3 = a; a = z2; z2 = z3; z3 = a; }
      return ToLe(M(x2 * BigInteger.ModPow(z2, P - 2, P)));
    }
    public static byte[] PublicKey(byte[] privateKey) { byte[] nine = new byte[32]; nine[0] = 9; return ScalarMult(privateKey, nine); }
    public static byte[] NewPrivateKey() {
      byte[] k = new byte[32]; using (var r = new RNGCryptoServiceProvider()) r.GetBytes(k);
      k[0] &= 248; k[31] &= 127; k[31] |= 64; return k;
    }
  }
}
'@

function Initialize-YumX25519 { if(-not ('YumVpnKeys.X25519' -as [type])){ Add-Type -TypeDefinition $script:YumX25519Source -ReferencedAssemblies System.Numerics } }

function New-YumWgKeyPair {
    # A WireGuard key pair made on this PC: @{Private;Public} in base64.
    Initialize-YumX25519
    $k=[YumVpnKeys.X25519]::NewPrivateKey()
    try{ return [pscustomobject]@{Private=[Convert]::ToBase64String($k);Public=[Convert]::ToBase64String([YumVpnKeys.X25519]::PublicKey($k))} }
    finally{ [Array]::Clear($k,0,$k.Length) }
}

function Get-YumWarpAccountPath { Join-Path $script:Yum.ConfigDirectory 'warp-device.dat' }

function Invoke-YumWarpApi {
    param([string]$Method,[string]$Path,$Body,[string]$Token)
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $h=@{'CF-Client-Version'='a-6.3-1922'}; if($Token){ $h['Authorization']='Bearer '+$Token }
    $ver=''; try{ $ver=[string]$script:Yum.Config['Version'] }catch{}
    $p=@{Method=$Method;Uri=($script:YumWarpApi+$Path);Headers=$h;UserAgent=('YUMRAM/'+$ver).TrimEnd('/');TimeoutSec=30;ContentType='application/json; charset=utf-8';UseBasicParsing=$true}
    if($null -ne $Body){ $p.Body=[Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Compress -Depth 5)) }
    return (Invoke-RestMethod @p)
}

function ConvertFrom-YumWarpRegistration {
    # Cloudflare's answer -> what the config needs. Pure (tests use it).
    param($Reg)
    $cfg=$Reg.config; $peer=@($cfg.peers)[0]
    $ep=[string]$peer.endpoint.host; if(-not $ep){ $ep='engage.cloudflareclient.com:2408' }
    if($ep -notmatch ':\d+$'){ $ep+=':2408' }
    $v4=[string]$cfg.interface.addresses.v4; $v6=[string]$cfg.interface.addresses.v6
    if(-not $v4 -or [string]$peer.public_key -notmatch '^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw480]=$'){ throw 'Cloudflare''s answer was not understood.' }
    return [pscustomobject]@{Id=[string]$Reg.id;Token=[string]$Reg.token;PeerKey=[string]$peer.public_key;Endpoint=$ep;V4=$v4;V6=$v6}
}

function New-YumWarpConfigText {
    param([string]$PrivateKey,$Warp)
    $addr=@($Warp.V4+'/32'); if($Warp.V6){ $addr+=($Warp.V6+'/128') }
    # 5.27.9: Cloudflare's malware-blocking resolvers (1.1.1.1 for Families, security only - no content filter): with the free
    # VPN on, sites Cloudflare knows serve malware do not even load. Same speed and privacy as 1.1.1.1.
    $dns=@('1.1.1.2','1.0.0.2'); if($Warp.V6){ $dns+='2606:4700:4700::1112' }
    return (@(
        '# YUMRAM free VPN (Cloudflare WARP) - made by YUMRAM on this PC'
        '[Interface]'
        ('PrivateKey = '+$PrivateKey)
        ('Address = '+($addr -join ', '))
        ('DNS = '+($dns -join ', '))
        'MTU = 1280'
        ''
        '[Peer]'
        ('PublicKey = '+$Warp.PeerKey)
        ('AllowedIPs = 0.0.0.0/0'+$(if($Warp.V6){', ::/0'}else{''}))
        ('Endpoint = '+$Warp.Endpoint)
        'PersistentKeepalive = 25'
    ) -join "`r`n")
}

function New-YumWarpConfigFile {
    # Registers this PC with Cloudflare WARP (the user accepted Cloudflare's terms in YUMRAM) and writes the config to
    # a private temp file for the administrator script, which moves it to the protected folder. Returns the path.
    Remove-YumWarpRegistration   # an earlier device from a setup that was not finished: not left behind at Cloudflare
    $keys=New-YumWgKeyPair
    $tos=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); $reg=$null
    foreach($type in 'Windows','Android'){   # honest first; the Android form is what WARP's open clients use
        try{ $reg=Invoke-YumWarpApi -Method Post -Path '/reg' -Body ([ordered]@{key=$keys.Public;install_id='';fcm_token='';tos=$tos;model='PC';type=$type;locale='en_US'}); $script:YumWarpRegisteredAs=$type; break }
        catch{ if($type -eq 'Android'){ throw } }
    }
    $w=ConvertFrom-YumWarpRegistration -Reg $reg
    try{ [void](Invoke-YumWarpApi -Method Patch -Path ('/reg/'+$w.Id) -Body @{warp_enabled=$true} -Token $w.Token) }catch{}
    # The device id and token (to remove the device later) are kept for this Windows account only (DPAPI).
    try{ $sec=ConvertTo-SecureString -String ((@{Id=$w.Id;Token=$w.Token}) | ConvertTo-Json -Compress) -AsPlainText -Force; [IO.File]::WriteAllText((Get-YumWarpAccountPath),(ConvertFrom-SecureString -SecureString $sec)) }catch{}
    $dir=Join-Path $env:TEMP 'YUMRAM-wireguard'; [void][IO.Directory]::CreateDirectory($dir)
    $f=Join-Path $dir ($script:YumWarpTunnelFile+'.conf')
    [IO.File]::WriteAllText($f,(New-YumWarpConfigText -PrivateKey $keys.Private -Warp $w),(New-Object Text.UTF8Encoding $false))
    return $f
}

function Get-YumWarpAccount {
    # The stored free-VPN device id and token (DPAPI, this Windows account only), or $null.
    $p=Get-YumWarpAccountPath; if(-not [IO.File]::Exists($p)){ return $null }
    try{
        $sec=ConvertTo-SecureString -String ([IO.File]::ReadAllText($p).Trim())
        $bstr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        try{ $a=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) | ConvertFrom-Json } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
        if($a.Id -and $a.Token){ return $a }
    }catch{}
    return $null
}

function Remove-YumWarpRegistration {
    # Tells Cloudflare to forget this PC's WARP device (best effort) and deletes the stored id.
    $p=Get-YumWarpAccountPath; if(-not [IO.File]::Exists($p)){ return }
    try{ $a=Get-YumWarpAccount; if($a){ [void](Invoke-YumWarpApi -Method Delete -Path ('/reg/'+[string]$a.Id) -Token ([string]$a.Token)) } }catch{}
    Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
}

function Test-YumWarpRegistration {
    # 5.27.8 (user: "every day or pc launch ... attempts to get best configs automatic"): is the free VPN's device still
    # registered at Cloudflare? 'Ok', 'Gone' (Cloudflare no longer knows it: the VPN would never connect), 'None' (the
    # free VPN is not set up) or 'Unknown' (no answer - offline, never treated as broken). One read-only request to
    # api.cloudflareclient.com with the device's own token; nothing else is sent.
    if(-not [IO.File]::Exists((Get-YumWarpAccountPath))){ return 'None' }
    $a=Get-YumWarpAccount; if($null -eq $a){ return 'Unknown' }
    try{
        $r=Invoke-YumWarpApi -Method Get -Path ('/reg/'+[string]$a.Id) -Token ([string]$a.Token)
        if($r -and [string]$r.id){ return 'Ok' }
        return 'Unknown'
    }catch{
        $code=0; try{ $code=[int]$_.Exception.Response.StatusCode }catch{}
        if($code -in 401,403,404){ return 'Gone' }
        return 'Unknown'
    }
}

function Test-YumWarpTunnel { param($Tunnel) return ([string]$Tunnel.Name -eq (Get-YumWireGuardTunnelName -FileName ($script:YumWarpTunnelFile+'.conf'))) }

function Get-YumVpnEngineFolder { Join-Path $env:ProgramData 'YUMRAM\Vpn' }
function Get-YumVpnStatusFolder { Join-Path $env:ProgramData 'YUMRAM\VpnStatus' }

function Get-YumVpnEngine {
    # Which engine new tunnels use: YUMRAM's own unless the user picked the WireGuard app (and it is installed).
    if([string]$script:Yum.Config['VpnEngine'] -eq 'WireGuard' -and (Find-YumWireGuard)){ return 'WireGuard' }
    return 'YUMRAM'
}

function Test-YumVpnGameRunning {
    # A game is running (YUMRAM's game detection). Connecting or switching a VPN then changes the PC's IP and route,
    # which drops online games (Phasmophobia and other Photon/Steam lobbies kick you; matches desync). YUMRAM never
    # does that by itself during a game and asks first when you press Connect.
    try{ return ($null -ne $script:Yum['GameSession'] -or [bool]$script:Yum['GameWasRunning']) }catch{ return $false }
}

function Get-YumTunnelServiceName {
    param($Tunnel)
    $engine='WireGuard'; try{ if($Tunnel.PSObject.Properties['Engine'] -and [string]$Tunnel.Engine){ $engine=[string]$Tunnel.Engine } }catch{}
    if($engine -eq 'YUMRAM'){ return ('YumTunnel$'+[string]$Tunnel.Name) }
    return ('WireGuardTunnel$'+[string]$Tunnel.Name)
}

function Get-YumOwnTunnelStatus {
    # What YumTunnel.exe last wrote: State (Connecting / Connected / Failed / Stopped), Error, LastHandshake, bytes.
    param([string]$Name)
    try{ $f=Join-Path (Get-YumVpnStatusFolder) ($Name+'.json'); if([IO.File]::Exists($f)){ return (Get-Content -LiteralPath $f -Raw | ConvertFrom-Json) } }catch{}
    return $null
}

function Get-YumOwnTunnelSourceHash {
    $src=Join-Path $script:Yum.Root 'Core\VpnTunnel.cs'
    if(-not [IO.File]::Exists($src)){ return '' }
    return (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
}

function New-YumVpnAddScript {
    # The administrator script: protected folders, the signed driver, YumTunnel.exe, the config, the service, connect.
    return @'
param([string]$Source,[string]$Name,[string]$UserSid,[string]$AppRoot,[string]$Index,[string]$Fallback,[string]$AllowLan,[string]$ResultFile)
$err=@(); $root=Join-Path $env:ProgramData 'YUMRAM\Vpn'; $statusDir=Join-Path $env:ProgramData 'YUMRAM\VpnStatus'; $svc='YumTunnel$'+$Name; $state=''
try{
  [void][IO.Directory]::CreateDirectory($root); [void][IO.Directory]::CreateDirectory($statusDir)
  & icacls.exe $root /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
  & icacls.exe $statusDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
  # The driver: WireGuard LLC's signed wireguard.dll for this PC's processor.
  $dll=Join-Path $root 'wireguard.dll'
  # 5.27.8 (audit): the exact publisher - the certificate's name (CN) and organisation (O) are both exactly
  # "WireGuard LLC", not just any certificate whose subject contains the words.
  $good={ param($p) $s=Get-AuthenticodeSignature -LiteralPath $p; if($s.Status -ne 'Valid' -or -not $s.SignerCertificate){ return $false }; $sub=[string]$s.SignerCertificate.Subject; ($s.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false) -ceq 'WireGuard LLC' -and $sub -cmatch '(^|, )O=WireGuard LLC(,|$)') }
  if(-not ([IO.File]::Exists($dll) -and (& $good $dll))){
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    $zipName=$Fallback; try{ $list=(Invoke-WebRequest -UseBasicParsing -Uri $Index -TimeoutSec 30).Content; $m=@([regex]::Matches($list,'wireguard-nt-(\d+(?:\.\d+)*)\.zip') | ForEach-Object { $_.Value } | Sort-Object { [version](($_ -replace '^wireguard-nt-|\.zip$','') + $(if(($_ -replace '^wireguard-nt-|\.zip$','') -notmatch '\.'){'.0'}else{''})) } -Unique); if($m.Count){ $zipName=$m[-1] } }catch{}
    $tmp=Join-Path $env:TEMP ('yum-wgnt-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($tmp)
    try{
      $zip=Join-Path $tmp 'wgnt.zip'; Invoke-WebRequest -UseBasicParsing -Uri ($Index+$zipName) -OutFile $zip -TimeoutSec 120
      Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($zip,(Join-Path $tmp 'x'))
      $arch=switch($env:PROCESSOR_ARCHITECTURE){ 'ARM64'{'arm64'} 'x86'{'x86'} default{'amd64'} }
      $cand=@(Get-ChildItem -LiteralPath (Join-Path $tmp 'x') -Recurse -Filter wireguard.dll | Where-Object { $_.FullName -match ('\\'+$arch+'\\wireguard\.dll$') })
      if(-not $cand.Count){ throw ('The WireGuard driver download has no {0} version.' -f $arch) }
      # Copied into the protected folder first and checked THERE: nothing running as the user can swap it after the check.
      $incoming=Join-Path $root 'wireguard.incoming.dll'; Copy-Item -LiteralPath $cand[0].FullName -Destination $incoming -Force
      if(-not (& $good $incoming)){ Remove-Item -LiteralPath $incoming -Force -ErrorAction SilentlyContinue; throw 'The downloaded WireGuard driver is not signed by WireGuard LLC - not used.' }
      Move-Item -LiteralPath $incoming -Destination $dll -Force
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
  }
  # The engine: built from YUMRAM's source, kept where only administrators can change it.
  $src=Join-Path $AppRoot 'Core\VpnTunnel.cs'; $exe=Join-Path $root 'YumTunnel.exe'; $stamp=Join-Path $root 'YumTunnel.sha256'
  $hash=(Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
  if(-not [IO.File]::Exists($exe) -or -not [IO.File]::Exists($stamp) -or ([IO.File]::ReadAllText($stamp).Trim() -ne $hash)){
    $new=Join-Path $root ('YumTunnel-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.exe')
    Add-Type -TypeDefinition ([IO.File]::ReadAllText($src)) -ReferencedAssemblies System.ServiceProcess -OutputAssembly $new -OutputType ConsoleApplication
    $running=@(Get-Service -Name 'YumTunnel$*' -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' })
    foreach($r in $running){ Stop-Service -Name $r.Name -Force -ErrorAction SilentlyContinue }
    Move-Item -LiteralPath $new -Destination $exe -Force; [IO.File]::WriteAllText($stamp,$hash)
    foreach($r in $running){ Start-Service -Name $r.Name -ErrorAction SilentlyContinue }
  }
  # The config and its options.
  Copy-Item -LiteralPath $Source -Destination (Join-Path $root ($Name+'.conf')) -Force
  [IO.File]::WriteAllLines((Join-Path $root ($Name+'.options')),[string[]]@(('AllowLan='+$AllowLan),'KillSwitch=true'))
  # The service, startable by this account.
  if(-not (Get-Service -Name $svc -ErrorAction SilentlyContinue)){
    & sc.exe create $svc binPath= ('"{0}" {1}' -f $exe,$Name) start= demand DisplayName= ('YUMRAM VPN tunnel ({0})' -f $Name) | Out-Null
    & sc.exe description $svc 'YUMRAM''s own WireGuard VPN tunnel with kill switch. Started and stopped from YUMRAM.' | Out-Null
  }
  $sd=((& sc.exe sdshow $svc) | Where-Object { $_ -match '^D:' } | Select-Object -First 1)
  if($sd -and $UserSid -match '^S-1-5-21-[\d-]+$'){ $ace='(A;;CCLCRPWPLORC;;;'+$UserSid+')'; if(-not $sd.Contains($ace)){ $i=$sd.IndexOf('S:'); $nsd=if($i -lt 0){$sd+$ace}else{$sd.Substring(0,$i)+$ace+$sd.Substring($i)}; & sc.exe sdset $svc $nsd | Out-Null } }
  # Connect and wait for the engine's verdict.
  Restart-Service -Name $svc -Force -ErrorAction SilentlyContinue; if((Get-Service -Name $svc).Status -ne 'Running'){ Start-Service -Name $svc }
  $sf=Join-Path $statusDir ($Name+'.json')
  # Connected = the server answered (the engine reports it after the handshake). A server that stays silent is
  # disconnected again: with the kill switch on it would otherwise leave the PC without internet.
  $t0=(Get-Date).ToUniversalTime().AddSeconds(-2)
  for($i=0;$i -lt 60;$i++){ Start-Sleep -Milliseconds 500; try{ $j=Get-Content -LiteralPath $sf -Raw | ConvertFrom-Json; if([datetime]::Parse([string]$j.Started).ToUniversalTime() -lt $t0){ continue }; $state=[string]$j.State; if($state -eq 'Connected'){ break }; if($state -eq 'Failed'){ throw ('The tunnel did not start: '+[string]$j.Error) } }catch{ if($_.Exception.Message -like 'The tunnel did not start*'){ throw } } }
  if($state -ne 'Connected'){ Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue; $state='NoAnswer' }   # added, but off
}catch{ $err+=$_.Exception.Message }
finally{ try{ Remove-Item -LiteralPath $Source -Force -ErrorAction SilentlyContinue }catch{} }
[IO.File]::WriteAllText($ResultFile,(([pscustomobject]@{Ok=($err.Count -eq 0);Errors=@($err);State=$state}) | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))
'@
}

function New-YumVpnRemoveLines {
    # Extra lines for the remove script: YUMRAM's own tunnel service, config and status.
    return @(
        '$svc2=''YumTunnel$''+$Name'
        'try{ if(Get-Service -Name $svc2 -ErrorAction SilentlyContinue){ Stop-Service -Name $svc2 -Force -ErrorAction SilentlyContinue; & sc.exe delete $svc2 | Out-Null } }catch{ $err+=$_.Exception.Message }'
        'foreach($f in @((Join-Path $env:ProgramData (''YUMRAM\Vpn\''+$Name+''.conf'')),(Join-Path $env:ProgramData (''YUMRAM\Vpn\''+$Name+''.options'')),(Join-Path $env:ProgramData (''YUMRAM\VpnStatus\''+$Name+''.json'')))){ try{ if([IO.File]::Exists($f)){ Remove-Item -LiteralPath $f -Force } }catch{} }'
    )
}
