#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (CEO, A1): the free VPN's repair while its kill switch blocks (Core\VpnTunnel.cs Repair, Core\Admin\VpnAdmin.ps1
# Invoke-VpnFreeRepair, Core\YumVpn.ps1, UI\SecurityPage.ps1). No service, no administrator, no Cloudflare: the one-shot
# request (fields, age, replay, links, owner, size), the lookup's answer checks, the HTTP answer checks, TLS against a
# local server, the gate, the request bytes YUMRAM sends today, the helper's own steps, and where sockets are bound.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false

$src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\VpnTunnel.cs'))
if(-not ('YumVpn.Repair' -as [type])){ Add-Type -TypeDefinition $src -ReferencedAssemblies System.ServiceProcess }
$Rep=[YumVpn.Repair]
$k1='yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk='; $k2='xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg='; $k3='mF0dLC/4uk5S3QJ7lm1Am8m0KkYrbJvXiT+B/ZH8WUw='
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('yum-vpnrepair-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
    # ---------------------------------------------------------------- 1. the request's text
    $now=[datetime]::UtcNow; $unix=$Rep::UnixSeconds($now)
    function New-Req([string]$Nonce=('0123456789abcdef0123456789abcdef'),[long]$Time=$unix,[string]$Key=$k2,[string]$Extra='',[string]$Tos='2026-12-14T10:00:00.000Z',[string]$Ver='5.28.9'){
        [Text.Encoding]::ASCII.GetBytes(("v=1`r`nnonce={0}`r`ntime={1}`r`nkey={2}`r`ntos={3}`r`nver={4}`r`n{5}" -f $Nonce,$Time,$Key,$Tos,$Ver,$Extra))
    }
    $used=New-Object 'System.Collections.Generic.HashSet[string]'; $why=''
    $r=$Rep::Parse((New-Req),$now,$used,[ref]$why)
    Assert-That ($null -ne $r -and $r.Key -ceq $k2 -and $r.Nonce -eq '0123456789abcdef0123456789abcdef' -and $r.Version -eq '5.28.9' -and $why -eq '') "A good request is read ($why)."
    Assert-That ($null -eq $Rep::Parse((New-Req),$now,$used,[ref]$why) -and $why -eq 'used') "The same nonce again is refused ($why)."
    $cases=[ordered]@{
        'older than 60 s'=@((New-Req -Nonce ('a'*32) -Time ($unix-61)),'expired')
        'from the future'=@((New-Req -Nonce ('b'*32) -Time ($unix+6)),'expired')
        'an unknown field'=@((New-Req -Nonce ('c'*32) -Extra "x=1`r`n"),'field')
        'a field twice'=@((New-Req -Nonce ('d'*32) -Extra "v=1`r`n"),'field')
        'a field missing'=@(([Text.Encoding]::ASCII.GetBytes("v=1`r`nnonce=$('e'*32)`r`ntime=$unix`r`nkey=$k2`r`ntos=2026-12-14T10:00:00.000Z`r`n")),'field')
        'a CR inside a value'=@((New-Req -Nonce ('f'*32) -Key ($k2.Substring(0,10)+"`r"+$k2.Substring(10))),'characters')
        'a space in a value'=@((New-Req -Nonce ('1'*32) -Ver '5.28 .9'),'characters')
        'a tab'=@((New-Req -Nonce ('2'*32) -Ver "5.28`t.9"),'characters')
        'a bad key'=@((New-Req -Nonce ('3'*32) -Key 'abc'),'value')
        'a bad nonce'=@((New-Req -Nonce ('A'*32)),'value')
        'a bad version'=@((New-Req -Nonce ('4'*32) -Ver '5'),'value')
        'more than 4 KB'=@((New-Req -Nonce ('5'*32) -Extra ('#'*4100)),'size')
        'empty'=@((New-Object byte[] 0),'size')
        'a line without ='=@((New-Req -Nonce ('6'*32) -Extra "junk`r`n"),'line')
    }
    foreach($c in $cases.Keys){ $why=''; $x=$Rep::Parse($cases[$c][0],$now,$used,[ref]$why); Assert-That ($null -eq $x -and $why -eq $cases[$c][1]) ("A request with {0} is refused as {1} (got: {2})." -f $c,$cases[$c][1],$why) }
    Assert-That ($null -ne $Rep::Parse((New-Req -Nonce ('7'*32) -Time ($unix-59)),$now,$used,[ref]$why)) 'A request 59 s old is still taken.'
    Assert-That ($Rep::MaxAgeSeconds -eq 60 -and $Rep::MinGapSeconds -eq 30 -and $Rep::MaxRequestBytes -eq 4096 -and $Rep::DeadlineSeconds -eq 20 -and $Rep::MaxResponseBytes -eq 65536 -and $Rep::MaxDnsAnswer -eq 512) 'The limits are the agreed ones.'
    Write-Host 'Request text: OK'

    # ---------------------------------------------------------------- 2. the request file: one handle, never a link, always deleted
    $f0=Join-Path $tmp 'own.bin'; [IO.File]::WriteAllText($f0,'x'); $mine=([IO.File]::GetAccessControl($f0,'Owner')).GetOwner([Security.Principal.SecurityIdentifier]).Value; [IO.File]::Delete($f0)
    $nobody=@('S-1-5-32-545')   # Users: owns none of these files
    function Get-Take([string]$Path,[string[]]$Owners){ $w=''; $b=$Rep::Take($Path,$Owners,[ref]$w); return [pscustomobject]@{Bytes=$b;Why=$w} }
    $f=Join-Path $tmp 'yum.repair'
    [IO.File]::WriteAllBytes($f,(New-Req)); $t=Get-Take $f @($mine)
    Assert-That ($null -ne $t.Bytes -and $t.Bytes.Length -eq (New-Req).Length -and -not (Test-Path -LiteralPath $f)) "A plain request is read and deleted ($($t.Why))."
    $t=Get-Take $f @($mine); Assert-That ($null -eq $t.Bytes -and $t.Why -eq 'no request') "No request: nothing ($($t.Why))."
    [IO.File]::WriteAllBytes($f,(New-Req)); $t=Get-Take $f $nobody
    Assert-That ($null -eq $t.Bytes -and $t.Why -eq "the request's owner" -and -not (Test-Path -LiteralPath $f)) "A request owned by someone else is refused and deleted ($($t.Why))."
    [IO.File]::WriteAllBytes($f,(New-Object byte[] 4097)); $t=Get-Take $f @($mine)
    Assert-That ($null -eq $t.Bytes -and $t.Why -eq "the request's size" -and -not (Test-Path -LiteralPath $f)) "A request over 4 KB is refused and deleted ($($t.Why))."
    [IO.File]::WriteAllBytes($f,(New-Object byte[] 0)); $t=Get-Take $f @($mine)
    Assert-That ($null -eq $t.Bytes -and -not (Test-Path -LiteralPath $f)) 'An empty request is refused and deleted.'
    # a second name (hard link): the name is deleted, the other file stays as it was
    $other=Join-Path $tmp 'other.txt'; [IO.File]::WriteAllText($other,'keep me')
    New-Item -ItemType HardLink -Path $f -Value $other | Out-Null; $t=Get-Take $f @($mine)
    Assert-That ($null -eq $t.Bytes -and $t.Why -eq 'the request has more than one name' -and -not (Test-Path -LiteralPath $f) -and [IO.File]::ReadAllText($other) -eq 'keep me') "A hard-linked request is refused; only its own name goes ($($t.Why))."
    # a junction (made without administrator): the link goes, never what it points to
    $dir=Join-Path $tmp 'target'; New-Item -ItemType Directory $dir | Out-Null; [IO.File]::WriteAllText((Join-Path $dir 'inside.txt'),'keep me')
    New-Item -ItemType Junction -Path $f -Value $dir | Out-Null; $t=Get-Take $f @($mine)
    Assert-That ($null -eq $t.Bytes -and $t.Why -eq 'the request is a link' -and -not (Test-Path -LiteralPath $f) -and [IO.File]::Exists((Join-Path $dir 'inside.txt'))) "A junction is refused and removed, its target kept ($($t.Why))."
    # a file symlink (needs administrator or developer mode - tried when possible)
    $sym=$false; try{ New-Item -ItemType SymbolicLink -Path $f -Value $other -ErrorAction Stop | Out-Null; $sym=$true }catch{}
    if($sym){ $t=Get-Take $f @($mine); Assert-That ($null -eq $t.Bytes -and $t.Why -eq 'the request is a link' -and -not (Test-Path -LiteralPath $f) -and [IO.File]::ReadAllText($other) -eq 'keep me') "A symbolic link is refused and removed, its target kept ($($t.Why))." }
    else{ Write-Host 'Symbolic link: not allowed for this account here - skipped (junction and hard link covered).' }
    New-Item -ItemType Directory $f | Out-Null; $t=Get-Take $f @($mine)
    Assert-That ($null -eq $t.Bytes -and -not (Test-Path -LiteralPath $f)) "A folder where the request belongs is refused and removed ($($t.Why))."
    Assert-That ($Rep::FolderProblem($tmp,$false) -eq '') 'A plain folder has no link in its path.'
    $j2=Join-Path $tmp 'jfolder'; New-Item -ItemType Junction -Path $j2 -Value $dir | Out-Null
    Assert-That ($Rep::FolderProblem($j2,$false) -match 'link') 'A folder reached through a junction is refused.'
    Assert-That ($Rep::FolderProblem($tmp,$true) -ne '') 'A folder others may change is not the admin-only Vpn folder.'
    Write-Host 'Request file: OK'

    # ---------------------------------------------------------------- 3. public IPv4 only
    foreach($a in '162.159.143.174','172.66.3.170','1.1.1.2','8.8.8.8'){ Assert-That ($Rep::IsPublicV4([Net.IPAddress]::Parse($a))) "$a is public." }
    foreach($a in '0.1.2.3','10.0.0.1','127.0.0.1','169.254.1.1','172.16.0.1','172.31.255.255','192.168.1.1','100.64.0.1','100.127.255.255','224.0.0.1','255.255.255.255','192.0.2.1','198.18.0.1','198.51.100.1','203.0.113.1'){ Assert-That (-not $Rep::IsPublicV4([Net.IPAddress]::Parse($a))) "$a is not public." }
    Assert-That (-not $Rep::IsPublicV4([Net.IPAddress]::Parse('2606:4700::1'))) 'IPv6 is not used.'

    # ---------------------------------------------------------------- 4. the lookup's answer
    $name='api.cloudflareclient.com'; $q=$Rep::DnsQuery([uint16]0x1234,$name)
    function New-Answer([byte[]]$Query,[object[]]$Records,[byte]$Flags1=0x81,[byte]$Flags2=0x80){
        if($Records.Count -gt 0 -and $Records[0] -is [byte]){ $Records=@(,[byte[]]$Records) }   # one record: PowerShell unrolled it
        $b=New-Object System.Collections.Generic.List[byte]; $b.AddRange([byte[]]$Query); $b[2]=$Flags1; $b[3]=$Flags2; $b[6]=0; $b[7]=[byte]$Records.Count
        foreach($rec in $Records){ $b.AddRange([byte[]]$rec) }
        return ,$b.ToArray()
    }
    function New-ARec([string]$Ip,[byte[]]$NameBytes=([byte[]](0xC0,0x0C)),[int]$Type=1){ $l=New-Object System.Collections.Generic.List[byte]; $l.AddRange($NameBytes); $l.AddRange([byte[]](0,$Type,0,1,0,0,0,60)); if($Type -eq 1){ $l.AddRange([byte[]](0,4)); $l.AddRange([Net.IPAddress]::Parse($Ip).GetAddressBytes()) } else { $l.AddRange([byte[]](0,2,0xC0,0x0C)) }; return ,$l.ToArray() }
    function Get-Dns([byte[]]$Ans,[byte[]]$Query=$q){ $w=''; $l=$Rep::ParseDnsAnswer($Ans,$Ans.Length,$Query,$name,[ref]$w); return [pscustomobject]@{Ips=$l;Why=$w} }
    $d=Get-Dns (New-Answer $q @((New-ARec '162.159.143.174'),(New-ARec '172.66.3.170')))
    Assert-That ($null -ne $d.Ips -and @($d.Ips).Count -eq 2) "A good answer gives both addresses ($($d.Why))."
    $d=Get-Dns (New-Answer $q @((New-ARec '10.0.0.5'),(New-ARec '162.159.143.174'))); Assert-That (@($d.Ips).Count -eq 1 -and [string]@($d.Ips)[0] -eq '162.159.143.174') 'A private address next to a public one is dropped.'
    $d=Get-Dns (New-Answer $q @((New-ARec '192.168.1.1'))); Assert-That ($null -eq $d.Ips -and $d.Why -eq 'no public address') "A spoofed private address alone is refused ($($d.Why))."
    $bad=New-Answer $q @((New-ARec '162.159.143.174')); $bad[1]=0x35; $d=Get-Dns $bad; Assert-That ($null -eq $d.Ips -and $d.Why -eq 'id') "Another ID is refused ($($d.Why))."
    $d=Get-Dns (New-Answer $q @((New-ARec '' -Type 5))); Assert-That ($null -eq $d.Ips -and $d.Why -eq 'cname') "A CNAME is not followed ($($d.Why))."
    $d=Get-Dns (New-Answer $q @((New-ARec '162.159.143.174')) 0x83); Assert-That ($null -eq $d.Ips -and $d.Why -eq 'flags') "A cut-off (TC) answer is refused ($($d.Why))."
    $d=Get-Dns (New-Answer $q @((New-ARec '162.159.143.174')) 0x81 0x83); Assert-That ($null -eq $d.Ips -and $d.Why -eq 'flags') "An error answer is refused ($($d.Why))."
    $q2=$Rep::DnsQuery([uint16]0x1234,'evil.example'); $d=Get-Dns (New-Answer $q2 @((New-ARec '162.159.143.174'))); Assert-That ($null -eq $d.Ips -and $d.Why -eq 'question') "An answer to another question is refused ($($d.Why))."
    $other=[byte[]](4)+[Text.Encoding]::ASCII.GetBytes('evil')+[byte[]](7)+[Text.Encoding]::ASCII.GetBytes('example')+[byte[]](0)
    $d=Get-Dns (New-Answer $q @((New-ARec '162.159.143.174' -NameBytes $other))); Assert-That ($null -eq $d.Ips) 'An A record for another name is not used.'
    $big=New-Answer $q @((New-ARec '162.159.143.174')); $big=$big+(New-Object byte[] 600); $d=Get-Dns $big; Assert-That ($null -eq $d.Ips -and $d.Why -eq 'size') "An answer over 512 bytes is refused ($($d.Why))."
    $loop=New-Answer $q @((New-ARec '162.159.143.174' -NameBytes ([byte[]](0xC0,0x00)))); $d=Get-Dns $loop; Assert-That ($null -eq $d.Ips) 'A pointer loop ends without an address.'
    Write-Host 'Lookup answers: OK'

    # ---------------------------------------------------------------- 5. the HTTP answer
    Add-Type -TypeDefinition @'
using System; using System.IO; using System.Threading;
public sealed class YumSlowStream : Stream {
    readonly byte[] d; int p; readonly int ms;
    public YumSlowStream(byte[] d, int ms) { this.d = d; this.ms = ms; }
    public override int Read(byte[] b, int o, int c) { if (p >= d.Length) { Thread.Sleep(ms); return 0; } Thread.Sleep(ms); b[o] = d[p++]; return 1; }
    public override bool CanRead { get { return true; } } public override bool CanSeek { get { return false; } } public override bool CanWrite { get { return false; } }
    public override long Length { get { throw new NotSupportedException(); } } public override long Position { get { return p; } set { throw new NotSupportedException(); } }
    public override void Flush() { } public override long Seek(long a, SeekOrigin b) { throw new NotSupportedException(); } public override void SetLength(long a) { throw new NotSupportedException(); } public override void Write(byte[] a, int b, int c) { throw new NotSupportedException(); }
}
'@
    function Get-Http([byte[]]$Bytes,[int]$Seconds=5){ $st=0; $w=''; $ms=New-Object IO.MemoryStream(,$Bytes); $b=$Rep::ReadResponse($ms,[datetime]::UtcNow.AddSeconds($Seconds),[ref]$st,[ref]$w); return [pscustomobject]@{Body=$b;Status=$st;Why=$w} }
    function A([string]$s){ [Text.Encoding]::ASCII.GetBytes($s) }
    $h=Get-Http (A "HTTP/1.1 200 OK`r`nContent-Type: application/json`r`nContent-Length: 5`r`n`r`nhello")
    Assert-That ($h.Status -eq 200 -and [Text.Encoding]::ASCII.GetString($h.Body) -eq 'hello') "A plain answer is read ($($h.Why))."
    $h=Get-Http (A "HTTP/1.1 200 OK`r`nTransfer-Encoding: chunked`r`n`r`n3`r`nhel`r`n2`r`nlo`r`n0`r`n`r`n")
    Assert-That ($h.Status -eq 200 -and [Text.Encoding]::ASCII.GetString($h.Body) -eq 'hello') "A chunked answer is read ($($h.Why))."
    $h=Get-Http (A "HTTP/1.1 200 OK`r`nConnection: close`r`n`r`nhello"); Assert-That ([Text.Encoding]::ASCII.GetString($h.Body) -eq 'hello') 'An answer read until the server closes.'
    $h=Get-Http (A "HTTP/1.1 429 Too Many Requests`r`nContent-Length: 0`r`n`r`n"); Assert-That ($h.Status -eq 429 -and $null -ne $h.Body) 'A refusal keeps its status.'
    $hc=[ordered]@{
        'a garbage status line'=@((A "HTTP/2 200`r`n`r`n"),'status line')
        'no HTTP at all'=@((A "hello there`r`n`r`n"),'status line')
        'a bad header'=@((A "HTTP/1.1 200 OK`r`nBad Header`r`n`r`n"),'header')
        'Content-Length and chunked'=@((A "HTTP/1.1 200 OK`r`nContent-Length: 5`r`nTransfer-Encoding: chunked`r`n`r`n5`r`nhello`r`n0`r`n`r`n"),'length')
        'two lengths'=@((A "HTTP/1.1 200 OK`r`nContent-Length: 5`r`nContent-Length: 6`r`n`r`nhello!"),'length')
        'a length over 64 KB'=@((A "HTTP/1.1 200 OK`r`nContent-Length: 70000`r`n`r`n"),'length')
        'a strange length'=@((A "HTTP/1.1 200 OK`r`nContent-Length: +5`r`n`r`nhello"),'length')
        'another encoding'=@((A "HTTP/1.1 200 OK`r`nTransfer-Encoding: gzip`r`n`r`n"),'encoding')
        'a bad chunk size'=@((A "HTTP/1.1 200 OK`r`nTransfer-Encoding: chunked`r`n`r`nzz`r`n"),'chunk')
        'a chunk without its end'=@((A "HTTP/1.1 200 OK`r`nTransfer-Encoding: chunked`r`n`r`n3`r`nhelXX`r`n0`r`n`r`n"),'chunk')
        'a cut-off body'=@((A "HTTP/1.1 200 OK`r`nContent-Length: 10`r`n`r`nhello"),'cut off')
        'a bare LF'=@((A "HTTP/1.1 200 OK`nContent-Length: 0`n`n"),'line')
        'more than 64 KB until close'=@(((A "HTTP/1.1 200 OK`r`n`r`n")+(New-Object byte[] 70000)),'too big')
        'chunks over 64 KB'=@(((A "HTTP/1.1 200 OK`r`nTransfer-Encoding: chunked`r`n`r`nFFFF`r`n")+(New-Object byte[] 65535)+(A "`r`nFFFF`r`n")+(New-Object byte[] 65535)),'too big')
    }
    foreach($c in $hc.Keys){ $h=Get-Http $hc[$c][0]; Assert-That ($null -eq $h.Body -and $h.Why -eq $hc[$c][1]) ("An answer with {0} is refused as {1} (got: {2})." -f $c,$hc[$c][1],$h.Why) }
    $slow=New-Object YumSlowStream((A "HTTP/1.1 200 OK`r`nContent-Length: 5`r`n`r`nhello"),200); $st=0; $w=''; $sw=[Diagnostics.Stopwatch]::StartNew()
    $b=$Rep::ReadResponse($slow,[datetime]::UtcNow.AddSeconds(2),[ref]$st,[ref]$w); $sw.Stop()
    Assert-That ($null -eq $b -and $w -eq 'timeout' -and $sw.Elapsed.TotalSeconds -lt 4) "A server sending one byte at a time ends at the deadline ($w, $([int]$sw.Elapsed.TotalSeconds) s)."
    Write-Host 'HTTP answers: OK'

    # ---------------------------------------------------------------- 6. TLS: only a certificate with no error at all
    $none=[Net.Security.SslPolicyErrors]::None
    Assert-That ($Rep::CertificateOk($null,$null,$null,$none)) 'A certificate without errors is accepted.'
    foreach($e in 'RemoteCertificateNameMismatch','RemoteCertificateChainErrors','RemoteCertificateNotAvailable'){ Assert-That (-not $Rep::CertificateOk($null,$null,$null,[Net.Security.SslPolicyErrors]$e)) "$e is refused." }
    Assert-That (($Rep::Protocols() -band [Security.Authentication.SslProtocols]::Tls12) -ne 0 -and ($Rep::Protocols() -band ([Security.Authentication.SslProtocols]::Ssl3 -bor [Security.Authentication.SslProtocols]::Tls -bor [Security.Authentication.SslProtocols]::Tls11)) -eq 0) 'TLS 1.2 (and 1.3 on Windows 11) only.'
    Add-Type -ReferencedAssemblies System.Core -TypeDefinition @'
using System; using System.Net; using System.Net.Sockets; using System.Net.Security; using System.Threading; using System.Security.Cryptography; using System.Security.Cryptography.X509Certificates;
public static class YumTlsServer {
    public static System.Collections.Concurrent.ConcurrentDictionary<int, string> Seen = new System.Collections.Concurrent.ConcurrentDictionary<int, string>();
    public static X509Certificate2 Cert(string cn, int fromDays, int toDays) {
        using (var rsa = new RSACng(2048)) {
            var req = new CertificateRequest("CN=" + cn, rsa, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            using (var c = req.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(fromDays), DateTimeOffset.UtcNow.AddDays(toDays)))
                return new X509Certificate2(c.Export(X509ContentType.Pfx, "t"), "t", X509KeyStorageFlags.Exportable);
        }
    }
    // One connection: TLS with cert (null = accept and say nothing), then a fixed answer. Returns the port.
    public static int Serve(X509Certificate2 cert) {
        var l = new TcpListener(IPAddress.Loopback, 0); l.Start(); int port = ((IPEndPoint)l.LocalEndpoint).Port; Seen[port] = "";
        var t = new Thread(delegate () {
            try {
                using (var c = l.AcceptTcpClient()) {
                    if (cert == null) { Thread.Sleep(6000); return; }
                    using (var s = new SslStream(c.GetStream(), false)) {
                        s.AuthenticateAsServer(cert, false, System.Security.Authentication.SslProtocols.Tls12, false); Seen[port] = "handshake";
                        var b = new byte[4096]; int n = s.Read(b, 0, b.Length); if (n > 0) Seen[port] = "request";
                        var a = System.Text.Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"); s.Write(a, 0, a.Length);
                    }
                }
            } catch (Exception e) { if (Seen[port] == "") Seen[port] = "server: " + e.GetType().Name; }
            finally { l.Stop(); }
        });
        t.IsBackground = true; t.Start(); return port;
    }
}
'@
    $rq=New-Object 'YumVpn.Repair+Request'; $rq.Key=$k2; $rq.Tos='2026-12-14T10:00:00.000Z'; $rq.Version='5.28.9'; $rq.Nonce='0'*32
    $httpReq=$Rep::HttpRequest($rq,'Windows')
    $certs=@(); try{
        $c1=[YumTlsServer]::Cert('api.cloudflareclient.com',-1,30); $certs+=$c1
        # the local server itself works (a client that accepts any certificate gets through)
        $port=[YumTlsServer]::Serve($c1); $tc=New-Object Net.Sockets.TcpClient('127.0.0.1',$port)
        try{ $ss=New-Object Net.Security.SslStream($tc.GetStream(),$false,([Net.Security.RemoteCertificateValidationCallback]{ $true })); $ss.AuthenticateAsClient('api.cloudflareclient.com',$null,[Security.Authentication.SslProtocols]::Tls12,$false); Assert-That ($ss.IsAuthenticated) 'The local TLS server works.'; $ss.Dispose() } finally { $tc.Close() }
        Start-Sleep -Milliseconds 300
        foreach($cc in @(@('a self-signed certificate for the right name',$c1),@('a certificate for another name',([YumTlsServer]::Cert('evil.example',-1,30))),@('an expired certificate',([YumTlsServer]::Cert('api.cloudflareclient.com',-30,-1))))){
            if($cc[1] -ne $c1){ $certs+=$cc[1] }
            $port=[YumTlsServer]::Serve($cc[1]); $st=0; $w=''
            $b=$Rep::Post((New-Object Net.IPEndPoint([Net.IPAddress]::Loopback,$port)),0,'api.cloudflareclient.com',$httpReq,5,[ref]$st,[ref]$w)
            Start-Sleep -Milliseconds 200
            Assert-That ($null -eq $b -and $w -eq 'tls' -and [YumTlsServer]::Seen[$port] -ne 'request') ("TLS with {0} is refused before anything is sent (got: {1}, server: {2})." -f $cc[0],$w,[YumTlsServer]::Seen[$port])
        }
        $port=[YumTlsServer]::Serve($null); $st=0; $w=''; $sw=[Diagnostics.Stopwatch]::StartNew()
        $b=$Rep::Post((New-Object Net.IPEndPoint([Net.IPAddress]::Loopback,$port)),0,'api.cloudflareclient.com',$httpReq,2,[ref]$st,[ref]$w); $sw.Stop()
        Assert-That ($null -eq $b -and $w -eq 'timeout' -and $sw.Elapsed.TotalSeconds -lt 5) "A server that never answers ends at the deadline ($w, $([int]$sw.Elapsed.TotalSeconds) s)."
        $l=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0); $l.Start(); $closed=$l.LocalEndpoint.Port; $l.Stop()
        $b=$Rep::Post((New-Object Net.IPEndPoint([Net.IPAddress]::Loopback,$closed)),0,'api.cloudflareclient.com',$httpReq,8,[ref]$st,[ref]$w)
        Assert-That ($null -eq $b -and $w -eq 'connect') "A closed port is 'connect' ($w)."
    } finally { foreach($c in $certs){ try{ $c.Reset() }catch{} } }
    Write-Host 'TLS: OK'

    # ---------------------------------------------------------------- 7. one repair at a time, 30 s apart
    $g=New-Object YumVpn.RepairGate
    Assert-That ($g.TryEnter() -and -not $g.TryEnter()) 'A second 130 while one runs is ignored.'
    $g.Leave(); Assert-That ($g.TryEnter()) 'After one ends the next may run.'
    $t0=[datetime]::UtcNow; Assert-That (-not $g.TooSoon($t0)) 'The first repair is not too soon.'
    $g.Started($t0); Assert-That ($g.TooSoon($t0.AddSeconds(29)) -and -not $g.TooSoon($t0.AddSeconds(31))) 'A second repair within 30 s is refused.'
    Write-Host 'Gate: OK'

    # ---------------------------------------------------------------- 8. the bytes Cloudflare gets: today's fields, nothing more
    $ps=[Text.Encoding]::UTF8.GetBytes(([ordered]@{key=$k3;install_id='';fcm_token='';tos='2026-12-14T10:00:00.000Z';model='PC';type='Windows';locale='en_US'} | ConvertTo-Json -Compress -Depth 5))
    $rq.Key=$k3; $cs=$Rep::Body($rq,'Windows')
    Assert-That ([Convert]::ToBase64String($ps) -ceq [Convert]::ToBase64String($cs)) 'The engine sends the body YUMRAM sends today, byte for byte.'
    $yv=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\YumVpn.ps1'))
    Assert-That ($yv.Contains("-Body ([ordered]@{key=`$keys.Public;install_id='';fcm_token='';tos=`$tos;model='PC';type=`$type;locale='en_US'})") -and $yv.Contains("`$script:YumWarpApi='https://api.cloudflareclient.com/v0a1922'") -and $yv.Contains("'CF-Client-Version'='a-6.3-1922'")) 'YUMRAM''s own registration still uses the same fields, address and client version.'
    $hr=[Text.Encoding]::ASCII.GetString($Rep::HttpRequest($rq,'Android'))
    Assert-That ($hr.StartsWith("POST /v0a1922/reg HTTP/1.1`r`nHost: api.cloudflareclient.com`r`nCF-Client-Version: a-6.3-1922`r`nUser-Agent: YUMRAM/5.28.9`r`nContent-Type: application/json; charset=utf-8`r`nContent-Length: ") -and $hr.Contains("Connection: close`r`n`r`n{") -and $hr -notmatch 'Authorization' -and $hr.EndsWith('"locale":"en_US"}')) 'The request is built from fixed text and checked values only.'
    $threw=$false; try{ [void]$Rep::HttpRequest($rq,"Windows`r`nX: y") }catch{ $threw=$true }; Assert-That $threw 'Another type (CR/LF) is refused.'
    Write-Host 'Request bytes: OK'

    # ---------------------------------------------------------------- 9. where sockets are bound, what the engine never does
    $code=[regex]::Replace($src,'(?m)//.*$',''); $rs=$code.IndexOf('public static class Repair'); $re=$code.IndexOf('public sealed class RepairGate'); $rep=$code.Substring($rs,$re-$rs)   # code only, not comments
    Assert-That (([regex]::Matches($code,'SetSocketOption')).Count -eq 1 -and $rep.Contains('SetSocketOption') -and ([regex]::Matches($code,'IP_UNICAST_IF')).Count -eq ([regex]::Matches($rep,'IP_UNICAST_IF')).Count -and ([regex]::Matches($code,'BindToAdapter\(')).Count -eq ([regex]::Matches($rep,'BindToAdapter\(')).Count -and ([regex]::Matches($rep,'BindToAdapter\(')).Count -eq 3) 'Only the repair''s two sockets are bound to the adapter.'
    Assert-That ($src -notmatch 'ServicePointManager' -and $src -notmatch '\bWebRequest\b' -and $src -notmatch 'HttpClient' -and $src -notmatch 'WebProxy' -and $src -notmatch 'JavaScriptSerializer|DataContractJsonSerializer') 'No global TLS callback, no proxy, no JSON reader in the engine.'
    Assert-That ($rep -notmatch 'Fwpm|AddFilter|PermitServer|CreateIpForwardEntry|AddRoute') 'The repair adds no filter and changes no route.'
    Assert-That (@([regex]::Matches($rep,'log\(([^;]*)\);') | Where-Object { $_.Groups[1].Value -match 'r\.Key|body|Token|\.Nonce|ips\[' }).Count -eq 0) 'The repair''s log never names the key, the answer or the addresses.'
    Assert-That ($src -match 'else if \(command == Repair\.Command\) t\.QueueRepair\(\);' -and $src -match 'th\.IsBackground = true; th\.Start\(\);') 'Control code 130 only queues the repair.'
    Assert-That ($src -match 'byte\[\] raw = Repair\.Take\(RequestFile, Repair\.Owners, out why\);[^\r\n]*\r?\n\s*if \(raw == null\) \{ Log\("repair: nothing done - " \+ why\); return; \}') 'No request (or a bad one): nothing happens.'
    $iRun=$src.IndexOf('void RunRepair()'); $runText=$src.Substring($iRun,$src.IndexOf('WgConfig ReloadedConfig',$iRun)-$iRun)
    Assert-That ($runText.IndexOf('Repair.Take(') -lt $runText.IndexOf('Repair.Parse(') -and $runText.IndexOf('Repair.Parse(') -lt $runText.IndexOf('Repair.Register(')) 'The request is taken (deleted) before it is read, and read before anything is sent.'
    Write-Host 'Engine rules: OK'

    # ---------------------------------------------------------------- 10. the administrator helper's steps (pure parts)
    $helper=Join-Path $repoRoot 'Core\Admin\VpnAdmin.ps1'; $ht=[IO.File]::ReadAllText($helper)
    . $helper
    $kt=Read-VpnRepairKeys -Text "privatekey=$k1`r`npublickey=$k2`r`ntos=2026-12-14T10:00:00.000Z`r`nver=5.28.9`r`n"
    Assert-That ($kt.publickey -ceq $k2 -and $kt.privatekey -ceq $k1) 'The sealed new key is read.'
    foreach($bad in "privatekey=$k1`r`npublickey=$k2`r`ntos=2026-12-14T10:00:00.000Z`r`n","privatekey=$k1`r`npublickey=$k2`r`ntos=2026-12-14T10:00:00.000Z`r`nver=5.28.9`r`nextra=1`r`n","privatekey=bad`r`npublickey=$k2`r`ntos=2026-12-14T10:00:00.000Z`r`nver=5.28.9`r`n","privatekey=$k1`r`nprivatekey=$k1`r`npublickey=$k2`r`ntos=2026-12-14T10:00:00.000Z`r`nver=5.28.9`r`n"){
        $threw=$false; try{ [void](Read-VpnRepairKeys -Text $bad) }catch{ $threw=$true }; Assert-That $threw 'A wrong sealed key file is refused.'
    }
    Assert-That ($ht -match '\$req=\("v=1`r`nnonce=\{0\}`r`ntime=\{1\}`r`nkey=\{2\}`r`ntos=\{3\}`r`nver=\{4\}`r`n" -f \$nonce,\$now,\$keys\.publickey,\$keys\.tos,\$keys\.ver\)') 'The engine''s request holds the PUBLIC key only.'
    function J([string]$id='0b9a3c1e-1111-4222-8333-944455556666',[string]$tok='abc.DEF-123_xyz~+/=AAAAAA',[string]$pk=$k3,[string]$v4='172.16.0.2',[string]$v6='2606:4700:110:8a36::1'){
        [Text.Encoding]::UTF8.GetBytes(('{{"id":"{0}","token":"{1}","config":{{"peers":[{{"public_key":"{2}","endpoint":{{"host":"engage.cloudflareclient.com:2408"}}}}],"interface":{{"addresses":{{"v4":"{3}","v6":"{4}"}}}}}}}}' -f $id,$tok,$pk,$v4,$v6))
    }
    $dev=ConvertFrom-VpnRepairAnswer -Body (J)
    Assert-That ($dev.Id -eq '0b9a3c1e-1111-4222-8333-944455556666' -and $dev.PeerKey -ceq $k3 -and $dev.V4 -eq '172.16.0.2' -and $dev.V6 -eq '2606:4700:110:8a36::1') 'Cloudflare''s answer is read.'
    $badAnswers=[ordered]@{
        'a bad id'=(J -id 'not-an-id'); 'a token with a space'=(J -tok 'abc def ghi jkl mnop'); 'a token with CR/LF'=(J -tok 'abcdefgh\r\nijklmnop'); 'a bad peer key'=(J -pk 'xyz')
        'a bad address'=(J -v4 '172.16.0'); 'a bad IPv6'=(J -v6 'zz::1'); 'garbage'=[Text.Encoding]::UTF8.GetBytes('<html>'); 'over 64 KB'=(New-Object byte[] 65537); 'nothing'=(New-Object byte[] 0)
    }
    foreach($c in $badAnswers.Keys){ $threw=$false; try{ [void](ConvertFrom-VpnRepairAnswer -Body $badAnswers[$c]) }catch{ $threw=$true }; Assert-That $threw "An answer with $c is refused." }
    $oldConf="# YUMRAM free VPN (Cloudflare WARP) - made by YUMRAM on this PC`r`n[Interface]`r`nPrivateKey = $k1`r`nAddress = 172.16.0.9/32, 2606:4700:110:1::9/128`r`nDNS = 1.1.1.2, 1.0.0.2, 2606:4700:4700::1112`r`nMTU = 1280`r`n`r`n[Peer]`r`nPublicKey = $k2`r`nAllowedIPs = 0.0.0.0/0, ::/0`r`nEndpoint = engage.cloudflareclient.com:2408`r`nPersistentKeepalive = 25"
    $nc=New-VpnRepairedConfigText -Old $oldConf -PrivateKey $k3 -Device $dev
    Assert-That ($nc.Contains("PrivateKey = $k3") -and $nc.Contains('Address = 172.16.0.2/32, 2606:4700:110:8a36::1/128') -and $nc.Contains("PublicKey = $k3") -and -not $nc.Contains($k1) -and -not $nc.Contains($k2)) 'The new key, addresses and peer go in.'
    foreach($keep in 'DNS = 1.1.1.2, 1.0.0.2, 2606:4700:4700::1112','MTU = 1280','AllowedIPs = 0.0.0.0/0, ::/0','Endpoint = engage.cloudflareclient.com:2408','PersistentKeepalive = 25'){ Assert-That ($nc.Contains($keep)) "Kept as it was: $keep" }
    Assert-That (@(Test-YumWgConfigText -Text $nc).Count -eq 0) 'The repaired config passes the strict check.'
    $v4only=$oldConf.Replace('Address = 172.16.0.9/32, 2606:4700:110:1::9/128','Address = 172.16.0.9/32')
    Assert-That ((New-VpnRepairedConfigText -Old $v4only -PrivateKey $k3 -Device $dev).Contains("Address = 172.16.0.2/32`r`n")) 'No IPv6 address where the old config had none.'
    $threw=$false; try{ [void](New-VpnRepairedConfigText -Old $oldConf -PrivateKey $k3 -Device ([pscustomobject]@{Id=$dev.Id;Token='x';PeerKey=$k3;V4='172.16.0.2';V6=''})) }catch{ $threw=$true }; Assert-That $threw 'An IPv6 config without a new IPv6 address is refused.'
    $threw=$false; try{ [void](New-VpnRepairedConfigText -Old "[Interface]`r`nAddress = 10.0.0.1/32" -PrivateKey $k3 -Device $dev) }catch{ $threw=$true }; Assert-That $threw 'A config without a key or peer is refused.'
    foreach($o in 'soon','adapter','dns','tls','answer','connect','timeout','http','weird'){ $tx=Get-VpnRepairFailText -Outcome $o -Status 429; Assert-That ($tx.Length -gt 40 -and $tx -notmatch 'Exception|0x[0-9A-F]') "A plain message for '$o'." }
    Assert-That ((Get-VpnRepairFailText -Outcome 'dns' -Status 0) -match 'port 53' -and (Get-VpnRepairFailText -Outcome 'http' -Status 429) -match '429') 'Blocked name lookups are named; a refusal gives its code.'
    # the engine's answer file: SYSTEM or Administrators only, the exact header, our nonce - deleted whatever it says
    $nonce='abcdef0123456789abcdef0123456789'; $rf=Join-Path $tmp ('t.repair-'+$nonce+'.result')
    [IO.File]::WriteAllBytes($rf,(A "YUMRAM repair result 1`r`nnonce=$nonce`r`noutcome=ok`r`nstatus=200`r`ntype=Windows`r`n`r`n{}"))
    $adminOwned=($mine -in 'S-1-5-18','S-1-5-32-544'); $res=$null; $threw=$false; try{ $res=Read-VpnRepairResult -Path $rf -Nonce $nonce }catch{ $threw=$true }
    Assert-That (-not (Test-Path -LiteralPath $rf)) 'The answer file is deleted after reading.'
    if($adminOwned){
        Assert-That (-not $threw -and $res.Outcome -eq 'ok' -and $res.Status -eq 200 -and [Text.Encoding]::ASCII.GetString($res.Body) -eq '{}') 'The engine''s answer is read.'
        [IO.File]::WriteAllBytes($rf,(A "YUMRAM repair result 1`r`nnonce=$('1'*32)`r`noutcome=ok`r`nstatus=200`r`ntype=Windows`r`n`r`n{}")); $threw=$false; try{ [void](Read-VpnRepairResult -Path $rf -Nonce $nonce) }catch{ $threw=$true }
        Assert-That ($threw -and -not (Test-Path -LiteralPath $rf)) 'An answer with another nonce is refused and deleted.'
    } else { Assert-That $threw 'An answer file this account owns is refused (only SYSTEM or Administrators write it).' }
    Assert-That ($ht -match "'RepairFreeVpn' \{ \`$device=Invoke-VpnFreeRepair" -and [IO.File]::ReadAllText((Join-Path $repoRoot 'Core\WireGuard.ps1')) -match "ValidateSet\([^)]*'RepairFreeVpn'") 'YUMRAM can ask the helper for the repair.'
    # order: register -> the new device sealed (to forget it if the repair fails) -> config -> reconnect -> check -> only
    # then the device is kept; the old config back on any failure, and the unused device goes back to YUMRAM
    $fr=[Management.Automation.Language.Parser]::ParseInput($ht,[ref]$null,[ref]$null).Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-VpnFreeRepair' },$true).Extent.Text
    $iCtl=$fr.IndexOf("control ""{0}"" 130"); $iW=$fr.IndexOf('Write-VpnFile -Path $confPath -Bytes $nb2'); $i128=$fr.IndexOf("control ""{0}"" 128"); $iChk=$fr.IndexOf('Wait-VpnRepairConnected'); $iBack=$fr.IndexOf('Write-VpnFile -Path $confPath -Bytes $old'); $iDev=$fr.LastIndexOf('return $sealed')
    Assert-That ($iCtl -gt 0 -and $iCtl -lt $iW -and $iW -lt $i128 -and $i128 -lt $iChk -and $iChk -lt $iBack -and $iBack -lt $iDev) 'Register, write, reconnect, check - the old config back when the check fails - and only then the new device.'
    # 5.28.9 (CEO): once Cloudflare has the new device, a failed repair hands it back as Unused (to forget), never as the device
    $iSeal=$fr.IndexOf('$script:VpnRepairUnused=$sealed'); $iClear=$fr.LastIndexOf("`$script:VpnRepairUnused=''")
    Assert-That ($iSeal -gt $iCtl -and $iSeal -lt $iW -and $iClear -gt $iBack -and $iClear -lt $iDev) 'The new device waits as Unused from Cloudflare''s answer until the check passes.'
    Assert-That ($ht -match '-Unused \$\(if\(\$err\.Count\)\{\[string\]\$script:VpnRepairUnused\}else\{''''\}\)' -and $ht -match 'if\(\$Unused -and -not \$Ok\)\{ \$o \| Add-Member -NotePropertyName Unused' -and $ht -match "\`$device=''; \`$script:VpnRepairUnused=''") 'Only a failed run reports the unused device, and every run starts without one.'
    $entH=New-Object byte[] 32; (New-Object Security.Cryptography.RNGCryptoServiceProvider).GetBytes($entH); $Entropy=[Convert]::ToBase64String($entH)
    $sealH=Protect-VpnRepairDevice -Device ([pscustomobject]@{Id='4d5e6f70-1111-4222-8333-944455556666';Token='tok-H'}) -KeyId 'cccccccccccc'
    $back=Unprotect-YumWarpRepairDevice -Job ([pscustomobject]@{Entropy=$Entropy;KeyId='cccccccccccc'}) -Sealed $sealH
    Assert-That ($null -ne $back -and [string]$back.Id -eq '4d5e6f70-1111-4222-8333-944455556666' -and [string]$back.Token -eq 'tok-H' -and $sealH -notmatch 'tok-H') 'The helper seals the device for YUMRAM (ID, token, key ID) - never in plain text.'
    Assert-That ($null -eq (Unprotect-YumWarpRepairDevice -Job ([pscustomobject]@{Entropy=$Entropy;KeyId='dddddddddddd'}) -Sealed $sealH)) 'A sealed device for another key is not taken.'
    Remove-Variable -Name Entropy
    Assert-That ($fr -notmatch 'Restart-Service|Stop-Service|Stop-VpnTunnelForUpdate|Remove-Vpn' -and $fr -notmatch 'Write-VpnLog|Add-Content|Write-Host') 'The repair never stops the engine (the block stays) and logs no data.'
    $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ($sp -match 'Get-YumWarpBlockedTunnel' -and $sp -match 'Start-YumWarpBlockedRepair' -and $sp -match "Action 'warpfix'; return \}") 'The VPN page repairs a blocked free VPN in place.'
    # the check after the reconnect: the engine runs the NEW key, a handshake since then, and traffic after it
    $statusWas=$script:VpnStatus; $script:VpnStatus=$tmp; $sf=Join-Path $tmp 'yt.json'; $script:dnsAsked=0
    function Set-Status([string]$Key,[datetime]$Hs,[long]$Rx){ [IO.File]::WriteAllText($sf,(ConvertTo-Json -InputObject ([ordered]@{State='Connected';KeyId=$Key;LastHandshake=$Hs.ToUniversalTime().ToString('o');RxBytes=$Rx}))) }
    function Resolve-DnsName { $script:dnsAsked++; Set-Status -Key 'abc123abc123' -Hs ([datetime]::UtcNow) -Rx 900 }   # stands in for the DNS question through the tunnel
    try{
        Set-Status -Key 'abc123abc123' -Hs ([datetime]::UtcNow) -Rx 100
        Assert-That (Wait-VpnRepairConnected -N 'yt' -Since ([datetime]::UtcNow.AddSeconds(-5)) -KeyId 'abc123abc123' -Seconds 5) 'Connected with the new key and traffic: repaired.'
        Assert-That ($script:dnsAsked -ge 1) 'The check makes its own traffic through the tunnel.'
        Set-Status -Key 'abc123abc123' -Hs ([datetime]::UtcNow) -Rx 100
        Assert-That (-not (Wait-VpnRepairConnected -N 'yt' -Since ([datetime]::UtcNow.AddSeconds(-5)) -KeyId 'def456def456' -Seconds 1)) 'The old key still running: not repaired.'
        Set-Status -Key 'abc123abc123' -Hs ([datetime]::UtcNow.AddMinutes(-5)) -Rx 100
        Assert-That (-not (Wait-VpnRepairConnected -N 'yt' -Since ([datetime]::UtcNow.AddSeconds(-5)) -KeyId 'abc123abc123' -Seconds 1)) 'A handshake from before the reconnect: not repaired.'
    } finally { $script:VpnStatus=$statusWas; Remove-Item function:\Resolve-DnsName -ErrorAction SilentlyContinue }
    Write-Host 'Helper: OK'

    # ---------------------------------------------------------------- 11. YUMRAM's side
    $wn=Get-YumWireGuardTunnelName -FileName ($script:YumWarpTunnelFile+'.conf'); $script:fake=@()
    function Get-YumWireGuardTunnels { $script:fake }
    $base=@{Name=$wn;Engine='YUMRAM';KillSwitch=$true;Blocked=$false;Running=$true;EngineState='Connecting'}
    function T([hashtable]$Change){ $h=$base.Clone(); foreach($k in $Change.Keys){ $h[$k]=$Change[$k] }; [pscustomobject]$h }
    $script:fake=@(T @{}); Assert-That ($null -ne (Get-YumWarpBlockedTunnel)) 'Running without an answer behind the kill switch: the repair through the engine.'
    $script:fake=@(T @{Running=$false;Blocked=$true}); Assert-That ($null -ne (Get-YumWarpBlockedTunnel)) 'Stopped with its block still on: the repair through the engine.'
    $script:fake=@(T @{EngineState='Connected'}); Assert-That ($null -eq (Get-YumWarpBlockedTunnel)) 'Connected: the normal repair.'
    $script:fake=@(T @{KillSwitch=$false}); Assert-That ($null -eq (Get-YumWarpBlockedTunnel)) 'No kill switch: the normal repair (the internet works).'
    $script:fake=@(T @{Name='yum-other'}); Assert-That ($null -eq (Get-YumWarpBlockedTunnel)) 'Another tunnel: never.'
    $script:fake=@(T @{Engine='WireGuard'}); Assert-That ($null -eq (Get-YumWarpBlockedTunnel)) 'Not YUMRAM''s engine: never.'
    Remove-Item function:\Get-YumWireGuardTunnels -ErrorAction SilentlyContinue
    # nothing is kept unless the helper says repaired AND the sealed device belongs to the key YUMRAM made
    $ent=New-Object byte[] 32; (New-Object Security.Cryptography.RNGCryptoServiceProvider).GetBytes($ent); Add-Type -AssemblyName System.Security
    $sealed=[Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes('{"Id":"0b9a3c1e-1111-4222-8333-944455556666","Token":"t0k3n","KeyId":"aaaaaaaaaaaa"}'),$ent,'CurrentUser'))
    $job=[pscustomobject]@{Entropy=[Convert]::ToBase64String($ent);KeyId='bbbbbbbbbbbb'}
    function Save-YumWarpAccount { throw 'must not be kept' }
    try{
        Assert-That (-not (Complete-YumWarpBlockedRepair -Job $job -Result ([pscustomobject]@{Ok=$false;Errors=@('x')}))) 'Not repaired: nothing kept.'
        Assert-That (-not (Complete-YumWarpBlockedRepair -Job $job -Result ([pscustomobject]@{Ok=$true;Device='bm90IHNlYWxlZA=='}))) 'A device that is not sealed for this account: nothing kept.'
        Assert-That (-not (Complete-YumWarpBlockedRepair -Job $job -Result ([pscustomobject]@{Ok=$true;Device=$sealed}))) 'A device for another key: nothing kept.'
    } finally { Remove-Item function:\Save-YumWarpAccount -ErrorAction SilentlyContinue }
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\YumVpn.ps1')) -match "Start-YumVpnAdmin -Action RepairFreeVpn") 'Start-YumWarpBlockedRepair asks the helper (one Windows prompt).'

    # 5.28.9 (CEO): the new key did not connect - Cloudflare still has that device, so YUMRAM tells it to forget the device
    # (its ID and token only, the normal forget request), right away or as soon as Cloudflare can be reached.
    $cfgWas=$script:Yum.ConfigDirectory; $fdir=Join-Path $tmp 'forget'; New-Item -ItemType Directory $fdir | Out-Null; $script:Yum.ConfigDirectory=$fdir
    $script:calls=New-Object System.Collections.Generic.List[string]; $script:apiMode='offline'
    function Invoke-YumWarpApi { param([string]$Method,[string]$Path,$Body,[string]$Token)
        $script:calls.Add(('{0} {1} {2} {3}' -f $Method,$Path,$Token,[bool]($null -ne $Body)))
        if($script:apiMode -eq 'offline'){ throw (New-Object Net.WebException 'The remote name could not be resolved') }
        if($script:apiMode -eq 'gone'){ $e=New-Object Exception 'Not Found'; $e | Add-Member -NotePropertyName Response -NotePropertyValue ([pscustomobject]@{StatusCode=404}); throw $e }
        return $null
    }
    function Save-YumWarpAccount { throw 'must not be kept' }
    $uid='1c2d3e4f-1111-4222-8333-944455556666'
    $sealedU=[Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes(('{{"Id":"{0}","Token":"t0k3n-unused","KeyId":"bbbbbbbbbbbb"}}' -f $uid)),$ent,'CurrentUser'))
    $failed=[pscustomobject]@{Ok=$false;Errors=@('did not connect');Unused=$sealedU}
    $fp=Join-Path $fdir 'warp-forget.dat'
    try{
        # offline (the kill switch still blocks): the request is tried once, the device kept for later - sealed
        Assert-That (-not (Complete-YumWarpBlockedRepair -Job $job -Result $failed)) 'Not repaired: still not kept as the VPN''s device.'
        Assert-That ($script:calls.Count -eq 1 -and $script:calls[0] -eq ("Delete /reg/$uid t0k3n-unused False")) ('The unused device is forgotten with the normal request - its ID and token only: ' + ($script:calls -join ' | '))
        $p1=@(Get-YumWarpForget)
        Assert-That ($p1.Count -eq 1 -and [string]$p1[0].Id -eq $uid -and [IO.File]::Exists($fp) -and [IO.File]::ReadAllText($fp) -notmatch 't0k3n|1c2d3e4f') 'No answer: the device waits (this Windows account only, never in plain text).'
        # the same failure again, and a device for another key: no double entry, nothing taken from another repair
        [void](Complete-YumWarpBlockedRepair -Job $job -Result $failed)
        [void](Complete-YumWarpBlockedRepair -Job $job -Result ([pscustomobject]@{Ok=$false;Errors=@('x');Unused=$sealed}))
        Assert-That (@(Get-YumWarpForget).Count -eq 1) 'One entry per device; a device for another key is never taken.'
        # Unused is only read from a failed run
        $script:calls.Clear(); Remove-Item -LiteralPath $fp -Force
        [void](Complete-YumWarpBlockedRepair -Job $job -Result ([pscustomobject]@{Ok=$true;Unused=$sealedU}))
        Assert-That ($script:calls.Count -eq 0 -and -not [IO.File]::Exists($fp)) 'A run that says repaired never forgets a device.'
        # Cloudflare reachable again: the next registration check sends it, and it is gone from the list
        [void](Complete-YumWarpBlockedRepair -Job $job -Result $failed); $script:calls.Clear(); $script:apiMode='ok'
        $hs=Test-YumWarpRegistration
        Assert-That ($hs -eq 'None' -and $script:calls.Count -eq 1 -and $script:calls[0] -like "Delete /reg/$uid *" -and -not [IO.File]::Exists($fp)) 'The next check tells Cloudflare and forgets the device here.'
        $script:calls.Clear(); $hs=Test-YumWarpRegistration
        Assert-That ($script:calls.Count -eq 0) 'Nothing waiting: the check sends nothing extra.'
        # 5.28.9 (QA #81 b): the free VPN removed while offline - no device file, but a device still waits: the daily
        # check still runs and forgets it; with nothing set up and nothing waiting it does not run.
        Assert-That (-not [IO.File]::Exists((Get-YumWarpAccountPath)) -and -not (Test-YumWarpCheckWanted)) 'No free VPN and nothing waiting: no check.'
        $script:apiMode='offline'; [void](Complete-YumWarpBlockedRepair -Job $job -Result $failed)
        Assert-That ([IO.File]::Exists($fp) -and (Test-YumWarpCheckWanted)) 'A device waiting to be forgotten keeps the daily check running without the free VPN.'
        $script:apiMode='ok'; $script:calls.Clear(); $hs=Test-YumWarpRegistration
        Assert-That ($hs -eq 'None' -and $script:calls.Count -eq 1 -and $script:calls[0] -like "Delete /reg/$uid *" -and -not [IO.File]::Exists($fp) -and -not (Test-YumWarpCheckWanted)) 'That check forgets it, and then stops.'
        # Cloudflare no longer knows it: dropped; still no answer: kept
        $script:apiMode='offline'; [void](Complete-YumWarpBlockedRepair -Job $job -Result $failed)
        Assert-That ((Invoke-YumWarpForgetPending) -eq 1 -and [IO.File]::Exists($fp)) 'Still no answer: kept.'
        $script:apiMode='gone'
        Assert-That ((Invoke-YumWarpForgetPending) -eq 0 -and -not [IO.File]::Exists($fp)) 'Cloudflare no longer knows the device: dropped.'
        # removing the free VPN (also at uninstall) forgets waiting devices too
        $script:apiMode='offline'; [void](Complete-YumWarpBlockedRepair -Job $job -Result $failed); $script:apiMode='ok'; $script:calls.Clear()
        Remove-YumWarpRegistration
        Assert-That ($script:calls.Count -eq 1 -and $script:calls[0] -like "Delete /reg/$uid *" -and -not [IO.File]::Exists($fp)) 'Removing the free VPN forgets waiting devices too.'
        # at most 5 wait
        Save-YumWarpForget -Devices @(1..7 | ForEach-Object { [pscustomobject]@{Id=('{0:d8}-1111-4222-8333-944455556666' -f $_);Token=('t'+$_)} })
        Assert-That (@(Get-YumWarpForget).Count -eq 5) 'At most 5 devices wait.'
        Save-YumWarpForget -Devices @(); Assert-That (-not [IO.File]::Exists($fp)) 'None left: no file.'
        Assert-That ((Get-YumWarpForgetPath) -eq $fp) 'The list lives next to the device file (removed at uninstall).'
        # straight from a sealed device: kept and sent; a device that is not sealed for this repair: nothing
        $script:apiMode='offline'; $script:calls.Clear(); Register-YumWarpUnusedDevice -Job $job -Sealed $sealedU
        Assert-That ($script:calls.Count -eq 1 -and @(Get-YumWarpForget).Count -eq 1) 'Register-YumWarpUnusedDevice keeps the device and tries the request.'
        Save-YumWarpForget -Devices @(); $script:calls.Clear(); Register-YumWarpUnusedDevice -Job $job -Sealed 'bm90IHNlYWxlZA=='
        Assert-That ($script:calls.Count -eq 0 -and -not [IO.File]::Exists($fp)) 'A device that is not sealed for this repair is never sent or kept.'
    } finally {
        $script:Yum.ConfigDirectory=$cfgWas
        Remove-Item function:\Invoke-YumWarpApi,function:\Save-YumWarpAccount -ErrorAction SilentlyContinue
    }
    $sp2=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ($sp2 -match "Properties\['Unused'\] -and \[string\]\`$res\.Unused\)\{ Start-YumSecurityJob -State \`$st -Quiet -Argument @\{Job=\`$j;Res=\`$res\} -Work \{ param\(\`$a\) \[void\]\(Complete-YumWarpBlockedRepair") 'The VPN page has the unused device forgotten in the background.'
    Assert-That ($sp2 -match '(?s)function Invoke-YumWarpHealthWatch.{0,3000}if\(-not \(Test-YumWarpCheckWanted\)\)\{ return \}\s+\$ps=\[powershell\]::Create\(\)') 'The 2-minute/daily check starts while the free VPN is set up or a device waits.'
    $lc=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    Assert-That ($lc -match '"warp-device\.dat", "warp-forget\.dat"' -and $lc -match '!File\.Exists\(Path\.Combine\(rootFull, "warp-forget\.dat"\)\)\) \|\|') 'Uninstall removes the list and forgets its devices first.'
    Write-Host 'YUMRAM side: OK'
    Write-Host 'VpnRepairTest passed.'
} finally { try{ Get-ChildItem -LiteralPath $tmp -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint } | ForEach-Object { [IO.Directory]::Delete($_.FullName,$false) } }catch{}; try{ [IO.Directory]::Delete($tmp,$true) }catch{} }
