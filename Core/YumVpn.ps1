#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.6: YUMRAM's own VPN engine (user: "create our own antivirus and vpn and remove whatever we are temporarily
# using"; "better than Microsoft's"). Core\VpnTunnel.cs is built into Core\YumTunnel.exe when YUMRAM is released
# (Tools\Build-VpnEngine.ps1; 5.28.4, GitHub #14) and installed as %ProgramData%\YUMRAM\Vpn\YumTunnel.exe, a small
# Windows service per tunnel ("YumTunnel$<name>") that runs WireGuard's signed kernel driver (wireguard.dll, WireGuardNT)
# directly - no WireGuard app. It adds a kill switch and DNS leak blocking in the Windows Filtering Platform and keeps
# your local network (printers, TV) reachable unless you turn that off.
#
# Network calls (new in 5.27.6): download.wireguard.com/wireguard-nt/ - the driver zip, once, when the first tunnel is
# added (about 1 MB, HTTPS, the DLL's Authenticode signature must be WireGuard LLC's). The tunnel itself talks only to
# the VPN server in your config.
#
# Rights: adding or removing a tunnel asks for administrator once (folder, driver, service), done by the fixed helper
# Core\Admin\VpnAdmin.ps1 (5.28.4, GitHub #14: checked by SHA-256, nothing generated, no compiling as administrator). The folder is readable only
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
# 5.28.9 (CEO): devices a failed repair registered at Cloudflare but never used, until Cloudflare has forgotten them.
function Get-YumWarpForgetPath { Join-Path $script:Yum.ConfigDirectory 'warp-forget.dat' }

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

function New-YumWarpConfig {
    # Registers this PC with Cloudflare WARP (the user accepted Cloudflare's terms in YUMRAM) and builds the config.
    # 5.28.4 (GitHub #14): returned in memory as @{Text;FileName} - it used to be written in plain text (private key
    # included) to a temp file. It goes to the administrator helper sealed for this account (New-YumVpnStaging).
    # 5.28.4: -Replace (malware-blocking upgrade of a working free VPN): the current device stays registered until the
    # new config is installed (Complete-YumWarpSwap), so a declined Windows prompt leaves the VPN as it was.
    param([switch]$Replace)
    $old=$null
    if($Replace){ $old=Get-YumWarpAccount; $oldTime=$null; try{ $oldTime=[IO.File]::GetLastWriteTimeUtc((Get-YumWarpAccountPath)) }catch{} }
    else{ Remove-YumWarpRegistration }   # an earlier device from a setup that was not finished: not left behind at Cloudflare
    $keys=New-YumWgKeyPair
    $tos=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); $reg=$null
    foreach($type in 'Windows','Android'){   # honest first; the Android form is what WARP's open clients use
        try{ $reg=Invoke-YumWarpApi -Method Post -Path '/reg' -Body ([ordered]@{key=$keys.Public;install_id='';fcm_token='';tos=$tos;model='PC';type=$type;locale='en_US'}); $script:YumWarpRegisteredAs=$type; break }
        catch{ if($type -eq 'Android'){ throw } }
    }
    $w=ConvertFrom-YumWarpRegistration -Reg $reg
    try{ [void](Invoke-YumWarpApi -Method Patch -Path ('/reg/'+$w.Id) -Body @{warp_enabled=$true} -Token $w.Token) }catch{}
    # The device id and token (to remove the device later) are kept for this Windows account only (DPAPI).
    # 5.28.8: plus the registered key's ID (Get-YumWarpKeyId - a hash, not the key), so a config whose key Cloudflare
    # does not know is noticed without asking Cloudflare (Test-YumWarpKeyMismatch).
    $kid=Get-YumWarpKeyId -PublicKey ([string]$keys.Public)
    Save-YumWarpAccount -Account ([pscustomobject]@{Id=$w.Id;Token=$w.Token;KeyId=$kid})
    return [pscustomobject]@{Text=(New-YumWarpConfigText -PrivateKey $keys.Private -Warp $w);FileName=($script:YumWarpTunnelFile+'.conf');Old=$old;OldTime=$(if($Replace){$oldTime}else{$null});New=[pscustomobject]@{Id=$w.Id;Token=$w.Token;KeyId=$kid}}
}

