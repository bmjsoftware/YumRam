#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.5: your own VPN tunnel (user: "develop our own ... vpn").
#
# Why it works this way (research, December 2026):
#   - A VPN needs servers (~$380 a month per 5 TB server plus addresses); free VPNs pay for that with ads or by selling
#     your data. So YUMRAM does not run servers. Besides its free VPN it connects a WireGuard config you bring
#     (from any VPN provider or your own server).
#   - WireGuard for Windows (wireguard.com, open source) does the encryption. YUMRAM drives it with its documented
#     commands: "wireguard /installtunnelservice <file.conf>" (tunnel name = file name, service
#     "WireGuardTunnel$<name>") and "/uninstalltunnelservice <name>"; the service is controlled like any service.
#   - Adding a tunnel asks for administrator once. The config (with its private key) is kept in
#     %ProgramData%\YUMRAM\WireGuard, readable only by SYSTEM and administrators. This Windows account gets the right to
#     start and stop that one tunnel service, so Connect / Disconnect and auto-connect on open Wi-Fi need no prompt.
#   - Kill switch: WireGuard blocks untunneled traffic while a full tunnel (AllowedIPs 0.0.0.0/0 or ::/0, one peer) is
#     up. YUMRAM shows whether a config has it. PreUp/PostUp scripts run as SYSTEM; configs with them are refused.
#   - The private key is never shown, logged or copied anywhere else; tunnel details kept in wireguard-tunnels.json
#     are only name, server, kill switch and date.

function Test-YumAllowedIpsFull {
    # 5.28.8: true when the prefixes (AllowedIPs entries such as "0.0.0.0/1") together cover every IPv4 (or IPv6) address.
    param([string[]]$Allowed,[ValidateSet(4,6)][int]$Family)
    $bits=$(if($Family -eq 4){32}else{128}); $iv=New-Object System.Collections.ArrayList
    foreach($a in @($Allowed)){
        $parts=([string]$a).Trim().Split('/'); $ip=$null
        if(-not [Net.IPAddress]::TryParse($parts[0],[ref]$ip)){ continue }
        if(($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) -ne ($Family -eq 4)){ continue }
        $len=$bits; if($parts.Count -gt 1){ $len=0; if(-not [int]::TryParse($parts[1],[ref]$len) -or $len -lt 0 -or $len -gt $bits){ continue } }
        $b=$ip.GetAddressBytes(); [array]::Reverse($b); $v=New-Object System.Numerics.BigInteger (,[byte[]]($b+[byte]0))
        $size=[System.Numerics.BigInteger]::Pow(2,$bits-$len); $start=$v-($v % $size)
        [void]$iv.Add([pscustomobject]@{Start=$start;End=$start+$size})
    }
    $cur=[System.Numerics.BigInteger]::Zero
    foreach($r in @($iv | Sort-Object Start)){ if($r.Start -gt $cur){ return $false }; if($r.End -gt $cur){ $cur=$r.End } }
    return ($iv.Count -gt 0 -and $cur -ge [System.Numerics.BigInteger]::Pow(2,$bits))
}

function Find-YumWireGuard {
    foreach($p in @((Join-Path $env:ProgramFiles 'WireGuard\wireguard.exe'),(Join-Path ${env:ProgramFiles(x86)} 'WireGuard\wireguard.exe'))){ if($p -and [IO.File]::Exists($p)){ return $p } }
    return $null
}

function ConvertFrom-YumWireGuardConfig {
    # Checks a wg-quick config. Returns what it does - never the keys. Pure text (tests use it).
    # 5.28.4 (GitHub #14): the problems come from Test-YumWgConfigText, the strict check the administrator helper
    # runs again on the exact text it installs.
    param([string]$Text)
    $sec=''; $peers=0; $iface=@{}; $allowed=@(); $endpoint=''
    foreach($raw in ([string]$Text -split "`r?`n")){
        $l=($raw -replace '#.*$','').Trim(); if(-not $l){ continue }
        if($l -match '^\[\s*(\w+)\s*\]$'){ $sec=$Matches[1].ToLowerInvariant(); if($sec -eq 'peer'){ $peers++ }; continue }
        if($l -notmatch '^([A-Za-z]+)\s*=\s*(.*)$'){ continue }
        $k=$Matches[1].ToLowerInvariant(); $v=$Matches[2].Trim()
        if($sec -eq 'interface'){ $iface[$k]=$v }
        elseif($sec -eq 'peer'){
            if($k -eq 'allowedips'){ $allowed+=@($v -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
            elseif($k -eq 'endpoint' -and -not $endpoint){ $endpoint=$v }
        }
    }
    $problems=@(Test-YumWgConfigText -Text $Text)
    # 5.28.8: everything goes through the tunnel when AllowedIPs cover every address (0.0.0.0/1 + 128.0.0.0/1 too), the same
    # rule as YUMRAM's own engine (VpnTunnel.cs HasAllowed). WireGuard's own app turns its kill switch on only for an exact
    # /0 and one peer, so that case keeps its own rule.
    $zero=(@($allowed | Where-Object { $_ -in '0.0.0.0/0','::/0' }).Count -gt 0)
    $full4=[bool](Test-YumAllowedIpsFull -Allowed $allowed -Family 4); $full6=[bool](Test-YumAllowedIpsFull -Allowed $allowed -Family 6)
    $full=($full4 -or $full6)
    $server=($endpoint -replace ':\d+$','')
    $provider=if($server -match '(?i)cloudflareclient\.com' -or $Text -match '(?im)^#.*\bCloudflare WARP'){'YUMRAM free VPN (Cloudflare WARP)'}elseif($server -match '(?i)protonvpn|proton\.me'){'Proton VPN'}elseif($server -match '(?i)mullvad'){'Mullvad'}elseif($Text -match '(?im)^#.*\bProton'){'Proton VPN'}elseif($Text -match '(?im)^#.*\bMullvad'){'Mullvad'}else{''}
    $o=[pscustomobject]@{Valid=($problems.Count -eq 0);Problems=@($problems);Endpoint=$endpoint;Server=$server;Address=[string]$iface['address'];Dns=[string]$iface['dns'];FullTunnel=$full;KillSwitch=$(if((Get-Command Get-YumVpnEngine -ErrorAction SilentlyContinue) -and (Get-YumVpnEngine) -eq 'YUMRAM'){$full}else{($zero -and $peers -eq 1)});Peers=$peers;Provider=$provider}
    # 5.29.3 (line 251): does it carry all traffic? All of IPv4, and IPv6 is carried too or blocked beside it (the block is on).
    Add-Member -InputObject $o -NotePropertyName Carries -NotePropertyValue $(if($full4 -and ($full6 -or [bool]$o.KillSwitch)){'All'}else{'Part'})
    Add-Member -InputObject $o -NotePropertyName Full4 -NotePropertyValue $full4; Add-Member -InputObject $o -NotePropertyName Full6 -NotePropertyValue $full6
    return $o
}

function Test-YumWgConfigText {
    # 5.28.4 (GitHub #14): the strict check of a WireGuard config. The SAME text is in Core\WireGuard.ps1 (checked before
    # Windows asks) and Core\Admin\VpnAdmin.ps1 (checked again as administrator, on the exact text that is installed);
    # Tests\VpnAdminSafetyTest.ps1 fails if they differ. Only the settings YUMRAM's engine and WireGuard for Windows both
    # understand are accepted, each with a valid value; anything else is refused. Returns the problems (none = usable).
    param([string]$Text)
    if([string]::IsNullOrEmpty($Text)){ return @('The config is empty.') }
    if($Text.Length -gt 65536){ return @('The config is too big for a WireGuard config (more than 64 KB).') }
    if($Text.IndexOf([char]0) -ge 0){ return @('The config holds binary data - it is not a WireGuard config.') }
    $p=New-Object 'System.Collections.Generic.List[string]'
    $keyRx='^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw480]=$'
    $known=@{ interface=@('privatekey','listenport','address','dns','mtu'); peer=@('publickey','presharedkey','allowedips','endpoint','persistentkeepalive') }
    $ipOk={ param([string]$a) $ip=$null
        if($a -match '^\d{1,3}(\.\d{1,3}){3}$'){ return [Net.IPAddress]::TryParse($a,[ref]$ip) }
        if($a -match '^[0-9A-Fa-f:.]+$' -and $a.Contains(':')){ return [Net.IPAddress]::TryParse($a,[ref]$ip) }
        return $false }
    $cidrOk={ param([string]$a) if($a -notmatch '^([^/]+)(/(\d{1,3}))?$'){ return $false }; $h=$Matches[1]; $b=$Matches[3]
        if(-not (& $ipOk $h)){ return $false }; if(-not $b){ return $true }
        return ([int]$b -le $(if($h.Contains(':')){128}else{32})) }
    $sec=''; $ifaces=0; $peers=New-Object System.Collections.ArrayList; $cur=$null; $iface=@{}; $scripts=@()
    foreach($raw in ($Text -split "`r?`n")){
        $l=($raw -replace '#.*$','').Trim(); if(-not $l){ continue }
        if($l -match '^\[\s*([A-Za-z]+)\s*\]$'){
            $sec=$Matches[1].ToLowerInvariant()
            if($sec -eq 'interface'){ $ifaces++; $cur=$iface }
            elseif($sec -eq 'peer'){ $cur=@{}; [void]$peers.Add($cur) }
            else{ $p.Add(('[{0}] is not a WireGuard section.' -f $Matches[1])); $cur=$null }
            continue
        }
        if($l -notmatch '^([A-Za-z]+)\s*=\s*(.*)$'){ $p.Add(('Line not understood: {0}' -f ($l.Substring(0,[Math]::Min(30,$l.Length))))); continue }
        $name=$Matches[1]; $k=$name.ToLowerInvariant(); $v=$Matches[2].Trim()
        if($k -in 'preup','postup','predown','postdown'){ $scripts+=$name; continue }
        if($null -eq $cur -or -not $known.ContainsKey($sec)){ $p.Add(('{0} is outside [Interface] and [Peer].' -f $name)); continue }
        if($k -notin $known[$sec]){ $p.Add(('"{0}" is not a setting YUMRAM supports in [{1}], so the config is not used.' -f $name,$(if($sec -eq 'peer'){'Peer'}else{'Interface'}))); continue }
        if($cur.ContainsKey($k) -and $k -notin 'address','dns','allowedips'){ $p.Add(('{0} is in the same section twice.' -f $name)); continue }
        $cur[$k]=$true
        $bad=$false
        switch($k){
            { $_ -in 'privatekey','publickey','presharedkey' } { $bad=($v -cnotmatch $keyRx); if($k -eq 'privatekey'){ $iface['key']=-not $bad }; if($k -eq 'publickey'){ $cur['keyok']=-not $bad } }
            'listenport' { $bad=($v -notmatch '^\d{1,5}$' -or [int]$v -lt 1 -or [int]$v -gt 65535) }
            'mtu' { $bad=($v -notmatch '^\d{3,5}$' -or [int]$v -lt 576 -or [int]$v -gt 65535) }
            'persistentkeepalive' { $bad=($v -ne 'off' -and ($v -notmatch '^\d{1,5}$' -or [int]$v -gt 65535)) }
            { $_ -in 'address','allowedips' } { $items=@($v -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }); $bad=(-not $items.Count -or @($items | Where-Object { -not (& $cidrOk $_) }).Count -gt 0) }
            'dns' { $items=@($v -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }); $bad=(-not $items.Count -or @($items | Where-Object { -not (& $ipOk $_) -and $_ -notmatch '^[A-Za-z0-9]([A-Za-z0-9-]{0,62}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,62}[A-Za-z0-9])?)*\.?$' }).Count -gt 0) }
            'endpoint' { if($v -match '^(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?):(\d{1,5})$'){ $port=[int]$Matches[3]; $h=$Matches[1].Trim('[',']'); $bad=($port -lt 1 -or $port -gt 65535 -or ($Matches[1].StartsWith('[') -and -not (& $ipOk $h))) } else { $bad=$true } }
        }
        if($bad){ $p.Add(('{0} has a value YUMRAM cannot use.' -f $name)) }
    }
    if($ifaces -eq 0){ $p.Insert(0,'There is no [Interface] section - this is not a WireGuard config.') }
    elseif($ifaces -gt 1){ $p.Add('There is more than one [Interface] section.') }
    else{
        if(-not $iface['key']){ $p.Add('The private key is missing or damaged.') }
        if(-not $iface.ContainsKey('address')){ $p.Add('The [Interface] has no Address.') }
    }
    if($peers.Count -eq 0){ $p.Add('There is no [Peer] (server) in it.') }
    else{
        if(@($peers | Where-Object { -not $_['keyok'] }).Count){ $p.Add('The server''s public key is missing or damaged.') }
        if(-not @($peers | Where-Object { $_.ContainsKey('endpoint') }).Count){ $p.Add('The server address (Endpoint) is missing.') }
        if(@($peers | Where-Object { -not $_.ContainsKey('allowedips') }).Count){ $p.Add('A [Peer] has no AllowedIPs.') }
    }
    if($scripts.Count){ $p.Add(('It runs commands ({0}) - those would run with full system rights, so YUMRAM does not add configs with them.' -f (($scripts | Select-Object -Unique) -join ', '))) }
    return @($p | Select-Object -Unique)
}

