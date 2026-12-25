#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 251): on open Wi-Fi YUMRAM connects by itself only a VPN that carries all traffic. If there is none it
# connects nothing and says why. Made-up VPNs only; nothing is connected and nothing is asked of Windows here.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# 1. what a file carries, read when it is added (made-up keys: 32 bytes of the same letter)
$key=[Convert]::ToBase64String([byte[]](1..32 | ForEach-Object { 65 }))
function New-Config([string]$Allowed){ @('[Interface]',"PrivateKey = $key",'Address = 10.9.0.2/32','[Peer]',"PublicKey = $key",'Endpoint = vpn.example.org:51820',"AllowedIPs = $Allowed") -join "`r`n" }
foreach($c in @(@('0.0.0.0/0, ::/0','All'),@('0.0.0.0/1, 128.0.0.0/1, ::/0','All'),@('10.0.0.0/8','Part'),@('10.0.0.0/8, ::/0','Part'),@('192.168.50.0/24, fd00::/8','Part'))){
    $i=ConvertFrom-YumWireGuardConfig -Text (New-Config $c[0])
    Assert-That ($i.Valid) ('The made-up file with "{0}" is a usable one: {1}' -f $c[0],($i.Problems -join '; '))
    Assert-That ([string]$i.Carries -eq $c[1]) ('A file with AllowedIPs "{0}" carries: {1}. Got: {2}' -f $c[0],$c[1],$i.Carries)
}

# 2. what is saved in the list, and what an entry from before says
Assert-That ((Get-YumVpnEntryCarries -Entry ([pscustomobject]@{Name='a';Provider='';Carries='All'})) -eq 'All') 'A saved "All" is read.'
Assert-That ((Get-YumVpnEntryCarries -Entry ([pscustomobject]@{Name='a';Provider='';Carries='Part'})) -eq 'Part') 'A saved "Part" is read.'
Assert-That ((Get-YumVpnEntryCarries -Entry ([pscustomobject]@{Name='a';Provider='Example VPN'})) -eq '') 'An entry from before, with nothing saved: not known.'
Assert-That ((Get-YumVpnEntryCarries -Entry ([pscustomobject]@{Name='a';Provider='Example VPN';Carries='yes'})) -eq '') 'Anything else in that place: not known.'
Assert-That ((Get-YumVpnEntryCarries -Entry ([pscustomobject]@{Name='a';Provider='YUMRAM free VPN (Cloudflare WARP)'})) -eq 'All') 'The free VPN''s file is written by YUMRAM itself, so it counts as all without the saved line.'
$freeFile=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\YumVpn.ps1'))
Assert-That ($freeFile.Contains("('AllowedIPs = 0.0.0.0/0'+")) 'The free VPN''s file names every IPv4 address.'
$wg=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\WireGuard.ps1'))
Assert-That ($wg -match "Added=\(Get-Date\)\.ToString\('o'\);Carries=\`$carries\}") 'A newly added VPN gets the line saved with it.'
Assert-That ($wg.Contains('AutoCarries=(Get-YumVpnEntryCarries -Entry $t)}')) 'The list of VPNs hands the saved line on.'