function Save-YumWarpAccount {
    # The device id and token, for this Windows account only (DPAPI). -Time keeps the file's old date (see Test-YumWarpDnsOutdated).
    param($Account,$Time=$null)
    try{
        $h=@{Id=[string]$Account.Id;Token=[string]$Account.Token}; if($Account.PSObject.Properties['KeyId'] -and [string]$Account.KeyId){ $h.KeyId=[string]$Account.KeyId }
        $sec=ConvertTo-SecureString -String ($h | ConvertTo-Json -Compress) -AsPlainText -Force
        $p=Get-YumWarpAccountPath; [IO.File]::WriteAllText($p,(ConvertFrom-SecureString -SecureString $sec))
        if($Time -is [datetime]){ [IO.File]::SetLastWriteTimeUtc($p,$Time) }
    }catch{}
}

# 5.28.4: free VPNs set up before 5.27.9 (a9327c6) still look sites up with 1.1.1.1; since then 1.1.1.2 (malware blocking).
# The tunnel file is administrator-only, so the date YUMRAM registered the device tells which one it has.
$script:YumWarpMalwareDnsSince=[datetime]::SpecifyKind([datetime]'2026-12-07T04:08:09',[DateTimeKind]::Utc)
function Test-YumWarpDnsOutdated {
    param([string]$Path=(Get-YumWarpAccountPath))
    try{ if(-not [IO.File]::Exists($Path)){ return $false }; return ([IO.File]::GetLastWriteTimeUtc($Path) -lt $script:YumWarpMalwareDnsSince) }catch{ return $false }
}
function Complete-YumWarpSwap {
    # After a -Replace config was offered to Windows: installed -> Cloudflare forgets the old device; not installed (prompt
    # declined, error) -> the new device is removed again and the old one is kept, file date included. Best effort.
    param($Conf,[bool]$Installed)
    if($null -eq $Conf){ return }
    if($Installed){
        if($Conf.Old -and [string]$Conf.Old.Id -ne [string]$Conf.New.Id){ try{ [void](Invoke-YumWarpApi -Method Delete -Path ('/reg/'+[string]$Conf.Old.Id) -Token ([string]$Conf.Old.Token)) }catch{} }
        return
    }
    try{ [void](Invoke-YumWarpApi -Method Delete -Path ('/reg/'+[string]$Conf.New.Id) -Token ([string]$Conf.New.Token)) }catch{}
    if($Conf.Old){ Save-YumWarpAccount -Account $Conf.Old -Time $Conf.OldTime }
}

# 5.28.9 (CEO, A1): the free VPN's repair while its kill switch blocks the internet. YUMRAM cannot reach Cloudflare
# then, so the new key YUMRAM makes here is registered by the VPN engine itself (Core\Admin\VpnAdmin.ps1
# Invoke-VpnFreeRepair, one Windows prompt); the block stays on the whole time. The request Cloudflare gets has the same
# fields as New-YumWarpConfig sends.
function Get-YumWarpBlockedTunnel {
    # The free VPN's tunnel when its kill switch blocks the internet right now (the engine runs without an answer, or it
    # stopped and its block stays), else $null.
    $n=Get-YumWireGuardTunnelName -FileName ($script:YumWarpTunnelFile+'.conf')
    foreach($t in @(Get-YumWireGuardTunnels)){
        if([string]$t.Name -ne $n -or [string]$t.Engine -ne 'YUMRAM' -or -not [bool]$t.KillSwitch){ continue }
        if([bool]$t.Blocked -or ([bool]$t.Running -and [string]$t.EngineState -ne 'Connected')){ return $t }
    }
    return $null
}