function Get-YumWireGuardTunnelName {
    # "yum-" + the file name, only the characters WireGuard allows, at most 32.
    param([string]$FileName)
    $b=[IO.Path]::GetFileNameWithoutExtension([string]$FileName) -replace '[^A-Za-z0-9_=+.-]','-' -replace '-{2,}','-'
    $b=$b.Trim('-','.'); if(-not $b){ $b='tunnel' }
    $n='yum-'+$b; if($n.Length -gt 32){ $n=$n.Substring(0,32).TrimEnd('-','.') }
    return $n
}

function Add-YumSddlAce {
    # Puts an allow entry at the end of the DACL (before any S: audit part). Pure text (tests use it).
    param([string]$Sddl,[string]$Ace)
    if($Sddl.Contains($Ace)){ return $Sddl }
    $i=$Sddl.IndexOf('S:'); if($i -lt 0){ return $Sddl+$Ace }
    return $Sddl.Substring(0,$i)+$Ace+$Sddl.Substring($i)
}

function Get-YumWireGuardStorePath { Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'YUMRAM\WireGuard' }
function Get-YumVpnEntryCarries {
    # 5.29.3 (line 251). Pure (tested): what a VPN in the list carries, as saved when its file was added: 'All', 'Part', or ''
    # when nothing was saved (added before 5.29.3). The free VPN's file is written by YUMRAM itself and names every IPv4
    # address, so it counts as 'All' without the saved line.
    param($Entry)
    $c=''; try{ if($Entry.PSObject.Properties['Carries']){ $c=[string]$Entry.Carries } }catch{}
    if($c -in 'All','Part'){ return $c }
    $p=''; try{ if($Entry.PSObject.Properties['Provider']){ $p=[string]$Entry.Provider } }catch{}
    if($p -like 'YUMRAM free VPN*'){ return 'All' }
    return ''
}

