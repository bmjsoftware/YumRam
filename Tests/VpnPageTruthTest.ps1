#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3: what the VPN page says about being protected.
#  1  Q-044: "New connections go through this VPN" only for a tunnel that carries everything
#  2  Q-045: not "Connected" before the server has answered
#  3  Q-043: another VPN app that was switched off is no longer shown as protecting this PC
#  4  the page's own re-check runs while the page is shown, and only then
# Made-up tunnels and connections; no tunnel is started and nothing is sent.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName PresentationFramework
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
foreach($f in 'UI\SecurityPage.ps1'){ . (Join-Path $repo $f) }
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function Test-YumVpnUpdateToReconnect { param($Tunnel) $false }; function Test-YumVpnRepairNeeded { param($Tunnel) $false }; function Test-YumWarpTunnel { param($Tunnel) $false }
$script:View='Simple'; function Get-YumViewMode { $script:View }
function Get-YumBrush { param($Color) $Color }
$new={ $u=@{}; foreach($n in 'SumState','SumFix','BigState','BigSub','BigPowerText','BigPower','HeroAct','HeroIcon','TileSeen','TileSpeed','TileNet','Details','ViewMode','Place','AutoOpenWifi','SimplePanel','DetailedPanel','HeroCard'){
        $o=[pscustomobject]@{Text='';Content='';Tag=$null;Visibility='';Foreground=$null;Background=$null;IsEnabled=$true;ItemsSource=$null;SelectedItem=$null;IsChecked=$false}
        Add-Member -InputObject $o -MemberType ScriptMethod -Name TryFindResource -Value { param($k) $k }; $u[$n]=$o }; $u }
$page={ param($Wg,$App) @{Ui=(& $new);Mode='Vpn';Window='page';Wg=@($Wg);VpnApp=@($App);Net=@([pscustomobject]@{Name='This network';State='Good';Text='Home';StateText=''});Dns=@();Speed=@();AdBlock=@();Conn=$null;Jobs=0;Busy=$false;Message=''} }
$tunnel={ param($Kill,$Engine,$Answered=$true) $t=[pscustomobject]@{Name='yum-x';Label='Office';Server='vpn.example';Provider='';KillSwitch=$Kill;Carries=$(if($Engine -ne 'YUMRAM' -or -not $Answered){''}elseif($Kill){'All'}else{'Part'});Engine=$Engine;Installed=$true;Running=$true;Error='';LastHandshake=$(if($Answered){(Get-Date).AddSeconds(-20)}else{$null});EngineState=$(if($Answered){'Connected'}else{'Connecting'});Started=(Get-Date).AddSeconds(-25)}
    $l=Get-YumTunnelLiveness -Tunnel $t; [pscustomobject]@{Name='VPN tunnel: Office';State=$l.Level;Text=$l.Text;StateText=$l.StateText;Action='wgdisconnect';ActionText='Disconnect';Data=$t} }
$both={ param($Wg,$App) $s=& $page $Wg $App; Update-YumVpnHero -State $s; try{ Update-YumVpnSimple -State $s }catch{ if(-not $s.Ui.BigState.Text){ throw } }; $s.Ui }

