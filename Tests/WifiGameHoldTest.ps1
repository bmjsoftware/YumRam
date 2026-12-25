#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-107): open Wi-Fi while a game is open. The VPN waits, you are told each time you join, and it connects when the game
# is closed. The real watch with stand-ins; no network is touched and no tunnel is started.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
. (Join-Path $repo 'UI\SecurityPage.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$script:Yum.Config['OpenWifiWarning']=$true; $script:Yum.Config['VpnAutoConnectOpenWifi']=$true
$script:Sig='cafe'; $script:Open=$true; $script:Game=$true; $script:Own=1; $script:Connects=0; $script:Said=@(); $script:Logged=@(); $script:LateGame=$false
$script:State=[pscustomobject]@{HomeOrgs=@();HomeDns=@();WarnedWifi=@('Cafe Free WiFi')}   # warned about before: that is what kept it silent
function Get-YumRealNetworkSig { param([object[]]$Adapters=$null) $script:Sig }
function Start-YumSecurityJob { param($State,[switch]$Quiet,$Argument,[scriptblock]$Work,[scriptblock]$Done) $r=& $Work $Argument; & $Done $State $r }
function Get-YumNetworkPlace { [pscustomobject]@{Open=$script:Open;Name='Cafe Free WiFi'} }
function Get-YumVpnTunnels { @() }
function Test-YumVpnGameRunning { $script:Game }
function Get-YumOpenVpnPageState { $null }
function Get-YumWireGuardTunnels { for($i=0;$i -lt $script:Own;$i++){ [pscustomobject]@{Name='yum-x';Label='Office';Installed=$true;Running=$false;AutoCarries='All'} } }   # 5.29.3 (line 251): only a VPN that carries all traffic would connect, so only then the game holds something back
function Set-YumWireGuardTunnelState { param($Name,$Connect) $script:Connects++; $true }
function Wait-YumWireGuardTraffic { param($Seconds,$Name) $true }
function Get-YumVpnState { $script:State }
function Save-YumVpnState { param($State) $script:State=$State }
function Show-YumTrayNotice { param($Title,$Text,[switch]$Warning,$OnClick) $script:Said+=$Text }
function Show-YumToast { param($Text,$Kind,$Seconds) }
function Write-YumLog { param($Message) $script:Logged+=$Message }
$script:Yum['VpnAutoHold']=$null; $script:Yum['VpnAutoFail']=$null; $script:Yum['WifiWatchSig']=''; $script:Yum['WifiGameSaid']=''; $script:Yum['WifiWatchGameSkip']=$false; $script:Yum['WifiWatchBusy']=$false
$look={ param($Times=1) for($i=0;$i -lt $Times;$i++){ $script:Yum['LastWifiWatch']=(Get-Date).AddMinutes(-1); Invoke-YumOpenWifiWatch } }

# 1. Joining a Wi-Fi YUMRAM warned about before, with a game open.
& $look 20
Assert-That ($script:Connects -eq 0) 'The VPN is never switched while a game is open.'
Assert-That ($script:Said.Count -eq 1 -and $script:Said[0] -match 'a game is open' -and $script:Said[0] -match 'connects it when the game is closed') ('Said once, with the reason: {0}' -f ($script:Said -join ' | '))
Assert-That (@($script:Logged | Where-Object { $_ -match 'Cafe' }).Count -eq 0 -and $script:Logged.Count -eq 1) 'The log has no Wi-Fi name.'
# 2. Home (a password) and back: said again.
$script:Sig='home'; $script:Open=$false; & $look 2; $script:Sig='cafe'; $script:Open=$true; & $look 5
Assert-That ($script:Said.Count -eq 2 -and $script:Connects -eq 0) ('Joined again: said again ({0})' -f $script:Said.Count)
# 2b. A weak Wi-Fi that drops for a moment, again and again: not said again before 10 minutes.
foreach($n in 1..3){ $script:Sig=''; $script:Open=$false; & $look 2; $script:Sig='cafe'; $script:Open=$true; & $look 2 }
Assert-That ($script:Said.Count -eq 2) ('Dropped three times within 10 minutes: not said again ({0})' -f $script:Said.Count)
$script:Yum['WifiGameSaidAt']=[datetime]::UtcNow.AddMinutes(-11); $script:Sig=''; $script:Open=$false; & $look; $script:Sig='cafe'; $script:Open=$true; & $look 3; Assert-That ($script:Said.Count -eq 3) 'Joined again after 10 minutes: said once more.'
$script:Yum['WifiGameSaidAt']=[datetime]::UtcNow.AddMinutes(-11); & $look 3; Assert-That ($script:Said.Count -eq 3) 'Not again while it stays connected.'
$script:Said=@($script:Said | Select-Object -First 2)
# 3. The game is closed: it connects, as it said.
$script:Game=$false; & $look 5
Assert-That ($script:Connects -eq 1 -and $script:Said.Count -eq 3 -and $script:Said[2] -match 'YUMRAM connected your VPN') ('Closed: {0} connects, "{1}"' -f $script:Connects,$script:Said[-1])
# 4. The game starts between the look and the connect: nothing is switched, you are told, and it still connects later.
$script:Sig='hotel'; $script:Said=@(); $script:Connects=0; $script:Calls=0
function Test-YumVpnGameRunning { $script:Calls++; if($script:LateGame){ $script:Calls -gt 1 }else{ $false } }
$script:LateGame=$true; & $look
Assert-That ($script:Connects -eq 0 -and $script:Said.Count -eq 1 -and $script:Said[0] -match 'a game is open' -and $script:Yum['WifiWatchGameSkip']) 'A game that was started just now counts.'
$script:LateGame=$false; & $look 2; Assert-That ($script:Connects -eq 1) 'And after it, the VPN connects.'
# 5. No VPN of your own, or connecting by itself is off: no promise that YUMRAM will connect.
function Test-YumVpnGameRunning { $true }
$script:Own=0; $script:Sig='station'; $script:Said=@(); $script:State.WarnedWifi=@(); & $look 3
Assert-That ($script:Said.Count -eq 1 -and $script:Said[0] -match 'no VPN is on' -and $script:Said[0] -notmatch 'when the game is closed') 'No own VPN: the usual warning.'
$script:Own=1; $script:Yum.Config['VpnAutoConnectOpenWifi']=$false; $script:Sig='airport'; $script:Said=@(); $script:State.WarnedWifi=@(); & $look 3
Assert-That ($script:Said.Count -eq 1 -and $script:Said[0] -notmatch 'when the game is closed') 'Switched off: the usual warning.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repo 'UI\Xaml\Vpn.xaml')) -match 'While a game is open it waits until the game is closed, and tells you so') 'The switch says the same.'
'WifiGameHoldTest passed: told each time, never switched during a game, connected afterwards.'