function Get-YumVpnStoredCarries {
    # 5.29.3 (line 251). Pure (tested): what a stored VPN file carries, from its text and the block saved with its entry.
    # Only the one word leaves this function: 'All', 'Part', or '' when the text can't be read as a VPN file.
    param([string]$Text,[bool]$KillSwitch)
    try{
        $i=ConvertFrom-YumWireGuardConfig -Text $Text
        if($null -eq $i -or -not [bool]$i.Valid){ return '' }
        if([bool]$i.Full4 -and ([bool]$i.Full6 -or $KillSwitch)){ return 'All' }
        return 'Part'
    }catch{ return '' }
}
function Get-YumVpnStoredFilePath {
    # 5.29.3 (line 251). Pure (tested): where the administrator part keeps this entry's file, or '' when the entry's name is
    # not one YUMRAM gives (a name never becomes a path).
    param($Entry)
    $n=''; try{ $n=[string]$Entry.Name }catch{}
    if($n -notmatch '\A[A-Za-z0-9_=+.-]{1,32}\z' -or $n -match '\.\.'){ return '' }
    $own=$false; try{ $own=($Entry.PSObject.Properties['Engine'] -and [string]$Entry.Engine -eq 'YUMRAM') }catch{}
    return (Join-Path (Join-Path (Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'YUMRAM') $(if($own){'Vpn'}else{'WireGuard'})) ($n+'.conf'))
}
$script:YumVpnCarriesLooked=$false   # set once per start by Complete-YumVpnCarries
function Complete-YumVpnCarries {
    # 5.29.3 (line 251): a VPN added before 5.29.3 has no saved word on what it carries, so YUMRAM would not connect it by
    # itself. Once per start, and only when YUMRAM runs as administrator (only administrators can read the stored files),
    # YUMRAM reads each such file itself and saves the one word. Nothing else of the file is kept, shown or logged.
    # Returns how many entries got their word. -Read and -Exists are for tests.
    param([scriptblock]$Read={ param($p) [IO.File]::ReadAllText($p) },[scriptblock]$Exists={ param($p) ([IO.File]::Exists($p) -and (((New-Object IO.FileInfo $p).Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0)) },[switch]$Again)
    if($script:YumVpnCarriesLooked -and -not $Again){ return 0 }
    $script:YumVpnCarriesLooked=$true
    $n=0
    try{
        if(-not (Test-YumIsElevated)){ return 0 }
        $items=@(Get-YumWireGuardList)
        foreach($e in $items){
            if(Get-YumVpnEntryCarries -Entry $e){ continue }
            $p=Get-YumVpnStoredFilePath -Entry $e; if(-not $p){ continue }
            $c=''
            try{ if(-not [bool](& $Exists $p)){ continue }; $ks=$false; try{ $ks=[bool]$e.KillSwitch }catch{}; $c=Get-YumVpnStoredCarries -Text ([string](& $Read $p)) -KillSwitch $ks }catch{ continue }
            if(-not $c){ continue }
            if($e.PSObject.Properties['Carries']){ $e.Carries=$c }else{ Add-Member -InputObject $e -NotePropertyName Carries -NotePropertyValue $c }
            $n++
        }
        if($n){ Save-YumWireGuardList -Items $items; try{ Write-YumLog ('VPN: read once what {0} VPN file(s) from before this version carry, and saved only that.' -f $n) }catch{} }
    }catch{ try{ Write-YumLogException -Context 'VPN: reading what the stored files carry' -Exception $_.Exception }catch{} }
    return $n
}
function Get-YumVpnAutoChoice {
    # 5.29.3 (line 251). Pure (tested): the VPN that connects by itself on open Wi-Fi is the first one that carries all traffic,
    # not the first in the list. Why (when there is none): 'One' / 'Several' = only VPNs that carry part; 'Unknown' = YUMRAM
    # can't tell for at least one of them; '' = there is no VPN at all.
    param([object[]]$Tunnels)
    $list=@(@($Tunnels) | Where-Object { $null -ne $_ })
    $kind={ param($t) $k=''; try{ if($t.PSObject.Properties['AutoCarries']){ $k=[string]$t.AutoCarries } }catch{}; $k }
    $full=@($list | Where-Object { (& $kind $_) -eq 'All' } | Select-Object -First 1)
    if($full.Count){ return [pscustomobject]@{Tunnel=$full[0];Why='';Label=''} }
    if(-not $list.Count){ return [pscustomobject]@{Tunnel=$null;Why='';Label=''} }
    if(@($list | Where-Object { (& $kind $_) -eq '' }).Count){ return [pscustomobject]@{Tunnel=$null;Why='Unknown';Label=''} }
    if($list.Count -eq 1){ return [pscustomobject]@{Tunnel=$null;Why='One';Label=[string]$list[0].Label} }
    return [pscustomobject]@{Tunnel=$null;Why='Several';Label=''}
}

function Get-YumOpenWifiNoFullText {
    # 5.29.3 (line 251). Pure (tested): the notice on open Wi-Fi when no VPN was connected because none carries all traffic.
    param([string]$Wifi,[string]$Why,[string]$Label='')
    $mid=switch($Why){
        'One'{ 'Your VPN ({0}) carries only part of your traffic, so YUMRAM didn''t connect it.' -f $Label }
        'Several'{ 'Your VPNs carry only part of your traffic, so YUMRAM didn''t connect one.' }
        'Unknown'{ 'YUMRAM can''t tell whether your VPN carries all of your traffic, so it didn''t connect it.' }
        default{ '' }
    }
    if(-not $mid){ return '' }
    return ('"{0}" is an open Wi-Fi (no password), and no VPN is on. {1} Anyone nearby can read what is not encrypted. Click to open the VPN page.' -f $Wifi,$mid)
}

function Get-YumWireGuardListPath { Join-Path $script:Yum.ConfigDirectory 'wireguard-tunnels.json' }
function Get-YumWireGuardList { try{ $p=Get-YumWireGuardListPath; if([IO.File]::Exists($p)){ return @((Get-Content -LiteralPath $p -Raw | ConvertFrom-Json) | Where-Object { $null -ne $_ }) } }catch{}; return @() }
function Save-YumWireGuardList { param([object[]]$Items) try{ ConvertTo-Json -InputObject @($Items) -Depth 3 | Set-Content -LiteralPath (Get-YumWireGuardListPath) -Encoding UTF8 }catch{} }

function Get-YumEngineKillSwitch {
    # 5.29.3 (Q-044, QA): is the block on, as YUMRAM's engine itself says ($true/$false), instead of what was saved when the file
    # was added (that rule changed in 5.28.8). $null = it doesn't say: while it starts, "off" only means "not yet". Pure (tested).
    param($Status)
    try{
        if($null -eq $Status -or -not $Status.PSObject.Properties['KillSwitch'] -or [string]$Status.State -notin 'Connected','Connecting'){ return $null }
        if([bool]$Status.KillSwitch){ return $true }
        if([string]$Status.State -eq 'Connected'){ return $false }
    }catch{}
    return $null
}

function Get-YumWireGuardTunnels {
    # YUMRAM's tunnels: the details kept here plus whether Windows has the service and it is connected.
    try{ [void](Complete-YumVpnCarries) }catch{}   # 5.29.3 (line 251): once per start, see there
    $out=@()
    foreach($t in @(Get-YumWireGuardList)){
        # 5.27.6: a tunnel runs on YUMRAM's own engine (service YumTunnel$<name>) or on the WireGuard app.
        $engine=if($t.PSObject.Properties['Engine'] -and [string]$t.Engine){[string]$t.Engine}else{'WireGuard'}
        $svc=$null; try{ $svc=Get-Service -Name (Get-YumTunnelServiceName $t) -ErrorAction Stop }catch{}
        $running=($null -ne $svc -and [string]$svc.Status -eq 'Running'); $err=''; $hs=$null; $own=''; $started=$null; $block=$null
        if($engine -eq 'YUMRAM'){ $st=Get-YumOwnTunnelStatus -Name ([string]$t.Name); if($st){ $block=Get-YumEngineKillSwitch -Status $st; if([string]$st.State -eq 'Failed'){ $err=[string]$st.Error }; try{ if([string]$st.LastHandshake){ $hs=[datetime]::Parse([string]$st.LastHandshake).ToLocalTime() } }catch{}; $own=[string]$st.State; try{ if($st.PSObject.Properties['Started'] -and [string]$st.Started){ $started=[datetime]::Parse([string]$st.Started).ToLocalTime() } }catch{}; try{ if($st.PSObject.Properties['RxBytes']){ Add-YumTunnelTrafficSample -Name ([string]$t.Name) -Rx ([long]$st.RxBytes) -Tx ([long]$st.TxBytes) } }catch{} } }
        # 5.28.9 (GitHub #61): the engine is gone but its kill switch still blocks - shown as "VPN not working" with Disconnect.
        $blocked=$false; if($engine -eq 'YUMRAM'){ $blocked=[bool](Test-YumTunnelBlockedByStoppedEngine -Name ([string]$t.Name)) }
        $out+=[pscustomobject]@{Name=[string]$t.Name;Label=[string]$t.Label;Server=[string]$t.Server;Provider=[string]$t.Provider;KillSwitch=$(if($null -ne $block){$block}else{[bool]$t.KillSwitch});Carries=$(if($block){'All'}elseif($null -ne $block -and -not [bool]$t.KillSwitch){'Part'}else{''});Engine=$engine;Installed=($null -ne $svc);Running=($running -and -not $err);Status=$(if($svc){[string]$svc.Status}else{'Missing'});Error=$err;LastHandshake=$hs;EngineState=$own;Started=$started;Blocked=$blocked;AutoCarries=(Get-YumVpnEntryCarries -Entry $t)}
    }
    return $out
}

function Get-YumTunnelDisconnectPlan {
    # 5.28.9 (GitHub #61): how Disconnect turns off a YUMRAM tunnel. Action: Stop (the engine runs or is starting/stopping),
    # StartStop (stopped, but its status still says Connected/Connecting: it crashed or was killed and its kill switch is
    # still on - starting and stopping it removes that), None. WaitSeconds: a restart Windows may still have pending (at
    # most 15 s after the crash, so 20 s after its status was last written) is waited for first, never raced.
    param([string]$ServiceStatus,[string]$State,[double]$AgeSeconds)
    if($ServiceStatus -ne 'Stopped'){ return [pscustomobject]@{ Action='Stop'; WaitSeconds=0 } }
    if($State -notin 'Connected','Connecting'){ return [pscustomobject]@{ Action='None'; WaitSeconds=0 } }
    $wait=[int][Math]::Ceiling(20-$AgeSeconds); if($wait -lt 0){ $wait=0 }; if($wait -gt 20){ $wait=20 }
    return [pscustomobject]@{ Action='StartStop'; WaitSeconds=$wait }
}

function Test-YumTunnelBlockedByStoppedEngine {
    # 5.28.9 (GitHub #61): $true when YUMRAM's engine for tunnel $Name is gone but its kill switch still blocks the
    # internet: the engine's status says Connected or Connecting with the kill switch on, it comes from an engine whose
    # filters stay after a crash (5.28.9.1 or newer - older ones took them along), and it has not been written for more
    # than 60 s (a running engine writes it every 3 s; Windows' restarts after a crash take at most 2 + 5 + 15 s).
    param([Parameter(Mandatory=$true)][string]$Name,[datetime]$Now=(Get-Date))
    try{
        $f=Join-Path (Get-YumVpnStatusFolder) ($Name+'.json'); if(-not [IO.File]::Exists($f)){ return $false }
        $st=Get-YumOwnTunnelStatus -Name $Name; if($null -eq $st){ return $false }
        if(-not $st.PSObject.Properties['State'] -or [string]$st.State -notin 'Connected','Connecting'){ return $false }
        if(-not $st.PSObject.Properties['KillSwitch'] -or -not [bool]$st.KillSwitch){ return $false }
        $v=$null; $eng=$(if($st.PSObject.Properties['Engine']){[string]$st.Engine}else{''})
        if(-not [version]::TryParse($eng,[ref]$v) -or $v -lt [version]'5.28.9.1'){ return $false }
        return (($Now.ToUniversalTime()-[IO.File]::GetLastWriteTimeUtc($f)).TotalSeconds -gt 60)
    }catch{ return $false }
}

function Add-YumTunnelTrafficSample {
    # 5.28.9 (GitHub #60): each tunnel's byte counters (YumTunnel.exe writes them every 3 s) over the last 3 minutes, so
    # "bytes go out and nothing comes back" can be told from "idle". Kept in $script:Yum, which the page's background
    # checks share. One sample per 5 s is enough; counters that went down mean the tunnel restarted.
    param([string]$Name,[long]$Rx,[long]$Tx,[datetime]$Now=(Get-Date))
    if(-not $Name){ return }
    $all=$script:Yum['VpnTraffic']; if($null -eq $all){ $all=[hashtable]::Synchronized(@{}); $script:Yum['VpnTraffic']=$all }
    $list=@(@($all[$Name]) | Where-Object { $null -ne $_ -and ($Now-[datetime]$_.At).TotalSeconds -le 180 -and ($Now-[datetime]$_.At).TotalSeconds -ge 0 })
    if($list.Count){
        $last=$list[$list.Count-1]
        if($Rx -lt [long]$last.Rx -or $Tx -lt [long]$last.Tx){ $list=@() }
        elseif(($Now-[datetime]$last.At).TotalSeconds -lt 5){ return }
    }
    $all[$Name]=@($list)+@([pscustomobject]@{At=$Now;Rx=$Rx;Tx=$Tx})
}

function Test-YumTunnelSendingUnanswered {
    # 5.28.9 (GitHub #60): $true when, over the last 30 s or more, bytes went out and none came back.
    param([string]$Name,[object[]]$Samples)
    if(-not $PSBoundParameters.ContainsKey('Samples')){ $Samples=@(); try{ $all=$script:Yum['VpnTraffic']; if($null -ne $all){ $Samples=@($all[$Name]) } }catch{} }
    $s=@($Samples | Where-Object { $null -ne $_ }); if($s.Count -lt 2){ return $false }
    $new=$s[$s.Count-1]
    $old=@($s | Where-Object { ([datetime]$new.At-[datetime]$_.At).TotalSeconds -ge 30 } | Select-Object -Last 1)
    if(-not $old.Count){ return $false }
    return ([long]$new.Tx -gt [long]$old[0].Tx -and [long]$new.Rx -eq [long]$old[0].Rx)
}

function ConvertTo-YumVpnErrorText {
    # 5.28.9 (TODO 174): the engine's reason a tunnel did not start (Core\VpnTunnel.cs - exception text with Windows error
    # numbers, e.g. "kill switch: commit failed (0x80320009)") said in plain words with what to do. The engine's own log
    # keeps the exact text. Pure (tests use it).
    param([string]$Text)
    $e=[string]$Text
    if(-not $e.Trim()){ return '' }
    if($e -match '(?i)did not answer'){ return $e }   # the engine's own sentence (NoAnswerText) is already plain
    if($e -match '(?i)server name could not be looked up'){ return 'The VPN server could not be found. Check that the internet works, then press Connect again.' }
    # 5.28.9 (QA): an older block is still ON here, and a missing program file does not come back with a restart.
    if($e -match '(?i)filters were added meanwhile'){ return 'An earlier VPN internet block is still on. Restart the PC, then press Connect again.' }
    if($e -match '(?i)service program was not found'){ return 'The VPN''s program file is missing. Remove this VPN and add it again (for the free VPN: press Repair VPN).' }
    if($e -match '(?i)^kill switch:|session marker'){ return 'The VPN''s internet block could not be set up, so the VPN did not start and your internet was left as it was. Restart the PC, then press Connect again.' }
    if($e -match '(?i)tunnel adapter|could not be switched on|wireguard\.dll|did not accept the config|^address .* not set|^route .* not set'){ return 'Windows could not set up the VPN''s network connection. Restart the PC, then press Connect again.' }
    if($e -match '(?i)no \[Peer\]|no Address|no private key|line not understood|not 32 bytes|has no public key|bad prefix|run commands'){ return 'This VPN''s settings are not complete or not valid. Remove this VPN and add it again.' }
    if($e -match '(?i)service'){ return 'Windows could not start the VPN''s service. Restart the PC, then press Connect again.' }
    return 'The VPN could not start. Press Connect to try again; if it keeps happening, restart the PC.'
}

function Get-YumTunnelReach {
    # 5.29.3 (Q-044): how much of this PC's traffic a tunnel carries. The VPN page said "You're protected. Everything this PC
    # sends is encrypted" for a work or home file that carries one network only. YUMRAM's engine has the kill switch on exactly
    # when the tunnel takes everything, so its own word counts (Carries, Get-YumWireGuardTunnels). The WireGuard app also leaves it
    # off for some tunnels that take everything, so there "off" is unknown.
    # Pure (tested): 'All', 'Part' or 'Unknown'.
    param($Tunnel)
    try{
        if([string]$Tunnel.Engine -eq 'YUMRAM'){ if($Tunnel.PSObject.Properties['Carries'] -and [string]$Tunnel.Carries){ return [string]$Tunnel.Carries }; return 'Unknown' }
        if([bool]$Tunnel.KillSwitch){ return 'All' }
    }catch{}
    return 'Unknown'
}

function Get-YumTunnelReachText {
    # The sentence under "connected" on the VPN page, for each answer of Get-YumTunnelReach.
    param([string]$Reach)
    switch($Reach){
        'All' { 'New connections to the internet go through this VPN and are encrypted. Websites see the VPN''s address, not yours.' }
        'Part' { 'Only traffic to this VPN''s own network (for example work or home) goes through it. Everything else, usually websites too, uses your normal connection.' }
        default { 'What goes through this VPN is encrypted. YUMRAM can''t tell whether everything does, so some traffic may go around it.' }
    }
}

function Get-YumTunnelLiveness {
    # 5.28.4 (GitHub #11): "Connected" only while the server really answers. WireGuard renews its handshake at least
    # every 2 minutes while the tunnel is used (YUMRAM's engine writes the time every 3 s), so no answer for 5 minutes,
    # or none 60 s after starting, means nothing gets through - and with the kill switch on, nothing gets out at all.
    # Returns @{Level=Good|Info|Warning; StateText; Text}. Tunnels on the WireGuard app report no handshake: service state only.
    # 5.28.9 (GitHub #60): WireGuard drops a session's keys 3 minutes after its handshake (Reject-After-Time) and, while
    # anything is sent, makes a new one every 2 - so 3 minutes without one while bytes go out and none come back means the
    # server stopped answering. Said then, not after 5 minutes. -Samples is for tests (else the ones kept for the tunnel).
    param($Tunnel,[datetime]$Now=(Get-Date),[object[]]$Samples)
    $ks=if($Tunnel.KillSwitch){'kill switch on (if the tunnel drops, programs can''t open new connections around it)'}else{'kill switch off (only some traffic goes through it)'}
    # 5.28.9 (GitHub #61): the engine stopped unexpectedly and its kill switch still blocks (Test-YumTunnelBlockedByStoppedEngine).
    $blocked=$false; try{ if($Tunnel.PSObject.Properties['Blocked']){ $blocked=[bool]$Tunnel.Blocked } }catch{}
    if($blocked){ return [pscustomobject]@{Level='Warning';StateText='Blocked';Text='The VPN stopped unexpectedly. Your internet stays blocked, so programs can''t open new connections around the VPN. Press Reconnect, or turn the VPN off for internet without it.'} }
    if($Tunnel.Error){ return [pscustomobject]@{Level='Info';StateText='Off';Text=('Did not connect. {0}' -f (ConvertTo-YumVpnErrorText -Text ([string]$Tunnel.Error)))} }
    if(-not $Tunnel.Running){ return [pscustomobject]@{Level='Info';StateText='Off';Text=('Not connected - {0}.' -f $ks)} }
    $hs=$null; try{ if($Tunnel.LastHandshake){ $hs=[datetime]$Tunnel.LastHandshake } }catch{}
    $st=$null; try{ if($Tunnel.PSObject.Properties['Started'] -and $Tunnel.Started){ $st=[datetime]$Tunnel.Started } }catch{}
    $eng=''; try{ if($Tunnel.PSObject.Properties['EngineState']){ $eng=[string]$Tunnel.EngineState } }catch{}
    $block=$(if($Tunnel.KillSwitch){' With the kill switch on, this PC has no internet until it does.'}else{''})
    if([string]$Tunnel.Engine -eq 'YUMRAM'){
        if($null -eq $hs -or $eng -eq 'Connecting'){
            if($null -ne $st -and ($Now-$st).TotalSeconds -gt 60){ return [pscustomobject]@{Level='Warning';StateText='No answer';Text=('On, but the VPN server has not answered since {0:t}.{1} Disconnect, check the internet, and connect again.' -f $st,$block)} }
            return [pscustomobject]@{Level='Info';StateText='Connecting';Text=('Connecting - waiting for the VPN server to answer.{0}' -f $block)}
        }
        $quiet=$false; if(($Now-$hs).TotalSeconds -gt 180){ $quiet=$(if($PSBoundParameters.ContainsKey('Samples')){ Test-YumTunnelSendingUnanswered -Name ([string]$Tunnel.Name) -Samples $Samples }else{ Test-YumTunnelSendingUnanswered -Name ([string]$Tunnel.Name) }) }
        if($quiet -or ($Now-$hs).TotalMinutes -gt 5){ return [pscustomobject]@{Level='Warning';StateText='No answer';Text=('On, but the VPN server last answered at {0:t}.{1} Press Reconnect, or turn the VPN off for internet without it.' -f $hs,$block)} }
    }
    return [pscustomobject]@{Level='Good';StateText='Connected';Text=('Connected - {0}{1}.' -f $ks,$(if($hs){', server answered {0:t}' -f $hs}else{''}))}
}

# ------------------------------------------------------------------ 5.28.4 (GitHub #14): adding and removing tunnels
# All administrator work is in Core\Admin\VpnAdmin.ps1, a fixed helper started through Start-YumVerifiedAdminScript
# (its SHA-256 is checked; nothing is generated or written to TEMP as a script). The config goes to it sealed for
# this Windows account (DPAPI with a one-time key) with its SHA-256 - never as a plain-text file - and YumTunnel.exe
# (built with the release) goes with its SHA-256. The helper reports into the admin-only status folder.

function Get-YumVpnStagingFolder {
    # YUMRAM's folder for sealed tunnel settings: this account, SYSTEM and administrators only, no inherited rights.
    $dir=Join-Path ([IO.Path]::GetTempPath()) 'YUMRAM-wireguard'
    if([IO.Directory]::Exists($dir) -and (([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint) -ne 0)){ [IO.Directory]::Delete($dir,$false) }
    [void][IO.Directory]::CreateDirectory($dir)
    try{
        $inh=[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'; $np=[Security.AccessControl.PropagationFlags]::None
        $ds=New-Object Security.AccessControl.DirectorySecurity; $ds.SetAccessRuleProtection($true,$false)
        foreach($sid in @([Security.Principal.WindowsIdentity]::GetCurrent().User,(New-Object Security.Principal.SecurityIdentifier 'S-1-5-18'),(New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'))){
            $ds.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($sid,'FullControl',$inh,$np,'Allow'))) }
        [IO.Directory]::SetAccessControl($dir,$ds)
    }catch{}
    # 5.28.3 and earlier left plain-text configs (with private keys) and administrator scripts here: removed now.
    foreach($f in [IO.Directory]::GetFiles($dir)){ try{ if($f -match '(?i)\.(conf|ps1|json)$' -or ([datetime]::UtcNow-[IO.File]::GetLastWriteTimeUtc($f)).TotalHours -gt 1){ [IO.File]::Delete($f) } }catch{} }
    return $dir
}

function New-YumVpnStaging {
    # Seals $Text for this Windows account (DPAPI, one-time extra key) into the staging folder. The plain bytes are
    # wiped after use. Returns @{Path;Hash;Entropy}: the hash and key go to the helper in its parameters.
    param([string]$Text)
    Add-Type -AssemblyName System.Security
    $plain=(New-Object Text.UTF8Encoding $false).GetBytes($Text); $ent=New-Object byte[] 32
    try{
        $s=[Security.Cryptography.SHA256]::Create(); try{ $hash=[BitConverter]::ToString($s.ComputeHash($plain)).Replace('-','') } finally { $s.Dispose() }
        $rng=[Security.Cryptography.RandomNumberGenerator]::Create(); try{ $rng.GetBytes($ent) } finally { $rng.Dispose() }
        $sealed=[Security.Cryptography.ProtectedData]::Protect($plain,$ent,[Security.Cryptography.DataProtectionScope]::CurrentUser)
    } finally { [Array]::Clear($plain,0,$plain.Length) }
    $path=Join-Path (Get-YumVpnStagingFolder) ([guid]::NewGuid().ToString('N')+'.sealed')
    $fs=New-Object IO.FileStream($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{ $b=[Text.Encoding]::ASCII.GetBytes([Convert]::ToBase64String($sealed)); $fs.Write($b,0,$b.Length) } finally { $fs.Dispose() }
    return [pscustomobject]@{Path=$path;Hash=$hash;Entropy=[Convert]::ToBase64String($ent)}
}

function Start-YumVpnAdmin {
    # Starts the VPN helper as administrator (Windows asks). Returns @{Proc;ResultFile;Staging}; throws when refused.
    param([ValidateSet('Add','AddWireGuard','Remove','UpdateEngine','UpdateEngineKeep','RepairFreeVpn','RemoveLeftBlock')][string]$Action,[hashtable]$Parameters=@{},[string]$Staging='')
    $id=[guid]::NewGuid().ToString('N')
    $p=@{Action=$Action;ResultId=$id}; foreach($k in @($Parameters.Keys)){ $p[[string]$k]=[string]$Parameters[$k] }
    $proc=Start-YumVerifiedAdminScript -Name 'VpnAdmin.ps1' -Parameters $p
    return [pscustomobject]@{Proc=$proc;ResultFile=(Join-Path (Get-YumVpnStatusFolder) ('result-'+$id+'.json'));Staging=$Staging}
}

function Read-YumVpnAdminResult {
    # What the helper reported. When it wrote nothing, why (from its exit code), marked NotRun; $null if unknown.
    param($Job)
    try{ if([IO.File]::Exists([string]$Job.ResultFile)){ return (Get-Content -LiteralPath $Job.ResultFile -Raw | ConvertFrom-Json) } }catch{}
    $code=$null; try{ if($Job.Proc.HasExited){ $code=[int]$Job.Proc.ExitCode } }catch{}
    if($null -eq $code){ return $null }
    $why=if($code -eq 87){ 'YUMRAM''s administrator helper changed after YUMRAM checked it, so nothing was done. Reinstall YUMRAM if this happens again.' }
         elseif($code -eq 4){ 'YUMRAM''s folder in ProgramData was made by another program and could not be made safe, so nothing was done.' }
         else{ try{ Write-YumLog ('VPN administrator step: stopped with exit code {0}.' -f $code) }catch{}; 'The administrator step stopped before it finished. Press the button again; if it keeps happening, restart the PC.' }
    return [pscustomobject]@{Ok=$false;Errors=@($why);State='';NotRun=$true}
}

function Start-YumVpnEngineUpdate {
    # 5.28.8: the administrator helper installs the YumTunnel.exe this YUMRAM ships (one Windows prompt).
    # 5.28.9 (CEO, GitHub #61): -KeepBlock = "Update VPN and reconnect" (the swap keeps the running tunnels' block).
    param([string]$Name,[switch]$KeepBlock)
    $ef=Join-Path ([string]$script:Yum.Root) 'Core\YumTunnel.exe'
    if(-not [IO.File]::Exists($ef)){ throw 'YUMRAM''s VPN engine (Core\YumTunnel.exe) is missing. Reinstall YUMRAM.' }
    # 5.28.9 (GitHub #61): with this account's SID, so a tunnel added earlier gets the reconnect right (CR) too.
    return (Start-YumVpnAdmin -Action $(if($KeepBlock){'UpdateEngineKeep'}else{'UpdateEngine'}) -Parameters @{Name=$Name;EngineFile=$ef;EngineHash=(Get-FileHash -LiteralPath $ef -Algorithm SHA256).Hash;UserSid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value})
}

function Remove-YumVpnStaging { param($Job) try{ $f=[string]$Job.Staging; if($f -and [IO.File]::Exists($f)){ [IO.File]::Delete($f) } }catch{} }

function Start-YumWireGuardAdd {
    # Checks the config, seals it for the administrator helper and starts the helper (one Windows prompt).
    # -Text: a config YUMRAM made itself (the free VPN) - it is never written anywhere in plain text; -Path names it.
    param([string]$Path,[string]$Text)
    $engine=Get-YumVpnEngine
    $exe=Find-YumWireGuard; if($engine -eq 'WireGuard' -and -not $exe){ throw 'WireGuard is not installed.' }
    if(-not $PSBoundParameters.ContainsKey('Text')){
        if((New-Object IO.FileInfo $Path).Length -gt 65536){ throw 'This file is too big to be a WireGuard config.' }
        $Text=[IO.File]::ReadAllText($Path)
    }
    $info=ConvertFrom-YumWireGuardConfig -Text $Text
    if(-not $info.Valid){ throw ($info.Problems -join ' ') }
    $name=Get-YumWireGuardTunnelName -FileName $Path
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $info | Add-Member -NotePropertyName Engine -NotePropertyValue $engine -Force
    $st=New-YumVpnStaging -Text $Text
    $par=@{Name=$name;UserSid=$sid;Staging=$st.Path;StagingHash=$st.Hash;Entropy=$st.Entropy}
    try{
        if($engine -eq 'YUMRAM'){
            $ef=Join-Path ([string]$script:Yum.Root) 'Core\YumTunnel.exe'
            if(-not [IO.File]::Exists($ef)){ throw 'YUMRAM''s VPN engine (Core\YumTunnel.exe) is missing. Reinstall YUMRAM.' }
            $par['EngineFile']=$ef; $par['EngineHash']=(Get-FileHash -LiteralPath $ef -Algorithm SHA256).Hash
            $par['AllowLan']=$(if($script:Yum.Config['VpnAllowLan'] -eq $false){'false'}else{'true'})
            $job=Start-YumVpnAdmin -Action Add -Parameters $par -Staging $st.Path
        } else {
            $par['Exe']=[string]$exe
            $job=Start-YumVpnAdmin -Action AddWireGuard -Parameters $par -Staging $st.Path
        }
    }
    catch{ try{ [IO.File]::Delete($st.Path) }catch{}; throw }
    return [pscustomobject]@{Job=$job;Name=$name;Info=$info;Source=$Path;Label=(Get-YumVpnTunnelLabel -Info $info -FileName $Path)}
}

function Add-YumWireGuardListItem {
    param([string]$Name,[string]$Label,$Info)
    $items=@(Get-YumWireGuardList | Where-Object { [string]$_.Name -ne $Name })
    $engine='WireGuard'; try{ if($Info.PSObject.Properties['Engine'] -and [string]$Info.Engine){ $engine=[string]$Info.Engine } }catch{}
    # 5.29.3 (line 251): what it carries is saved with it, so YUMRAM knows before it connects one by itself.
    $carries=''; try{ if($Info.PSObject.Properties['Carries'] -and [string]$Info.Carries -in 'All','Part'){ $carries=[string]$Info.Carries } }catch{}
    $items+=[pscustomobject]@{Name=$Name;Label=$Label;Server=[string]$Info.Server;Provider=[string]$Info.Provider;KillSwitch=[bool]$Info.KillSwitch;Engine=$engine;Added=(Get-Date).ToString('o');Carries=$carries}
    Save-YumWireGuardList -Items $items
}
function Remove-YumWireGuardListItem { param([string]$Name) Save-YumWireGuardList -Items @(Get-YumWireGuardList | Where-Object { [string]$_.Name -ne $Name }) }

function Set-YumWireGuardTunnelState {
    # Connect / disconnect without a prompt (this account was given start/stop rights when the tunnel was added).
    # Returns $true, or $false when Windows refused (then the page offers the administrator way).
    param([Parameter(Mandatory=$true)][string]$Name,[bool]$Connect)
    try{
        Add-Type -AssemblyName System.ServiceProcess -ErrorAction SilentlyContinue
        $t=@(Get-YumWireGuardList | Where-Object { [string]$_.Name -eq $Name }) | Select-Object -First 1
        $svcName=if($t){ Get-YumTunnelServiceName $t }else{ 'WireGuardTunnel$'+$Name }
        $sc=New-Object System.ServiceProcess.ServiceController ($svcName)
        try{
            if($Connect){
                # 5.27.6: a YUMRAM tunnel that failed is started fresh (never reported as connected while it is down).
                if($sc.Status -eq 'Running' -and $svcName -like 'YumTunnel$*'){ $st=Get-YumOwnTunnelStatus -Name $Name; if($st -and [string]$st.State -eq 'Failed'){ $sc.Stop(); $sc.WaitForStatus('Stopped',[TimeSpan]::FromSeconds(15)); $sc.Refresh() } }
                # 5.28.9 (GitHub #61): "connect" tells YUMRAM's engine you started it (a Turn VPN off note no longer applies).
                if($sc.Status -ne 'Running'){ if($svcName -like 'YumTunnel$*'){ $sc.Start([string[]]@('connect')) }else{ $sc.Start() }; $sc.WaitForStatus('Running',[TimeSpan]::FromSeconds(15)) }
            }
            elseif($svcName -like 'YumTunnel$*'){
                # 5.28.9 (GitHub #61): an engine that crashed or was killed leaves its kill switch on; only the engine (started,
                # then stopped) removes it without a prompt. A restart Windows still has pending comes first.
                $st=Get-YumOwnTunnelStatus -Name $Name; $age=99999.0
                try{ $f=Join-Path (Get-YumVpnStatusFolder) ($Name+'.json'); if([IO.File]::Exists($f)){ $age=((Get-Date).ToUniversalTime()-[IO.File]::GetLastWriteTimeUtc($f)).TotalSeconds } }catch{}
                $plan=Get-YumTunnelDisconnectPlan -ServiceStatus ([string]$sc.Status) -State $(if($st -and $st.PSObject.Properties['State']){[string]$st.State}else{''}) -AgeSeconds $age
                if($plan.WaitSeconds -gt 0){ try{ $sc.WaitForStatus('Running',[TimeSpan]::FromSeconds($plan.WaitSeconds)) }catch{}; $sc.Refresh() }
                if($plan.Action -eq 'StartStop' -and $sc.Status -eq 'Stopped'){
                    try{ Write-YumLog ('WireGuard: {0} - its engine had stopped with the kill switch on; starting it to remove the kill switch.' -f $Name) }catch{}
                    try{ $sc.Start(); $sc.WaitForStatus('Running',[TimeSpan]::FromSeconds(15)) }catch{ try{ Write-YumLog ('WireGuard: {0} - its engine did not start: {1}' -f $Name,$_.Exception.Message) }catch{} }
                    $sc.Refresh()
                }
                if($plan.Action -ne 'None' -and $sc.Status -ne 'Stopped'){ $sc.Stop(); $sc.WaitForStatus('Stopped',[TimeSpan]::FromSeconds(30)); $sc.Refresh() }
                # 5.28.9 (CEO, GitHub #61): a block still there with the engine off (it could not start, a failed update, an
                # engine from before 5.28.9.1): YumTunnelUnblock removes it - this account may start it, no prompt.
                if($sc.Status -eq 'Stopped' -and (Test-YumTunnelSessionMarker -Name $Name)){ [void](Invoke-YumVpnUnblockStopped) }
                $st=Get-YumOwnTunnelStatus -Name $Name
                if(Test-YumTunnelSessionMarker -Name $Name){ throw 'the kill switch could not be removed' }
                if($plan.Action -eq 'StartStop' -and $st -and $st.PSObject.Properties['State'] -and [string]$st.State -in 'Connected','Connecting' -and $sc.Status -ne 'Stopped'){ throw 'the kill switch could not be removed' }
            }
            else{ if($sc.Status -ne 'Stopped'){ $sc.Stop(); $sc.WaitForStatus('Stopped',[TimeSpan]::FromSeconds(15)) } }
        } finally { $sc.Dispose() }
        try{ Write-YumLog ('WireGuard: {0} {1}.' -f $Name,$(if($Connect){'connected'}else{'disconnected'})) }catch{}
        return $true
    }catch{ try{ Write-YumLog ('WireGuard: {0} could not be {1}: {2}' -f $Name,$(if($Connect){'connected'}else{'disconnected'}),$_.Exception.Message) }catch{}; return $false }
}

function Test-YumTunnelSessionMarker {
    # 5.28.9 (GitHub #61): YumTunnel.exe 5.28.9.1+ keeps "<name>.session" while its kill switch is (or may be) on: written
    # before the block is added, deleted only after it is removed. Readable by this account, written only by the engine.
    param([string]$Name)
    try{ return [IO.File]::Exists((Join-Path (Get-YumVpnStatusFolder) ($Name+'.session'))) }catch{ return $false }
}

function Get-YumTunnelSessionBootId {
    # The Windows start the marker was written in (-1 = unknown).
    param([string]$Name)
    try{ $m=[regex]::Match([IO.File]::ReadAllText((Join-Path (Get-YumVpnStatusFolder) ($Name+'.session'))),'bootid=(\d+)'); if($m.Success){ return [long]$m.Groups[1].Value } }catch{}
    return [long]-1
}

function Get-YumWindowsBootId {
    # Windows' start counter (changes on every start, Fast Startup too; not on sleep). -1 = unknown.
    try{ return [long](Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters' -Name BootId -ErrorAction Stop).BootId }catch{ return [long]-1 }
}

function Invoke-YumVpnUnblockStopped {
    # 5.28.9 (CEO, GitHub #61): starts YumTunnelUnblock (this account may; no prompt). It removes YUMRAM's kill-switch
    # filters of tunnels that are not running, then stops by itself. Only from a user action (Turn VPN off, Disconnect)
    # and YUMRAM's own start for a block from an earlier Windows start - never from a timer or a crash.
    param([int]$WaitSeconds=20)
    try{
        Add-Type -AssemblyName System.ServiceProcess -ErrorAction SilentlyContinue
        $sc=New-Object System.ServiceProcess.ServiceController ('YumTunnelUnblock')
        try{
            if($sc.Status -eq 'Stopped'){ $sc.Start() }
            try{ $sc.WaitForStatus('Running',[TimeSpan]::FromSeconds(5)) }catch{}
            $sc.Refresh(); if($sc.Status -ne 'Stopped'){ $sc.WaitForStatus('Stopped',[TimeSpan]::FromSeconds($WaitSeconds)) }
        } finally { $sc.Dispose() }
        try{ Write-YumLog 'VPN: the unblock service removed the block of tunnels that are off.' }catch{}
        return $true
    }catch{ try{ Write-YumLog ('VPN: the unblock service could not run: {0}' -f $_.Exception.Message) }catch{}; return $false }
}

function Get-YumVpnLeftoverBlocks {
    # The tunnels whose internet block (kill switch) was left behind: Name, Listed. 5.29.3 (Q-048, QA): not only those in this
    # account's list. Up to 5.29.2 a removed tunnel left the list even when its block stayed; only "<name>.session" is left.
    # A tunnel with a service, or in the list: only a marker from an EARLIER Windows start, with the engine stopped (a crash
    # restart may be on its way). No service and not in the list: nothing can start it again, so any marker counts.
    param([long]$Now)
    $listed=@(Get-YumWireGuardList | ForEach-Object { [string]$_.Name }); $names=@($listed)
    try{ $names+=@([IO.Directory]::GetFiles((Get-YumVpnStatusFolder),'*.session') | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) } | Where-Object { $_ -cmatch '^[A-Za-z0-9_=+.-]{1,32}$' }) }catch{}
    foreach($n in @($names | Sort-Object -Unique)){
        if(-not (Test-YumTunnelSessionMarker -Name $n)){ continue }
        $in=($listed -contains $n); $svc=$null; try{ $svc=Get-Service -Name ('YumTunnel$'+$n) -ErrorAction Stop }catch{}
        if($svc -and [string]$svc.Status -ne 'Stopped'){ continue }
        if($in -or $svc){ $b=Get-YumTunnelSessionBootId -Name $n; if($Now -lt 0 -or $b -lt 0 -or $b -eq $Now){ continue } }
        [pscustomobject]@{Name=$n;Listed=$in}
    }
}

function Get-YumVpnFilterOwnerState {
    # 5.29.3 (Q-048, QA): does Windows still hold anything under the name YUMRAM's VPN gives its internet block (the provider
    # KillSwitch.Provider in Core\VpnTunnel.cs)? 'There', 'None', or 'Unknown'. It only asks and changes nothing. Without
    # administrator rights Windows answers "access denied" for one that is there and "not found" for one that isn't.
    try{
        if(-not ('YumWfpLook' -as [type])){
            $src=@'
using System;
using System.Runtime.InteropServices;
public static class YumWfpLook
{
    [DllImport("fwpuclnt.dll")] static extern uint FwpmEngineOpen0([MarshalAs(UnmanagedType.LPWStr)] string server, uint authn, IntPtr identity, IntPtr session, out IntPtr engine);
    [DllImport("fwpuclnt.dll")] static extern uint FwpmEngineClose0(IntPtr engine);
    [DllImport("fwpuclnt.dll")] static extern uint FwpmProviderGetByKey0(IntPtr engine, ref Guid key, out IntPtr provider);
    [DllImport("fwpuclnt.dll")] static extern void FwpmFreeMemory0(ref IntPtr p);
    // Windows' answer for one provider; 0xFFFFFFFF when the question could not be asked.
    public static uint Provider(Guid key)
    {
        IntPtr e; if (FwpmEngineOpen0(null, 10, IntPtr.Zero, IntPtr.Zero, out e) != 0) return 0xFFFFFFFF;
        try { IntPtr p; uint r = FwpmProviderGetByKey0(e, ref key, out p); if (r == 0) FwpmFreeMemory0(ref p); return r; }
        finally { FwpmEngineClose0(e); }
    }
}
'@
            if(Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue){ Add-YumCompiledType -TypeName 'YumWfpLook' -Source $src }else{ Add-Type -TypeDefinition $src }
        }
        return (ConvertTo-YumVpnFilterOwnerState -Code ([YumWfpLook]::Provider([guid]'e5d5446e-3811-49a0-a680-3d2a6d9918f5')))
    }catch{ try{ Write-YumLog ('VPN: Windows could not be asked about a left-over internet block: {0}' -f $_.Exception.Message) }catch{}; return 'Unknown' }
}

function ConvertTo-YumVpnFilterOwnerState {
    # 0 = read, 5 = access denied (it is there), 0x80320005 = no such provider. Anything else is not an answer.
    param([uint32]$Code)
    switch($Code){ 0{ return 'There' }; 5{ return 'There' }; 2150760453{ return 'None' } }
    return 'Unknown'
}

function Get-YumVpnLeftBlockState {
    # 5.29.3 (Q-048, QA): an internet block with nothing left that names it: the uninstall of 5.29.2 and older took the tunnel,
    # the engine and the marker, but could leave the block. 'There' only when every YUMRAM tunnel on this PC is stopped (one that
    # runs has the same owner) and no marker is left (Get-YumVpnLeftoverBlocks has those). A stopped tunnel without a marker has no
    # block of its own, so it doesn't hide an old one (QA: installed again, another VPN file added). 'None', or 'Unknown'.
    try{
        $svc=@(Get-Service -Name 'YumTunnel$*' -ErrorAction Stop)
        if(@($svc | Where-Object { [string]$_.Status -ne 'Stopped' }).Count){ return 'None' }
        $dir=Get-YumVpnStatusFolder; if([IO.Directory]::Exists($dir) -and @([IO.Directory]::GetFiles($dir,'*.session')).Count){ return 'None' }
    }catch{ return 'Unknown' }
    return (Get-YumVpnFilterOwnerState)
}

function Start-YumVpnLeftBlockRemoval {
    # "Remove the block" for a block without a tunnel (one Windows prompt). The engine this YUMRAM ships goes along: after an
    # uninstall there is none on the PC.
    $ef=Join-Path ([string]$script:Yum.Root) 'Core\YumTunnel.exe'
    if(-not [IO.File]::Exists($ef)){ throw 'YUMRAM''s VPN engine (Core\YumTunnel.exe) is missing. Reinstall YUMRAM.' }
    return (Start-YumVpnAdmin -Action RemoveLeftBlock -Parameters @{Name='left-block';EngineFile=$ef;EngineHash=(Get-FileHash -LiteralPath $ef -Algorithm SHA256).Hash;UserSid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value})
}

function Complete-YumVpnLeftBlockRemoval {
    # Whatever the administrator step reported: Windows is asked again, and only its "not there" counts as removed.
    param($Result)
    if($null -eq $Result){ return 'Not removed: Windows'' administrator permission was not given.' }
    $why=(@($Result.Errors | Where-Object { $_ }) -join ' ')
    if($Result.PSObject.Properties['NotRun']){ return ('Not removed: '+$why) }
    $now=Get-YumVpnLeftBlockState; $script:Yum['VpnLeftBlock']=($now -eq 'There')
    if($now -eq 'None'){ return 'The internet block is removed. Websites should load again.' }
    if($now -eq 'There'){ return ('The internet block is still there. '+$(if($why){$why+' '}else{''})+'Restart the PC and press Remove the block again.') }
    return ('YUMRAM could not check whether the internet block is gone. '+$(if($why){$why+' '}else{''})+'If websites still don''t load, restart the PC and open the VPN page again.')
}

function Start-YumVpnBootCleanup {
    # 5.29.3: that look in the background; the unblock service can take 25 seconds and used to hold up the window meanwhile.
    if($script:Yum['VpnBootCleanupDone'] -or $null -ne $script:Yum['VpnBootCleanupJob']){ return }
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y) try{ [void][YumRamBackground]::Enter() }catch{}; foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\Config.ps1','Core\YumVpn.ps1','Core\WireGuard.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; Invoke-YumVpnBootCleanupFallback }.ToString()).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum)
    $script:Yum['VpnBootCleanupJob']=@{Ps=$ps;Handle=$ps.BeginInvoke()}
}