# ---- 1
Assert-That ((Get-YumTunnelReach -Tunnel (& $tunnel $true 'YUMRAM').Data) -eq 'All' -and (Get-YumTunnelReach -Tunnel (& $tunnel $false 'YUMRAM').Data) -eq 'Part' -and (Get-YumTunnelReach -Tunnel (& $tunnel $false 'WireGuard').Data) -eq 'Unknown' -and (Get-YumTunnelReach -Tunnel $null) -eq 'Unknown') 'How much a tunnel carries.'
Assert-That (@('All','Part','Unknown' | Where-Object { (Get-YumTunnelReachText -Reach $_) -match '^New connections to the internet go through this VPN and are encrypted' }).Count -eq 1) 'Only one of the three sentences says all new connections, and only about the internet.'
# YUMRAM's engine says it, not what was saved with the file (QA).
$st={ param($State,$Kill) [pscustomobject]@{State=$State;KillSwitch=$Kill} }
foreach($c in @(@('Connected',$true,$true),@('Connecting',$true,$true),@('Connected',$false,$false),@('Connecting',$false,$null),@('Stopped',$true,$null),@('Failed',$true,$null))){ Assert-That ((Get-YumEngineKillSwitch -Status (& $st $c[0] $c[1])) -eq $c[2] -and ($null -eq (Get-YumEngineKillSwitch -Status (& $st $c[0] $c[1]))) -eq ($null -eq $c[2])) ('Engine: {0}, block {1}' -f $c[0],$c[1]) }
Assert-That ($null -eq (Get-YumEngineKillSwitch -Status $null) -and $null -eq (Get-YumEngineKillSwitch -Status ([pscustomobject]@{State='Connected'}))) 'No status, or an old engine that doesn''t say: not known.'
$list=${function:Get-YumWireGuardList}; $own=${function:Get-YumOwnTunnelStatus}
foreach($c in @(@($false,'Connected',$true,'All',$true),@($true,'Connected',$false,'Unknown',$false),@($false,'Connected',$false,'Part',$false),@($true,'Connecting',$false,'Unknown',$true),@($true,'none',$null,'Unknown',$true))){
    $script:C=$c; function Get-YumWireGuardList { [pscustomobject]@{Name='yum-none';Label='Office';Server='x';Provider='';KillSwitch=$script:C[0];Engine='YUMRAM'} }; function Get-YumOwnTunnelStatus { param($Name) if($script:C[1] -ne 'none'){ [pscustomobject]@{State=$script:C[1];KillSwitch=$script:C[2];LastHandshake='';Error=''} } }
    $t=@(Get-YumWireGuardTunnels)[0]; Assert-That ((Get-YumTunnelReach -Tunnel $t) -eq $c[3] -and [bool]$t.KillSwitch -eq $c[4]) ('Saved {0}, engine {1}/{2}: {3}, kill switch {4}' -f $c[0],$c[1],$c[2],(Get-YumTunnelReach -Tunnel $t),$t.KillSwitch)
}
${function:Get-YumWireGuardList}=$list; ${function:Get-YumOwnTunnelStatus}=$own
$key="PrivateKey = {0}`nAddress = 10.7.0.2/32`n`n[Peer]`nPublicKey = {0}`nEndpoint = 192.0.2.1:51820`nAllowedIPs = {1}`n"; $k=[Convert]::ToBase64String([byte[]](1..32))
foreach($c in @(@('10.0.0.0/8',$false),@('0.0.0.0/0',$true),@('0.0.0.0/1, 128.0.0.0/1',$true),@('0.0.0.0/1',$false))){ Assert-That ([bool](ConvertFrom-YumWireGuardConfig -Text ("[Interface]`n"+($key -f $k,$c[0]))).FullTunnel -eq $c[1]) ('A file with AllowedIPs {0}: everything = {1}' -f $c[0],$c[1]) }
$u=& $both (& $tunnel $true 'YUMRAM'); Assert-That ($u.BigState.Text -eq 'You''re protected' -and $u.BigSub.Text -match 'New connections to the internet go through this VPN and are encrypted' -and $u.SumFix.Text -match '^New connections to the internet go through this VPN and are encrypted' -and $u.BigPower.Background -eq 'Success') 'Everything goes through it: protected, as before.'
foreach($e in 'YUMRAM','WireGuard'){
    $u=& $both (& $tunnel $false $e); $all=($u.BigState.Text,$u.BigSub.Text,$u.SumState.Text,$u.SumFix.Text -join ' | ')
    Assert-That ($all -notmatch '(?i)protected|everything this PC sends|New connections to the internet go') ('{0}, kill switch off: no such claim: {1}' -f $e,$all)
    Assert-That ($u.BigPower.Background -ne 'Success' -and $u.HeroIcon.Foreground -ne 'Success' -and $u.BigPowerText.Text -eq 'Disconnect') 'Not green, and it can be switched off.'
}
# An old VPN part in use (Q-127, QA): not "protected" and not green above "an IPv6 ping can go past the VPN".
$say=${function:Get-YumVpnOldEngineText}; function Get-YumVpnOldEngineText { param($Tunnel) 'An IPv6 ping can go past the VPN.' }
$u=& $both (& $tunnel $true 'YUMRAM'); ${function:Get-YumVpnOldEngineText}=$say
Assert-That ($u.BigState.Text -eq 'Connected, update needed' -and $u.SumState.Text -match '^Connected, update needed - ' -and ($u.BigState.Text+$u.BigSub.Text+$u.SumState.Text+$u.SumFix.Text) -notmatch '(?i)protected' -and $u.BigSub.Text -match 'can go past the VPN' -and $u.BigPower.Background -ne 'Success' -and $u.HeroIcon.Foreground -ne 'Success') ('An old VPN part: {0} | {1}' -f $u.BigState.Text,$u.SumState.Text)
$u=& $both (& $tunnel $false 'YUMRAM'); Assert-That ($u.BigState.Text -eq 'Connected for part of your traffic' -and $u.BigSub.Text -match 'your normal connection' -and $u.SumState.Text -match 'part of your traffic - Office$') 'It says what goes through it.'