function Start-YumWarpBlockedRepair {
    # A new key made here (the private key goes to the helper sealed for this account, never to the engine's request),
    # then the helper (one Windows prompt). Returns the job; .Entropy and .KeyId stay with YUMRAM for the result.
    param([string]$Name)
    $ef=Join-Path ([string]$script:Yum.Root) 'Core\YumTunnel.exe'
    if(-not [IO.File]::Exists($ef)){ throw 'YUMRAM''s VPN engine (Core\YumTunnel.exe) is missing. Reinstall YUMRAM.' }
    $keys=New-YumWgKeyPair
    $ver='5.0'; try{ $v=[string]$script:Yum.Config['Version']; if($v -match '\A\d{1,4}(\.\d{1,4}){1,3}\z'){ $ver=$v } }catch{}
    $text=("privatekey={0}`r`npublickey={1}`r`ntos={2}`r`nver={3}`r`n" -f $keys.Private,$keys.Public,(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ'),$ver)
    $st=New-YumVpnStaging -Text $text; $text=$null
    $par=@{Name=$Name;UserSid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value;Staging=$st.Path;StagingHash=$st.Hash;Entropy=$st.Entropy;EngineFile=$ef;EngineHash=(Get-FileHash -LiteralPath $ef -Algorithm SHA256).Hash}
    $job=Start-YumVpnAdmin -Action RepairFreeVpn -Parameters $par -Staging $st.Path
    $job | Add-Member -NotePropertyName Entropy -NotePropertyValue $st.Entropy -Force
    $job | Add-Member -NotePropertyName KeyId -NotePropertyValue (Get-YumWarpKeyId -PublicKey $keys.Public) -Force
    return $job
}

function Complete-YumWarpBlockedRepair {
    # After the helper: repaired -> the new device (sealed for this account with the request's one-time key) is kept,
    # then Cloudflare is told to turn it on and to forget the old device - through the repaired VPN; a failed forget is
    # only logged. Not repaired -> nothing is kept: the old device and config stay. Returns $true when repaired.
    # 5.28.9 (CEO): not repaired, but Cloudflare already has the new device (the helper sends it back as Unused): YUMRAM
    # tells Cloudflare to forget it - right away, or as soon as YUMRAM can reach Cloudflare (Register-YumWarpUnusedDevice).
    param($Job,$Result)
    if(-not ($Result -and [bool]$Result.Ok -and $Result.PSObject.Properties['Device'] -and [string]$Result.Device)){
        if($Result -and -not [bool]$Result.Ok -and $Result.PSObject.Properties['Unused'] -and [string]$Result.Unused){ Register-YumWarpUnusedDevice -Job $Job -Sealed ([string]$Result.Unused) }
        return $false
    }
    $d=Unprotect-YumWarpRepairDevice -Job $Job -Sealed ([string]$Result.Device)
    if($null -eq $d){ try{ Write-YumLog 'Free VPN repair: the new device could not be read back.' }catch{}; return $false }
    $old=Get-YumWarpAccount
    Save-YumWarpAccount -Account ([pscustomobject]@{Id=[string]$d.Id;Token=[string]$d.Token;KeyId=[string]$d.KeyId})
    try{ [void](Invoke-YumWarpApi -Method Patch -Path ('/reg/'+[string]$d.Id) -Body @{warp_enabled=$true} -Token ([string]$d.Token)) }catch{}
    if($old -and [string]$old.Id -ne [string]$d.Id){
        try{ [void](Invoke-YumWarpApi -Method Delete -Path ('/reg/'+[string]$old.Id) -Token ([string]$old.Token)) }catch{ try{ Write-YumLog 'Free VPN repair: Cloudflare could not be told to forget the old device (it stops working by itself).' }catch{} }
    }
    try{ [void](Invoke-YumWarpForgetPending) }catch{}   # a device from an earlier failed repair: the VPN works now
    return $true
}

function Unprotect-YumWarpRepairDevice {
    # A device the helper sealed for this Windows account (the repair's one-time key) -> @{Id;Token;KeyId}, only when it
    # belongs to the key YUMRAM made for this repair; else $null.
    param($Job,[string]$Sealed)
    Add-Type -AssemblyName System.Security
    $plain=$null; $d=$null
    try{
        $plain=[Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($Sealed),[Convert]::FromBase64String([string]$Job.Entropy),[Security.Cryptography.DataProtectionScope]::CurrentUser)
        $d=(New-Object Text.UTF8Encoding $false).GetString($plain) | ConvertFrom-Json
    }catch{ return $null }
    finally{ if($plain){ [Array]::Clear($plain,0,$plain.Length) } }
    if($null -eq $d -or [string]$d.Id -notmatch '\A[0-9a-f-]{36}\z' -or -not [string]$d.Token -or [string]$d.KeyId -ne [string]$Job.KeyId){ return $null }
    return $d
}

function Register-YumWarpUnusedDevice {
    # 5.28.9 (CEO): a repair whose new key did not connect. Cloudflare registered that device, so YUMRAM keeps its ID and
    # token (this Windows account only) until Cloudflare has been told to forget it, and sends that request now.
    param($Job,[string]$Sealed)
    $d=Unprotect-YumWarpRepairDevice -Job $Job -Sealed $Sealed
    if($null -eq $d){ try{ Write-YumLog 'Free VPN repair: the unused new device could not be read back.' }catch{}; return }
    $list=@(@(Get-YumWarpForget) | Where-Object { [string]$_.Id -ne [string]$d.Id })
    Save-YumWarpForget -Devices (@($list)+@([pscustomobject]@{Id=[string]$d.Id;Token=[string]$d.Token}))
    $left=1; try{ $left=[int](Invoke-YumWarpForgetPending) }catch{}
    if($left){ try{ Write-YumLog 'Free VPN repair: the new device was not used. YUMRAM tells Cloudflare to forget it as soon as it can reach Cloudflare.' }catch{} }
}

function Save-YumWarpForget {
    # The devices still to forget (ID and token each, at most 5), for this Windows account only (DPAPI). None -> no file.
    param([object[]]$Devices)
    $p=Get-YumWarpForgetPath
    try{
        $list=@(@($Devices) | Where-Object { $_ -and [string]$_.Id -and [string]$_.Token } | Select-Object -Last 5 | ForEach-Object { [pscustomobject]@{Id=[string]$_.Id;Token=[string]$_.Token} })
        if(-not $list.Count){ if([IO.File]::Exists($p)){ [IO.File]::Delete($p) }; return }
        $sec=ConvertTo-SecureString -String (ConvertTo-Json -Compress -InputObject @($list)) -AsPlainText -Force
        [IO.File]::WriteAllText($p,(ConvertFrom-SecureString -SecureString $sec))
    }catch{}
}

function Get-YumWarpForget {
    # The devices still to forget, or none.
    $p=Get-YumWarpForgetPath; if(-not [IO.File]::Exists($p)){ return @() }
    try{
        $sec=ConvertTo-SecureString -String ([IO.File]::ReadAllText($p).Trim())
        $bstr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        # (ForEach-Object: PowerShell 5.1 hands a JSON list over as one object)
        try{ $a=@([Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) | ConvertFrom-Json | ForEach-Object { $_ }) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
        return @($a | Where-Object { $_ -and [string]$_.Id -match '\A[0-9a-f-]{36}\z' -and [string]$_.Token })
    }catch{}
    return @()
}

function Test-YumWarpCheckWanted {
    # 5.28.9 (CEO, QA #81 b): the free-VPN check (2 minutes after YUMRAM starts, then daily) runs while the free VPN is set
    # up - and also while devices a failed repair left still wait to be forgotten, so removing the free VPN while offline
    # does not leave them waiting until the next repair or uninstall.
    return ([IO.File]::Exists((Get-YumWarpAccountPath)) -or [IO.File]::Exists((Get-YumWarpForgetPath)))
}

function Invoke-YumWarpForgetPending {
    # 5.28.9 (CEO): tells Cloudflare to forget each device a failed repair left - the same request as every other forget
    # (DELETE /reg/<id> to api.cloudflareclient.com with that device's own token, nothing else; through the VPN when it
    # works, else directly). Done, or Cloudflare no longer knows it -> dropped. No answer (offline, the kill switch blocks)
    # -> kept for the next try (the next registration check, a repair that works, or removing the free VPN).
    # Returns how many are left.
    $all=@(Get-YumWarpForget); if(-not $all.Count){ return 0 }
    $left=New-Object System.Collections.Generic.List[object]
    foreach($d in $all){
        try{ [void](Invoke-YumWarpApi -Method Delete -Path ('/reg/'+[string]$d.Id) -Token ([string]$d.Token)); try{ Write-YumLog 'Free VPN: Cloudflare was told to forget a device a repair did not use.' }catch{} }
        catch{ $code=0; try{ $code=[int]$_.Exception.Response.StatusCode }catch{}; if($code -notin 401,403,404){ $left.Add($d) } }
    }
    Save-YumWarpForget -Devices $left.ToArray()   # (a List in @() does not bind to [object[]] in PowerShell 5.1)
    return $left.Count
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
    # 5.28.9: devices a failed repair left go too (Invoke-YumWarpForgetPending).
    try{ [void](Invoke-YumWarpForgetPending) }catch{}
    $p=Get-YumWarpAccountPath; if(-not [IO.File]::Exists($p)){ return }
    try{ $a=Get-YumWarpAccount; if($a){ [void](Invoke-YumWarpApi -Method Delete -Path ('/reg/'+[string]$a.Id) -Token ([string]$a.Token)) } }catch{}
    Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
}

function Test-YumWarpRegistration {
    # 5.27.8 (user: "every day or pc launch ... attempts to get best configs automatic"): is the free VPN's device still
    # registered at Cloudflare? 'Ok', 'Gone' (Cloudflare no longer knows it: the VPN would never connect), 'None' (the
    # free VPN is not set up) or 'Unknown' (no answer - offline, never treated as broken). One read-only request to
    # api.cloudflareclient.com with the device's own token; nothing else is sent.
    # 5.28.9: devices a failed repair left are forgotten first, when there are any (Invoke-YumWarpForgetPending).
    try{ [void](Invoke-YumWarpForgetPending) }catch{}
    if(-not [IO.File]::Exists((Get-YumWarpAccountPath))){ return 'None' }
    $a=Get-YumWarpAccount; if($null -eq $a){ return 'Unknown' }
    try{
        $r=Invoke-YumWarpApi -Method Get -Path ('/reg/'+[string]$a.Id) -Token ([string]$a.Token)
        if($r -and [string]$r.id){
            # 5.28.8: the answer names the registered key. A device file from before 5.28.8 learns its key ID here
            # (file date kept - it tells Test-YumWarpDnsOutdated which DNS the VPN has). A config whose key is not the
            # registered one is 'KeyMismatch': Cloudflare drops its handshakes, so the next Connect repairs it.
            $kid=Get-YumWarpKeyId -PublicKey ([string]$r.key)
            if($kid -and -not ($a.PSObject.Properties['KeyId'] -and [string]$a.KeyId)){
                $t=$null; try{ $t=[IO.File]::GetLastWriteTimeUtc((Get-YumWarpAccountPath)) }catch{}
                Save-YumWarpAccount -Account ([pscustomobject]@{Id=$a.Id;Token=$a.Token;KeyId=$kid}) -Time $t
            }
            if(Test-YumWarpKeyMismatch -RegisteredKeyId $kid){ return 'KeyMismatch' }
            # CEO: never "healthy" on a guess - the engine has not said which key it runs with (an older YumTunnel.exe
            # or never run), so the config's side is unknown; Connect updates the engine and the check then knows.
            if(-not (Get-YumWarpEngineKeyId)){ return 'Unknown' }
            return 'Ok'
        }
        return 'Unknown'
    }catch{
        $code=0; try{ $code=[int]$_.Exception.Response.StatusCode }catch{}
        if($code -in 401,403,404){ return 'Gone' }
        return 'Unknown'
    }
}

function Get-YumWarpKeyId {
    # 5.28.8: a short ID of a public key (first 12 hex characters of SHA-256 over its base64 text) - the same ID the
    # VPN engine writes to its status for the key it runs with (Core\VpnTunnel.cs, KeyId). Never the key itself.
    param([string]$PublicKey)
    if([string]::IsNullOrWhiteSpace($PublicKey)){ return '' }
    $sha=[Security.Cryptography.SHA256]::Create()
    try{ return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($PublicKey.Trim()))).Replace('-','').Substring(0,12)) } finally { $sha.Dispose() }
}