function Invoke-YumVpnBootCleanupFallback {
    # 5.28.9 (CEO, GitHub #61): once per YUMRAM start - a tunnel whose session marker is from an EARLIER Windows start and
    # whose engine is stopped still blocks the internet (a power loss mid-update, an engine that did not start at boot):
    # YumTunnelUnblock removes it, logged as "boot cleanup". Never for a marker from this Windows start (a crash restart may
    # be on its way), never without a marker.
    if($script:Yum['VpnBootCleanupDone']){ return }; $script:Yum['VpnBootCleanupDone']=$true
    try{
        $hit=@(Get-YumVpnLeftoverBlocks -Now (Get-YumWindowsBootId))
        if(-not $hit.Count){
            # 5.29.3 (Q-048, QA): and a block without a marker. With the unblock service still here it goes without a question;
            # otherwise the VPN page and a message show it, with the button that removes it as administrator.
            if((Get-YumVpnLeftBlockState) -ne 'There'){ return }
            try{ Write-YumLog 'VPN: an internet block from a YUMRAM VPN that isn''t running is still there.' }catch{}
            if(Get-Service -Name 'YumTunnelUnblock' -ErrorAction SilentlyContinue){ [void](Invoke-YumVpnUnblockStopped) }
            $script:Yum['VpnLeftBlock']=((Get-YumVpnLeftBlockState) -eq 'There')
            return
        }
        try{ Write-YumLog ('VPN: boot cleanup - a block that was left behind is still there ({0}).' -f (@($hit | ForEach-Object { $_.Name }) -join ', ')) }catch{}
        [void](Invoke-YumVpnUnblockStopped)
        # Still there: the VPN page must show it, with the button that removes it as administrator.
        foreach($h in $hit){ if(-not $h.Listed -and (Test-YumTunnelSessionMarker -Name $h.Name)){ Add-YumWireGuardListItem -Name $h.Name -Label $h.Name -Info ([pscustomobject]@{Server='';Provider='';KillSwitch=$true;Engine='YUMRAM'}) } }
    }catch{ try{ Write-YumLog ('VPN: boot cleanup failed: {0}' -f $_.Exception.Message) }catch{} }
}

