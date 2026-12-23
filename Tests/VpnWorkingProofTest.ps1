#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-046): "VPN working" needs proof, and an old check is never judged against a new connection.
# Made-up connections and answers; nothing is sent and no tunnel is started.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName PresentationFramework
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
. (Join-Path $repo 'UI\SecurityPage.ps1')
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$conn={ param($Org,$Ip6='',$Org6='',$Ok=$true) [pscustomobject]@{Ok=$Ok;Ip='203.0.113.7';Country='Canada';City='';Org=$Org;Ip6=$Ip6;Org6=$Org6;Dns=@();Message='no answer'} }

# 1. The verdict. Never "working" without proof.
$say={ param($C,$Reach='',$Known=$false,$Homes=@()) Get-YumVpnVerdict -Conn $C -Tunnels @('VPN') -HomeOrgs $Homes -Reach $Reach -HomeKnown $Known }
$net=& $conn 'Some Network'; $mine=@('Home ISP Inc'); $v6=& $conn 'Some Network' '2001:db8::1' 'Other Net'
$cases=@(
    @('nothing to compare with',(& $say $net),'Info','Not sure yet'),
    @('Windows gives no answer',(& $say $net 'Unknown'),'Info','Not sure yet'),
    @('another network''s provider is known, not this one''s',(& $say $net '' $false $mine),'Info','Not sure yet'),
    @('websites go through it',(& $say $net 'All'),'Good','Protected'),
    @('compared on this network',(& $say $net 'Unknown' $true $mine),'Good','Protected'),
    @('compared, but the owner is unknown now',(& $say (& $conn '') 'Unknown' $true $mine),'Info','Not sure yet'),
    @('a work VPN',(& $say $net 'None'),'Info','Not for websites'),
    @('a work VPN, compared',(& $say $net 'None' $true $mine),'Info','Not for websites'),
    @('a work VPN, websites see my own provider',(& $say (& $conn 'Home ISP Inc') 'None' $true $mine),'Info','Not for websites'),
    @('a work VPN, my own provider over IPv6 and DNS too',(& $say (& $conn 'Home ISP Inc' '2001:db8::2' 'Home ISP Inc') 'None' $true $mine),'Info','Not for websites'),
    @('part of it, websites see my own provider',(& $say (& $conn 'Home ISP Inc') 'Part' $true $mine),'Info','Part of traffic'),
    @('not known what it carries, my own provider: a leak',(& $say (& $conn 'Home ISP Inc') 'Unknown' $true $mine),'Bad','Leaking'),
    @('half the internet, compared',(& $say $net 'Part' $true $mine),'Info','Part of traffic'),
    @('IPv6 beside it, none seen',(& $say $net 'AllButIPv6'),'Good','Protected'),
    @('IPv6 beside it, seen by websites',(& $say $v6 'AllButIPv6'),'Warning','Check IPv6'),
    @('IPv6 beside it, owner unknown',(& $say (& $conn 'Some Network' '2001:db8::1' '') 'AllButIPv6'),'Warning','Check IPv6'),
    @('IPv6 beside it, the same owner',(& $say (& $conn 'Some Network' '2001:db8::1' 'Some Network') 'AllButIPv6'),'Good','Protected'),
    @('IPv6 beside it, compared: not mine',(& $say $v6 'AllButIPv6' $true $mine),'Good','Protected'),
    @('a leak stays a leak',(& $say (& $conn 'Home ISP Inc') 'All' $true $mine),'Bad','Leaking'),
    @('no answer from the check',(& $say (& $conn '' '' '' $false) 'All'),'Info','No answer')
)
foreach($c in $cases){ $v=$c[1]; Assert-That ($v.State -eq $c[2] -and $v.StateText -eq $c[3] -and (($v.Text -match 'VPN working') -eq ($c[2] -eq 'Good')) -and $v.Text -notmatch '\.\.') ('{0}: {1} / {2} / {3}' -f $c[0],$v.State,$v.StateText,$v.Text) }
$row={ param($Reach,$C=$net) @(New-YumVpnRows -Place $null -Tunnels @('VPN') -Conn $C -Reach $Reach | Where-Object { $_.Name -eq 'What websites see' })[0] }
Assert-That ((& $row 'Unknown').Advice -match '^To find out: disconnect the VPN') 'Not sure: it says how to find out.'
Assert-That ((& $row 'None').Advice -match 'work or school VPN' -and (& $row 'AllButIPv6' $v6).Advice -match 'IPv6 or leak protection' -and (& $row 'All').Advice -match '^Check again after') 'The advice fits the answer.'

