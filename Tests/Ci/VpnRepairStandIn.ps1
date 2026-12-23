#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# A stand-in for Cloudflare's registration server, for Tests\Ci\VpnAround5293.ps1 -Kind repair. It runs in a container on
# GitHub's machine, so reaching it means leaving through a network card. It answers one name lookup and one registration,
# with made-up values, and writes down who came. It knows nothing of the real server and passes nothing on.
#   C:\share\server.pfx   its certificate, made for this one run        C:\share\server.pub   the test VPN server's public key
#   C:\share\seen.txt     one line per visitor                          C:\share\new.pub      the public key that was registered
param([string]$Share='C:\share',[string]$Address='1.1.1.2',[string]$Name='api.cloudflareclient.com')
$ErrorActionPreference='Stop'
if(-not $env:STANDIN_PW){ throw 'This script runs only in the container of the VPN test.' }
function Note([string]$T){ $l=('{0:HH:mm:ss.fff} {1}' -f (Get-Date),$T); for($i=0;$i -lt 20;$i++){ try{ [IO.File]::AppendAllText((Join-Path $Share 'seen.txt'),$l+"`r`n"); return }catch{ Start-Sleep -Milliseconds 50 } } }
$card=@(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' })[0]
[void](New-NetIPAddress -InterfaceIndex $card.InterfaceIndex -IPAddress $Address -PrefixLength 32 -SkipAsSource $true)
for($i=0;$i -lt 30 -and [string](Get-NetIPAddress -IPAddress $Address -ErrorAction SilentlyContinue | Select-Object -First 1).AddressState -ne 'Preferred';$i++){ Start-Sleep -Milliseconds 500 }
$cert=New-Object Security.Cryptography.X509Certificates.X509Certificate2((Join-Path $Share 'server.pfx'),$env:STANDIN_PW,[Security.Cryptography.X509Certificates.X509KeyStorageFlags]'MachineKeySet')
$ip=[Net.IPAddress]::Parse($Address)
$dns=New-Object Net.Sockets.UdpClient (New-Object Net.IPEndPoint $ip,53); $web=New-Object Net.Sockets.TcpListener $ip,443; $web.Start(); Note 'ready'
while($true){
    if($dns.Available -gt 0){
        $from=New-Object Net.IPEndPoint ([Net.IPAddress]::Any),0
        try{
            $q=$dns.Receive([ref]$from); $n=''; $p=12; while($p -lt $q.Length -and $q[$p] -ne 0){ $n+=$(if($n){'.'}else{''})+[Text.Encoding]::ASCII.GetString($q,$p+1,$q[$p]); $p+=1+$q[$p] }
            if($n -ne $Name){ Note 'lookup by another program'; continue }
            Note 'lookup of the registration server'
            $a=New-Object Collections.Generic.List[byte]; $a.AddRange([byte[]]($q[0],$q[1],0x81,0x80,0,1,0,1,0,0,0,0)); for($i=12;$i -lt $p+5;$i++){ $a.Add($q[$i]) }
            $a.AddRange([byte[]](0xC0,12,0,1,0,1,0,0,0,60,0,4)); $a.AddRange($ip.GetAddressBytes()); $b=$a.ToArray(); [void]$dns.Send($b,$b.Length,$from)
        }catch{ Note ('lookup not readable: '+$_.Exception.GetType().Name) }
    }
    if($web.Pending()){
        $c=$web.AcceptTcpClient(); $tls=$null
        try{
            $c.ReceiveTimeout=8000; $c.SendTimeout=8000; $first=New-Object byte[] 1
            if($c.Client.Receive($first,1,[Net.Sockets.SocketFlags]::Peek) -lt 1 -or $first[0] -ne 0x16){ Note 'connection by another program'; continue }
            $tls=New-Object Net.Security.SslStream($c.GetStream(),$false)
            try{ $tls.AuthenticateAsServer($cert,$false,[Security.Authentication.SslProtocols]::Tls12,$false); $t=''; $buf=New-Object byte[] 4096
                # one request: its head, then as many bytes as it says
                while($true){ $k=$tls.Read($buf,0,4096); if($k -le 0){ break }; $t+=[Text.Encoding]::ASCII.GetString($buf,0,$k); if($t -match '(?s)^(.*?)\r\n\r\n(.*)$'){ $body=$Matches[2]; if($Matches[1] -match '(?im)^Content-Length: (\d+)' -and $body.Length -ge [int]$Matches[1]){ break } } }
            }catch{ Note 'the visitor did not accept the certificate'; continue }
            if($t -cnotmatch '^POST /v0a1922/reg HTTP/1\.1\r\n' -or $body -cnotmatch '"key":"([A-Za-z0-9+/]{43}=)"'){ Note 'a request that is no registration'; continue }
            [IO.File]::WriteAllText((Join-Path $Share 'new.pub'),$Matches[1]); Note 'registration'
            $j='{"id":"'+[guid]::NewGuid().ToString()+'","token":"'+[guid]::NewGuid().ToString()+'","config":{"peers":[{"public_key":"'+[IO.File]::ReadAllText((Join-Path $Share 'server.pub')).Trim()+'","endpoint":{"host":"standin.invalid:2408"}}],"interface":{"addresses":{"v4":"10.77.1.2","v6":""}}}}'
            $o=[Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: application/json`r`nContent-Length: $($j.Length)`r`nConnection: close`r`n`r`n$j"); $tls.Write($o,0,$o.Length); $tls.Flush()
        }catch{ Note ('visitor not understood: '+$_.Exception.GetType().Name) }
        finally{ if($tls){ $tls.Dispose() }; $c.Close() }
    }
    Start-Sleep -Milliseconds 20
}