# ---- 2
foreach($kill in $true,$false){
    $u=& $both (& $tunnel $kill 'YUMRAM' $false)
    Assert-That ($u.BigState.Text -match '^Connecting' -and $u.SumState.Text -match '^Connecting to Office$' -and $u.BigSub.Text -match 'waiting for the VPN server' -and $u.BigPower.Background -ne 'Success' -and ($u.BigSub.Text+$u.SumFix.Text) -notmatch 'encrypted') ('Not answered yet: {0} | {1}' -f $u.BigState.Text,$u.SumState.Text)
    Assert-That (($u.BigSub.Text -match 'no internet until') -eq $kill) 'With the kill switch on it says why nothing loads.'
}

# ---- Q-048 (QA): a block that is left, in both views, with and without a marker
$left=New-YumSecurityRow -Area 'Network' -Name 'Internet block left by a VPN' -State 'Warning' -Text 'Left on.' -Advice 'Press Remove the block.' -Action 'wgunblock' -ActionText 'Remove the block'
$mark=New-YumSecurityRow -Area 'Network' -Name 'VPN tunnel: Old' -State 'Warning' -Text 'Left on.' -Advice 'Press Remove the block.' -Action 'wgforget' -ActionText 'Remove the block'
$gone=New-YumSecurityRow -Area 'Network' -Name 'VPN tunnel: Old' -State 'Warning' -Text 'Removed.' -Action 'wgforget' -ActionText 'Remove from the list'
$free=New-YumSecurityRow -Area 'Network' -Name 'Free VPN (built into YUMRAM)' -State 'Warning' -Text 'x' -Action 'warpon'
$appOn=[pscustomobject]@{Name='VPN';State='Good';Text='Connected: Other VPN.';StateText='Good';Action=''}
foreach($b in $left,$mark){ foreach($more in @(@(),@($free))){ foreach($a in @($null,$appOn)){
    $s=& $page (@($b)+@($more)) $a; Update-YumVpnHero -State $s; try{ Update-YumVpnSimple -State $s }catch{ if(-not $s.Ui.BigState.Text){ throw } }; $u=$s.Ui   # the made-up label has no font
    Assert-That ($u.BigState.Text -eq 'An internet block is left' -and $u.BigPowerText.Text -eq 'Remove the block' -and $u.BigSub.Text -eq 'Left on. Press Remove the block.' -and $u.BigPower.IsEnabled -and $u.BigSub.Text -notmatch 'Press Connect') ('Simple view, {0}: {1}' -f $b.Action,$u.BigState.Text)
    Assert-That ($u.SumState.Text -eq 'An internet block is left' -and $u.HeroAct.Content -eq 'Remove the block' -and $u.HeroAct.Visibility -eq 'Visible' -and [object]::ReferenceEquals($u.HeroAct.Tag,$b) -and [string]$s['HeroAction'] -eq '') ('Detailed view, {0}: {1}' -f $b.Action,$u.SumState.Text)
} } }
Assert-That ($null -eq (Get-YumVpnBlockRow -WgRows @($gone,$free)) -and $null -eq (Get-YumVpnBlockRow -WgRows @()) -and $null -eq (Get-YumVpnBlockRow -WgRows @($mark,(& $tunnel $true 'YUMRAM')))) 'No block, or a tunnel that is on: the page is as before.'
# The button does what it says: this line's own action, once, with the button off while Windows asks.
$act=${function:Invoke-YumSecurityAction}; function Invoke-YumSecurityAction { param([hashtable]$State,[switch]$Second,[string]$Action) $script:Ran+=$(if($Action){$Action}else{[string]$State.Ui.Items.SelectedItem.Action}); if($script:Starts){ $State.Jobs=[int]$State.Jobs+1 } }
foreach($b in $left,$mark){ foreach($go in $true,$false){
    $s=& $page @($b,$free) $null; $s.Ui['Items']=[pscustomobject]@{ItemsSource=@($b,$free);SelectedItem=$null}; try{ Update-YumVpnSimple -State $s }catch{ if(-not $s.Ui.BigState.Text){ throw } }; $script:Ran=@(); $script:Starts=$go; Invoke-YumVpnBigPower -State $s
    Assert-That (($script:Ran -join ',') -eq [string]$b.Action -and $s.Ui.BigPower.IsEnabled -eq (-not $go)) ('Pressed, {0}, started {1}: {2}' -f $b.Action,$go,($script:Ran -join ','))
} }
${function:Invoke-YumSecurityAction}=$act

