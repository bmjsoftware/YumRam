#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-109): "Protected by your VPN app" only when websites really go through that VPN. Made-up connections, plus one real
# look at this PC's own (Windows is only asked which way it would use; nothing is sent, and no address is printed).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName PresentationFramework
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
. (Join-Path $repo 'UI\SecurityPage.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# 1. Which way websites take.
$wifi=[pscustomobject]@{Name='Wi-Fi';Description='Intel Wi-Fi 6';Type='Wireless80211';Addresses=@('192.168.1.20','2001:db8:1::20')}
$work=[pscustomobject]@{Name='Work VPN';Description='WAN Miniport (IKEv2)';Type='Ppp';Addresses=@('10.20.0.5')}
$prot=[pscustomobject]@{Name='Mullvad';Description='Mullvad Tunnel';Type='Unknown';Addresses=@('10.2.0.2','fd00::2')}
$tail=[pscustomobject]@{Name='Tailscale';Description='Tailscale Tunnel';Type='Unknown';Addresses=@('100.64.0.9')}
$src={ param($V4,$V6='') [pscustomobject]@{V4=@($V4);V6=$V6} }
$home6='2001:db8:1::20'
$cases=@(
    @('no VPN',@($wifi),(& $src @('192.168.1.20','192.168.1.20')),''),
    @('only a private network',@($wifi,$tail),(& $src @('192.168.1.20')),''),
    @('a full VPN',@($wifi,$prot),(& $src @('10.2.0.2','10.2.0.2')),'All'),
    @('a full VPN with IPv6 through it',@($wifi,$prot),(& $src @('10.2.0.2') 'fd00::2'),'All'),
    @('a full VPN, IPv6 beside it',@($wifi,$prot),(& $src @('10.2.0.2') $home6),'AllButIPv6'),
    @('a work VPN',@($wifi,$work),(& $src @('192.168.1.20','192.168.1.20')),'None'),
    @('half the internet',@($wifi,$work),(& $src @('192.168.1.20','10.20.0.5')),'Part'),
    @('two VPNs, both used',@($wifi,$work,$prot),(& $src @('10.2.0.2','10.20.0.5')),'All'),
    @('no answer',@($wifi,$prot),(& $src @()),'Unknown'),
    @('no answer at all',@($wifi,$prot),$null,'Unknown'),
    @('its address is not known',@($wifi,[pscustomobject]@{Name='Mullvad';Description='Mullvad Tunnel';Type='Unknown'}),(& $src @('10.2.0.2')),'Unknown')
)
foreach($c in $cases){ $r=Get-YumVpnReach -Adapters $c[1] -Sources $c[2]; Assert-That ($r -eq $c[3]) ('{0}: got "{1}", want "{2}"' -f $c[0],$r,$c[3]) }

# 2. The line about it. Good only when everything goes through it.
$line={ param($Adapters,$Sources,$Conn=$null) @(Get-YumVpnStatus -Adapters $Adapters -Programs @() -Sources $Sources -Conn $Conn)[0] }
$full=& $line @($wifi,$prot) (& $src @('10.2.0.2'))
$none=& $line @($wifi,$work) (& $src @('192.168.1.20'))
$part=& $line @($wifi,$work) (& $src @('192.168.1.20','10.20.0.5'))
$six=& $line @($wifi,$prot) (& $src @('10.2.0.2') $home6)
$dunno=& $line @($wifi,$prot) (& $src @())
Assert-That ($full.State -eq 'Good' -and $full.Text -eq 'Connected: Mullvad Tunnel.') ('Full: {0} {1}' -f $full.State,$full.Text)
foreach($x in $none,$part,$six,$dunno){ Assert-That ($x.State -eq 'Info' -and $x.Text -match '^Connected: ' -and (Test-YumVpnRowConnected -Row $x)) ('Connected, but not "Good": {0}' -f $x.Text) }
Assert-That ($none.Text -match 'use your normal connection' -and $part.Text -match 'Only part' -and $six.Text -match 'IPv6' -and $dunno.Text -match 'could not see') 'Each says why.'
$c6={ param($Ip6) [pscustomobject]@{Ok=$true;Ip6=$Ip6} }
Assert-That ((& $line @($wifi,$prot) (& $src @('10.2.0.2') $home6) (& $c6 '')).State -eq 'Good') 'The check found no IPv6 (the VPN app blocks it): good.'
Assert-That ((& $line @($wifi,$prot) (& $src @('10.2.0.2') $home6) (& $c6 $home6)).State -eq 'Info') 'The check found IPv6: not good.'
Assert-That ((& $line @($wifi,$work) (& $src @('192.168.1.20')) (& $c6 '')).State -eq 'Info') 'A work VPN never becomes good that way.'
Assert-That (-not (Test-YumVpnRowConnected -Row (& $line @($wifi) (& $src @('192.168.1.20')))) -and -not (Test-YumVpnRowConnected -Row $null)) 'No VPN: not connected.'

# 3. The big line in both views.
function Test-YumVpnUpdateToReconnect { param($Tunnel) $false }; function Test-YumVpnRepairNeeded { param($Tunnel) $false }; function Test-YumWarpTunnel { param($Tunnel) $false }
function Get-YumViewMode { 'Simple' }
function Get-YumBrush { param($Color) $Color }
$page={ param($App,$Net=@()) $u=@{}
    foreach($n in 'SumState','SumFix','BigState','BigSub','BigPowerText','BigPower','HeroAct','HeroIcon','TileSeen','TileSpeed','TileNet','Details','ViewMode','Place','AutoOpenWifi','SimplePanel','DetailedPanel','HeroCard'){
        $o=[pscustomobject]@{Text='';Content='';Tag=$null;Visibility='';Foreground=$null;Background=$null;IsEnabled=$true;ItemsSource=$null;SelectedItem=$null;IsChecked=$false}
        Add-Member -InputObject $o -MemberType ScriptMethod -Name TryFindResource -Value { param($k) $k }; $u[$n]=$o }
    $s=@{Ui=$u;Mode='Vpn';Window='page';Wg=@();VpnApp=@($App);Net=@(@([pscustomobject]@{Name='This network';State='Good';Text='Home';StateText=''})+@($Net));Dns=@();Speed=@();AdBlock=@();Conn=$null;Jobs=0;Busy=$false;Message=''}
    Update-YumVpnHero -State $s; try{ Update-YumVpnSimple -State $s }catch{ if(-not $s.Ui.BigState.Text){ throw } }; $u }
$u=& $page $full; Assert-That ($u.BigState.Text -eq 'Protected by your VPN app' -and $u.SumState.Text -eq 'Protected by your VPN app' -and $u.HeroIcon.Foreground -eq 'Success') 'Full: protected, as before.'
foreach($c in @(@($none,'covers? websites'),@($part,'only part'),@($six,'is connected$'),@($dunno,'is connected$'))){
    $u=& $page $c[0]; $all=($u.BigState.Text,$u.SumState.Text -join ' | ')
    Assert-That ($all -notmatch '(?i)protected' -and $u.HeroIcon.Foreground -ne 'Success' -and $u.BigState.Text -match $c[1] -and $u.SumState.Text -eq $u.BigState.Text -and $u.BigSub.Text -eq $c[0].Text) ('Not "protected", not green: {0}' -f $all)
}
$leak=[pscustomobject]@{Name='What websites see';State='Bad';Text='Your VPN is connected, but websites still see your own internet provider.';StateText='Leaking'}
$u=& $page $full $leak; Assert-That ($u.BigState.Text -eq 'Your VPN app is leaking' -and $u.SumState.Text -eq 'Your VPN app is leaking' -and $u.HeroIcon.Foreground -eq 'Warning' -and $u.BigSub.Text -eq $leak.Text) 'The check found a leak: the big line says so.'
foreach($c in @(@($none,'covers? websites'),@($part,'only part'))){ $u=& $page $c[0] $leak; Assert-That ($u.BigState.Text -match $c[1] -and ($u.BigState.Text+$u.SumState.Text+$u.BigSub.Text) -notmatch '(?i)leak' -and $u.HeroIcon.Foreground -ne 'Warning') ('A work VPN is never called leaking: {0}' -f $u.BigState.Text) }
Assert-That ($null -eq (Get-YumOtherVpnSay -State @{VpnApp=@();Net=@($leak)})) 'No other VPN app: nothing about one.'

# 4. Open Wi-Fi: such a VPN is no protection.
$open=[pscustomobject]@{Name='Cafe';Wifi=$true;Open=$true;Authentication='Open';Category='Public';Online=$true}
foreach($c in @(@('None','Warning'),@('Part','Warning'),@('All','Good'),@('AllButIPv6','Good'),@('Unknown','Good'),@('','Good'))){
    $n=@(New-YumVpnRows -Place $open -Tunnels @('Work VPN') -Reach $c[0] | Where-Object { $_.Name -eq 'This network' })[0]
    Assert-That (([string]$n.Advice -match 'your other VPN may not work') -eq ($c[1] -eq 'Warning')) 'Said before Connect: the other VPN may stop working.'
    Assert-That ($n.State -eq $c[1]) ('Open Wi-Fi, reach "{0}": {1}' -f $c[0],$n.State)
    Assert-That ([string]$n.Text -eq 'Cafe: open Wi-Fi - no password • Windows treats it as public') ('The network''s line says what Windows calls it, and nothing about other devices: {0}' -f $n.Text)
}
$script:Yum.Config['OpenWifiWarning']=$true; $script:Yum.Config['VpnAutoConnectOpenWifi']=$true
$script:Said=@(); $script:Started=0; $script:State=[pscustomobject]@{HomeOrgs=@();HomeDns=@();WarnedWifi=@()}; $script:Reach='None'
function Get-YumRealNetworkSig { param([object[]]$Adapters=$null) 'SIG' }
function Start-YumSecurityJob { param($State,[switch]$Quiet,$Argument,[scriptblock]$Work,[scriptblock]$Done) $r=& $Work $Argument; & $Done $State $r }
function Get-YumNetworkPlace { $open }
function Get-YumVpnTunnels { @('Work VPN') }
function Get-YumVpnWebReach { $script:Reach }
function Test-YumVpnGameRunning { $false }
function Get-YumOpenVpnPageState { $null }
function Get-YumVpnState { $script:State }
function Save-YumVpnState { param($State) $script:State=$State }
function Invoke-YumWireGuardAutoConnect { $script:Started++; $null }
function Show-YumTrayNotice { param($Title,$Text,[switch]$Warning,$OnClick) $script:Said+=$Text }
function Show-YumToast { param($Text,$Kind,$Seconds) }
$look={ $script:Yum['LastWifiWatch']=(Get-Date).AddMinutes(-1); $script:Yum['WifiWatchSig']=''; $script:Yum['WifiWatchBusy']=$false; Invoke-YumOpenWifiWatch }
& $look; Assert-That ($script:Said.Count -eq 1 -and $script:Said[0] -match 'does not carry all of your traffic' -and $script:Said[0] -notmatch 'no VPN is on' -and $script:Said[0] -match 'your other VPN may not work') ('You are told: {0}' -f ($script:Said -join ' | '))
Assert-That ($script:Started -eq 0) 'No second VPN is started on top of the work VPN.'
& $look; Assert-That ($script:Said.Count -eq 1) 'Once per Wi-Fi.'
$script:Said=@(); $script:State.WarnedWifi=@(); $script:Reach='All'; & $look; Assert-That (-not $script:Said.Count) 'A VPN that carries websites: nothing to say.'

# 5. This PC, for real (in a fresh copy of the functions: some were replaced above).
. (Join-Path $repo 'Core\Security.ps1')
$ad=@(Get-YumUpAdapters); $s=Get-YumWebSources
Assert-That ($ad.Count -ge 1 -and @($ad | Where-Object { $_.Addresses.Count }).Count -ge 1) 'This PC has a connection with an address.'
if($s.V4.Count){ $all=@($ad | ForEach-Object { $_.Addresses }); Assert-That (@($s.V4 | Where-Object { $all -notcontains $_ }).Count -eq 0) 'Every way out belongs to one of the connections.' }
$sw=[Diagnostics.Stopwatch]::StartNew(); $real=Get-YumVpnWebReach; $sw.Stop()
Assert-That ($real -in '','All','Part','None','Unknown','AllButIPv6' -and $sw.ElapsedMilliseconds -lt 3000) ('The real look: "{0}" in {1} ms.' -f $real,$sw.ElapsedMilliseconds)
'VpnReachTest passed: {0} cases; this PC: reach "{1}", {2} ms.' -f $cases.Count,$real,$sw.ElapsedMilliseconds
