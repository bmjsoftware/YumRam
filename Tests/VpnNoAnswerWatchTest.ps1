#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (GitHub #60): a connected VPN whose server stops answering is noticed in the background (also with the VPN page
# closed): one tray message, a "Reconnect the VPN" tray item, cleared again once the server answers.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig

# Stand-ins: one tunnel on YUMRAM's engine, its status file, and the tray.
$script:fake=[pscustomobject]@{State='Connected';LastHandshake=(Get-Date).AddSeconds(-200).ToUniversalTime().ToString('o');Started=(Get-Date).AddMinutes(-30).ToUniversalTime().ToString('o');Updated=(Get-Date).ToUniversalTime().ToString('o');RxBytes=5000;TxBytes=9900}
$script:notices=New-Object System.Collections.ArrayList
function Get-YumWireGuardList { @([pscustomobject]@{Name='yum-test';Label='Test server';Server='192.0.2.1';Provider='';KillSwitch=$true;Engine='YUMRAM'}) }
function Get-YumOwnTunnelStatus { param([string]$Name) if($Name -eq 'yum-test'){ return $script:fake }; return $null }
function Show-YumTrayNotice { param([string]$Title,[string]$Text,[switch]$Warning,[string]$OnClick) [void]$script:notices.Add([pscustomobject]@{Title=$Title;Text=$Text;Warning=[bool]$Warning;OnClick=$OnClick}) }
function Show-YumToast { param([string]$Text,[string]$Kind,[int]$Seconds) }

$now=Get-Date
$script:Yum['VpnTraffic']=[hashtable]::Synchronized(@{})
$script:Yum['VpnTraffic']['yum-test']=@([pscustomobject]@{At=$now.AddSeconds(-40);Rx=5000;Tx=9000})
$script:Yum['VpnNoAnswer']=''; $script:Yum['VpnWatchAt']=$null

Invoke-YumVpnLivenessWatch
Assert-That ([string]$script:Yum['VpnNoAnswer'] -eq 'yum-test') ('Sending with no answer for 3+ minutes is seen in the background (got "{0}").' -f $script:Yum['VpnNoAnswer'])
Assert-That ($script:notices.Count -eq 1 -and $script:notices[0].Warning -and $script:notices[0].OnClick -eq 'vpn' -and $script:notices[0].Title -match 'VPN not answering' -and $script:notices[0].Text -match 'Reconnect') ('One tray warning that opens the VPN page (got {0}).' -f $script:notices.Count)

# Within 10 s: nothing is read again. After that: still no answer = no second message.
Invoke-YumVpnLivenessWatch
$script:Yum['VpnWatchAt']=(Get-Date).AddSeconds(-11); $script:fake.TxBytes=10200
Invoke-YumVpnLivenessWatch
Assert-That ($script:notices.Count -eq 1 -and [string]$script:Yum['VpnNoAnswer'] -eq 'yum-test') ('The warning is said once, not every 10 s (got {0}).' -f $script:notices.Count)

# The server answers again: cleared (the tray item hides, the tray text goes back to RAM).
$script:fake.LastHandshake=(Get-Date).AddSeconds(-5).ToUniversalTime().ToString('o'); $script:fake.RxBytes=6000; $script:fake.TxBytes=10500
$script:Yum['VpnWatchAt']=(Get-Date).AddSeconds(-11)
Invoke-YumVpnLivenessWatch
Assert-That ([string]$script:Yum['VpnNoAnswer'] -eq '') 'Answering again clears the warning.'

# A status file the engine stopped writing (it crashed): not "No answer" (GitHub #61's guard says that).
$script:fake.LastHandshake=(Get-Date).AddSeconds(-200).ToUniversalTime().ToString('o'); $script:fake.Updated=(Get-Date).AddSeconds(-40).ToUniversalTime().ToString('o'); $script:Yum['VpnWatchAt']=$null
Invoke-YumVpnLivenessWatch
Assert-That ([string]$script:Yum['VpnNoAnswer'] -eq '' -and $script:notices.Count -eq 1) 'A status file older than 15 s is not read as No answer.'
$script:fake.Updated=(Get-Date).ToUniversalTime().ToString('o')