# 3. the choice
$part=[pscustomobject]@{Name='work';Label='Work';Installed=$true;Running=$false;AutoCarries='Part'}
$part2=[pscustomobject]@{Name='school';Label='School';Installed=$true;Running=$false;AutoCarries='Part'}
$full=[pscustomobject]@{Name='home';Label='Home';Installed=$true;Running=$false;AutoCarries='All'}
$unknown=[pscustomobject]@{Name='old';Label='Old one';Installed=$true;Running=$false;AutoCarries=''}
$c=Get-YumVpnAutoChoice -Tunnels @($part,$full)
Assert-That ($null -ne $c.Tunnel -and [string]$c.Tunnel.Name -eq 'home' -and -not $c.Why) 'Two VPNs, the partial one first: the one that carries all is chosen.'
$c=Get-YumVpnAutoChoice -Tunnels @($part)
Assert-That ($null -eq $c.Tunnel -and $c.Why -eq 'One' -and $c.Label -eq 'Work') 'Only a partial one: nothing is chosen, and the reason names it.'
$c=Get-YumVpnAutoChoice -Tunnels @($part,$part2)
Assert-That ($null -eq $c.Tunnel -and $c.Why -eq 'Several') 'Several partial ones: nothing is chosen.'
$c=Get-YumVpnAutoChoice -Tunnels @($unknown)
Assert-That ($null -eq $c.Tunnel -and $c.Why -eq 'Unknown') 'An entry without the information: nothing is chosen, YUMRAM can''t tell.'
$c=Get-YumVpnAutoChoice -Tunnels @($part,$unknown)
Assert-That ($null -eq $c.Tunnel -and $c.Why -eq 'Unknown') 'A partial one and one without the information: nothing is chosen.'
$c=Get-YumVpnAutoChoice -Tunnels @($unknown,$full)
Assert-That ($null -ne $c.Tunnel -and [string]$c.Tunnel.Name -eq 'home') 'One that carries all is chosen even behind one without the information.'
$c=Get-YumVpnAutoChoice -Tunnels @()
Assert-That ($null -eq $c.Tunnel -and -not $c.Why) 'No VPN at all: nothing to choose and no reason to give.'
Assert-That ($wg.Contains('$t=(Get-YumVpnAutoChoice -Tunnels @(Get-YumWireGuardTunnels | Where-Object { $_.Installed })).Tunnel')) 'Connecting by itself uses this choice.'

# 4. the three notices, word for word
$w='Example Cafe'
Assert-That ((Get-YumOpenWifiNoFullText -Wifi $w -Why 'One' -Label 'Work') -eq '"Example Cafe" is an open Wi-Fi (no password), and no VPN is on. Your VPN (Work) carries only part of your traffic, so YUMRAM didn''t connect it. Anyone nearby can read what is not encrypted. Click to open the VPN page.') 'The notice for one partial VPN.'
Assert-That ((Get-YumOpenWifiNoFullText -Wifi $w -Why 'Several') -eq '"Example Cafe" is an open Wi-Fi (no password), and no VPN is on. Your VPNs carry only part of your traffic, so YUMRAM didn''t connect one. Anyone nearby can read what is not encrypted. Click to open the VPN page.') 'The notice for several partial VPNs.'
Assert-That ((Get-YumOpenWifiNoFullText -Wifi $w -Why 'Unknown') -eq '"Example Cafe" is an open Wi-Fi (no password), and no VPN is on. YUMRAM can''t tell whether your VPN carries all of your traffic, so it didn''t connect it. Anyone nearby can read what is not encrypted. Click to open the VPN page.') 'The notice when YUMRAM can''t tell.'
Assert-That ((Get-YumOpenWifiNoFullText -Wifi $w -Why '') -eq '') 'No reason, no such notice.'

