#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# One-off measurement (run 51326908595, Server 2025): both test VPNs failed with "the tunnel could not be switched on (5)".
# Is it a port that Windows keeps for itself? A VPN file with a fixed ListenPort is added three times: the port free, the port
# reserved in Windows, the port free again. GitHub's machines ONLY. Only a private test address goes through the VPN, no server.
param([Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'This test runs only on GitHub''s machines.' }
[void][IO.Directory]::CreateDirectory($Out)
function Say([string]$t){ $l='[{0:HH:mm:ss}] {1}' -f (Get-Date),$t; Write-Host $l; Add-Content -LiteralPath (Join-Path $Out 'port.txt') -Value $l }
function Invoke-Netsh([string[]]$Words){ $o=@(& netsh.exe @Words 2>&1 | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ }); return $o }
$root=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path; . (Join-Path $root 'App\Bootstrap.ps1'); Initialize-YumConfig
Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
Say 'UDP ports Windows keeps for itself here, before the test:'; foreach($l in Invoke-Netsh 'interface','ipv4','show','excludedportrange','protocol=udp'){ Say ('    {0}' -f $l) }
$Port=0; foreach($p in 45211..45260){ try{ $u=New-Object Net.Sockets.UdpClient $p; $u.Close(); $Port=$p; break }catch{} }; if(-not $Port){ throw 'no free port found' }
Say ('the port of this test: {0}' -f $Port)
$script:Said=@{}
function Test-Add([string]$Case){
    $a=New-YumWgKeyPair; $b=New-YumWgKeyPair; $file='port-'+$Case
    $text="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.5.2/32`nListenPort = $Port`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 10.77.5.1/32`nEndpoint = 127.0.0.1:45209`n"
    $own=''; try{ $u=New-Object Net.Sockets.UdpClient $Port; $u.Close(); $own='allowed' }catch{ $own=$_.Exception.InnerException.SocketErrorCode }
    $j=Start-YumWireGuardAdd -Path (Join-Path $Out ($file+'.conf')) -Text $text; $r=$null
    for($i=0;$i -lt 120 -and $null -eq $r;$i++){ Start-Sleep 1; $r=Read-YumVpnAdminResult -Job $j.Job }
    Remove-YumVpnStaging -Job $j.Job; $script:Said[$Case]=(@($r.Errors) -join ' ')
    Say ('{0}: another program on that port: {1}; YUMRAM''s VPN: ok {2}; {3}' -f $Case,$own,$r.Ok,$script:Said[$Case]); Say ('{0}: what the page would say: {1}' -f $Case,(ConvertTo-YumVpnErrorText -Text $script:Said[$Case]))
}
Test-Add 'free'
$o=Invoke-Netsh 'interface','ipv4','add','excludedportrange','protocol=udp',"startport=$Port",'numberofports=1','store=active'; Say ('Windows keeps the port now: {0}' -f ($o -join ' '))
Test-Add 'reserved'
$o=Invoke-Netsh 'interface','ipv4','delete','excludedportrange','protocol=udp',"startport=$Port",'numberofports=1','store=active'; Say ('the port is given back: {0}' -f ($o -join ' '))
Test-Add 'free-again'
$five='could not be switched on \(5\)'
$is=($script:Said['reserved'] -match $five -and $script:Said['free'] -notmatch $five -and $script:Said['free-again'] -notmatch $five)
Say ('ANSWER: a port kept by Windows gives "could not be switched on (5)", a free one does not: {0}' -f $is)
Say 'UDP ports Windows keeps for itself here, after the test:'; foreach($l in Invoke-Netsh 'interface','ipv4','show','excludedportrange','protocol=udp'){ Say ('    {0}' -f $l) }
if(-not $is){ exit 1 }; exit 0