function Test-YumVpnUpdateToReconnect {
    # 5.28.9 (CEO, GitHub #61): a YUMRAM tunnel on an engine from before 5.28.9.1 cannot reconnect while keeping its block -
    # its "No answer" button is "Update VPN and reconnect" (one Windows prompt; the swap keeps the block).
    param($Tunnel)
    try{
        if($null -eq $Tunnel -or -not $Tunnel.PSObject.Properties['Engine'] -or [string]$Tunnel.Engine -ne 'YUMRAM'){ return $false }
        if($Tunnel.PSObject.Properties['Blocked'] -and [bool]$Tunnel.Blocked){ return $false }
        $n=[string]$Tunnel.Name
        return ((Test-YumVpnEngineOutdated -Name $n) -and -not (Test-YumTunnelReconnectInPlace -Name $n))
    }catch{ return $false }
}

function Test-YumTunnelReconnectInPlace {
    # 5.28.9 (GitHub #60/#61): YUMRAM's engine 5.28.9.1 and newer reconnects in place (service control 128): the adapter
    # and the kill switch stay, so a protected session never falls back to the open internet. Read from its status file.
    param([string]$Name)
    try{ $st=Get-YumOwnTunnelStatus -Name $Name; if($null -ne $st -and $st.PSObject.Properties['Engine'] -and [string]$st.Engine){ return ([version][string]$st.Engine -ge [version]'5.28.9.1') } }catch{}
    return $false
}