function Get-YumWarpEngineKeyId {
    # The key ID the free VPN's engine last ran with (its status file, readable by users), or ''.
    try{
        $n=Get-YumWireGuardTunnelName -FileName ($script:YumWarpTunnelFile+'.conf')
        $f=Join-Path (Get-YumVpnStatusFolder) ($n+'.json'); if(-not [IO.File]::Exists($f)){ return '' }
        $j=[IO.File]::ReadAllText($f) | ConvertFrom-Json
        if($j.PSObject.Properties['KeyId']){ return [string]$j.KeyId }
    }catch{}
    return ''
}

function Test-YumWarpKeyMismatch {
    # 5.28.8 (CEO): $true when the free VPN's config runs with a key that is not the registered one - Cloudflare then
    # silently drops every handshake. No network: the engine's status against the device file (or -RegisteredKeyId,
    # from the daily check's answer). Unknown on either side = $false (never repairs on a guess).
    param([string]$RegisteredKeyId='')
    $reg=$RegisteredKeyId
    if(-not $reg){ $a=Get-YumWarpAccount; if($a -and $a.PSObject.Properties['KeyId']){ $reg=[string]$a.KeyId } }
    $eng=Get-YumWarpEngineKeyId
    return [bool]($reg -and $eng -and ($reg -ne $eng))
}