# ---- 3 and 4
$app=[pscustomobject]@{Name='VPN';State='Good';Text='Connected: Other VPN.';StateText='Good';Action=''}
$u=& $both @() $app; Assert-That ($u.BigState.Text -eq 'Protected by your VPN app') 'The other app is on.'
$script:Showing=$true; function Test-YumPageShowing { param($Window) $script:Showing }
$script:Jobs=@(); function Start-YumSecurityJob { param([hashtable]$State,[scriptblock]$Work,$Argument,[scriptblock]$Done,[switch]$Quiet,[string[]]$More) $script:Jobs+=[pscustomobject]@{Text=$Work.ToString();Quiet=[bool]$Quiet;Done=$Done;State=$State} }
$script:Drawn=0; function Update-YumSecurityList { param([hashtable]$State) $script:Drawn++; Update-YumVpnHero -State $State }
$script:Now='wifi|vpn'; function Get-YumNetworkSeen { $script:Now }
$s=& $page @() $app; $s.Conn='what websites saw'; Start-YumVpnNetworkLoad -State $s; Assert-That ($s.NetSeen -eq 'wifi|vpn' -and $script:Jobs.Count -eq 1 -and -not $script:Jobs[0].Quiet) 'Opening the page notes the connections.'
$script:Jobs=@(); Invoke-YumVpnLiveTick -State $s; Assert-That (-not $script:Jobs.Count -and $s.VpnApp.Count -eq 1) 'Nothing changed: nothing is read again.'
$script:Now='wifi'; $script:Showing=$false; Invoke-YumVpnLiveTick -State $s; Assert-That (-not $script:Jobs.Count) 'Another page is shown: nothing.'
$script:Showing=$true; Invoke-YumVpnLiveTick -State $s
Assert-That ($s.Ui.SumState.Text -eq 'Not connected' -and $null -eq $s.Conn -and $script:Drawn -ge 1) ('Switched off: at once no longer "protected": {0}' -f $s.Ui.SumState.Text)
Assert-That ($script:Jobs.Count -eq 2 -and @($script:Jobs | Where-Object { $_.Quiet }).Count -eq 2 -and $script:Jobs[0].Text -match 'Get-YumVpnStatus' -and $script:Jobs[1].Text -match 'New-YumWireGuardRows' -and $s.NetSeen -eq 'wifi') 'The lines are read again, quietly.'
& $script:Jobs[1].Done $s @(); Assert-That (-not $s.WgLiveBusy) 'The re-check is free again.'
$script:Jobs=@(); Invoke-YumVpnLiveTick -State $s; Assert-That (-not $script:Jobs.Count) 'Once per change.'
$script:Now=''; Invoke-YumVpnLiveTick -State $s; Assert-That (-not $script:Jobs.Count) 'Windows gives no answer: no change is assumed.'; $script:Now='wifi'
# YUMRAM's own tunnel: 30 seconds while it answers, 5 while it doesn't
$t0=[datetime]::UtcNow
foreach($c in @(@($true,30),@($false,5))){
    $s=& $page (& $tunnel $true 'YUMRAM' $c[0]) @(); $s['NetSeen']='wifi'; $script:Jobs=@()
    Invoke-YumVpnLiveTick -State $s -Now $t0; Assert-That ($script:Jobs.Count -eq 1) 'The own tunnel is read again.'
    Invoke-YumVpnLiveTick -State $s -Now $t0.AddSeconds(60); Assert-That ($script:Jobs.Count -eq 1) 'Not twice at the same time.'
    & $script:Jobs[0].Done $s @(& $tunnel $true 'YUMRAM' $c[0]); Assert-That (-not $s.WgLiveBusy) 'Done.'
    Invoke-YumVpnLiveTick -State $s -Now $t0.AddSeconds($c[1]-2); Assert-That ($script:Jobs.Count -eq 1) ('Not before {0} s.' -f $c[1])
    Invoke-YumVpnLiveTick -State $s -Now $t0.AddSeconds($c[1]); Assert-That ($script:Jobs.Count -eq 2) ('After {0} s.' -f $c[1])
}
$sp=[IO.File]::ReadAllText((Join-Path $repo 'UI\SecurityPage.ps1')); Assert-That ($sp -match 'Add_Tick\(\{param\(\$s,\$e\) try\{ Invoke-YumVpnLiveTick -State \$s\.Tag \}' -and $sp -notmatch 'st\.Window\.IsVisible') 'The page''s timer uses it.'
. (Join-Path $repo 'Core\Security.ps1'); $a=Get-YumNetworkSeen; Assert-That ($a -is [string] -and $a -eq (Get-YumNetworkSeen)) 'The real look: the same answer twice.'
'VpnPageTruthTest passed: "protected" only when everything goes through the VPN, and the page follows when something changes.'