# 5. the watcher's last step: the notice comes, and the log never holds the Wi-Fi's name
$script:said=New-Object Collections.Generic.List[string]; $script:titles=New-Object Collections.Generic.List[string]; $script:log=New-Object Collections.Generic.List[string]
function Write-YumLog { param([string]$Message) $script:log.Add($Message) }
function Show-YumTrayNotice { param([string]$Title,[string]$Text,[switch]$Warning,[string]$OnClick) $script:titles.Add($Title); $script:said.Add($Text) }
function Show-YumToast { param([string]$Text,[string]$Kind,[double]$Seconds) }
function Get-YumVpnState { [pscustomobject]@{HomeOrgs=@();HomeDns=@();WarnedWifi=@()} }
function Save-YumVpnState { param($State) }
function Get-YumOpenVpnPageState { $null }
$place=[pscustomobject]@{Name=$w;Open=$true}
foreach($k in @(@('One','Work','Your VPN (Work) carries only part of your traffic','carries only part of the traffic'),@('Several','','Your VPNs carry only part of your traffic','carries only part of the traffic'),@('Unknown','','YUMRAM can''t tell whether your VPN carries all of your traffic','could not tell'))){
    $script:said.Clear(); $script:titles.Clear(); $script:log.Clear()
    Complete-YumOpenWifiWatch -Sig 'sig' -Result ([pscustomobject]@{Place=$place;VpnUp=$false;Part=$false;Game=$false;Tried=$false;Tunnel=$null;Ok=$false;Off=$false;NoFull=$k[0];NoFullLabel=$k[1]})
    Assert-That ($script:said.Count -eq 1 -and $script:titles[0] -eq 'YUMRAM - open Wi-Fi') ('One notice with the open Wi-Fi title ({0}).' -f $k[0])
    Assert-That ($script:said[0] -eq (Get-YumOpenWifiNoFullText -Wifi $w -Why $k[0] -Label $k[1]) -and $script:said[0].Contains($k[2])) ('The notice says why nothing was connected ({0}). Got: {1}' -f $k[0],$script:said[0])
    Assert-That ($script:log.Count -eq 1 -and $script:log[0].StartsWith('Warned: this PC joined an open Wi-Fi network (no password) with no VPN on.') -and $script:log[0].Contains($k[3])) ('The log says it too ({0}). Got: {1}' -f $k[0],($script:log -join ' // '))
    Assert-That (@($script:log | Where-Object { $_.Contains('Example') -or $_.Contains('Cafe') -or $_.Contains('Work') }).Count -eq 0) 'The log holds neither the Wi-Fi''s name nor the VPN''s.'
}
# without the reason the notice and the log line are the ones from before
$script:said.Clear(); $script:log.Clear()
Complete-YumOpenWifiWatch -Sig 'sig' -Result ([pscustomobject]@{Place=$place;VpnUp=$false;Part=$false;Game=$false;Tried=$false;Tunnel=$null;Ok=$false;Off=$false;NoFull='';NoFullLabel=''})
Assert-That ($script:said[0] -eq '"Example Cafe" is an open Wi-Fi (no password) and no VPN is on. Anyone nearby can read what is not encrypted - connect your VPN first. Click to open the VPN page, then press Connect.') 'With no VPN at all the notice is as before.'
Assert-That ($script:log[0] -eq 'Warned: this PC joined an open Wi-Fi network (no password) with no VPN on.') 'And so is the log line.'

# 6. the page: the watcher asks for the choice before it connects; the row and the tooltip say the rule
$page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1')); $xaml=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml'))
Assert-That ($page -match '(?s)\$pick=Get-YumVpnAutoChoice -Tunnels @\(Get-YumWireGuardTunnels \| Where-Object \{ \$_\.Installed \}\).{0,400}if\(\$null -eq \$pick\.Tunnel -and \$pick\.Why\)\{ \$o\.NoFull=\[string\]\$pick\.Why; \$o\.NoFullLabel=\[string\]\$pick\.Label; return \$o \}.{0,400}\$t=Invoke-YumWireGuardAutoConnect') 'The watcher stops with the reason before anything is connected.'
Assert-That ($page.Contains('$own={ $null -ne $pick.Tunnel }')) 'The notice about a waiting game comes only when a VPN would have connected.'
Assert-That ($wg.Contains('On, but YUMRAM can''''t tell whether your VPN carries all of your traffic. So on open Wi-Fi it warns you and doesn''''t connect by itself.') -and -not $wg.Contains('whether your VPN carries all of your traffic. YUMRAM only warns')) 'The row says it in a way that reads one way only when YUMRAM can''t tell what the VPN carries.'
Assert-That ($wg.Contains('On, but no VPN here carries all of your traffic. So on open Wi-Fi it warns you and doesn''''t connect by itself.') -and -not $wg.Contains('all of your traffic. YUMRAM only warns')) 'The row "Connect on open Wi-Fi" says when no VPN here carries all.'
Assert-That ($xaml.Contains('ToolTip="Cafés, hotels and airports: when you join a Wi-Fi without a password, YUMRAM connects a VPN for you if you have one that carries all of your traffic. ')) 'The switch''s tooltip starts with the rule.'

Write-Host 'VpnAutoChoiceTest: PASS'