$script:YumShippedEngine=@{File='';Build=''}
function Get-YumShippedEngineBuild {
    # The engine build this YUMRAM ships (EngineBuild in Core\VpnTunnel.cs, built into Core\YumTunnel.exe).
    # 5.29.3: read once per folder - the VPN page now asks while it is connected.
    $f=Join-Path ([string]$script:Yum.Root) 'Core\VpnTunnel.cs'
    if([string]$script:YumShippedEngine.File -eq $f){ return [string]$script:YumShippedEngine.Build }
    try{ $m=[regex]::Match([IO.File]::ReadAllText($f),'EngineBuild = "([^"]+)"'); if($m.Success){ $script:YumShippedEngine=@{File=$f;Build=$m.Groups[1].Value}; return $m.Groups[1].Value } }catch{}
    return ''
}

function Test-YumVpnEngineOutdated {
    # 5.28.8: $true when tunnel $Name last ran on an older YumTunnel.exe than the one shipped (its status has no or an older
    # "Engine"). No status yet (never run, or the WireGuard app's engine) = $false.
    param([string]$Name)
    try{
        $f=Join-Path (Get-YumVpnStatusFolder) ($Name+'.json'); if(-not [IO.File]::Exists($f)){ return $false }
        $want=Get-YumShippedEngineBuild; if(-not $want){ return $false }
        $j=[IO.File]::ReadAllText($f) | ConvertFrom-Json
        $have=$(if($j.PSObject.Properties['Engine']){ [string]$j.Engine }else{ '' })
        # 5.28.9 (QA): only an OLDER engine is outdated - a newer one (YUMRAM itself rolled back) is never put back by a prompt.
        if(-not $have){ return $true }
        try{ return ([version]$have -lt [version]$want) }catch{ return ($have -ne $want) }
    }catch{ return $false }
}