function Request-YumTunnelReconnect {
    # Sends the engine its "reconnect in place" control (128). This account was given that right with start/stop
    # (SERVICE_USER_DEFINED_CONTROL), so there is no prompt. $false when Windows refused or the service is not running.
    param([Parameter(Mandatory=$true)][string]$Name)
    try{
        Add-Type -AssemblyName System.ServiceProcess -ErrorAction SilentlyContinue
        $t=@(Get-YumWireGuardList | Where-Object { [string]$_.Name -eq $Name }) | Select-Object -First 1
        if($null -eq $t){ return $false }
        $sc=New-Object System.ServiceProcess.ServiceController (Get-YumTunnelServiceName $t)
        try{ if($sc.Status -ne 'Running'){ return $false }; $sc.ExecuteCommand(128) } finally { $sc.Dispose() }
        try{ Write-YumLog ('VPN: {0} asked to reconnect in place.' -f $Name) }catch{}
        return $true
    }catch{ try{ Write-YumLog ('VPN: {0} could not be asked to reconnect: {1}' -f $Name,$_.Exception.Message) }catch{}; return $false }
}

function Test-YumInternetReach {
    # Can this PC open a connection to the internet right now? (Cloudflare and Quad9 DNS over HTTPS ports.)
    param([int]$TimeoutMs=1500)
    foreach($h in '1.1.1.1','9.9.9.9'){
        $c=New-Object Net.Sockets.TcpClient
        try{ $ar=$c.BeginConnect($h,443,$null,$null); if($ar.AsyncWaitHandle.WaitOne($TimeoutMs) -and $c.Connected){ return $true } }catch{} finally{ $c.Close() }
    }
    return $false
}

