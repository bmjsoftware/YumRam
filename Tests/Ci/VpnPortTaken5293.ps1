#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# One-off measurement (run 51326908595, Server 2025): both test VPNs failed with "the tunnel could not be switched on (5)".
# Is it a port that Windows keeps for itself? A VPN file with a fixed ListenPort is added three times: a free port, a port
# from a block Windows has taken, a free port again. GitHub's machines ONLY. Only a private test address goes through the VPN, no server.
param([Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'This test runs only on GitHub''s machines.' }
[void][IO.Directory]::CreateDirectory($Out)
function Say([string]$t){ $l='[{0:HH:mm:ss}] {1}' -f (Get-Date),$t; Write-Host $l; Add-Content -LiteralPath (Join-Path $Out 'port.txt') -Value $l }
function Invoke-Netsh([string[]]$Words){ $o=@(& netsh.exe @Words 2>&1 | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ }); return $o }
$root=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path; . (Join-Path $root 'App\Bootstrap.ps1'); Initialize-YumConfig
Say ('Machine: {0}' -f (Get-CimInstance Win32_OperatingSystem).Caption)
Say 'UDP ports Windows keeps for itself here, before the test:'; foreach($l in Invoke-Netsh 'interface','ipv4','show','excludedportrange','protocol=udp'){ Say ('    {0}' -f $l) }
# A block without "*" was taken by Windows itself (Hyper-V's network). A block added by hand stays usable (first run, 51329374257).
$free=45211; $taken=0
foreach($l in Invoke-Netsh 'interface','ipv4','show','excludedportrange','protocol=udp'){ if($l -match '^(\d+)\s+(\d+)$'){ $taken=[int]$Matches[1]+5; break } }
if(-not $taken){ Say 'Windows has taken no block of its own here: no result'; exit 1 }
Say ('free port: {0}; a port from a block Windows has taken: {1}' -f $free,$taken)
$script:Said=@{}
function Test-Add([string]$Case,[int]$Port){
    $a=New-YumWgKeyPair; $b=New-YumWgKeyPair; $file='port-'+$Case
    $text="[Interface]`nPrivateKey = $($a.Private)`nAddress = 10.77.5.2/32`nListenPort = $Port`n`n[Peer]`nPublicKey = $($b.Public)`nAllowedIPs = 10.77.5.1/32`nEndpoint = 127.0.0.1:45209`n"
    $own=''; try{ $u=New-Object Net.Sockets.UdpClient $Port; $u.Close(); $own='allowed' }catch{ $own=$_.Exception.InnerException.SocketErrorCode }
    $j=Start-YumWireGuardAdd -Path (Join-Path $Out ($file+'.conf')) -Text $text; $r=$null
    for($i=0;$i -lt 120 -and $null -eq $r;$i++){ Start-Sleep 1; $r=Read-YumVpnAdminResult -Job $j.Job }
    Remove-YumVpnStaging -Job $j.Job; $script:Said[$Case]=(@($r.Errors) -join ' ')
    Say ('{0}: another program on that port: {1}; YUMRAM''s VPN: ok {2}; {3}' -f $Case,$own,$r.Ok,$script:Said[$Case]); Say ('{0}: what the page would say: {1}' -f $Case,(ConvertTo-YumVpnErrorText -Text $script:Said[$Case]))
}
Test-Add 'free' $free
Test-Add 'taken' $taken
Test-Add 'free-again' $free
$five='could not be switched on \(5\)'
$is=($script:Said['taken'] -match $five -and $script:Said['free'] -notmatch $five -and $script:Said['free-again'] -notmatch $five)
Say ('ANSWER: a port from a block of Windows gives "could not be switched on (5)", a free one does not: {0}' -f $is)
Say 'UDP ports Windows keeps for itself here, after the test:'; foreach($l in Invoke-Netsh 'interface','ipv4','show','excludedportrange','protocol=udp'){ Say ('    {0}' -f $l) }
if(-not $is){ exit 1 }; exit 0
