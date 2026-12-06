#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.19.2: VPN check (user: "what are we doing about VPN?"). YUMRAM does not run VPN servers - your VPN (Proton,
# Mullvad, WireGuard, any other) does that. YUMRAM checks it actually protects you:
#  * what websites see (your public IP's country, city and network owner) - asked from Mullvad's public connection
#    check (am.i.mullvad.net, works for any VPN) only when you press the button;
#  * a leak: VPN connected but websites still see your own internet provider (remembered from a check without VPN);
#  * the network you are on: open Wi-Fi (no password) without a VPN gets a warning, once per network;
#  * one click to open your VPN app (Mullvad: connect directly with its own command-line tool).

$script:YumVpnCheckUrl='https://am.i.mullvad.net/json'
$script:YumVpnFullTestUrl='https://mullvad.net/en/check'

function Get-YumVpnStatePath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'vpn-state.json') }

function Get-YumVpnState {
    try{ $p=Get-YumVpnStatePath; if([IO.File]::Exists($p)){ return (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json) } }catch{}
    return [pscustomobject]@{HomeOrgs=@();WarnedWifi=@()}
}

function Save-YumVpnState {
    param($State)
    try{ ($State | ConvertTo-Json -Depth 3) | Set-Content -LiteralPath (Get-YumVpnStatePath) -Encoding UTF8 }catch{}
}

function Get-YumVpnTunnels {
    # Connected VPN adapters (any brand), same rule as the Security check.
    $up=@()
    try{
        foreach($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){
            if($n.OperationalStatus -ne 'Up'){continue}
            $t=('{0} {1}' -f $n.Name,$n.Description)
            if($n.NetworkInterfaceType -eq 'Ppp' -or $t -match '(?i)\b(vpn|yumram|wireguard|wintun|openvpn|tap-windows|proton|nordlynx|mullvad|expressvpn|surfshark|windscribe)\b'){ $up+=[string]$n.Description }
        }
    }catch{}
    return @($up | Select-Object -Unique)
}

function ConvertFrom-YumWlanInterfaces {
    # "netsh wlan show interfaces" text -> @{Ssid;Authentication;Connected}. Pure text, used by the tests.
    param([string[]]$Lines)
    $o=[ordered]@{Ssid='';Authentication='';Connected=$false}
    foreach($l in $Lines){
        if($l -match '^\s*SSID\s*:\s*(.*)$'){ $o.Ssid=$Matches[1].Trim() }
        elseif($l -match '^\s*Authentication\s*:\s*(.*)$'){ $o.Authentication=$Matches[1].Trim() }
        elseif($l -match '^\s*State\s*:\s*(.*)$'){ $o.Connected=($Matches[1].Trim() -match '^(?i)connected') }
    }
    return [pscustomobject]$o
}