# GitHub #61: the engine is gone (restarts ran out) and its kill switch still blocks - "VPN stopped unexpectedly", once.
$script:blockedNow=$true
function Test-YumTunnelBlockedByStoppedEngine { param([string]$Name,[datetime]$Now) $script:blockedNow -and $Name -eq 'yum-test' }
$script:Yum['VpnWatchAt']=$null
Invoke-YumVpnLivenessWatch
Assert-That ([string]$script:Yum['VpnNoAnswer'] -eq 'yum-test' -and $script:notices.Count -eq 2 -and $script:notices[1].Title -match 'VPN stopped unexpectedly' -and $script:notices[1].Text -match 'stays blocked') ('A blocked, stopped engine is said as such (got {0}).' -f $script:notices.Count)
$script:Yum['VpnWatchAt']=$null; Invoke-YumVpnLivenessWatch
Assert-That ($script:notices.Count -eq 2) 'Said once.'
$script:blockedNow=$false; $script:fake.LastHandshake=(Get-Date).AddSeconds(-5).ToUniversalTime().ToString('o'); $script:fake.RxBytes+=500; $script:Yum['VpnWatchAt']=$null; Invoke-YumVpnLivenessWatch
Assert-That ([string]$script:Yum['VpnNoAnswer'] -eq '') 'Cleared once it is not blocked any more.'

# Turned off: nothing to watch.
$script:fake.State='Stopped'; $script:Yum['VpnWatchAt']=$null
Invoke-YumVpnLivenessWatch
Assert-That ([string]$script:Yum['VpnNoAnswer'] -eq '' -and $script:notices.Count -eq 2) 'A stopped tunnel is not watched.'

# The tray's "Reconnect the VPN": opens the VPN page; once its list shows the tunnel not answering, the page reconnects it.
$script:opened=0; $script:acted=New-Object System.Collections.ArrayList
function Show-YumMainWindow { }
function Show-YumVpn { $script:opened++ }
function Invoke-YumSecurityAction { param([hashtable]$State,[switch]$Second,[string]$Action) [void]$script:acted.Add($Action) }
$keepPages=$script:Yum['Pages']; $script:Yum['Pages']=@{}
try{
    Invoke-YumVpnReconnectFromTray
    Assert-That ($script:opened -eq 1 -and $null -ne $script:Yum['VpnReconnectAsked']) 'Reconnect from the tray opens the VPN page and remembers the request.'
    $dead=New-YumSecurityRow 'Network' 'VPN tunnel: Test server' 'Warning' 'On, but the VPN server last answered at 10:02.' -Action 'wgdisconnect'
    $fine=New-YumSecurityRow 'Network' 'VPN tunnel: Other' 'Good' 'Connected.' -Action 'wgdisconnect'
    $items=[pscustomobject]@{ItemsSource=@($dead);SelectedItem=$null}
    $st=@{Wg=@();Ui=@{Items=$items};WgConnectingNow=$false}
    Invoke-YumVpnPendingReconnect -State $st
    Assert-That ($script:acted.Count -eq 0 -and $null -ne $script:Yum['VpnReconnectAsked']) 'Nothing runs until the page lists the tunnel.'
    $st.Wg=@($dead)
    Invoke-YumVpnPendingReconnect -State $st
    Assert-That ($script:acted.Count -eq 1 -and $script:acted[0] -eq 'wgreconnect' -and $items.SelectedItem -eq $dead -and $null -eq $script:Yum['VpnReconnectAsked']) 'Then the page reconnects that tunnel, once.'
    Invoke-YumVpnPendingReconnect -State $st
    Assert-That ($script:acted.Count -eq 1) 'Not twice.'
    $script:Yum['VpnReconnectAsked']=(Get-Date).AddMinutes(-3)
    Invoke-YumVpnPendingReconnect -State $st
    Assert-That ($script:acted.Count -eq 1 -and $null -eq $script:Yum['VpnReconnectAsked']) 'A request older than 2 minutes is dropped.'
    # The tray's "Turn the VPN off (internet without VPN)": the same way, but Disconnect (CEO: the user's choice).
    Invoke-YumVpnReconnectFromTray -Action wgdisconnect
    Invoke-YumVpnPendingReconnect -State $st
    Assert-That ($script:acted.Count -eq 2 -and $script:acted[1] -eq 'wgdisconnect' -and $null -eq $script:Yum['VpnTrayAction']) 'Turn the VPN off from the tray disconnects that tunnel.'
    # The page's "Turn VPN off" button.
    $items.SelectedItem=$null; $st.Wg=@($fine,$dead); Invoke-YumVpnTurnOffDead -State $st
    Assert-That ($script:acted.Count -eq 3 -and $script:acted[2] -eq 'wgdisconnect' -and $items.SelectedItem -eq $dead) 'Turn VPN off on the page disconnects the tunnel that stopped answering.'
    $st.Wg=@(); Invoke-YumVpnTurnOffDead -State $st
    Assert-That ($script:acted.Count -eq 3) 'Nothing to turn off: nothing runs.'
} finally { $script:Yum['Pages']=$keepPages }

