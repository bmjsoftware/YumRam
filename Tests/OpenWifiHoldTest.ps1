#requires -Version 5.1
# GitHub #38: open-Wi-Fi auto-connect, run for real with stand-ins (Qa5286SecurityTest only reads the code).
#  1. Turning the VPN off is not a new network: YUMRAM's own tunnel and other WireGuard adapters are left out.
#  2. A server that never answers: two tries and one notice, then it stays off on that Wi-Fi.
#  3. Turned off by you: it stays off on that Wi-Fi, and connects by itself again on another one.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$script:Yum.Config['OpenWifiWarning']=$true; $script:Yum.Config['VpnAutoConnectOpenWifi']=$true

# 1. The network signature ignores the VPN's own adapter.
$wifi=[pscustomobject]@{Id='{W}';Name='Wi-Fi';Description='Intel(R) Wi-Fi 6E AX211';Type='Wireless80211';Addresses=@('192.168.1.20');Gateways=@('192.168.1.1')}
$tunnels=@(
  [pscustomobject]@{Id='{T1}';Name='YUMRAM-Free';Description='WireGuard Tunnel';Type='Unknown';Addresses=@('172.16.0.2');Gateways=@()},
  [pscustomobject]@{Id='{T2}';Name='yumram-wg';Description='Wintun Userspace Tunnel';Type='Unknown';Addresses=@('10.2.0.2');Gateways=@()},
  [pscustomobject]@{Id='{T3}';Name='Ethernet 3';Description='WireGuard Tunnel #2';Type='Unknown';Addresses=@('10.66.66.2');Gateways=@()})
$base=Get-YumRealNetworkSig -Adapters @($wifi)
foreach($t in $tunnels){ $s=Get-YumRealNetworkSig -Adapters @($wifi,$t); Assert-That ($s -eq $base) ('Tunnel adapter "{0}" ({1}) changed the network signature' -f $t.Name,$t.Description) }
$other=[pscustomobject]@{Id='{W}';Name='Wi-Fi';Description='Intel(R) Wi-Fi 6E AX211';Type='Wireless80211';Addresses=@('10.0.0.7');Gateways=@('10.0.0.1')}
Assert-That ((Get-YumRealNetworkSig -Adapters @($other)) -ne $base) 'Another Wi-Fi is another network.'

# 2. The real watch with stand-ins: open Wi-Fi, server never answers. The background job runs in-line.
$script:Calls=0; $script:Notices=@()
function Get-YumRealNetworkSig { param([object[]]$Adapters=$null) return 'SIG-OPEN-CAFE' }
function Start-YumSecurityJob { param($State,[switch]$Quiet,$Argument,[scriptblock]$Work,[scriptblock]$Done) $r=& $Work $Argument; & $Done $State $r }
function Get-YumNetworkPlace { [pscustomobject]@{Open=$true;Name='Cafe Free WiFi'} }
function Get-YumVpnTunnels { @() }
function Test-YumVpnGameRunning { $false }
function Get-YumOpenVpnPageState { $null }
function Invoke-YumWireGuardAutoConnect { $script:Calls++; [pscustomobject]@{Name='yumram-free';Label='YUMRAM free VPN'} }
function Wait-YumWireGuardTraffic { param($Seconds,$Name) $false }
function Set-YumWireGuardTunnelState { param($Name,$Connect) $true }
function Show-YumTrayNotice { param($Title,$Text) $script:Notices+=$Title }
function Show-YumToast { param($Text,$Kind,$Seconds) }
function Save-YumVpnState { param($State) }
function Write-YumLog { param($Message) }
$script:Yum['VpnAutoHold']=$null; $script:Yum['VpnAutoFail']=$null; $script:Yum['WifiWatchSig']=''
for($i=0;$i -lt 40;$i++){
    # each tick is the next 15-second look; the 2-minute retry clock is moved on by hand
    $script:Yum['LastWifiWatch']=(Get-Date).AddMinutes(-1)
    $f=$script:Yum['VpnAutoFail']; if($f -and $f.RetryAt){ $f.RetryAt=(Get-Date).AddSeconds(-1) }
    Invoke-YumOpenWifiWatch
}
Assert-That ($script:Calls -eq 2 -and $script:Notices.Count -eq 1 -and (Test-YumVpnAutoHeld -Sig 'SIG-OPEN-CAFE')) ('Dead server: {0} tries (expect 2), {1} notices (expect 1)' -f $script:Calls,$script:Notices.Count)

# 3. Turned off by you (what the VPN page's Disconnect does): it stays off here, and connects on another Wi-Fi.
$script:Calls=0; $script:Yum['VpnAutoHold']=$null; $script:Yum['VpnAutoFail']=$null; $script:Yum['WifiWatchSig']=''
function Wait-YumWireGuardTraffic { param($Seconds,$Name) $true }
$script:Yum['LastWifiWatch']=(Get-Date).AddMinutes(-1); Invoke-YumOpenWifiWatch; $first=$script:Calls
Set-YumVpnAutoHold -Why 'off' -Sig 'SIG-OPEN-CAFE'
for($i=0;$i -lt 40;$i++){ $script:Yum['LastWifiWatch']=(Get-Date).AddMinutes(-1); $script:Yum['WifiWatchSig']=''; Invoke-YumOpenWifiWatch }
Assert-That ($first -eq 1 -and $script:Calls -eq 1) ('Turned off by you: {0} then {1} more tries (expect 1 then 0)' -f $first,($script:Calls-$first))
function Get-YumRealNetworkSig { param([object[]]$Adapters=$null) return 'SIG-OTHER-HOTEL' }
$script:Yum['LastWifiWatch']=(Get-Date).AddMinutes(-1); Invoke-YumOpenWifiWatch
Assert-That ($script:Calls -eq 2) ('Another open Wi-Fi: {0} tries in all (expect 2)' -f $script:Calls)
'OpenWifiHoldTest passed.'