function Get-YumNetworkPlace {
    # The network you are on now: Wi-Fi name, whether it needs a password, Public/Private in Windows.
    $prof=$null; try{ $prof=Get-NetConnectionProfile -ErrorAction Stop | Where-Object { $_.IPv4Connectivity -eq 'Internet' -or $_.IPv6Connectivity -eq 'Internet' } | Select-Object -First 1 }catch{}
    $w=[pscustomobject]@{Ssid='';Authentication='';Connected=$false}
    try{ $out=@(& netsh.exe wlan show interfaces 2>$null); if($LASTEXITCODE -eq 0 -or $out.Count){ $w=ConvertFrom-YumWlanInterfaces -Lines $out } }catch{}
    # Windows 11 hides live Wi-Fi details unless Location is on. The saved profile of the connected network says the
    # same (password or open) without Location, so use it then.
    if(-not $w.Connected){
        try{
            $wifiIf=@([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object { $_.OperationalStatus -eq 'Up' -and $_.NetworkInterfaceType -eq 'Wireless80211' } | ForEach-Object { $_.Name })
            $wp=$null; try{ $wp=Get-NetConnectionProfile -ErrorAction Stop | Where-Object { $wifiIf -contains $_.InterfaceAlias } | Select-Object -First 1 }catch{}
            if($wp -and [string]$wp.Name -and [string]$wp.Name -notmatch '"'){
                $lines=@(& netsh.exe wlan show profile ('name="{0}"' -f $wp.Name) 2>$null)
                $auths=@($lines | Where-Object { $_ -match '^\s*Authentication\s*:\s*(.+)$' } | ForEach-Object { ($_ -split ':',2)[1].Trim() })
                if($auths.Count){ $w=[pscustomobject]@{Ssid=[string]$wp.Name;Authentication=$(if(@($auths | Where-Object { $_ -notmatch '^(?i)open$' }).Count){$auths[0]}else{'Open'});Connected=$true}; $prof=$wp }
            }
        }catch{}
    }
    $open=($w.Connected -and $w.Authentication -match '^(?i)open$')
    return [pscustomobject]@{Name=$(if($w.Connected -and $w.Ssid){$w.Ssid}elseif($prof){[string]$prof.Name}else{''});Wifi=[bool]$w.Connected;Open=$open;Authentication=[string]$w.Authentication;Category=$(if($prof){[string]$prof.NetworkCategory}else{''});Online=($null -ne $prof)}
}

function Get-YumPublicConnection {
    # What websites see. Only on request; asks Mullvad's public check (no account, works with any VPN).
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    try{
        $r=Invoke-RestMethod -Uri $script:YumVpnCheckUrl -Headers @{'User-Agent'='YUMRAM-PC-care'} -TimeoutSec 15
        return [pscustomobject]@{Ok=$true;Ip=[string]$r.ip;Country=[string]$r.country;City=[string]$r.city;Org=[string]$r.organization;MullvadExit=[bool]$r.mullvad_exit_ip;Blacklisted=$(try{[bool]$r.blacklisted.blacklisted}catch{$false});Message=''}
    }catch{ return [pscustomobject]@{Ok=$false;Ip='';Country='';City='';Org='';MullvadExit=$false;Blacklisted=$false;Message=('No answer from the connection check ({0}).' -f $_.Exception.Message)} }
}

function Get-YumVpnVerdict {
    # Pure logic (tested): turns a connection check into a row state and a sentence.
    param($Conn,[string[]]$Tunnels,[string[]]$HomeOrgs)
    if(-not $Conn.Ok){ return [pscustomobject]@{State='Info';StateText='No answer';Text=$Conn.Message;Leak=$false} }
    $where=(@($Conn.City,$Conn.Country) | Where-Object { $_ }) -join ', '
    $seen=('Websites see you in {0}, on the network of {1}.' -f $(if($where){$where}else{'an unknown place'}),$(if($Conn.Org){$Conn.Org}else{'an unknown provider'}))
    $isHome=@($HomeOrgs | Where-Object { $_ -and $_ -eq $Conn.Org }).Count -gt 0
    if(@($Tunnels).Count){
        if($isHome){ return [pscustomobject]@{State='Bad';StateText='Leaking';Text=('Your VPN is connected, but websites still see your own internet provider ({0}). Your traffic is not going through the VPN.' -f $Conn.Org);Leak=$true} }
        return [pscustomobject]@{State='Good';StateText='Protected';Text=('VPN working. {0}' -f $seen);Leak=$false}
    }
    return [pscustomobject]@{State='Info';StateText='Not hidden';Text=('No VPN: {0} That is your real connection.' -f $seen);Leak=$false}
}

function Get-YumVpnApp {
    # The VPN app to open (and Mullvad's command-line tool to connect directly).
    $c=@(
        @{Name='Proton VPN';Exe=(Join-Path $env:ProgramFiles 'Proton\VPN\ProtonVPN.Launcher.exe');Cli=''}
        @{Name='Mullvad VPN';Exe=(Join-Path $env:ProgramFiles 'Mullvad VPN\Mullvad VPN.exe');Cli=(Join-Path $env:ProgramFiles 'Mullvad VPN\resources\mullvad.exe')}
        @{Name='WireGuard';Exe=(Join-Path $env:ProgramFiles 'WireGuard\wireguard.exe');Cli=''}
    )
    foreach($a in $c){ if([IO.File]::Exists($a.Exe)){ return [pscustomobject]@{Name=$a.Name;Exe=$a.Exe;Cli=$(if($a.Cli -and [IO.File]::Exists($a.Cli)){$a.Cli}else{''})} } }
    return $null
}

function New-YumVpnRows {
    # Rows for the Security page's Network area (besides the VPN row from Get-YumVpnStatus).
    param($Place,[string[]]$Tunnels,$Conn=$null,[string[]]$HomeOrgs=@())
    $rows=@()
    if($Place -and $Place.Online){
        $kind=if($Place.Wifi){ if($Place.Open){'open Wi-Fi - no password'}else{'Wi-Fi with a password'} }else{'wired / other network'}
        $st=if($Place.Open -and -not @($Tunnels).Count){'Warning'}else{'Good'}
        $txt=('{0}: {1}{2}' -f $(if($Place.Name){$Place.Name}else{'This network'}),$kind,$(if($Place.Category -eq 'Public'){' • Windows treats it as public (other devices cannot see this PC)'}else{''}))
        $adv=if($st -eq 'Warning'){'Anyone nearby can read traffic on an open Wi-Fi. Connect your VPN before you sign in anywhere.'}else{'Fine. On cafés, hotels and airports'' Wi-Fi, connect your VPN.'}
        $rows+=New-YumSecurityRow -Area 'Network' -Name 'This network' -State $st -Text $txt -Advice $adv -StateText $(if($st -eq 'Warning'){'Open Wi-Fi'}else{'Good'})
    }
    if($null -eq $Conn){
        $rows+=New-YumSecurityRow -Area 'Network' -Name 'What websites see' -State 'Info' -Text 'Press "Check my connection" to see the country and provider websites see - and whether your VPN leaks.' -Advice ('YUMRAM asks Mullvad''s public connection check (it works with any VPN; nothing about you is kept). For a full DNS leak test, open the check in your browser.') -Action 'vpncheck' -ActionText 'Check my connection' -StateText 'Not checked'
    } else {
        $v=Get-YumVpnVerdict -Conn $Conn -Tunnels $Tunnels -HomeOrgs $HomeOrgs
        $adv=if($v.Leak){'Disconnect and connect the VPN again; turn on its Kill switch so nothing goes out when the VPN drops. Then check again.'}elseif($v.State -eq 'Good'){'Turn on Kill switch in your VPN app (it blocks the internet if the VPN drops). For a full DNS leak test, open the check in your browser.'}else{'Connect your VPN and check again to compare.'}
        $rows+=New-YumSecurityRow -Area 'Network' -Name 'What websites see' -State $v.State -Text $v.Text -Advice $adv -Action 'vpncheck' -ActionText 'Check again' -StateText $v.StateText -Data $Conn
    }
    return $rows
}