function Wait-YumWireGuardTraffic {
    # WireGuard shows a tunnel as connected before the server has answered. With the kill switch on, a server that
    # never answers means NO internet - so after connecting, wait (in the background) until traffic really flows.
    # 5.27.6: for a tunnel on YUMRAM's own engine (-Name) the engine's own verdict counts: Connected only after the
    # server's handshake, Failed (or the service stopped) = not connected - open internet alone proves nothing then.
    param([int]$Seconds=15,[string]$Name='')
    $until=(Get-Date).AddSeconds($Seconds); $own=$false; $since=(Get-Date).ToUniversalTime().AddSeconds(-30)
    if($Name){ $t=@(Get-YumWireGuardList | Where-Object { [string]$_.Name -eq $Name }) | Select-Object -First 1; $own=($t -and (Get-YumTunnelServiceName $t) -like 'YumTunnel$*') }
    while((Get-Date) -lt $until){
        if($own){
            $st=Get-YumOwnTunnelStatus -Name $Name; $svc=$null; try{ $svc=Get-Service -Name ('YumTunnel$'+$Name) -ErrorAction Stop }catch{}
            if($null -eq $svc -or [string]$svc.Status -eq 'Stopped' -or ($st -and [string]$st.State -eq 'Failed')){ return $false }
            $fresh=$false; try{ $fresh=($st -and [datetime]::Parse([string]$st.Started).ToUniversalTime() -gt $since) }catch{}
            if($fresh -and [string]$st.State -eq 'Connected' -and (Test-YumInternetReach -TimeoutMs 1500)){ return $true }
        } elseif(Test-YumInternetReach -TimeoutMs 1500){ return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Invoke-YumWireGuardAutoConnect {
    # Open Wi-Fi and no VPN up: connect the first YUMRAM tunnel that carries all traffic (no prompt; nothing happens if
    # Windows refuses). 5.29.3 (line 251): a VPN that carries only part is never connected by itself.
    if($script:Yum.Config['VpnAutoConnectOpenWifi'] -eq $false){ return $null }
    # 5.27.6: never while a game runs - a new IP mid-match drops online games (lobby kicks, desyncs). The open-Wi-Fi
    # notice still shows; the user decides.
    if(Test-YumVpnGameRunning){ return $null }
    $t=(Get-YumVpnAutoChoice -Tunnels @(Get-YumWireGuardTunnels | Where-Object { $_.Installed })).Tunnel
    if($null -eq $t -or $t.Running){ return $null }
    if(Set-YumWireGuardTunnelState -Name $t.Name -Connect $true){ return $t }
    return $null
}

#------------------------------------------------------------------ 5.27.7: countries
# Tunnel names from the country in a config's file name (Proton "US-FREE-102", "DE-45", Mullvad "mullvad-se-sto-wg-001");
# YUMRAM never looks the server up online. 5.27.7 offered 10 free Proton countries; 5.27.9 removed that offer (user: "thers
# all slow incompared to cloudflare") - the free built-in VPN (Cloudflare WARP, nearest location) is the one to use, and a
# config you add yourself is still named after its country.
$script:YumVpnCountryNames=@{
    US='United States';CA='Canada';MX='Mexico';NL='Netherlands';CH='Switzerland';NO='Norway';RO='Romania';PL='Poland';JP='Japan';SG='Singapore'
    DE='Germany';GB='United Kingdom';UK='United Kingdom';FR='France';SE='Sweden';ES='Spain';IT='Italy';AU='Australia';NZ='New Zealand';IE='Ireland'
    BE='Belgium';AT='Austria';DK='Denmark';FI='Finland';IS='Iceland';PT='Portugal';CZ='Czechia';SK='Slovakia';HU='Hungary';BG='Bulgaria';GR='Greece'
    HR='Croatia';RS='Serbia';SI='Slovenia';EE='Estonia';LV='Latvia';LT='Lithuania';LU='Luxembourg';UA='Ukraine';TR='Turkey';IL='Israel';AE='United Arab Emirates'
    ZA='South Africa';EG='Egypt';NG='Nigeria';KE='Kenya';IN='India';HK='Hong Kong';TW='Taiwan';KR='South Korea';TH='Thailand';VN='Vietnam';MY='Malaysia'
    ID='Indonesia';PH='Philippines';BR='Brazil';AR='Argentina';CL='Chile';CO='Colombia';PE='Peru';CR='Costa Rica';AL='Albania';CY='Cyprus';MD='Moldova';GE='Georgia'
}

function Get-YumVpnCountryName { param([string]$Code) $c=([string]$Code).ToUpperInvariant(); if($script:YumVpnCountryNames.ContainsKey($c)){ return $script:YumVpnCountryNames[$c] }; return '' }

function Get-YumVpnConfigCountry {
    # Two-letter country code from a VPN config's file name, or '' when it does not say. Only codes YUMRAM knows count,
    # so a random "AB-12" in a file name never turns into a made-up country.
    param([string]$FileName)
    $n=[IO.Path]::GetFileNameWithoutExtension([string]$FileName)
    $cands=@()
    foreach($rx in '(?i)(?:^|[^A-Za-z])([A-Za-z]{2})-FREE[-#_ ]?\d+','(?i)^mullvad-([a-z]{2})-[a-z]{3}','(?i)(?:^|[^A-Za-z])([A-Z]{2})(?:-[A-Z]{2})?[-#_]\d{1,4}(?:$|[^0-9])'){
        foreach($m in [regex]::Matches($n,$rx)){ $cands+=$m.Groups[1].Value.ToUpperInvariant() }
        if($cands.Count){ break }
    }
    foreach($c in $cands){ if(Get-YumVpnCountryName $c){ return $(if($c -eq 'UK'){'GB'}else{$c}) } }
    return ''
}

function Get-YumVpnTunnelLabel {
    # "Netherlands - Proton VPN free" when the country is known, else the old "<provider> (<server>)".
    param($Info,[string]$FileName)
    $code=Get-YumVpnConfigCountry -FileName $FileName
    if($code){
        $free=([string]$FileName -match '(?i)-FREE[-#_ ]?\d')
        $prov=if($Info.Provider){[string]$Info.Provider}elseif($free){'Proton VPN'}else{'VPN'}   # "-FREE-" is Proton's own naming
        return ('{0} - {1}{2}' -f (Get-YumVpnCountryName $code),$prov,$(if($free){' free'}else{''}))
    }
    if($Info.Provider){ return ('{0} ({1})' -f $Info.Provider,$Info.Server) }
    return [string]$Info.Server
}

function Get-YumVpnTunnelDisplayLabel {
    # The name shown on the Security page. Tunnels added before 5.27.7 get their country from the tunnel name (made from
    # the file name), so an old "Proton VPN (1.2.3.4)" shows as "United States - Proton VPN free" too.
    param($Tunnel)
    try{ if(Test-YumWarpTunnel $Tunnel){ return 'Free VPN - nearest location (Cloudflare)' } }catch{}
    $l=$(if($Tunnel.PSObject.Properties['Label']){[string]$Tunnel.Label}else{''})
    foreach($n in $script:YumVpnCountryNames.Values){ if($l.StartsWith($n+' - ')){ return $l } }
    $p=$Tunnel.PSObject.Properties; $nm=$(if($p['Name']){[string]$p['Name'].Value}else{''})
    if($nm -and (Get-YumVpnConfigCountry -FileName $nm)){ return (Get-YumVpnTunnelLabel -Info ([pscustomobject]@{Provider=$(if($p['Provider']){[string]$p['Provider'].Value}else{''});Server=$(if($p['Server']){[string]$p['Server'].Value}else{''})}) -FileName $nm) }
    return $l
}

function New-YumWireGuardRows {
    # Security > Network lines for the VPN manager.
    $rows=@()
    $exe=Find-YumWireGuard
    $why='YUMRAM''s own VPN engine runs it with WireGuard''s signed driver - no VPN app to install - with a kill switch (if the tunnel drops, programs can''t open new connections around it), DNS leak blocking, and your home network (printers, TV) still reachable. The free VPN needs no file. For another country or your own server, add a WireGuard config file (.conf) from any VPN provider: one administrator prompt to add it, then one click to connect - and by itself on open Wi-Fi.'
    # 5.27.6: no VPN app needed - YUMRAM's own engine runs WireGuard's signed driver itself (5.28.8: always, for new tunnels).
    $own=((Get-YumVpnEngine) -eq 'YUMRAM')
    # 5.27.7: the free VPN first, then the countries A-Z, each under its display name.
    # 5.29.3 (Q-048, QA): a block whose tunnel is gone altogether (YUMRAM was uninstalled with the VPN on, then installed again).
    if((Get-YumVpnLeftBlockState) -eq 'There'){
        $rows+=New-YumSecurityRow -Area 'Network' -Name 'Internet block left by a VPN' -State 'Warning' -Text 'A YUMRAM VPN that isn''t running left its internet block on. Websites may not load.' -Advice 'Press Remove the block. Windows asks for administrator permission, and your normal internet comes back.' -Action 'wgunblock' -ActionText 'Remove the block' -StateText 'Block left'
    }
    $tunnels=@(Get-YumWireGuardTunnels | Sort-Object @{e={ try{ -not (Test-YumWarpTunnel $_) }catch{ $true } }},@{e={ Get-YumVpnTunnelDisplayLabel $_ }})
    foreach($t in $tunnels){
        $shown=Get-YumVpnTunnelDisplayLabel $t
        $ks=if($t.KillSwitch){'kill switch on (if the tunnel drops, programs can''t open new connections around it)'}else{'kill switch off (only some traffic goes through it)'}
        if(-not $t.Installed -and (Test-YumTunnelSessionMarker -Name ([string]$t.Name))){
            # 5.29.3 (Q-048)
            $rows+=New-YumSecurityRow -Area 'Network' -Name ('VPN tunnel: {0}' -f $shown) -State 'Warning' -Text 'This tunnel is gone, but its internet block may still be on. Then websites do not load.' -Advice 'Press Remove the block. Windows asks for administrator permission, and your normal internet comes back.' -Action 'wgforget' -ActionText 'Remove the block' -Data $t -StateText 'Block left'
            continue
        }
        if(-not $t.Installed){
            $rows+=New-YumSecurityRow -Area 'Network' -Name ('VPN tunnel: {0}' -f $shown) -State 'Warning' -Text 'This tunnel was removed outside YUMRAM. Add the config again.' -Advice $why -Action 'wgforget' -ActionText 'Remove from the list' -Data $t -StateText 'Missing'
            continue
        }
        $live=Get-YumTunnelLiveness -Tunnel $t
        # 5.28.9 (GitHub #61): blocked by a stopped engine counts as on - its button is Disconnect (no prompt).
        $isOn=($t.Running -or ($t.PSObject.Properties['Blocked'] -and [bool]$t.Blocked))
        $rows+=New-YumSecurityRow -Area 'Network' -Name ('VPN tunnel: {0}' -f $shown) -State $live.Level -Text $live.Text -Advice ($why+"`n`nAfter connecting, press Check my connection to see that websites now see the VPN's country.") -Action $(if($isOn){'wgdisconnect'}else{'wgconnect'}) -ActionText $(if($isOn){'Disconnect'}else{'Connect'}) -Data $t -StateText $live.StateText
    }
    # 5.28.4: a free VPN from before 5.27.9 has no malware blocking yet - one button adds it (Core\YumVpn.ps1).
    try{ if(@($tunnels | Where-Object { $_.Installed -and (Test-YumWarpTunnel $_) }).Count -and (Test-YumWarpDnsOutdated)){
        $rows+=New-YumSecurityRow -Area 'Network' -Name 'Free VPN: malware blocking' -State 'Warning' -Text 'Your free VPN was set up before YUMRAM added malware blocking. One click turns it on: with the VPN connected, sites known to spread malware no longer load.' -Advice 'YUMRAM registers a fresh free VPN device with Cloudflare that uses its malware-blocking lookups (1.1.1.2, security only - no other filtering), installs it, and only then removes the old device. Windows asks for permission once. If you say no, your free VPN stays exactly as it is.' -Action 'warpdns' -ActionText 'Turn on malware blocking' -StateText 'Update'
    } }catch{}
    # 5.27.6: the free built-in VPN - one click, no account, no file (Cloudflare WARP through YUMRAM's own engine).
    if($own -and -not @($tunnels | Where-Object { Test-YumWarpTunnel $_ }).Count){
        $rows+=New-YumSecurityRow -Area 'Network' -Name 'Free VPN (built into YUMRAM)' -State $(if($tunnels.Count){'Info'}else{'Warning'}) -Text 'One click: encrypts what this PC sends to the internet, so the Wi-Fi owner and your internet provider can''t read it. Free, with no account.' -Advice ('Runs on Cloudflare WARP, a free service from Cloudflare, through YUMRAM''s own VPN engine with the kill switch and DNS leak blocking. YUMRAM makes the keys on this PC and registers it with Cloudflare once - no name, email or hardware ID is sent. Websites still see roughly your country; to appear in another country, add a WireGuard config from a VPN provider below.'+"`n`n"+'Turning it on asks you to accept Cloudflare''s terms once, then Windows asks for administrator permission once. After that: one click to connect or disconnect.') -Action 'warpon' -ActionText 'Turn on free VPN' -StateText $(if($tunnels.Count){'Off'}else{'Not set up'})
    }
    $rows+=New-YumSecurityRow -Area 'Network' -Name $(if($tunnels.Count){'Add another VPN tunnel'}else{'Your own VPN tunnel (WireGuard)'}) -State 'Info' -Text $(if($tunnels.Count){'Have a WireGuard file (.conf) from any VPN provider or your own server? Add it here.'}else{ if($own){'Add a WireGuard config file (.conf) and YUMRAM connects it with its own VPN engine - no VPN app needed.'}else{'WireGuard is installed. Add a config file (.conf) and YUMRAM connects it for you.'} }) -Advice $why -Action 'wgadd' -ActionText 'Add a WireGuard config…' -StateText $(if($tunnels.Count){'Info'}else{'Not set up'})
    # Settings last.
    if($tunnels.Count){
        $auto=($script:Yum.Config['VpnAutoConnectOpenWifi'] -ne $false)
        $rows+=New-YumSecurityRow -Area 'Network' -Name 'Connect on open Wi-Fi' -State 'Info' -Text $(if($auto){ $pick=Get-YumVpnAutoChoice -Tunnels @($tunnels | Where-Object { $_.Installed }); if($pick.Why -in 'One','Several'){'On, but no VPN here carries all of your traffic. So on open Wi-Fi it warns you and doesn''t connect by itself.'}elseif($pick.Why -eq 'Unknown'){'On, but YUMRAM can''t tell whether your VPN carries all of your traffic. So on open Wi-Fi it warns you and doesn''t connect by itself.'}else{'On: when you join a Wi-Fi without a password, YUMRAM connects your tunnel by itself.'} }else{'Off: YUMRAM only warns on open Wi-Fi.'}) -Advice 'Cafés, hotels and airports: anyone nearby can read what is not encrypted on an open Wi-Fi.' -Action 'wgauto' -ActionText $(if($auto){'Turn off'}else{'Turn on'}) -StateText $(if($auto){'On'}else{'Off'})
    }
    return $rows
}
