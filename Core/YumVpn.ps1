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

$script:YumWgNtIndex='https://download.wireguard.com/wireguard-nt/'
$script:YumWgNtFallback='wireguard-nt-1.1.zip'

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
  $good={ param($p) $s=Get-AuthenticodeSignature -LiteralPath $p; ($s.Status -eq 'Valid' -and [string]$s.SignerCertificate.Subject -match 'WireGuard LLC') }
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