# Reconnect in place: only YUMRAM's engine 5.28.9.1 and newer (its status file says which build runs).
Assert-That (-not (Test-YumTunnelReconnectInPlace -Name 'yum-test')) 'A status file without the engine build: the old way (off, then on).'
$script:fake | Add-Member -NotePropertyName Engine -NotePropertyValue '5.28.8.2'
Assert-That (-not (Test-YumTunnelReconnectInPlace -Name 'yum-test')) 'Engine 5.28.8.2: the old way.'
$script:fake.Engine='5.28.9.1'
Assert-That (Test-YumTunnelReconnectInPlace -Name 'yum-test') 'Engine 5.28.9.1: reconnects in place.'
Assert-That (-not (Test-YumTunnelReconnectInPlace -Name 'other')) 'No status file: the old way.'
Assert-That (-not (Request-YumTunnelReconnect -Name 'other')) 'An unknown tunnel is not asked.'
Assert-That (-not (Request-YumTunnelReconnect -Name 'yum-test')) 'A tunnel service that is not there: $false, no error.'
# CEO (option C): inside the block YUMRAM cannot repair the free VPN (no hole for it). Reconnect stays; the line says
# "turn the VPN off, then Connect repairs it" only when YUMRAM knows a repair is needed.
function Test-YumWarpTunnel { param($Tunnel) [string]$Tunnel.Name -eq 'yum-warp' }
$script:mismatch=$false; function Test-YumWarpKeyMismatch { $script:mismatch }
$keepNeeds=$script:Yum.Config['WarpNeedsRepair']; $keepHealth=$script:Yum['WarpHealth']
try{
    $script:Yum.Config['WarpNeedsRepair']=$false; $script:Yum['WarpHealth']=$null
    Assert-That (-not (Test-YumVpnRepairNeeded -Tunnel ([pscustomobject]@{Name='yum-warp'}))) 'The free VPN with nothing known: plain Reconnect.'
    $script:mismatch=$true
    Assert-That (Test-YumVpnRepairNeeded -Tunnel ([pscustomobject]@{Name='yum-warp'})) 'A key Cloudflare does not know: the repair line.'
    Assert-That (-not (Test-YumVpnRepairNeeded -Tunnel ([pscustomobject]@{Name='yum-test'}))) 'Your own tunnel: never the free-VPN repair.'
    $script:mismatch=$false; $script:Yum['WarpHealth']='Gone'
    Assert-That (Test-YumVpnRepairNeeded -Tunnel ([pscustomobject]@{Name='yum-warp'})) 'Cloudflare forgot this PC: the repair line.'
    Assert-That (-not (Test-YumVpnRepairNeeded -Tunnel $null)) 'No tunnel: no repair line.'
} finally { $script:Yum.Config['WarpNeedsRepair']=$keepNeeds; $script:Yum['WarpHealth']=$keepHealth }

# Wiring: the main timer runs the watch, the tray has the item and a clickable message, the page reconnects.
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
$tr=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Tray.ps1'))
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($mw -match 'try\{ Invoke-YumVpnLivenessWatch \}catch\{ Write-YumWindowStepError \$_ \}') 'The main window timer runs the VPN watch.'
Assert-That ($tr -match "Items\.Add\('Reconnect the VPN'\)" -and $tr -match "TrayMenuVpn'\]\.Visible=\[bool\]\[string\]\`$script:Yum\['VpnNoAnswer'\]" -and $tr -match 'Add_BalloonTipClicked' -and $tr -match 'VPN not answering') 'The tray has "Reconnect the VPN" (only while it gets no answer), a clickable message and the tooltip text.'
Assert-That ($sp -match "'wgreconnect' \{" -and $sp -match "WgQueued'\]=\[pscustomobject\]@\{Row=\`$r;Action='wgconnect';Keep=\(-not \`$own\)\}" -and $sp -match 'Request-YumTunnelReconnect -Name \$a\.Name') 'Reconnect: in place on the new engine, else off and a queued connect that keeps the block.'
# CEO: a fresh Connect still gives the internet back when the server never answers; a Reconnect with the kill switch never does.
Assert-That ($sp -match 'if\(-not \$ok -and -not \$a\.Keep\)\{ \$off=Set-YumWireGuardTunnelState' -and $sp -match 'Keep=\(\$c -and \[bool\]\$t\.KillSwitch -and \$keep\)') 'Only a fresh Connect is turned off again by itself.'
Assert-That ($tr -match "Items\.Add\('Turn the VPN off \(internet without VPN\)'\)" -and $tr -match 'Invoke-YumVpnReconnectFromTray -Action wgdisconnect') 'The tray also offers Turn the VPN off.'
$x=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml'))
Assert-That ($x -match 'x:Name="HeroOff" Content="Turn VPN off \(internet without VPN\)"' -and $x -match 'x:Name="BigOff" Content="Turn VPN off \(internet without VPN\)"') 'The page has Turn VPN off next to Reconnect.'
Write-Host 'VpnNoAnswerWatchTest passed: seen in the background, one tray warning, cleared when it answers again.'