# 2. "This network was checked without a VPN" is about this network only, and only in memory.
$script:Sig='home'; function Get-YumRealNetworkSig { param([object[]]$Adapters=$null) $script:Sig }
Assert-That (-not (Test-YumVpnHomeKnown)) 'Not checked yet.'
Assert-That (Test-YumVpnHomeKnown -Remember) 'Checked now.'
$script:Sig='cafe'; Assert-That (-not (Test-YumVpnHomeKnown)) 'Another network: not known.'
$script:Sig=''; Assert-That (-not (Test-YumVpnHomeKnown -Remember) -and -not (Test-YumVpnHomeKnown)) 'No network: never known.'
$script:Sig='home'; Assert-That (-not (Test-YumVpnHomeKnown)) 'And nothing is left over.'

# 3. The button, with the page's real code. The background job runs in-line.
$script:Now='wifi'; $script:During=''; $script:Tun=@(); $script:Reach=''; $script:Answer=& $conn 'Home ISP Inc'; $script:Kept=[pscustomobject]@{HomeOrgs=@();HomeDns=@();WarnedWifi=@('Cafe')}
function Get-YumNetworkSeen { $script:Now }
function Get-YumPublicConnection { if($script:During){ $script:Now=$script:During; $script:During='' }; $script:Answer }
function Get-YumVpnTunnels { $script:Tun }
function Get-YumVpnWebReach { $script:Reach }
function Get-YumVpnStatus { param($Conn) @() }
function Get-YumNetworkPlace { $null }
$realRead=${function:Get-YumVpnState}; $realSave=${function:Save-YumVpnState}   # used again in part 4
function Get-YumVpnState { $script:Kept }
function Save-YumVpnState { param($State) $script:Kept=$State }
function Update-YumSecurityList { param([hashtable]$State) }
function Start-YumSecurityJob { param([hashtable]$State,[scriptblock]$Work,$Argument,[scriptblock]$Done,[switch]$Quiet,[string[]]$More) $r=& $Work $Argument; & $Done $State $r }
$st=@{Mode='Vpn';Ui=@{Details=[pscustomobject]@{Text=''};Items=[pscustomobject]@{SelectedItem=$null;ItemsSource=$null}};Net=@();VpnApp=@();Conn=$null;Message='';Jobs=0}
$look={ @($st.Net | Where-Object { $_.Name -eq 'What websites see' })[0].StateText }
$press={ Invoke-YumSecurityAction -State $st -Action 'vpncheck'; & $look }
$st.Ui.Items.SelectedItem=[pscustomobject]@{Name='What websites see';Action='vpncheck';Data=$null}
# VPN first, never checked without it: not sure.
$script:Now='wifi|vpn'; $script:Tun=@('VPN'); $script:Reach='Unknown'; $script:Answer=& $conn 'Some Network'
$r=& $press; Assert-That ($r -eq 'Not sure yet' -and -not @($script:Kept.HomeOrgs).Count) ('VPN on, never compared: {0}' -f $r)
# Off, check, on, check: now it knows.
$script:Now='wifi'; $script:Tun=@(); $script:Reach=''; $script:Answer=& $conn 'Home ISP Inc'
$r=& $press; Assert-That ($r -eq 'Not hidden' -and @($script:Kept.HomeOrgs) -contains 'Home ISP Inc' -and @($script:Kept.WarnedWifi) -contains 'Cafe') ('Without the VPN: {0}' -f $r)
Assert-That (@($script:Kept.PSObject.Properties.Name).Count -eq 3) 'Nothing new is saved.'
# The VPN goes on: opening the page again must not judge the old answer.
$script:Now='wifi|vpn'; $script:Tun=@('VPN'); $script:Reach='Unknown'
Start-YumVpnNetworkLoad -State $st; $r=& $look; Assert-That ($r -eq 'Not checked' -and $null -eq $st.Conn) ('Old answer, new connection: {0}' -f $r)
$script:Answer=& $conn 'Some Network'; $r=& $press; Assert-That ($r -eq 'Protected') ('Compared on this network: {0}' -f $r)
Start-YumVpnNetworkLoad -State $st; $r=& $look; Assert-That ($r -eq 'Protected' -and $null -ne $st.Conn) 'Nothing changed: the answer stays.'
# Another network with the VPN on.
$script:Now='cafe|vpn'; $script:Sig='cafe'; $r=& $press; Assert-That ($r -eq 'Not sure yet') ('Another network: {0}' -f $r)
# The VPN goes off in the middle of the check.
$script:Tun=@(); $script:Kept=[pscustomobject]@{HomeOrgs=@();HomeDns=@();WarnedWifi=@()}; $script:During='cafe'; $script:Answer=& $conn 'VPN Company'
$r=& $press; Assert-That ($r -eq 'Not checked' -and $st.Ui.Details.Text -match 'changed during the check' -and -not @($script:Kept.HomeOrgs).Count) ('Changed during the check: {0}, and the VPN''s company is not taken for yours' -f $r)
# 4. "Nothing is kept except the names of your own provider and DNS" (D-041): the same button with the real saving and the log on.
# Everything YUMRAM wrote is read afterwards: no address, no country, no other name.
$box=Join-Path ([IO.Path]::GetTempPath()) ('yum-kept-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($box); $wasDir=$script:Yum.ConfigDirectory; $wasFile=$script:Yum.ConfigFile
try{
    ${function:Get-YumVpnState}=$realRead; ${function:Save-YumVpnState}=$realSave; $script:Yum.ConfigDirectory=$box; $script:Yum.ConfigFile=Join-Path $box 'config.json'; $script:Yum.Config.Logging=$true
    $script:Now='wifi'; $script:During=''; $script:Tun=@(); $script:Reach=''; $script:Answer=& $conn 'Home ISP Inc' '2001:db8::77' 'Home ISP v6'
    $script:Answer.Dns=@([pscustomobject]@{Ip='198.51.100.53';Org='Home DNS Co'},[pscustomobject]@{Ip='8.8.8.8';Org='Google LLC'})
    [void](& $press); $script:Tun=@('VPN'); $script:Now='wifi|vpn'; $script:Answer=& $conn 'VPN Company'; [void](& $press); [void](Save-YumConfig)
    $kept=Get-YumVpnState; Assert-That ((@($kept.HomeOrgs) -join ',') -eq 'Home ISP Inc,Home ISP v6' -and (@($kept.HomeDns) -join ',') -eq 'Home DNS Co') ('Kept: {0} / {1}' -f (@($kept.HomeOrgs) -join ','),(@($kept.HomeDns) -join ','))
    $all=(@(Get-ChildItem -LiteralPath $box -File -Recurse | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"); Assert-That ($all.Contains('Home ISP Inc')) 'What was written is read here.'
    foreach($x in '203.0.113.7','2001:db8::77','198.51.100.53','Canada','Google LLC','VPN Company'){ Assert-That (-not $all.Contains($x)) ('Only the names of your own provider and DNS are kept, but this was written too: '+$x) }
}finally{ $script:Yum.Config.Logging=$false; $script:Yum.ConfigDirectory=$wasDir; $script:Yum.ConfigFile=$wasFile; Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue }
'VpnWorkingProofTest passed: {0} verdicts, and the button from "not sure" to "protected".' -f $cases.Count