function Get-YumVpnOldEngineText {
    # 5.29.3 (Q-127, D-044): engines before 5.29.3.1 let an IPv6 ping past the kill switch. The old one stays in use when
    # Windows' question was refused, or YUMRAM connected by itself on an open Wi-Fi - then this says so. '' = nothing to say.
    param($Tunnel)
    try{ if($null -eq $Tunnel -or -not [bool]$Tunnel.KillSwitch -or -not (Test-YumVpnEngineOutdated -Name ([string]$Tunnel.Name))){ return '' } }catch{ return '' }
    return 'YUMRAM''s VPN part needs an update. Until then, an IPv6 ping can go past the VPN and show your own address. Press Disconnect, then Connect: Windows asks once for permission.'
}

function Test-YumWarpTunnel { param($Tunnel) return ([string]$Tunnel.Name -eq (Get-YumWireGuardTunnelName -FileName ($script:YumWarpTunnelFile+'.conf'))) }

function Get-YumVpnEngineFolder { Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'YUMRAM\Vpn' }
function Get-YumVpnStatusFolder { Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'YUMRAM\VpnStatus' }

function Get-YumVpnEngine {
    # Which engine new tunnels use: always YUMRAM's own (5.28.8, CEO: YUMRAM does it itself - the old VpnEngine =
    # WireGuard setting for the WireGuard app is no longer used). Tunnels added with the WireGuard app earlier still show,
    # connect, disconnect and can be removed as before.
    return 'YUMRAM'
}

function Test-YumVpnGameRunning {
    # A game is running (YUMRAM's game detection). Connecting or switching a VPN then changes the PC's IP and route,
    # which drops online games (Phasmophobia and other Photon/Steam lobbies kick you; matches desync). YUMRAM never
    # does that by itself during a game and asks first when you press Connect.
    try{ return ($null -ne $script:Yum['GameSession'] -or [bool]$script:Yum['GameWasRunning'] -or [bool]$script:Yum['QuietGameRunning']) }catch{ return $false }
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

